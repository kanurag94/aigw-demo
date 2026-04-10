#!/usr/bin/env bash
# Envoy AI Gateway Conference Demo - Setup Script
#
# Installs everything needed: Envoy Gateway, AI Gateway controller,
# Redis, and all three demo configurations (Token Ratelimit, Fallback, MCP).
#
# Prerequisites:
#   - Docker running (for Kind cluster)
#   - kind, kubectl, helm installed
#   - OPENAI_API_KEY environment variable set
#   - GITHUB_ACCESS_TOKEN environment variable set (optional, for MCP demo)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AIGW_VERSION="v0.5.0"
KIND_CLUSTER_NAME="aigw-demo"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }
step()  { echo -e "\n${CYAN}===> $*${NC}"; }

# Step 0: Pre-flight checks
step "Pre-flight checks"

command -v kind    >/dev/null 2>&1 || error "kind not found. Install with: brew install kind"
command -v kubectl >/dev/null 2>&1 || error "kubectl not found. Install it first."
command -v helm    >/dev/null 2>&1 || error "helm not found. Install it first."
command -v curl    >/dev/null 2>&1 || error "curl not found."
command -v docker  >/dev/null 2>&1 || error "docker not found. Install Docker Desktop first."

docker info >/dev/null 2>&1 || error "Docker is not running. Start Docker Desktop first."
info "All tools found"

if [[ -z "${OPENAI_API_KEY:-}" ]]; then
  warn "OPENAI_API_KEY not set. Token ratelimit and fallback demos will not work with real LLM responses."
  warn "Set it with: export OPENAI_API_KEY='sk-...'"
fi

# Step 1: Create Kind cluster
step "Step 0/6: Creating Kind cluster '${KIND_CLUSTER_NAME}'"

if kind get clusters 2>/dev/null | grep -q "^${KIND_CLUSTER_NAME}$"; then
  info "Kind cluster '${KIND_CLUSTER_NAME}' already exists, reusing it"
else
  kind create cluster --name "${KIND_CLUSTER_NAME}" --wait 60s
  info "Kind cluster '${KIND_CLUSTER_NAME}' created"
fi

kubectl config use-context "kind-${KIND_CLUSTER_NAME}"
kubectl cluster-info >/dev/null 2>&1 || error "Cannot connect to Kind cluster."
info "Kubernetes cluster is reachable"

# Step 2: Deploy Redis
step "Step 1/6: Deploying Redis for rate limiting"

kubectl apply -f "${SCRIPT_DIR}/manifests/02-token-ratelimit/redis.yaml"
kubectl wait --timeout=60s -n redis-system deployment/redis --for=condition=Available
info "Redis is running"

# Step 3: Install Envoy Gateway
step "Step 2/6: Installing Envoy Gateway with rate limiting addon"

# helm upgrade -i is idempotent: installs if missing, upgrades if present.
helm upgrade -i eg oci://docker.io/envoyproxy/gateway-helm \
  --version v0.0.0-latest \
  --namespace envoy-gateway-system \
  --create-namespace \
  -f https://raw.githubusercontent.com/envoyproxy/ai-gateway/main/manifests/envoy-gateway-values.yaml \
  -f "${SCRIPT_DIR}/manifests/02-token-ratelimit/envoy-gateway-addon.yaml"

kubectl wait --timeout=3m -n envoy-gateway-system deployment/envoy-gateway --for=condition=Available
info "Envoy Gateway is running"

# Step 4: Install AI Gateway Controller
step "Step 3/6: Installing AI Gateway CRDs and Controller (${AIGW_VERSION})"

helm upgrade -i aieg-crd oci://docker.io/envoyproxy/ai-gateway-crds-helm \
  --version "${AIGW_VERSION}" \
  --namespace envoy-ai-gateway-system \
  --create-namespace

helm upgrade -i aieg oci://docker.io/envoyproxy/ai-gateway-helm \
  --version "${AIGW_VERSION}" \
  --namespace envoy-ai-gateway-system \
  --create-namespace

kubectl wait --timeout=3m -n envoy-ai-gateway-system deployment/ai-gateway-controller --for=condition=Available
info "AI Gateway Controller is running"

# Step 5: Deploy Phoenix
step "Step 4/7: Deploying Phoenix (LLM observability)"

kubectl apply -f "${SCRIPT_DIR}/manifests/05-observability/phoenix.yaml"
kubectl wait --timeout=2m -n observability deployment/phoenix --for=condition=Available 2>/dev/null \
  || warn "Phoenix not ready yet (may take a moment)"
info "Phoenix is running (UI at localhost:6006 via port-forward)"

# Step 6: Inject API keys into manifests and apply
step "Step 5/7: Applying demo manifests"

# Create temp dir for rendered manifests
TMPDIR=$(mktemp -d)
trap "rm -rf ${TMPDIR}" EXIT

# --- Token Rate Limiting ---
info "Deploying Token Rate Limiting demo..."
sed "s/OPENAI_API_KEY_PLACEHOLDER/${OPENAI_API_KEY:-unused}/g" \
  "${SCRIPT_DIR}/manifests/02-token-ratelimit/token-ratelimit.yaml" > "${TMPDIR}/token-ratelimit.yaml"
kubectl apply -f "${TMPDIR}/token-ratelimit.yaml"

# --- Provider Fallback ---
info "Deploying Provider Fallback demo..."
sed "s/OPENAI_API_KEY_PLACEHOLDER/${OPENAI_API_KEY:-unused}/g" \
  "${SCRIPT_DIR}/manifests/03-fallback/fallback-base.yaml" > "${TMPDIR}/fallback-base.yaml"
kubectl apply -f "${TMPDIR}/fallback-base.yaml"
kubectl apply -f "${SCRIPT_DIR}/manifests/03-fallback/fallback-policy.yaml"

# --- MCP Gateway ---
info "Deploying MCP Gateway demo..."
sed "s/GITHUB_ACCESS_TOKEN_PLACEHOLDER/${GITHUB_ACCESS_TOKEN:-unused}/g" \
  "${SCRIPT_DIR}/manifests/04-mcp/mcp-route.yaml" > "${TMPDIR}/mcp-route.yaml"
kubectl apply -f "${TMPDIR}/mcp-route.yaml"

# Step 7: Wait for gateway pods
step "Step 6/7: Waiting for gateway pods to be ready"

info "Waiting for token-ratelimit gateway..."
kubectl wait --timeout=3m -n envoy-gateway-system \
  deployment -l gateway.envoyproxy.io/owning-gateway-name=token-ratelimit \
  --for=condition=Available 2>/dev/null || warn "token-ratelimit gateway not ready yet (may take a moment)"

info "Waiting for provider-fallback gateway..."
kubectl wait --timeout=3m -n envoy-gateway-system \
  deployment -l gateway.envoyproxy.io/owning-gateway-name=provider-fallback \
  --for=condition=Available 2>/dev/null || warn "provider-fallback gateway not ready yet (may take a moment)"

info "Waiting for mcp-demo gateway..."
kubectl wait --timeout=3m -n envoy-gateway-system \
  deployment -l gateway.envoyproxy.io/owning-gateway-name=mcp-demo \
  --for=condition=Available 2>/dev/null || warn "mcp-demo gateway not ready yet (may take a moment)"

# Step 8: Wait for xDS config propagation
step "Step 7/7: Waiting for xDS config propagation"
info "Giving Envoy Gateway time to push xDS config to proxies..."
sleep 10
info "Config propagation complete"

step "Setup complete!"

echo ""
echo -e "${GREEN}Setup complete. Next steps:${NC}"
echo ""
echo "  1. Open DEMO_RUNBOOK.md — your cheat sheet for the live demo"
echo "  2. Optional: ./scripts/setup-keycloak.sh — for the OAuth demo"
echo "  3. Cleanup: ./teardown.sh"

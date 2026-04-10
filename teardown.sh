#!/usr/bin/env bash
# Envoy AI Gateway Conference Demo - Teardown Script
# Removes all demo resources, AI Gateway, Envoy Gateway, Redis, and the Kind cluster.

set -euo pipefail

KIND_CLUSTER_NAME="aigw-demo"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

step() { echo -e "\n${CYAN}===> $*${NC}"; }
info() { echo -e "${GREEN}[INFO]${NC}  $*"; }

step "Removing demo resources from default namespace"

# MCP
kubectl delete mcproute mcp-route -n default 2>/dev/null || true
kubectl delete configmap mcp-jwks -n default 2>/dev/null || true
kubectl delete backend github kiwi -n default 2>/dev/null || true
kubectl delete backendtlspolicy github-tls kiwi-tls -n default 2>/dev/null || true
kubectl delete secret github-access-token -n default 2>/dev/null || true
kubectl delete gateway mcp-demo -n default 2>/dev/null || true
kubectl delete gatewayclass mcp-demo 2>/dev/null || true
kubectl delete envoyproxy mcp-demo -n default 2>/dev/null || true

# Fallback
kubectl delete aigatewayroute provider-fallback -n default 2>/dev/null || true
kubectl delete aiservicebackend fallback-primary fallback-openai -n default 2>/dev/null || true
kubectl delete backend fallback-primary fallback-openai -n default 2>/dev/null || true
kubectl delete backendtlspolicy fallback-openai-tls -n default 2>/dev/null || true
kubectl delete backendsecuritypolicy fallback-openai-apikey -n default 2>/dev/null || true
kubectl delete backendtrafficpolicy provider-fallback -n default 2>/dev/null || true
kubectl delete clienttrafficpolicy provider-fallback-buffer -n default 2>/dev/null || true
kubectl delete secret fallback-openai-api-key -n default 2>/dev/null || true
kubectl delete deployment fallback-primary -n default 2>/dev/null || true
kubectl delete service fallback-primary -n default 2>/dev/null || true
kubectl delete gateway provider-fallback -n default 2>/dev/null || true
kubectl delete gatewayclass provider-fallback 2>/dev/null || true
kubectl delete envoyproxy provider-fallback -n default 2>/dev/null || true

# Token Rate Limiting
kubectl delete aigatewayroute token-ratelimit -n default 2>/dev/null || true
kubectl delete aiservicebackend openai-backend -n default 2>/dev/null || true
kubectl delete backend openai-backend -n default 2>/dev/null || true
kubectl delete backendtlspolicy openai-tls -n default 2>/dev/null || true
kubectl delete backendsecuritypolicy openai-apikey -n default 2>/dev/null || true
kubectl delete backendtrafficpolicy token-ratelimit-policy -n default 2>/dev/null || true
kubectl delete clienttrafficpolicy token-ratelimit-buffer -n default 2>/dev/null || true
kubectl delete secret openai-api-key -n default 2>/dev/null || true
kubectl delete gateway token-ratelimit -n default 2>/dev/null || true
kubectl delete gatewayclass token-ratelimit 2>/dev/null || true
kubectl delete envoyproxy token-ratelimit -n default 2>/dev/null || true

# Base gateway
kubectl delete gateway aigw-demo -n default 2>/dev/null || true
kubectl delete gatewayclass aigw-demo 2>/dev/null || true
kubectl delete clienttrafficpolicy aigw-demo-buffer -n default 2>/dev/null || true
kubectl delete envoyproxy aigw-demo -n default 2>/dev/null || true

info "Demo resources removed"

step "Uninstalling AI Gateway"
helm uninstall aieg -n envoy-ai-gateway-system 2>/dev/null || true
helm uninstall aieg-crd -n envoy-ai-gateway-system 2>/dev/null || true
kubectl delete namespace envoy-ai-gateway-system 2>/dev/null || true
info "AI Gateway removed"

step "Uninstalling Envoy Gateway"
helm uninstall eg -n envoy-gateway-system 2>/dev/null || true
kubectl delete namespace envoy-gateway-system 2>/dev/null || true
info "Envoy Gateway removed"

step "Removing Phoenix"
kubectl delete -f manifests/05-observability/phoenix.yaml 2>/dev/null || true
kubectl delete namespace observability 2>/dev/null || true
info "Phoenix removed"

step "Removing Keycloak"
kubectl delete -f manifests/04-mcp/keycloak.yaml 2>/dev/null || true
kubectl delete namespace keycloak-system 2>/dev/null || true
rm -f .keycloak-env 2>/dev/null || true
info "Keycloak removed"

step "Removing Redis"
kubectl delete -f manifests/02-token-ratelimit/redis.yaml 2>/dev/null || true
kubectl delete namespace redis-system 2>/dev/null || true
info "Redis removed"

step "Deleting Kind cluster '${KIND_CLUSTER_NAME}'"
if kind get clusters 2>/dev/null | grep -q "^${KIND_CLUSTER_NAME}$"; then
  kind delete cluster --name "${KIND_CLUSTER_NAME}"
  info "Kind cluster deleted"
else
  info "Kind cluster '${KIND_CLUSTER_NAME}' not found, skipping"
fi

step "Teardown complete!"

#!/usr/bin/env bash
# Deploys Keycloak and configures OAuth clients for the MCP demo.

set -euo pipefail

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
step()  { echo -e "\n${CYAN}===> $*${NC}"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

KEYCLOAK_URL="http://localhost:9090"
ADMIN_USER="admin"
ADMIN_PASS="admin"
CLIENT_ID="mcp-demo"
REALM="master"

# Step 1: Deploy Keycloak
step "Deploying Keycloak"

kubectl apply -f "${PROJECT_DIR}/manifests/04-mcp/keycloak.yaml"

info "Waiting for Keycloak to be ready (this takes ~30-60s)..."
kubectl wait --timeout=3m -n keycloak-system deployment/keycloak --for=condition=Available

info "Keycloak is running"

# Step 2: Port-forward
step "Setting up port-forward to Keycloak"

pkill -f "port-forward.*9090:8080" 2>/dev/null || true
sleep 1
kubectl port-forward -n keycloak-system svc/keycloak 9090:8080 &>/dev/null &
KC_PF=$!

# Wait for port-forward to be ready
for i in $(seq 1 15); do
  if curl -sf "${KEYCLOAK_URL}/realms/master" >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

curl -sf "${KEYCLOAK_URL}/realms/master" >/dev/null 2>&1 || {
  echo "ERROR: Cannot reach Keycloak at ${KEYCLOAK_URL}"
  kill $KC_PF 2>/dev/null
  exit 1
}

info "Keycloak available at ${KEYCLOAK_URL}"

# Step 3: Get admin token and configure OAuth client
step "Configuring OAuth client"

ADMIN_TOKEN=$(curl -s "${KEYCLOAK_URL}/realms/master/protocol/openid-connect/token" \
  -d "grant_type=password" \
  -d "client_id=admin-cli" \
  -d "username=${ADMIN_USER}" \
  -d "password=${ADMIN_PASS}" \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])")

info "Admin token obtained"

# Step 4: Create the MCP demo client (delete existing if present)
EXISTING=$(curl -s "${KEYCLOAK_URL}/admin/realms/${REALM}/clients" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" \
  | python3 -c "
import sys,json
clients = json.load(sys.stdin)
for c in clients:
    if c.get('clientId') == '${CLIENT_ID}':
        print(c['id'])
        break
" 2>/dev/null || echo "")

if [[ -n "$EXISTING" ]]; then
  curl -s -X DELETE "${KEYCLOAK_URL}/admin/realms/${REALM}/clients/${EXISTING}" \
    -H "Authorization: Bearer ${ADMIN_TOKEN}" >/dev/null
  info "Removed existing client"
fi

# Create new client with client_credentials grant
curl -s -X POST "${KEYCLOAK_URL}/admin/realms/${REALM}/clients" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" \
  -H "Content-Type: application/json" \
  -d "{
    \"clientId\": \"${CLIENT_ID}\",
    \"enabled\": true,
    \"protocol\": \"openid-connect\",
    \"publicClient\": false,
    \"serviceAccountsEnabled\": true,
    \"directAccessGrantsEnabled\": true,
    \"standardFlowEnabled\": true,
    \"clientAuthenticatorType\": \"client-secret\",
    \"redirectUris\": [\"*\"],
    \"webOrigins\": [\"*\"]
  }" >/dev/null

# Get the client UUID and secret
CLIENT_UUID=$(curl -s "${KEYCLOAK_URL}/admin/realms/${REALM}/clients" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" \
  | python3 -c "
import sys,json
for c in json.load(sys.stdin):
    if c.get('clientId') == '${CLIENT_ID}':
        print(c['id'])
        break
")

CLIENT_SECRET=$(curl -s "${KEYCLOAK_URL}/admin/realms/${REALM}/clients/${CLIENT_UUID}/client-secret" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['value'])")

info "OAuth client '${CLIENT_ID}' created (confidential, for client_credentials)"

# Also create a public client for the browser PKCE flow
BROWSER_CLIENT_ID="mcp-demo-browser"

EXISTING_BROWSER=$(curl -s "${KEYCLOAK_URL}/admin/realms/${REALM}/clients" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" \
  | python3 -c "
import sys,json
for c in json.load(sys.stdin):
    if c.get('clientId') == '${BROWSER_CLIENT_ID}':
        print(c['id'])
        break
" 2>/dev/null || echo "")

if [[ -n "$EXISTING_BROWSER" ]]; then
  curl -s -X DELETE "${KEYCLOAK_URL}/admin/realms/${REALM}/clients/${EXISTING_BROWSER}" \
    -H "Authorization: Bearer ${ADMIN_TOKEN}" >/dev/null
fi

curl -s -X POST "${KEYCLOAK_URL}/admin/realms/${REALM}/clients" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" \
  -H "Content-Type: application/json" \
  -d "{
    \"clientId\": \"${BROWSER_CLIENT_ID}\",
    \"enabled\": true,
    \"protocol\": \"openid-connect\",
    \"publicClient\": true,
    \"standardFlowEnabled\": true,
    \"directAccessGrantsEnabled\": false,
    \"serviceAccountsEnabled\": false,
    \"redirectUris\": [\"*\"],
    \"webOrigins\": [\"*\"]
  }" >/dev/null

info "OAuth client '${BROWSER_CLIENT_ID}' created (public, for browser PKCE flow)"

# Step 5: Create a demo user for browser login
step "Creating demo user"

DEMO_USER="demo"
DEMO_PASS="demo"

# Delete existing user if present
EXISTING_USER=$(curl -s "${KEYCLOAK_URL}/admin/realms/${REALM}/users?username=${DEMO_USER}" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" \
  | python3 -c "
import sys,json
users = json.load(sys.stdin)
if users: print(users[0]['id'])
" 2>/dev/null || echo "")

if [[ -n "$EXISTING_USER" ]]; then
  curl -s -X DELETE "${KEYCLOAK_URL}/admin/realms/${REALM}/users/${EXISTING_USER}" \
    -H "Authorization: Bearer ${ADMIN_TOKEN}" >/dev/null
fi

# Create user
curl -s -X POST "${KEYCLOAK_URL}/admin/realms/${REALM}/users" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" \
  -H "Content-Type: application/json" \
  -d "{
    \"username\": \"${DEMO_USER}\",
    \"enabled\": true,
    \"emailVerified\": true,
    \"firstName\": \"Demo\",
    \"lastName\": \"User\",
    \"credentials\": [{
      \"type\": \"password\",
      \"value\": \"${DEMO_PASS}\",
      \"temporary\": false
    }]
  }" >/dev/null

info "Demo user created: ${DEMO_USER} / ${DEMO_PASS}"

# ── Step 6: Test token retrieval ─────────────────────────────────────
step "Testing token retrieval"

TEST_TOKEN=$(curl -s "${KEYCLOAK_URL}/realms/${REALM}/protocol/openid-connect/token" \
  -d "grant_type=client_credentials" \
  -d "client_id=${CLIENT_ID}" \
  -d "client_secret=${CLIENT_SECRET}" \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])")

info "Token retrieved successfully"

# ── Done ─────────────────────────────────────────────────────────────
step "Keycloak setup complete!"

echo ""
echo -e "${GREEN}Keycloak:${NC}"
echo "  URL:      ${KEYCLOAK_URL}"
echo "  Admin:    ${ADMIN_USER} / ${ADMIN_PASS}"
echo "  Realm:    ${REALM}"
echo ""
echo -e "${GREEN}OAuth Clients:${NC}"
echo "  Confidential:  ${CLIENT_ID} / ${CLIENT_SECRET}  (for client_credentials)"
echo "  Public:        ${BROWSER_CLIENT_ID}              (for browser PKCE)"
echo ""
echo -e "${GREEN}Demo user (for browser login):${NC}"
echo "  Username: ${DEMO_USER}"
echo "  Password: ${DEMO_PASS}"
echo ""
echo -e "${GREEN}Get a token (CLI):${NC}"
echo "  curl -s ${KEYCLOAK_URL}/realms/${REALM}/protocol/openid-connect/token \\"
echo "    -d grant_type=client_credentials \\"
echo "    -d client_id=${CLIENT_ID} \\"
echo "    -d client_secret=${CLIENT_SECRET}"
echo ""
echo -e "${GREEN}Browser OAuth flow (auth code + PKCE):${NC}"
echo "  python3 -m http.server 8000 -d ui &"
echo "  Open http://localhost:8000/get-token.html"
echo "  Login with: ${DEMO_USER} / ${DEMO_PASS}"
echo ""

# Save values for the demo
cat > "${PROJECT_DIR}/.keycloak-env" <<EOF
KEYCLOAK_URL=${KEYCLOAK_URL}
KEYCLOAK_REALM=${REALM}
KEYCLOAK_CLIENT_ID=${CLIENT_ID}
KEYCLOAK_CLIENT_SECRET=${CLIENT_SECRET}
KEYCLOAK_BROWSER_CLIENT_ID=${BROWSER_CLIENT_ID}
KEYCLOAK_DEMO_USER=${DEMO_USER}
KEYCLOAK_DEMO_PASS=${DEMO_PASS}
KC_ISSUER=${KEYCLOAK_URL}/realms/${REALM}
KC_JWKS_URI=${KEYCLOAK_URL}/realms/${REALM}/protocol/openid-connect/certs
EOF

info "Saved credentials to .keycloak-env"
echo ""
echo -e "${YELLOW}Next:${NC} Apply the OAuth-protected MCPRoute:"
echo "  kubectl apply -f manifests/04-mcp/mcp-oauth-keycloak.yaml"

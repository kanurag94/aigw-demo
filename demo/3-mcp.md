# Act 3 — MCP Gateway

"Resilient, cost-controlled. Now let's give it superpowers: tools."

## Now we look at the MCP route (`mcp-route.yaml`)

MCPRoute is the only AI-Gateway-specific resource here. Everything else is standard Envoy Gateway.

Three things in one resource:
- `path: '/mcp'` — single endpoint for all MCP tools
- `toolSelector` with `includeRegex` — we only expose issue and PR tools from GitHub. Without this, all 50+ GitHub tools would be exposed.
- `securityPolicy` with `apiKey` — the GitHub token is injected by the gateway. Clients never see it.

Two backends: GitHub (filtered + auth) and Kiwi (everything, no auth). Tools get auto-prefixed: `github__list_issues`, `kiwi__search-flight`. No collisions, clear provenance.

## Port-forward

```bash
ENVOY_SVC=$(kubectl get svc -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=mcp-demo -o jsonpath='{.items[0].metadata.name}')
kubectl port-forward -n envoy-gateway-system svc/$ENVOY_SVC 8083:80 &
```

## Initialize MCP session

```bash
curl -s -D /tmp/mcp-h http://localhost:8083/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"demo","version":"1.0"}}}' | python3 -m json.tool
```

```bash
export SESSION=$(grep -i mcp-session-id /tmp/mcp-h | tr -d '\r' | awk '{print $2}')
```

## List tools

```bash
curl -s http://localhost:8083/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -H "Mcp-Session-Id: $SESSION" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' | python3 -c "
import sys,json
raw = sys.stdin.read()
for l in raw.splitlines():
    if l.startswith('data: '): raw = l[6:]; break
for t in json.loads(raw)['result']['tools']:
    print(f\"  {t['name']:40s} {t.get('description','').split(chr(10))[0][:50]}\")"
```

9 tools. Two backends. One endpoint. github__ prefix, kiwi__ prefix.

## Call a tool

```bash
curl -s http://localhost:8083/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -H "Mcp-Session-Id: $SESSION" \
  -d '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"github__list_issues","arguments":{"owner":"envoyproxy","repo":"ai-gateway","state":"OPEN","perPage":3}}}' | python3 -c "
import sys,json
raw = sys.stdin.read()
for l in raw.splitlines():
    if l.startswith('data: '): raw = l[6:]; break
content = json.loads(raw)['result']['content'][0]['text']
data = json.loads(content)
items = data.get('issues', data) if isinstance(data, dict) else data
for i in (items[:5] if isinstance(items, list) else []):
    print(f\"  #{i['number']:5d}  {i['title'][:65]}\")"
```

Real issues from envoyproxy/ai-gateway. The gateway routed to GitHub, injected the API key, returned the result. Client never handled auth.

## Gateway logs (optional)

```bash
kubectl logs -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=mcp-demo -c envoy --tail=10 | python3 -c "
import sys,json
for l in sys.stdin:
    try:
        d=json.loads(l)
        m=d.get('mcp.method.name','')
        if m and m!='-': print(f\"  {m:25s} -> {d.get('mcp.provider.name','-'):10s}  {d.get('response_code','-')}  {d.get('duration','-')}ms\")
    except: pass"
```

Every MCP call logged with method, backend, status, latency. Full observability.

---

## Securing MCP with OAuth (Keycloak)

"This MCP endpoint is open. Anyone can call tools. Let's lock it down with a real identity provider."

### Load credentials

```bash
source .keycloak-env
```

### Now we look at the OAuth-protected config (`mcp-oauth-keycloak.yaml`)

One addition to the MCPRoute: `securityPolicy.oauth`.

The issuer points to Keycloak running in our cluster. The gateway fetches JWKS from Keycloak to validate tokens. `audiences: 'mcp-demo'` must match our OAuth client ID.

Two layers of auth in one resource:
- `securityPolicy.oauth` — protects WHO can access /mcp (client auth)
- `backendRefs.securityPolicy.apiKey` — injects credentials for GitHub (upstream auth)

The client authenticates to the gateway. The gateway authenticates to the backends.

### Apply the OAuth-protected MCPRoute

```bash
kubectl apply -f manifests/04-mcp/mcp-oauth-keycloak.yaml
```

This overwrites the existing MCPRoute. Same backends, same tools — now with OAuth.

```bash
sleep 8
```

### Without a token (expect 401)

```bash
curl -s -w "\nHTTP Status: %{http_code}\n" http://localhost:8083/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"demo","version":"1.0"}}}'
```

401 Unauthorized. No token, no access. The endpoint is locked.

### Get a token via browser

Switch to browser. http://localhost:8000/get-token.html
- Click "Login with Keycloak"
- Keycloak login: **demo / demo**
- Copy the token

```bash
export TOKEN="<paste from browser>"
```

Real OAuth authorization code flow with PKCE. A real user logged into a real identity provider.

### With the token (expect 200)

```bash
curl -s http://localhost:8083/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -H "Authorization: Bearer $TOKEN" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"demo","version":"1.0"}}}' | python3 -m json.tool
```

200 OK. The gateway fetched the JWKS from Keycloak, verified the JWT signature, checked the issuer and audience, and let the request through.

### Restore non-OAuth route

```bash
kubectl apply -f manifests/04-mcp/mcp-route.yaml
```

OAuth protection was ONE field: `securityPolicy.oauth` on the MCPRoute.

Three layers of auth in one gateway:
1. Client auth — OAuth/JWT to access /mcp (Keycloak login)
2. Upstream auth — API key injection for GitHub (gateway handles it)
3. Tool-level auth — CEL expressions for per-tool access control

The client authenticates to the gateway. The gateway authenticates to the backends. No credentials leak.

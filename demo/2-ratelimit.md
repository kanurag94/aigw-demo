# Act 2 — Token Rate Limiting

"Your app is resilient. Now how do you control costs?"

## Now we look at the rate limiting route (`ratelimit-route.yaml`)

The AIGatewayRoute has two jobs here: routing AND token tracking. `llmRequestCosts` tells the gateway to parse the usage block from every LLM response — input tokens, output tokens, total. These get stored as Envoy metadata keys that the rate limiter reads.

## Now we look at the rate limiting policy (`ratelimit-policy.yaml`)

Here's the trick. Request cost = 0 — sending the request is free. Response cost = metadata key `llm_input_token` — that's the actual tokens the LLM used. So `requests: 50` really means 50 tokens.

Traditional rate limiting: 100 requests/min. Problem: one request can use 10 tokens or 10,000. This limits by actual consumption.

And `x-tenant-id` with `type: Distinct` — each tenant gets their own counter. Tenant A's usage doesn't affect Tenant B.

## Port-forward

```bash
ENVOY_SVC=$(kubectl get svc -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=token-ratelimit -o jsonpath='{.items[0].metadata.name}')
kubectl port-forward -n envoy-gateway-system svc/$ENVOY_SVC 8081:80 &
```

## Send requests, watch budget drain (run 3-4x)

```bash
curl -s http://localhost:8081/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "x-tenant-id: tenant-a" \
  -d '{"model":"gpt-4o-mini","messages":[{"role":"user","content":"What is Envoy?"}],"max_tokens":50}' | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['choices'][0]['message']['content']); print('Tokens:', d.get('usage',{}))"
```

Point out token count each time. "15 tokens... 32 tokens... we're at 47 out of 50 input tokens."

## Hit the limit

```bash
curl -s http://localhost:8081/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "x-tenant-id: tenant-a" \
  -d '{"model":"gpt-4o-mini","messages":[{"role":"user","content":"Explain Kubernetes in detail."}],"max_tokens":50}' -w "\nHTTP Status: %{http_code}\n"
```

HTTP 429. Budget exceeded. Not because we sent too many requests — because we used too many tokens.

## Different tenant = fresh budget

```bash
curl -s http://localhost:8081/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "x-tenant-id: tenant-b" \
  -d '{"model":"gpt-4o-mini","messages":[{"role":"user","content":"What is gRPC?"}],"max_tokens":50}' -w "\nHTTP Status: %{http_code}\n"
```

200 OK. Different tenant, separate budget. Per-tenant isolation.

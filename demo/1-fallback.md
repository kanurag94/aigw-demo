# Act 1 — Provider Fallback

"What happens when your AI provider goes down?"

## Now we look at the fallback config (`fallback-all.yaml`)

First half is plumbing — GatewayClass, Gateway, a ClientTrafficPolicy that bumps the buffer from 32KB to 50MB because Envoy's default is way too small for LLM responses. You can see the comments inline.

The interesting part is the AIGatewayRoute. Two backendRefs, two priorities. `fallback-primary` at priority 0, tried first. `fallback-openai` at priority 1, kicks in if 0 fails.

Below that, AIServiceBackend tells the gateway what protocol the backend speaks — OpenAI, Bedrock, etc. BackendSecurityPolicy injects the API key from a K8s Secret — clients never handle auth.

And here's the test upstream deployment — `replicas: 1`. This is what we'll kill live.

## Now we look at what triggers the failover (`fallback-policy.yaml`)

`numAttemptsPerPriority: 1` — try each tier once, don't hammer a dead backend. `connect-failure` catches refused connections. Without this policy, the gateway would just return the error to the client.

## Port-forward

```bash
ENVOY_SVC=$(kubectl get svc -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=provider-fallback -o jsonpath='{.items[0].metadata.name}')
kubectl port-forward -n envoy-gateway-system svc/$ENVOY_SVC 8082:80 &
```

## Send a request, primary is UP

```bash
curl -s http://localhost:8082/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"model":"gpt-4o-mini","messages":[{"role":"user","content":"What is Envoy AI Gateway? One sentence."}],"max_tokens":50}' | python3 -m json.tool
```

Response came from the test upstream. Canned but fast.

## Kill the primary

```bash
kubectl scale deploy fallback-primary --replicas=0
```

PAUSE. "Provider A just went down." 
Similar to https://status.claude.com

```bash
kubectl get pods -l app=fallback-primary
```

No pods. It's gone.

## Same request, primary is DOWN

```bash
curl -s http://localhost:8082/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"model":"gpt-4o-mini","messages":[{"role":"user","content":"What is Envoy AI Gateway? One sentence."}],"max_tokens":50}' | python3 -m json.tool
```

Look at the model field — it's gpt-4o-mini from OpenAI now.  API call. Different provider. Client never knew.

## Restore

```bash
kubectl scale deploy fallback-primary --replicas=1
```

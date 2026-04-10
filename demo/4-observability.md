# Act 4 — Observability (Phoenix UI)

"Everything we just did — the fallback, the rate limiting, the MCP calls, the OAuth — it's all traced."

```bash
kubectl port-forward -n observability svc/phoenix 6006:6006 &
```

Switch to browser. http://localhost:6006

This is Phoenix by Arize AI — an LLM-native observability tool. Every request through the gateway generated OpenTelemetry traces.

- Traces list -> click a trace -> span waterfall
- Fallback trace: primary attempt (failed) -> retry -> OpenAI (success)
- MCP trace: initialize -> tools/list -> tools/call -> upstream GitHub
- Token counts, model names, latency — all in the trace metadata

All automatic. 4 lines in the EnvoyProxy config: tracing, samplingRate, provider type, Phoenix endpoint. Standard OpenTelemetry — works with Jaeger, Datadog, Grafana Tempo, anything.

---

## Closing

Four capabilities, one gateway:
- Fallback — zero downtime when providers go down
- Token rate limiting — per-tenant cost control based on actual usage
- MCP — one endpoint for all your agent's tools, with OAuth
- Observability — every request traced, LLM-native metrics

Open source. CNCF. Built on Envoy. github.com/envoyproxy/ai-gateway

---

## Emergency

```bash
# port-forward died
pkill -f port-forward; sleep 1
# re-run the relevant port-forward above

# restore fallback primary
kubectl scale deploy fallback-primary --replicas=1

# rate limit stuck — wait 60s or use different x-tenant-id

# MCP session expired — re-run initialize in 3-mcp.md
```

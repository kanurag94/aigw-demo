# Envoy AI Gateway — Conference Demo

Demo repo for [Envoy AI Gateway](https://github.com/envoyproxy/ai-gateway) talk. Four acts:

- **Provider Fallback** — kill a provider, watch failover happen
- **Token Rate Limiting** — per-tenant token budgets, not request counts
- **MCP Gateway + OAuth** — aggregate tools from multiple MCP servers, lock it down with Keycloak
- **Observability** — Phoenix UI showing traces from all the above

## Prerequisites

Docker Desktop, `kind`, `kubectl`, `helm`, `curl`, Python 3.11+.

You need `OPENAI_API_KEY` and `GITHUB_ACCESS_TOKEN` (for MCP).

## Setup

```bash
export OPENAI_API_KEY="sk-..."
export GITHUB_ACCESS_TOKEN="ghp_..."

./setup.sh                      # Kind cluster + Envoy Gateway + AI Gateway + demo resources
./scripts/setup-keycloak.sh     # Keycloak for the OAuth demo
```

## Running

I split-pane with `DEMO_RUNBOOK.md` on one side and terminal on the other. Copy-paste from the runbook, talk through each step. The `> TALK ABOUT` notes are reminders for what to say on stage.

Step-by-step notes for each act are in `demo/`.

## Cleanup

```bash
./teardown.sh
```

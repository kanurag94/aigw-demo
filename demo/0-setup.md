# Setup

```bash
export OPENAI_API_KEY="sk-..."
export GITHUB_ACCESS_TOKEN="ghp_..."
./setup.sh
./scripts/setup-keycloak.sh
python3 -m http.server 8000 -d ui &
```

```bash
kubectl get pods -n envoy-gateway-system
kubectl get pods -n default
kubectl get pods -n observability
kubectl get pods -n keycloak-system
```

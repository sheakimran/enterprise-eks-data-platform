# api-gateway

Small FastAPI service used by the EKS/Istio platform demo. It exposes `/`, `/healthz`, `/readyz`, `/livez`, `/api/v1/items`, and `/metrics`.

Build from the repository root:

```bash
docker build -f services/api-gateway/Dockerfile --build-arg SERVICE=api-gateway -t api-gateway:local .
```


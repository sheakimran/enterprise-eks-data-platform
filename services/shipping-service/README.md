# shipping-service

Small FastAPI service used by the EKS/Istio platform demo. It exposes `/`, `/healthz`, `/readyz`, `/livez`, `/api/v1/items`, and `/metrics`.

Build from the repository root:

```bash
docker build -f services/shipping-service/Dockerfile --build-arg SERVICE=shipping-service -t shipping-service:local .
```


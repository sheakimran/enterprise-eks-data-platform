# payment-service

Small FastAPI service used by the EKS/Istio platform demo. It exposes `/`, `/healthz`, `/readyz`, `/livez`, `/api/v1/items`, and `/metrics`.

Build from the repository root:

```bash
docker build -f services/payment-service/Dockerfile --build-arg SERVICE=payment-service -t payment-service:local .
```


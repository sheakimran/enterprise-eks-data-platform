# notification-service

Small FastAPI service used by the EKS/Istio platform demo. It exposes `/`, `/healthz`, `/readyz`, `/livez`, `/api/v1/items`, and `/metrics`.

Build from the repository root:

```bash
docker build -f services/notification-service/Dockerfile --build-arg SERVICE=notification-service -t notification-service:local .
```


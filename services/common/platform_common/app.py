import os
import time
from typing import Any

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

SERVICE_VERSION = os.getenv("SERVICE_VERSION", "dev")
ENVIRONMENT = os.getenv("ENVIRONMENT", "local")

REQUESTS = Counter(
    "http_requests_total",
    "HTTP requests handled by a platform microservice",
    ["service", "method", "path", "status"],
)
LATENCY = Histogram(
    "http_request_duration_seconds",
    "HTTP request latency",
    ["service", "method", "path"],
)


def create_app(service: str, sample_items: list[str] | None = None) -> FastAPI:
    app = FastAPI(
        title=f"{service} API",
        version=SERVICE_VERSION,
        docs_url="/docs" if ENVIRONMENT != "prod" else None,
        redoc_url=None,
    )
    items = sample_items or ["ping"]

    @app.middleware("http")
    async def observability(request: Request, call_next: Any) -> Response:
        started = time.perf_counter()
        try:
            response = await call_next(request)
        except Exception:
            REQUESTS.labels(service, request.method, request.url.path, "500").inc()
            raise
        elapsed = time.perf_counter() - started
        status = str(response.status_code)
        REQUESTS.labels(service, request.method, request.url.path, status).inc()
        LATENCY.labels(service, request.method, request.url.path).observe(elapsed)
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["X-Frame-Options"] = "DENY"
        return response

    @app.get("/")
    def root() -> dict[str, Any]:
        return {
            "service": service,
            "status": "ok",
            "version": SERVICE_VERSION,
            "environment": ENVIRONMENT,
        }

    @app.get("/healthz")
    def healthz() -> dict[str, str]:
        return {"status": "ok"}

    @app.get("/readyz")
    def readyz() -> dict[str, Any]:
        return {
            "status": "ready",
            "database_configured": bool(os.getenv("DB_HOST")),
        }

    @app.get("/api/v1/items")
    def list_items() -> dict[str, Any]:
        return {"service": service, "items": items}

    @app.get("/api/v1/status")
    def status() -> dict[str, Any]:
        return {"service": service, "version": SERVICE_VERSION, "environment": ENVIRONMENT}

    @app.get("/metrics")
    def metrics() -> Response:
        return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)

    @app.get("/livez")
    def livez() -> JSONResponse:
        return JSONResponse({"status": "alive"})

    return app

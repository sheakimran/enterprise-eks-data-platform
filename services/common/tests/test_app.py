from fastapi.testclient import TestClient

from platform_common import create_app


def test_health_and_metadata() -> None:
    client = TestClient(create_app("test-service", ["one"]))
    assert client.get("/healthz").json() == {"status": "ok"}
    assert client.get("/livez").json() == {"status": "alive"}
    body = client.get("/").json()
    assert body["service"] == "test-service"
    assert body["status"] == "ok"


def test_items_and_metrics() -> None:
    client = TestClient(create_app("test-service", ["one", "two"]))
    assert client.get("/api/v1/items").json()["items"] == ["one", "two"]
    metrics = client.get("/metrics")
    assert metrics.status_code == 200
    assert "http_requests_total" in metrics.text


def test_security_headers() -> None:
    client = TestClient(create_app("test-service"))
    response = client.get("/")
    assert response.headers["x-content-type-options"] == "nosniff"
    assert response.headers["x-frame-options"] == "DENY"

import importlib.util
from pathlib import Path

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

SERVICES_DIR = Path(__file__).resolve().parents[1]
SERVICE_NAMES = sorted(
    path.name for path in SERVICES_DIR.iterdir()
    if path.is_dir() and (path / "app.py").exists()
)


@pytest.mark.parametrize("service", SERVICE_NAMES)
def test_service_app_starts_and_answers_health(service: str) -> None:
    app_file = SERVICES_DIR / service / "app.py"
    spec = importlib.util.spec_from_file_location(f"svc_{service.replace(chr(45), chr(95))}", app_file)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    assert isinstance(module.app, FastAPI)
    response = TestClient(module.app).get("/healthz")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}

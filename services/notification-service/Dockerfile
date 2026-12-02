FROM python:3.12-slim

ARG SERVICE=notification-service
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

RUN groupadd --system app && useradd --system --gid app --uid 10001 app

WORKDIR /app
COPY services/common/requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt

COPY services/common /app/common
COPY services/${SERVICE}/app.py /app/app.py

ENV PYTHONPATH=/app/common \
    SERVICE_NAME=${SERVICE}

USER 10001
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/healthz')"

CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8080"]


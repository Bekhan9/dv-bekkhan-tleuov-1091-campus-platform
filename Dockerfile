# syntax=docker/dockerfile:1

FROM python:3.12-alpine AS build

WORKDIR /build

RUN apk add --no-cache build-base linux-headers libffi-dev

RUN python -m venv /venv

COPY requirements.txt .

RUN /venv/bin/pip install --no-cache-dir -r requirements.txt

FROM python:3.12-alpine

RUN apk upgrade --no-cache && apk add --no-cache libstdc++ ca-certificates

ENV PATH="/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

RUN addgroup -g 10001 app && adduser -D -u 10001 -G app app

WORKDIR /app

COPY --from=build /venv /venv
COPY app ./app

RUN mkdir -p /app/data/uploads && chown -R app:app /app/data

USER app

RUN python -c 'import fastapi, psycopg, clickhouse_connect, boto3, lz4.frame'

EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2)" || exit 1

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--timeout-graceful-shutdown", "10"]

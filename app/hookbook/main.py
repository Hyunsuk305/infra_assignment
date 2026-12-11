"""API 서버. 실행: uvicorn --factory hookbook.main:create_app --host 0.0.0.0 --port 8000"""

import os
import time
from pathlib import Path

import httpx
from fastapi import FastAPI, Request, Response
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest
from sqlalchemy import Engine, text
from sqlalchemy.exc import SQLAlchemyError

from .admin import build_admin_router
from .config import Settings
from .db import make_engine
from .metrics import WEBHOOK_LATENCY, WEBHOOK_REQUESTS, init_label_series
from .processing import make_pg_verifier
from .webhook import handle_webhook

# 관리자 화면 정적 파일 (PLAN.md 5.1). Docker 이미지에서는 HB_STATIC_DIR=/srv/static
STATIC_DIR = Path(os.environ.get("HB_STATIC_DIR", Path(__file__).resolve().parents[1] / "static"))


def create_app(
    settings: Settings | None = None,
    engine: Engine | None = None,
    http_client: httpx.Client | None = None,
) -> FastAPI:
    settings = settings or Settings.from_env()
    engine = engine or make_engine(settings)
    client = http_client or httpx.Client(timeout=3)
    verifier = make_pg_verifier(client, settings.mock_pg_base_url) if settings.verify_with_pg \
        else None
    node = settings.node_name
    init_label_series(node)

    app = FastAPI(title="HookBook", docs_url=None, redoc_url=None, openapi_url=None)

    @app.middleware("http")
    async def served_by(request: Request, call_next):
        response = await call_next(request)
        response.headers["X-Served-By"] = node  # 페일오버 시연용
        return response

    @app.post("/webhooks/payments")
    async def receive_payment(request: Request) -> JSONResponse:
        started = time.perf_counter()
        body = await request.body()  # 서명은 파싱 전 raw body로 계산
        result, status, payload = await run_in_threadpool(
            handle_webhook, body, request.headers, settings, engine, verifier
        )
        WEBHOOK_REQUESTS.labels(result, node).inc()
        WEBHOOK_LATENCY.labels(node).observe(time.perf_counter() - started)
        return JSONResponse(payload, status_code=status)

    @app.get("/healthz")
    def healthz() -> dict:
        return {"status": "ok"}

    @app.get("/readyz")
    def readyz() -> JSONResponse:
        try:
            with engine.connect() as conn:
                writable = not conn.execute(text("SELECT pg_is_in_recovery()")).scalar_one()
        except SQLAlchemyError:
            writable = False
        return JSONResponse({"db_writable": writable}, status_code=200 if writable else 503)

    @app.get("/metrics")
    def metrics() -> Response:
        return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)

    app.include_router(build_admin_router(settings, engine, client))
    # 화면에는 시크릿이 없음. 데이터는 화면이 X-Admin-Key로 /api/admin을 불러서 가져감
    app.mount("/admin", StaticFiles(directory=STATIC_DIR / "admin", html=True), name="admin")
    return app

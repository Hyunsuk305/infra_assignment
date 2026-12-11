"""Mock PG API (PLAN.md 5.3). 실행: uvicorn --factory mockpg.main:create_app --port 8443

환경 변수
  WEBHOOK_URLS         웹훅 받을 주소 (쉼표로 여러 개 가능)
  WEBHOOK_KEY_ID       서명 키 ID (예: k1)
  WEBHOOK_SECRET       서명 키 값 (앱의 WEBHOOK_SECRETS와 같은 값)
  MOCKPG_DB_PATH       SQLite 파일 경로
  FORGE_LEAKED_KEY_ID  (S4) 유출된 키 ID
  FORGE_LEAKED_SECRET  (S4) 유출된 키 값. 반드시 DUMMY-LEAK- 로 시작하는 가짜 값
  MOCKPG_STATIC_DIR    쇼핑몰 화면 정적 파일 폴더 (기본: mock-pg/static)
"""

import asyncio
import json
import os
import random
import secrets
from contextlib import asynccontextmanager
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Literal

from fastapi import FastAPI, HTTPException
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from .sender import Sender, signed_headers
from .store import Store

KST = timezone(timedelta(hours=9))
MERCHANT_PATTERN = r"^m-\d{4}$"
STATIC_DIR = Path(os.environ.get("MOCKPG_STATIC_DIR",
                                Path(__file__).resolve().parents[1] / "static"))


def _require(name: str) -> str:
    value = os.environ.get(name, "").strip()
    if not value or value == "CHANGE_ME":
        raise RuntimeError(f"환경 변수 {name}를 설정하세요")
    return value


def new_payment(merchant_id: str, amount: int, event_type: str) -> tuple[str, bytes]:
    now = datetime.now(KST)
    event_id = f"evt-{now:%Y%m%d}-{secrets.token_hex(5)}"
    payload = {
        "event_id": event_id,
        "event_type": event_type,
        "merchant_id": merchant_id,
        "order_id": f"ord-{secrets.token_hex(4)}",
        "amount": amount,
        "currency": "KRW",
        "occurred_at": now.isoformat(timespec="seconds"),
    }
    return event_id, json.dumps(payload, separators=(",", ":")).encode()


class PayRequest(BaseModel):
    merchant_id: str = Field("m-0001", pattern=MERCHANT_PATTERN)
    amount: int = Field(12000, gt=0, le=2_147_483_647)
    event_type: Literal["payment.approved", "payment.canceled"] = "payment.approved"
    run_id: str = Field("manual", pattern=r"^[A-Za-z0-9._-]{1,64}$")


class RegisterRequest(BaseModel):
    """k6 부하 테스트가 웹훅을 보내기 직전에 결제를 등록 (VERIFY_WITH_PG=true에서 재확인 통과용)"""
    event_id: str = Field(pattern=r"^[A-Za-z0-9._-]{1,100}$")
    merchant_id: str = Field(pattern=MERCHANT_PATTERN)
    amount: int = Field(gt=0, le=2_147_483_647)
    event_type: Literal["payment.approved", "payment.canceled"] = "payment.approved"
    run_id: str = Field("k6", pattern=r"^[A-Za-z0-9._-]{1,64}$")


class BurstRequest(BaseModel):
    count: int = Field(500, ge=1, le=100_000)
    rate: float = Field(50, gt=0, le=1000)  # 초당 건수
    merchants: int = Field(10, ge=1, le=9999)


class ForgeRequest(BaseModel):
    mode: Literal["bad_signature", "leaked_key"]
    count: int = Field(1, ge=1, le=100)


def create_app() -> FastAPI:
    urls = [u.strip() for u in _require("WEBHOOK_URLS").split(",") if u.strip()]
    key_id = _require("WEBHOOK_KEY_ID")
    secret = _require("WEBHOOK_SECRET")
    leaked_key_id = os.environ.get("FORGE_LEAKED_KEY_ID", "").strip()
    leaked_secret = os.environ.get("FORGE_LEAKED_SECRET", "").strip()
    if leaked_secret and not leaked_secret.startswith("DUMMY-LEAK-"):
        raise RuntimeError("FORGE_LEAKED_SECRET는 DUMMY-LEAK- 로 시작하는 가짜 값만 허용")
    store = Store(os.environ.get("MOCKPG_DB_PATH", "mockpg.sqlite3"))
    state: dict = {}

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        sender = Sender(store, urls, key_id, secret)
        state["sender"] = sender
        # 재시작 전에 끝나지 않은 발송을 이어서 보냄 (재시도 기록 유지)
        for row in store.unfinished():
            sender.submit(row["event_id"], row["body"], row["attempts"])
        yield
        await sender.close()

    app = FastAPI(title="Mock PG", lifespan=lifespan, docs_url=None, redoc_url=None)

    def create_and_send(run_id: str, merchant_id: str, amount: int, event_type: str) -> str:
        event_id, body = new_payment(merchant_id, amount, event_type)
        store.add(event_id, run_id, merchant_id, amount, event_type, body)
        state["sender"].submit(event_id, body)
        return event_id

    @app.get("/healthz")
    def healthz() -> dict:
        return {"status": "ok"}

    @app.post("/api/pay")
    async def pay(req: PayRequest) -> dict:
        event_id = create_and_send(req.run_id, req.merchant_id, req.amount, req.event_type)
        return {"event_id": event_id, "run_id": req.run_id}

    @app.post("/api/burst")
    async def burst(req: BurstRequest) -> dict:
        run_id = f"run-{datetime.now(KST):%Y%m%d-%H%M%S}-{secrets.token_hex(2)}"

        async def produce() -> None:
            loop = asyncio.get_running_loop()
            start = loop.time()
            for i in range(req.count):
                delay = start + i / req.rate - loop.time()
                if delay > 0:
                    await asyncio.sleep(delay)
                merchant_id = f"m-{random.randint(1, req.merchants):04d}"
                amount = random.randint(10, 1000) * 100
                create_and_send(run_id, merchant_id, amount, "payment.approved")

        task = asyncio.create_task(produce())
        state.setdefault("bursts", set()).add(task)
        task.add_done_callback(state["bursts"].discard)
        return {"run_id": run_id, "count": req.count, "rate": req.rate}

    @app.post("/api/forge")
    async def forge(req: ForgeRequest) -> dict:
        if req.mode == "leaked_key" and not (leaked_key_id and leaked_secret):
            raise HTTPException(400, "FORGE_LEAKED_KEY_ID, FORGE_LEAKED_SECRET가 설정되지 않음")
        sender: Sender = state["sender"]
        results = []
        for _ in range(req.count):
            # 존재하지 않는 결제: payments 테이블에 넣지 않으므로 재확인 API에서 404
            event_id, body = new_payment("m-0001", 990000, "payment.approved")
            if req.mode == "leaked_key":
                headers = signed_headers(leaked_key_id, leaked_secret, body)
            else:
                headers = signed_headers(key_id, secrets.token_hex(16), body)  # 틀린 키로 서명
            code, error = await sender.post(body, headers)
            results.append({"event_id": event_id, "status_code": code, "error": error})
        return {"mode": req.mode, "results": results}

    @app.get("/api/sent")
    def sent(run_id: str) -> dict:
        return store.run_summary(run_id)

    @app.post("/api/payments")
    async def register(req: RegisterRequest) -> dict:
        # async: SQLite 연결을 이벤트 루프 스레드에서만 씀 (store.py).
        # 발송은 하지 않음 (웹훅은 k6가 직접 보냄). /api/payments/{event_id} 재확인에서 200
        store.register(req.event_id, req.run_id, req.merchant_id, req.amount, req.event_type)
        return {"event_id": req.event_id, "registered": True}

    @app.get("/api/payments/{event_id}")
    def payment(event_id: str) -> dict:
        row = store.get(event_id)
        if row is None:
            raise HTTPException(404, "payment not found")
        return {"exists": True, **dict(row)}

    # 가상 쇼핑몰 + 콘솔 화면 (PLAN.md 5.2). API 경로보다 뒤에 붙여야 /api/*가 가려지지 않음
    app.mount("/", StaticFiles(directory=STATIC_DIR, html=True), name="shop")
    return app

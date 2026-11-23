"""테스트 DB: docker-compose.test.yml의 postgres-test (127.0.0.1:55432, trust 인증)"""

import json
import os
import time
from dataclasses import replace
from pathlib import Path

import pytest
from sqlalchemy import text

from hookbook.config import Settings
from hookbook.db import make_engine
from hookbook.signature import sign

SCHEMA_SQL = Path(__file__).resolve().parents[1] / "sql" / "001_init.sql"

# 테스트 전용 더미 값
K1 = "test-only-k1"
K2 = "test-only-k2"

BASE_SETTINGS = Settings(
    node_name="test-node",
    db_hosts=os.environ.get("HB_TEST_DB_HOST", "localhost"),
    db_port=int(os.environ.get("HB_TEST_DB_PORT", "55432")),
    db_name="hookbook_test",
    db_user="postgres",
    db_password="",
    webhook_secrets={"k1": K1},
    admin_api_key="test-only-admin",
    processing_mode="async",
    verify_with_pg=False,
    mock_pg_base_url="http://mock-pg.test",
)


def make_settings(**overrides) -> Settings:
    return replace(BASE_SETTINGS, **overrides)


@pytest.fixture(scope="session")
def engine():
    eng = make_engine(BASE_SETTINGS)
    try:
        with eng.connect():
            pass
    except Exception as e:  # noqa: BLE001
        pytest.fail(
            "테스트 DB에 접속할 수 없습니다. 먼저 실행하세요:\n"
            "  docker compose -f docker-compose.test.yml up -d\n"
            f"({e})"
        )
    with eng.begin() as conn:
        conn.execute(text("DROP SCHEMA public CASCADE"))
        conn.execute(text("CREATE SCHEMA public"))
        conn.exec_driver_sql(SCHEMA_SQL.read_text(encoding="utf-8"))
    yield eng
    eng.dispose()


@pytest.fixture
def db(engine):
    with engine.begin() as conn:
        conn.execute(text(
            "TRUNCATE payment_events, settlements, admin_audit_log RESTART IDENTITY"
        ))
    return engine


def event_body(event_id="evt-test-000001", **overrides) -> dict:
    body = {
        "event_id": event_id,
        "event_type": "payment.approved",
        "merchant_id": "m-0001",
        "order_id": "ord-000001",
        "amount": 12000,
        "currency": "KRW",
        "occurred_at": "2026-11-25T20:00:00+09:00",
    }
    body.update(overrides)
    return body


def signed(body: dict, key_id="k1", secret=K1, ts: int | None = None) -> tuple[bytes, dict]:
    raw = json.dumps(body).encode()
    timestamp = str(int(time.time()) if ts is None else ts)
    return raw, {
        "Content-Type": "application/json",
        "X-HB-Timestamp": timestamp,
        "X-HB-Key-Id": key_id,
        "X-HB-Signature": sign(secret, timestamp, raw),
    }

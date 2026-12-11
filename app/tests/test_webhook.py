"""PLAN.md 4.10: 서명 정상/틀림, 키 ID 없음, 타임스탬프 만료, 중복, 키 교체"""

import time

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import text

from conftest import K1, K2, event_body, make_settings, signed
from hookbook.main import create_app


def client_for(db, **settings) -> TestClient:
    return TestClient(create_app(make_settings(**settings), engine=db))


def post(client, raw, headers):
    return client.post("/webhooks/payments", content=raw, headers=headers)


def count_events(db) -> int:
    with db.connect() as conn:
        return conn.execute(text("SELECT count(*) FROM payment_events")).scalar_one()


def test_valid_signature_accepted(db):
    r = post(client_for(db), *signed(event_body()))
    assert r.status_code == 200
    assert r.json() == {"status": "accepted"}
    assert r.headers["X-Served-By"] == "test-node"
    with db.connect() as conn:
        row = conn.execute(text("SELECT status, served_by, key_id FROM payment_events")).one()
    assert tuple(row) == ("received", "test-node", "k1")


def test_wrong_signature_rejected(db):
    raw, headers = signed(event_body(), secret="wrong-secret")
    r = post(client_for(db), raw, headers)
    assert r.status_code == 401
    assert r.json()["detail"] == "bad_signature"
    assert count_events(db) == 0


def test_unknown_key_id_rejected(db):
    r = post(client_for(db), *signed(event_body(), key_id="k9"))
    assert r.status_code == 401
    assert r.json()["detail"] == "bad_signature"


def test_missing_headers_rejected(db):
    raw, headers = signed(event_body())
    del headers["X-HB-Signature"]
    assert post(client_for(db), raw, headers).status_code == 401


def test_stale_timestamp_rejected(db):
    r = post(client_for(db), *signed(event_body(), ts=int(time.time()) - 301))
    assert r.status_code == 401
    assert r.json()["detail"] == "stale"
    assert count_events(db) == 0


@pytest.mark.parametrize("overrides", [
    {"amount": 0},
    {"amount": "12000"},
    {"event_type": "payment.refunded"},
    {"occurred_at": "2026-11-25T20:00:00"},  # 시간대 없음
])
def test_invalid_body_rejected(db, overrides):
    r = post(client_for(db), *signed(event_body(**overrides)))
    assert r.status_code == 400
    assert count_events(db) == 0


def test_same_event_id_twice_is_duplicate(db):
    client = client_for(db)
    assert post(client, *signed(event_body())).json() == {"status": "accepted"}
    assert post(client, *signed(event_body())).json() == {"status": "duplicate"}
    assert count_events(db) == 1


def test_key_rotation(db):
    # 교체 중: k2 추가, k1 유지 → 둘 다 허용
    rotating = client_for(db, webhook_secrets={"k2": K2, "k1": K1})
    assert post(rotating, *signed(event_body("evt-a"), key_id="k1", secret=K1)).status_code == 200
    assert post(rotating, *signed(event_body("evt-b"), key_id="k2", secret=K2)).status_code == 200
    # k1 제거 후 → k1 서명 거부, k2만 허용
    rotated = client_for(db, webhook_secrets={"k2": K2})
    assert post(rotated, *signed(event_body("evt-c"), key_id="k1", secret=K1)).status_code == 401
    assert post(rotated, *signed(event_body("evt-d"), key_id="k2", secret=K2)).status_code == 200


def test_sync_mode_settles_inside_request(db):
    r = post(client_for(db, processing_mode="sync"), *signed(event_body()))
    assert r.status_code == 200
    with db.connect() as conn:
        status = conn.execute(text("SELECT status FROM payment_events")).scalar_one()
        total = conn.execute(text("SELECT total_amount FROM settlements")).scalar_one()
    assert (status, total) == ("processed", 12000)


def test_metrics_endpoint(db):
    client = client_for(db)
    post(client, *signed(event_body()))
    body = client.get("/metrics").text
    assert 'hb_webhook_requests_total{node="test-node",result="accepted"}' in body


def test_metrics_series_exist_before_first_failure(db):
    # 알림용 시계열은 앱 시작 때 0으로 있어야 increase()가 첫 증가를 셈
    body = client_for(db).get("/metrics").text
    assert 'hb_webhook_requests_total{node="test-node",result="bad_signature"}' in body
    assert 'hb_pg_verify_failures_total{reason="not_found"}' in body

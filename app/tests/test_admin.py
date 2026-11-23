"""관리자 API: 키 확인, 접근 기록, 대사(reconcile)"""

import httpx
from fastapi.testclient import TestClient
from sqlalchemy import text

from conftest import event_body, make_settings, signed
from hookbook.main import create_app
from hookbook.processing import process_pending

ADMIN = {"X-Admin-Key": "test-only-admin"}


def audit_rows(db):
    with db.connect() as conn:
        return conn.execute(text("SELECT actor, action FROM admin_audit_log ORDER BY id")).all()


def test_admin_requires_key_and_logs_every_call(db):
    client = TestClient(create_app(make_settings(), engine=db))
    assert client.get("/api/admin/stats").status_code == 401
    assert client.get("/api/admin/stats", headers={"X-Admin-Key": "wrong"}).status_code == 401
    r = client.get("/api/admin/stats", headers=ADMIN)
    assert r.status_code == 200
    assert r.json()["received_total"] == 0
    actions = [row.action for row in audit_rows(db)]
    assert actions == ["auth_failed", "auth_failed", "GET /api/admin/stats"]


def test_admin_page_is_served_without_key(db):
    client = TestClient(create_app(make_settings(), engine=db))
    r = client.get("/admin/")
    assert r.status_code == 200
    assert "HookBook 관리자" in r.text
    assert client.get("/admin/admin.js").status_code == 200
    assert audit_rows(db) == []  # 정적 화면은 데이터가 없으므로 기록 대상 아님


def test_stats_reports_recent_count_per_node(db):
    client = TestClient(create_app(make_settings(), engine=db))
    raw, headers = signed(event_body("evt-node-1"))
    client.post("/webhooks/payments", content=raw, headers=headers)
    nodes = client.get("/api/admin/stats", headers=ADMIN).json()["nodes"]
    assert [(x["node"], x["recent_10s"], x["recent_5m"]) for x in nodes] == [("test-node", 1, 1)]


def test_reconcile_counts_missing_and_checks_settlements(db):
    def mock_pg(request: httpx.Request) -> httpx.Response:
        assert request.url.path == "/api/sent"
        events = [{"event_id": f"evt-{i}"} for i in (1, 2, 3)]
        return httpx.Response(200, json={"summary": {"sent": 3}, "events": events})

    http = httpx.Client(transport=httpx.MockTransport(mock_pg))
    client = TestClient(create_app(make_settings(), engine=db, http_client=http))
    for i in (1, 2):  # evt-3은 도착하지 않은 것으로 가정
        raw, headers = signed(event_body(f"evt-{i}"))
        client.post("/webhooks/payments", content=raw, headers=headers)
    process_pending(db, verifier=None)

    r = client.get("/api/admin/reconcile", params={"run_id": "run-test"}, headers=ADMIN)
    assert r.status_code == 200
    body = r.json()
    assert (body["sent"], body["stored"], body["missing"], body["duplicate"]) == (3, 2, 1, 0)
    assert body["missing_sample"] == ["evt-3"]
    assert body["settlement_mismatch"] == 0

    # 정산 행을 일부러 틀리게 만들면 불일치로 잡혀야 함
    with db.begin() as conn:
        conn.execute(text("UPDATE settlements SET total_amount = total_amount + 1"))
    r = client.get("/api/admin/reconcile", params={"run_id": "run-test"}, headers=ADMIN)
    assert r.json()["settlement_mismatch"] == 1

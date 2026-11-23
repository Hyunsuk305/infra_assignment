"""PLAN.md 4.10: 승인·취소 집계, 동시 워커 2개에서 중복 반영 0, 결제 재확인"""

import threading
from datetime import date

import pytest
from sqlalchemy import text

from hookbook.processing import VerifyUnavailable, process_pending

INSERT = text("""
INSERT INTO payment_events (event_id, event_type, merchant_id, order_id, amount, occurred_at, raw)
VALUES (:event_id, :event_type, :merchant_id, 'ord-000001', :amount, :occurred_at, '{}')
""")


def insert_events(db, events: list[dict]) -> None:
    with db.begin() as conn:
        conn.execute(INSERT, events)


def ev(i, amount=1000, event_type="payment.approved", merchant="m-0001",
       occurred_at="2026-11-25T20:00:00+09:00") -> dict:
    return {"event_id": f"evt-{i:06d}", "event_type": event_type, "merchant_id": merchant,
            "amount": amount, "occurred_at": occurred_at}


def settlements(db) -> dict:
    with db.connect() as conn:
        rows = conn.execute(text(
            "SELECT merchant_id, settle_date, total_amount, approved_count, canceled_count "
            "FROM settlements"
        )).all()
    return {(r[0], r[1]): tuple(r[2:]) for r in rows}


def statuses(db) -> dict:
    with db.connect() as conn:
        return dict(conn.execute(text(
            "SELECT status, count(*) FROM payment_events GROUP BY status"
        )).all())


def test_approved_and_canceled(db):
    insert_events(db, [
        ev(1, 12000),
        ev(2, 3000),
        ev(3, 3000, event_type="payment.canceled"),
        # UTC 23:30 = KST 다음 날 08:30 → 정산일은 KST 기준 11-26
        ev(4, 500, occurred_at="2026-11-25T23:30:00+00:00"),
    ])
    assert process_pending(db, verifier=None) == (4, 0)
    assert settlements(db) == {
        ("m-0001", date(2026, 11, 25)): (12000, 2, 1),
        ("m-0001", date(2026, 11, 26)): (500, 1, 0),
    }
    assert statuses(db) == {"processed": 4}
    assert process_pending(db, verifier=None) == (0, 0)  # 다시 돌려도 이중 반영 없음


def test_two_workers_no_double_count(db):
    events = [ev(i, amount=100 + i, merchant=f"m-{i % 5:04d}") for i in range(1, 401)]
    insert_events(db, events)

    def work():
        idle = 0
        while idle < 3:
            processed, _ = process_pending(db, verifier=None, limit=20)
            idle = idle + 1 if processed == 0 else 0

    threads = [threading.Thread(target=work) for _ in range(2)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()

    s = settlements(db)
    assert sum(v[0] for v in s.values()) == sum(e["amount"] for e in events)
    assert sum(v[1] for v in s.values()) == 400
    assert statuses(db) == {"processed": 400}


def test_verify_rejects_unknown_payment(db):
    insert_events(db, [ev(1, 12000), ev(2, 990000)])

    def verifier(e):
        return "not_found" if e.event_id == "evt-000002" else None

    assert process_pending(db, verifier) == (1, 1)
    assert settlements(db) == {("m-0001", date(2026, 11, 25)): (12000, 1, 0)}
    with db.connect() as conn:
        row = conn.execute(text(
            "SELECT status, reject_reason FROM payment_events WHERE event_id = 'evt-000002'"
        )).one()
    assert tuple(row) == ("rejected", "not_found")


def test_verify_unavailable_keeps_events_pending(db):
    insert_events(db, [ev(1)])

    def verifier(e):
        raise VerifyUnavailable("connection refused")

    with pytest.raises(VerifyUnavailable):
        process_pending(db, verifier)
    assert statuses(db) == {"received": 1}
    assert settlements(db) == {}

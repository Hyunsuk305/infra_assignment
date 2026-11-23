"""정산 처리 (PLAN.md 4.5). sync 모드(요청 안)와 워커가 같은 함수를 씁니다."""

from collections import defaultdict
from collections.abc import Callable
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone

import httpx
from sqlalchemy import Connection, Engine, text

from .metrics import PG_VERIFY_FAILURES

KST = timezone(timedelta(hours=9))  # 한국은 서머타임이 없어 고정 +09:00


@dataclass(frozen=True)
class StoredEvent:
    id: int
    event_id: str
    event_type: str
    merchant_id: str
    amount: int
    occurred_at: datetime


class VerifyUnavailable(Exception):
    """Mock PG에 연결할 수 없음. 진짜 결제를 잘못 거부하지 않도록 거부 대신 나중에 재시도."""


# 거부 사유(str)를 돌려주거나, 정상이면 None
Verifier = Callable[[StoredEvent], str | None]


def make_pg_verifier(client: httpx.Client, base_url: str) -> Verifier:
    def verify(ev: StoredEvent) -> str | None:
        try:
            r = client.get(f"{base_url}/api/payments/{ev.event_id}")
        except httpx.HTTPError as e:
            PG_VERIFY_FAILURES.labels("unreachable").inc()
            raise VerifyUnavailable(str(e)) from e
        if r.status_code == 404:
            reason = "not_found"
        elif r.status_code != 200:
            PG_VERIFY_FAILURES.labels("unreachable").inc()
            raise VerifyUnavailable(f"HTTP {r.status_code}")
        else:
            data = r.json()
            if data.get("amount") != ev.amount:
                reason = "amount_mismatch"
            elif data.get("merchant_id") != ev.merchant_id:
                reason = "merchant_mismatch"
            else:
                return None
        PG_VERIFY_FAILURES.labels(reason).inc()
        return reason

    return verify


UPSERT_SETTLEMENT = text("""
INSERT INTO settlements (merchant_id, settle_date, total_amount, approved_count, canceled_count)
VALUES (:merchant_id, :settle_date, :delta, :approved, :canceled)
ON CONFLICT (merchant_id, settle_date) DO UPDATE SET
  total_amount   = settlements.total_amount + EXCLUDED.total_amount,
  approved_count = settlements.approved_count + EXCLUDED.approved_count,
  canceled_count = settlements.canceled_count + EXCLUDED.canceled_count,
  updated_at     = now()
""")

SELECT_PENDING = text("""
SELECT id, event_id, event_type, merchant_id, amount, occurred_at
  FROM payment_events
 WHERE status = 'received'
 ORDER BY received_at
 LIMIT :limit
   FOR UPDATE SKIP LOCKED
""")


def apply_events(
    conn: Connection, events: list[StoredEvent], verifier: Verifier | None
) -> tuple[int, int]:
    """이벤트 상태 변경과 정산 UPSERT를 호출한 쪽의 트랜잭션 안에서 처리. (processed, rejected)"""
    deltas: dict[tuple[str, date], list[int]] = defaultdict(lambda: [0, 0, 0])
    processed: list[int] = []
    rejected: list[tuple[int, str]] = []
    for ev in events:
        reason = verifier(ev) if verifier else None
        if reason:
            rejected.append((ev.id, reason))
            continue
        d = deltas[(ev.merchant_id, ev.occurred_at.astimezone(KST).date())]
        if ev.event_type == "payment.approved":
            d[0] += ev.amount
            d[1] += 1
        else:
            d[0] -= ev.amount
            d[2] += 1
        processed.append(ev.id)

    # 정산 행을 항상 같은 순서로 잠가서 워커끼리 교착(deadlock)이 생기지 않게 함
    for (merchant_id, settle_date) in sorted(deltas):
        delta, approved, canceled = deltas[(merchant_id, settle_date)]
        conn.execute(UPSERT_SETTLEMENT, {
            "merchant_id": merchant_id, "settle_date": settle_date,
            "delta": delta, "approved": approved, "canceled": canceled,
        })
    if processed:
        conn.execute(
            text("UPDATE payment_events SET status = 'processed', processed_at = now() "
                 "WHERE id = ANY(:ids)"),
            {"ids": processed},
        )
    for event_pk, reason in rejected:
        conn.execute(
            text("UPDATE payment_events SET status = 'rejected', reject_reason = :reason, "
                 "processed_at = now() WHERE id = :id"),
            {"id": event_pk, "reason": reason},
        )
    return len(processed), len(rejected)


def process_pending(engine: Engine, verifier: Verifier | None, limit: int = 50) -> tuple[int, int]:
    """대기 이벤트를 최대 limit건 처리. VerifyUnavailable이면 전체 롤백 후 예외를 그대로 올림."""
    with engine.begin() as conn:
        rows = conn.execute(SELECT_PENDING, {"limit": limit}).all()
        events = [StoredEvent(*row) for row in rows]
        return apply_events(conn, events, verifier)

"""관리자 API (PLAN.md 4.7). 호출할 때마다 admin_audit_log에 기록합니다."""

import hmac
import json
from datetime import date
from typing import Annotated, Literal

import httpx
from fastapi import APIRouter, Depends, HTTPException, Query, Request
from sqlalchemy import Engine, text
from sqlalchemy.exc import SQLAlchemyError

from .config import Settings

STATS_SQL = text("""
SELECT count(*)                                         AS received_total,
       count(*) FILTER (WHERE status = 'processed')     AS processed_total,
       count(*) FILTER (WHERE status = 'rejected')      AS rejected_total,
       count(*) FILTER (WHERE status = 'received')      AS queue_depth,
       coalesce(extract(epoch FROM now() - min(received_at) FILTER (WHERE status = 'received')),
                0)                                      AS lag_seconds,
       count(*) FILTER (WHERE received_at > now() - interval '60 seconds') AS last_1m
  FROM payment_events
""")

NODES_SQL = text("""
SELECT served_by AS node,
       count(*) FILTER (WHERE received_at > now() - interval '10 seconds') AS recent_10s,
       count(*) FILTER (WHERE received_at > now() - interval '5 minutes') AS recent_5m,
       max(received_at) AS last_received_at
  FROM payment_events
 GROUP BY served_by
 ORDER BY served_by
""")

# 처리 완료 이벤트로 다시 계산한 정산과 settlements 테이블이 다른 (가맹점, 날짜) 수
SETTLEMENT_MISMATCH_SQL = text("""
WITH calc AS (
  SELECT merchant_id,
         (occurred_at AT TIME ZONE 'Asia/Seoul')::date AS settle_date,
         sum(CASE WHEN event_type = 'payment.approved' THEN amount ELSE -amount END) AS total,
         count(*) FILTER (WHERE event_type = 'payment.approved') AS approved,
         count(*) FILTER (WHERE event_type = 'payment.canceled') AS canceled
    FROM payment_events
   WHERE status = 'processed'
   GROUP BY 1, 2
)
SELECT count(*)
  FROM calc
  FULL JOIN settlements s USING (merchant_id, settle_date)
 WHERE s.total_amount IS DISTINCT FROM calc.total
    OR s.approved_count IS DISTINCT FROM calc.approved
    OR s.canceled_count IS DISTINCT FROM calc.canceled
""")


def build_admin_router(settings: Settings, engine: Engine, client: httpx.Client) -> APIRouter:
    def audit(actor: str, action: str, detail: dict) -> None:
        with engine.begin() as conn:
            conn.execute(
                text("INSERT INTO admin_audit_log (actor, action, detail) "
                     "VALUES (:actor, :action, CAST(:detail AS jsonb))"),
                {"actor": actor, "action": action, "detail": json.dumps(detail)},
            )

    def require_admin(request: Request) -> None:
        ip = request.client.host if request.client else "unknown"
        detail = {"path": request.url.path, **dict(request.query_params)}
        key = request.headers.get("x-admin-key", "")
        ok = hmac.compare_digest(key.encode(), settings.admin_api_key.encode())
        try:
            # 기록을 남기지 못하면 조회도 허용하지 않음 (fail closed)
            audit(f"admin@{ip}" if ok else f"anonymous@{ip}",
                  f"{request.method} {request.url.path}" if ok else "auth_failed", detail)
        except SQLAlchemyError as e:
            raise HTTPException(503, "audit log unavailable") from e
        if not ok:
            raise HTTPException(401, "invalid admin key")

    router = APIRouter(prefix="/api/admin", dependencies=[Depends(require_admin)])

    @router.get("/stats")
    def stats() -> dict:
        with engine.connect() as conn:
            s = conn.execute(STATS_SQL).mappings().one()
            nodes = conn.execute(NODES_SQL).mappings().all()
        return {
            "received_total": s["received_total"],
            "processed_total": s["processed_total"],
            "rejected_total": s["rejected_total"],
            "queue_depth": s["queue_depth"],
            "lag_seconds": float(s["lag_seconds"]),
            "rps_1m": round(s["last_1m"] / 60, 2),
            "nodes": [dict(n) for n in nodes],
        }

    @router.get("/events")
    def events(
        status: Literal["received", "processed", "rejected"] | None = None,
        limit: Annotated[int, Query(ge=1, le=500)] = 50,
    ) -> list[dict]:
        sql = ("SELECT event_id, event_type, merchant_id, order_id, amount, status, "
               "reject_reason, served_by, received_at, processed_at FROM payment_events ")
        params: dict = {"limit": limit}
        if status:
            sql += "WHERE status = :status "
            params["status"] = status
        sql += "ORDER BY id DESC LIMIT :limit"
        with engine.connect() as conn:
            return [dict(r) for r in conn.execute(text(sql), params).mappings()]

    @router.get("/settlements")
    def settlements(
        date: date | None = None,  # PLAN.md 4.7 파라미터 이름 그대로
        merchant_id: Annotated[str | None, Query(max_length=64)] = None,
    ) -> list[dict]:
        sql = "SELECT * FROM settlements WHERE true "
        params: dict = {}
        if date:
            sql += "AND settle_date = :d "
            params["d"] = date
        if merchant_id:
            sql += "AND merchant_id = :m "
            params["m"] = merchant_id
        sql += "ORDER BY settle_date DESC, merchant_id LIMIT 500"
        with engine.connect() as conn:
            return [dict(r) for r in conn.execute(text(sql), params).mappings()]

    @router.get("/reconcile")
    def reconcile(
        run_id: Annotated[str, Query(pattern=r"^[A-Za-z0-9._-]{1,64}$")],
    ) -> dict:
        try:
            r = client.get(f"{settings.mock_pg_base_url}/api/sent", params={"run_id": run_id})
            r.raise_for_status()
            sent = r.json()
        except httpx.HTTPError as e:
            raise HTTPException(502, f"Mock PG 발송 기록 조회 실패: {e}") from e

        ids = [ev["event_id"] for ev in sent["events"]]
        with engine.connect() as conn:
            rows = conn.execute(
                text("SELECT event_id, status FROM payment_events WHERE event_id = ANY(:ids)"),
                {"ids": ids},
            ).all()
            mismatch = conn.execute(SETTLEMENT_MISMATCH_SQL).scalar_one()
        stored_ids = {row.event_id for row in rows}
        missing = [i for i in ids if i not in stored_ids]
        by_status = {"received": 0, "processed": 0, "rejected": 0}
        for row in rows:
            by_status[row.status] += 1
        return {
            "run_id": run_id,
            "sent": len(ids),
            "stored": len(stored_ids),
            "missing": len(missing),
            "missing_sample": missing[:20],
            # event_id UNIQUE 제약 때문에 구조적으로 0이어야 함 (DB 행 수 - 고유 event_id 수)
            "duplicate": len(rows) - len(stored_ids),
            # 정산 테이블이 처리 완료 이벤트 합계와 다른 (가맹점, 날짜) 수
            # = 이중 반영 검사 (run 단위가 아니라 전체 기준)
            "settlement_mismatch": mismatch,
            "rejected": by_status["rejected"],
            "pending": by_status["received"],
            "mock_pg": sent["summary"],
        }

    return router

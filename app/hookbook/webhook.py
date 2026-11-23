"""POST /webhooks/payments 처리 (PLAN.md 4.2 검증 순서, 4.3 처리 모드)"""

import logging
import time
from collections.abc import Mapping

from pydantic import ValidationError
from sqlalchemy import Engine, text
from sqlalchemy.exc import SQLAlchemyError

from .config import Settings
from .metrics import EVENTS_PROCESSED
from .processing import StoredEvent, Verifier, VerifyUnavailable, apply_events
from .schemas import PaymentEvent
from .signature import check_signature

log = logging.getLogger(__name__)

INSERT_EVENT = text("""
INSERT INTO payment_events
  (event_id, event_type, merchant_id, order_id, amount, currency, occurred_at,
   served_by, key_id, raw)
VALUES
  (:event_id, :event_type, :merchant_id, :order_id, :amount, :currency, :occurred_at,
   :served_by, :key_id, CAST(:raw AS jsonb))
ON CONFLICT (event_id) DO NOTHING
RETURNING id
""")


def handle_webhook(
    body: bytes,
    headers: Mapping[str, str],
    settings: Settings,
    engine: Engine,
    verifier: Verifier | None,
) -> tuple[str, int, dict]:
    """(지표 label, HTTP 상태 코드, 응답 본문)"""
    failure, key_id = check_signature(
        headers, body, settings.webhook_secrets, time.time(), settings.timestamp_tolerance
    )
    if failure:
        return failure, 401, {"detail": failure}

    try:
        event = PaymentEvent.model_validate_json(body)
    except ValidationError as e:
        errors = [{"loc": list(err["loc"]), "msg": err["msg"]} for err in e.errors()]
        return "invalid", 400, {"detail": "invalid", "errors": errors}

    try:
        with engine.begin() as conn:
            row = conn.execute(INSERT_EVENT, {
                **event.model_dump(),
                "served_by": settings.node_name,
                "key_id": key_id,
                "raw": body.decode("utf-8"),
            }).first()
            if row is None:
                return "duplicate", 200, {"status": "duplicate"}
            counts = (0, 0)
            if settings.processing_mode == "sync":
                stored = StoredEvent(
                    row.id, event.event_id, event.event_type,
                    event.merchant_id, event.amount, event.occurred_at,
                )
                counts = apply_events(conn, [stored], verifier)
    except (SQLAlchemyError, VerifyUnavailable) as e:
        # 저장하지 못했으므로 5xx → 보낸 쪽(Mock PG)이 같은 event_id로 재시도
        log.warning("webhook store failed: %s", e)
        return "error", 503, {"detail": "unavailable"}

    EVENTS_PROCESSED.labels("processed", settings.node_name).inc(counts[0])
    EVENTS_PROCESSED.labels("rejected", settings.node_name).inc(counts[1])
    return "accepted", 200, {"status": "accepted"}

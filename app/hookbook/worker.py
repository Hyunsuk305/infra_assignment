"""정산 워커 (PLAN.md 4.5). 실행: python -m hookbook.worker

워커는 별도 프로세스라서 지표를 WORKER_METRICS_PORT(기본 8001)의 /metrics로 따로 내보냅니다.
"""

import logging
import os
import threading
import time

import httpx
from prometheus_client import start_http_server
from sqlalchemy import Engine, text
from sqlalchemy.exc import SQLAlchemyError

from .config import Settings
from .db import make_engine
from .metrics import EVENTS_PROCESSED, PROCESSING_LAG, QUEUE_DEPTH, init_label_series
from .processing import Verifier, VerifyUnavailable, make_pg_verifier, process_pending

log = logging.getLogger("hookbook.worker")

GAUGE_SQL = text("""
SELECT count(*),
       coalesce(extract(epoch FROM now() - min(received_at)), 0)
  FROM payment_events
 WHERE status = 'received'
""")


def update_gauges(engine: Engine) -> None:
    with engine.connect() as conn:
        depth, lag = conn.execute(GAUGE_SQL).one()
    QUEUE_DEPTH.set(depth)
    PROCESSING_LAG.set(float(lag))


def run(
    engine: Engine,
    node: str,
    verifier: Verifier | None,
    stop: threading.Event,
    idle_sleep: float = 0.2,
    gauge_interval: float = 10.0,
) -> None:
    last_gauge = 0.0
    while not stop.is_set():
        try:
            processed, rejected = process_pending(engine, verifier)
            if time.monotonic() - last_gauge >= gauge_interval:
                update_gauges(engine)
                last_gauge = time.monotonic()
        except VerifyUnavailable as e:
            log.warning("Mock PG 재확인 불가, 1초 뒤 재시도: %s", e)
            stop.wait(1)
            continue
        except SQLAlchemyError as e:
            # DB 페일오버 중: pool_pre_ping이 끊긴 커넥션을 교체하므로 잠시 쉬고 다시 시도
            log.warning("DB 오류, 1초 뒤 재시도: %s", e)
            stop.wait(1)
            continue
        EVENTS_PROCESSED.labels("processed", node).inc(processed)
        EVENTS_PROCESSED.labels("rejected", node).inc(rejected)
        if processed + rejected == 0:
            stop.wait(idle_sleep)


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    settings = Settings.from_env()
    engine = make_engine(settings)
    verifier = None
    if settings.verify_with_pg:
        verifier = make_pg_verifier(httpx.Client(timeout=3), settings.mock_pg_base_url)
    init_label_series(settings.node_name)
    start_http_server(int(os.environ.get("WORKER_METRICS_PORT", "8001")))
    log.info("worker start node=%s verify_with_pg=%s", settings.node_name, settings.verify_with_pg)
    run(engine, settings.node_name, verifier, threading.Event())


if __name__ == "__main__":
    main()

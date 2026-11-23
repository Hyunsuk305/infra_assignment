"""Prometheus 지표 (PLAN.md 4.8)"""

from prometheus_client import Counter, Gauge, Histogram

WEBHOOK_REQUESTS = Counter(
    "hb_webhook_requests_total", "웹훅 요청 수 (결과별)", ["result", "node"]
)
WEBHOOK_LATENCY = Histogram(
    "hb_webhook_latency_seconds",
    "웹훅 응답 시간",
    ["node"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.2, 0.3, 0.5, 1.0, 2.5, 5.0),
)
EVENTS_PROCESSED = Counter(
    "hb_events_processed_total", "정산 처리된 이벤트 수", ["result", "node"]
)
QUEUE_DEPTH = Gauge("hb_queue_depth", "status='received' 이벤트 수")
PROCESSING_LAG = Gauge("hb_processing_lag_seconds", "가장 오래된 미처리 이벤트의 나이(초)")
PG_VERIFY_FAILURES = Counter(
    "hb_pg_verify_failures_total", "Mock PG 결제 재확인 실패 수", ["reason"]
)

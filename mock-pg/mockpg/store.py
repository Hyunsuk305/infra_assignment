"""발송 기록 (SQLite). 이벤트 루프 스레드에서만 쓰므로 연결 1개로 충분합니다."""

import sqlite3
import time

SCHEMA = """
CREATE TABLE IF NOT EXISTS payments (
  event_id    TEXT PRIMARY KEY,
  run_id      TEXT NOT NULL,
  merchant_id TEXT NOT NULL,
  amount      INTEGER NOT NULL,
  event_type  TEXT NOT NULL,
  body        BLOB NOT NULL,             -- 재시도 때 같은 바이트를 보내기 위해 원문 저장
  status      TEXT NOT NULL DEFAULT 'pending',  -- pending|retrying|delivered|failed
  attempts    INTEGER NOT NULL DEFAULT 0,
  last_code   INTEGER,
  last_error  TEXT,
  created_at  REAL NOT NULL,
  updated_at  REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_payments_run ON payments (run_id);
"""


class Store:
    def __init__(self, path: str) -> None:
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.execute("PRAGMA journal_mode=WAL")
        self.db.execute("PRAGMA synchronous=NORMAL")
        self.db.executescript(SCHEMA)

    def add(self, event_id: str, run_id: str, merchant_id: str, amount: int,
            event_type: str, body: bytes) -> None:
        now = time.time()
        with self.db:
            self.db.execute(
                "INSERT INTO payments (event_id, run_id, merchant_id, amount, event_type, body, "
                "created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                (event_id, run_id, merchant_id, amount, event_type, body, now, now),
            )

    def register(self, event_id: str, run_id: str, merchant_id: str, amount: int,
                 event_type: str) -> None:
        """외부(k6)가 만든 결제를 등록만 함. Mock PG가 보내지 않으므로 status='registered'
        (unfinished()에 잡히지 않아 재시작 때 다시 보내지 않음). 같은 event_id면 무시."""
        now = time.time()
        with self.db:
            self.db.execute(
                "INSERT OR IGNORE INTO payments (event_id, run_id, merchant_id, amount, "
                "event_type, body, status, created_at, updated_at) "
                "VALUES (?, ?, ?, ?, ?, ?, 'registered', ?, ?)",
                (event_id, run_id, merchant_id, amount, event_type, b"", now, now),
            )

    def mark(self, event_id: str, status: str, attempts: int,
             code: int | None, error: str | None) -> None:
        with self.db:
            self.db.execute(
                "UPDATE payments SET status = ?, attempts = ?, last_code = ?, last_error = ?, "
                "updated_at = ? WHERE event_id = ?",
                (status, attempts, code, error, time.time(), event_id),
            )

    def unfinished(self) -> list[sqlite3.Row]:
        return self.db.execute(
            "SELECT event_id, body, attempts FROM payments "
            "WHERE status IN ('pending', 'retrying')"
        ).fetchall()

    def get(self, event_id: str) -> sqlite3.Row | None:
        return self.db.execute(
            "SELECT event_id, merchant_id, amount, event_type FROM payments WHERE event_id = ?",
            (event_id,),
        ).fetchone()

    def run_summary(self, run_id: str) -> dict:
        rows = self.db.execute(
            "SELECT event_id, status, attempts, last_code FROM payments WHERE run_id = ? "
            "ORDER BY created_at",
            (run_id,),
        ).fetchall()
        summary = {"sent": len(rows), "delivered": 0, "retrying": 0, "failed": 0, "pending": 0,
                   "registered": 0, "total_attempts": 0, "retried_events": 0}
        for r in rows:
            summary[r["status"]] += 1
            summary["total_attempts"] += r["attempts"]
            summary["retried_events"] += r["attempts"] > 1
        return {"run_id": run_id, "summary": summary, "events": [dict(r) for r in rows]}

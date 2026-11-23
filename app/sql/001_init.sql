-- PLAN.md 4.4 스키마. hb_admin(소유자)으로 실행합니다.
CREATE TABLE payment_events (
  id            BIGSERIAL PRIMARY KEY,
  event_id      TEXT NOT NULL UNIQUE,
  event_type    TEXT NOT NULL CHECK (event_type IN ('payment.approved','payment.canceled')),
  merchant_id   TEXT NOT NULL,
  order_id      TEXT NOT NULL,
  amount        INTEGER NOT NULL CHECK (amount > 0),
  currency      TEXT NOT NULL DEFAULT 'KRW',
  occurred_at   TIMESTAMPTZ NOT NULL,
  received_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  status        TEXT NOT NULL DEFAULT 'received'
                CHECK (status IN ('received','processed','rejected')),
  reject_reason TEXT,
  processed_at  TIMESTAMPTZ,
  served_by     TEXT,
  key_id        TEXT,
  raw           JSONB NOT NULL
);
CREATE INDEX idx_events_pending ON payment_events (received_at) WHERE status = 'received';
CREATE INDEX idx_events_merchant_day ON payment_events (merchant_id, occurred_at);

CREATE TABLE settlements (
  merchant_id    TEXT NOT NULL,
  settle_date    DATE NOT NULL,
  total_amount   BIGINT NOT NULL DEFAULT 0,
  approved_count INTEGER NOT NULL DEFAULT 0,
  canceled_count INTEGER NOT NULL DEFAULT 0,
  updated_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (merchant_id, settle_date)
);

CREATE TABLE admin_audit_log (
  id      BIGSERIAL PRIMARY KEY,
  at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  actor   TEXT NOT NULL,
  action  TEXT NOT NULL,
  detail  JSONB
);

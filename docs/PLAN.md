# PLAN.md — 결제 웹훅 수신·정산 서버 "HookBook(가칭)" 구현 명세

> **최종 상태 (2026-12-13).** 이 문서는 11/22에 쓴 초기 명세이고, 진행 중에 바뀐 점은 아래와 같다. 최종 구성과 측정값은 `docs/REPORT.md`에 있다. 본문의 `【확인 필요】`·`TBD` 표시는 작성 당시 상태로 남겨 두었다.
>
> | 초기 명세 | 실제 구현 | 이유 |
> |---|---|---|
> | OpenStack provider | CloudStack provider 0.7.0 | Solid Cloud가 CloudStack 기반 |
> | VIP + keepalived | 가상 라우터 LB 규칙 (`entry_mode = "lb"`) | Terraform 자원 하나로 진입점 이중화 (REPORT 3.6, 8.1) |
> | pgBackRest | `pg_dump` 5분 주기 백업 | 구성 단순화, 특정 시점 복구는 포기 (REPORT 3.6) |
> | app 2대 | app 3대 (`app_count`) | 12/12 재생성 때 확장 |
> | cloud-init에서 apt 설치 | Docker 저장소만 사용, 이미지는 PC에서 반입 | 학교 방화벽 허용 목록 |
> | `scripts/deploy-app.ps1`, `scripts/package.ps1` | `scripts/deploy.ps1`, zip은 `git archive` | |

> 인프라 설계 및 구축 · 2026학년도 2학기 · 최종 과제 (개인)
> 이 문서는 Claude Code가 단계별로 구현할 수 있도록 쓴 명세입니다. 작업 규칙은 루트의 `CLAUDE.md`를 따릅니다.

**표시 규칙**
- `【가정】` 임의로 정한 값입니다. 측정하거나 사용자가 정한 뒤 확정합니다.
- `【확인 필요】` 환경(Solid Cloud 등)을 확인해야 하는 값입니다. Claude는 임의로 확정하지 않습니다.
- `TBD(측정 필요)` 리포트에 들어갈 측정값 자리입니다. 사람이 측정해서 채웁니다.

---

## 0. 이 문서 쓰는 법

| 하고 싶은 것 | Claude Code에 이렇게 요청 |
|---|---|
| 다음 단계 시작 | `docs/PLAN.md의 Phase 1을 진행해줘. 끝나면 체크박스 갱신하고 내가 할 일 알려줘` |
| 명세 확인 | `PLAN.md 4장 웹훅 형식대로 구현됐는지 점검해줘` |
| plan 설명 | `terraform plan 결과(plan.txt) 읽고 위험한 변경 있는지 설명해줘` |

Claude Code 설정: **자동 승인(auto-accept)을 끄고** 파일 변경과 명령 실행을 직접 확인한 뒤 승인합니다 (과제 규칙).

---

## 1. 서비스 개요

| 항목 | 내용 |
|---|---|
| 서비스 이름 | HookBook(가칭) 【확인 필요: 실제 회사·서비스 이름과 겹치는지 검색 후 확정】 |
| 고객 | 온라인 쇼핑몰을 운영하는 소상공인 (가맹점) |
| 문제 | 결제대행사(PG)가 보내는 "결제 완료" 웹훅을 우리 서버가 놓치거나 두 번 처리하면 정산 금액이 틀어진다. 위조된 웹훅이 들어오면 결제하지 않은 주문이 결제된 것으로 처리된다. |
| 하는 일 | 웹훅을 **빠짐없이(유실 0), 한 번만(중복 0)** 저장하고, 진짜 결제인지 확인한 뒤 가맹점별·날짜별 정산 금액을 계산한다. |
| 1순위 | **가용성**: 웹훅 수신 서버와 DB가 멈춰도 데이터 유실 없이 복구 |
| 2순위 | **보안·규제**: 서명 검증, 시크릿 교체, 접근 경로 분리, 관리자 접근 기록 |
| 양보한 것 (트레이드오프) | 성능·확장은 목표 RPS를 만족하는 수준까지만 (오토스케일링 없음, Terraform 변수로 수동 확장). 비용은 학교 자원(무료) 안에서 VM 수를 최소화하고, 그 대신 bastion에 여러 역할을 함께 올림 |
| 범위에서 뺀 것 | 실제 결제·카드 처리, 회원가입/OAuth, 메시지 브로커(RabbitMQ/Kafka), 쿠버네티스, 오토스케일링, 멀티 리전 |

### 외부 결제대행사 역할: Mock PG
실제 PG 대신 직접 만든 **Mock PG**(`mock-pg/`)가 웹훅을 보냅니다. Mock PG는 실제 PG처럼 다음과 같이 동작합니다.
- 응답이 2xx가 아니거나 연결이 실패하면 **같은 event_id로 재시도**합니다 (지수 백오프).
- 결제 재확인 API(`GET /api/payments/{event_id}`)를 제공합니다.
- 시연용 가상 쇼핑몰 화면을 제공합니다.

---

## 2. 요구사항과 수치 목표

### 2.1 규모 가정과 산정 근거
| 항목 | 값 | 근거 |
|---|---|---|
| 가맹점 수 | 1,000곳 (2026-12-12 확정) | 소규모 SaaS 초기 목표 |
| 가맹점당 하루 결제 | 평균 300건 (2026-12-12 확정) | |
| 하루 웹훅 | 300,000건 | 1,000 × 300 |
| 평균 RPS | 약 3.5 | 300,000 ÷ 86,400초 |
| 피크 시간대 RPS | 약 12.5 | 20~22시(7,200초)에 하루의 30% (2026-12-12 확정) → 90,000 ÷ 7,200 |
| 타임세일 순간 RPS | 약 100 | 피크의 8배 (2026-12-12 확정) |
| **설계 목표** | **100 RPS 지속, 150 RPS 순간 처리** | 타임세일 + 재시도 여유 1.5배 |
| 데이터량 | 하루 약 300MB, 30일 약 9GB | 이벤트 1건(원문 포함) 약 1KB (2026-12-12 확정) |
| 보존 정책 | 처리 완료된 원문(raw)은 30일 후 삭제, 정산 테이블은 영구 보존 (2026-12-12 확정) | DB 볼륨 크기 산정용 |

### 2.2 수치 목표 (SLI·SLO)
| SLI | SLO 목표 | 측정 방법 |
|---|---|---|
| 웹훅 수신 성공률 (2xx ÷ (2xx + 5xx), 재시도 전 기준. 4xx(서명 오류·시간 초과·형식 오류)는 보낸 쪽 잘못이라 분모·분자에서 뺌, 보안은 `BadSignatureSpike` 알림이 따로 맡음 — 2026-12-11 변경) | 99.9% 이상 (30일 기준) (2026-12-12 확정) | Prometheus `hb_webhook_requests_total` |
| 웹훅 수신 지연 p95 | 300ms 이하 @ 100 RPS (2026-12-12 확정) | k6 + Prometheus 히스토그램 |
| 유실 건수 (Mock PG가 보낸 고유 event_id − DB에 저장된 고유 event_id) | **0건** | 대사(대조) API / SQL |
| 중복 처리 건수 (같은 event_id가 정산에 두 번 반영) | **0건** | SQL |
| 처리 지연 (수신 → 정산 반영) | p95 5초 이하 (2026-12-12 확정) | `hb_processing_lag_seconds` |
| App 장애 시 서비스 중단 | 10초 이하 (2026-12-12 확정) | k6 에러 구간, `X-Served-By` 변화 |
| DB 장애 시 RTO | 5분 이하 (개선 후) (2026-12-12 확정) | 시나리오 S1 타임라인 |
| RPO | 비동기 복제: 1분 이하 / 동기 복제: 0 (2026-12-12 확정), 페일오버 측정에서 WAL 손실 0 | 장애 주입 후 유실 건수 |

> 참고: 99.9%는 30일 기준 약 43분까지 중단을 허용합니다.

---

## 3. 아키텍처

### 3.1 구성도
```
                     [사용자 PC — VPN]
          브라우저(관리자 화면, 가상 쇼핑몰) / Terraform / Grafana 접속
                              │
   ┌──────────────── Public 서브넷 10.10.1.0/24 (2026-12-12 확정) ────────┐
   │ bastion (floating IP)                                                │
   │  - SSH 관문 (ProxyJump)                                              │
   │  - Mock PG (:8443 웹훅 송신·재확인 API, :8080 가상 쇼핑몰 화면)      │
   │  - k6 (부하 생성)                                                    │
   │  - Prometheus · Alertmanager · Grafana(:3000)                        │
   │  - pgBackRest 저장소 (별도 볼륨)                                     │
   └──────────────────────────────┬───────────────────────────────────────┘
                                  │ 443 (HTTPS, VIP)
   ┌──────────────── App 서브넷 10.10.2.0/24 (2026-12-12 확정) ───────────┐
   │           VIP 10.10.2.100 (+ floating IP) ← keepalived(VRRP)         │
   │  app-1 [HAProxy + api + worker]      app-2 [HAProxy + api + worker]  │
   └──────────────────────────────┬───────────────────────────────────────┘
                                  │ 5432 (App 서브넷에서만)
   ┌──────────────── DB 서브넷 10.10.3.0/24 (2026-12-12 확정) ────────────┐
   │  db-1 PostgreSQL 17 Primary  ⇄ 스트리밍 복제 ⇄  db-2 Replica         │
   └──────────────────────────────────────────────────────────────────────┘
```

### 3.2 VM 목록
| VM | 역할 | 사양 【확인 필요: Solid Cloud flavor 이름】 | 디스크 |
|---|---|---|---|
| bastion | SSH 관문, Mock PG, k6, 모니터링, 백업 저장소 | 2 vCPU / 4GB | 루트 + 백업 볼륨 30GB |
| app-1, app-2 | HAProxy, keepalived, api, worker (Docker Compose) | 2 vCPU / 2~4GB | 루트 |
| db-1, db-2 | PostgreSQL 17, pgBackRest, postgres_exporter | 2 vCPU / 4GB | 루트 + 데이터 볼륨 20GB |
| **합계** | VM 5대 | 약 10 vCPU / 16~20GB | |

할당량이 부족하면 쓸 축소안: db-2 제거 (DB 페일오버 측정 대신 백업·복구로 RTO 측정). 할당량에 여유가 있으면 모니터링과 Mock PG를 별도 VM으로 분리합니다.

### 3.3 포트와 접근 경로
| 출발 | 도착 | 포트 | 용도 |
|---|---|---|---|
| VPN 대역 【확인 필요】 | bastion | 22, 3000, 8080 | SSH, Grafana, 가상 쇼핑몰 |
| VPN 대역 | VIP | 443 (`/admin`, `/api/admin`만) | 관리자 화면 (HAProxy ACL로 경로 제한) |
| bastion | VIP | 443 (`/webhooks`) | Mock PG·k6의 웹훅 |
| bastion | app, db | 22 | 관리 SSH |
| bastion(Prometheus) | app, db | 9100, 8405, 8000, 8001, 9187 | node_exporter, HAProxy 지표, 앱 /metrics, 워커 /metrics, postgres_exporter |
| app | db | 5432 | DB 접속 |
| app | bastion | 8443 | 결제 재확인 API (S4 개선 후) |
| app-1 ↔ app-2 | | VRRP(프로토콜 112) | keepalived |
| db-1 ↔ db-2 | | 5432 | 복제 |
| db ↔ bastion | | 8432 | pgBackRest (TLS 서버 모드) 【확인 필요: 버전 지원】 |
| app, db → 외부 | | 기본 차단 | 부트스트랩 중에만 `bootstrap_egress_open = true`로 허용 |

### 3.4 단일 장애점(SPOF) 점검표
| 구성 요소 | SPOF 여부 | 대응 |
|---|---|---|
| 로드 밸런서 | 제거 | HAProxy 2대 + keepalived VIP |
| API·워커 | 제거 | 2대, stateless |
| DB | 제거(부분) | Primary/Replica. 승격은 스크립트(수동 실행 또는 watchdog) |
| bastion | **남음** | 서비스 경로가 아니라 관리·모니터링·테스트 경로. 리포트에 남겨 둔 이유 설명 (비용과 VM 할당량) |
| 백업 저장소 | 남음 | bastion 볼륨. 상용화 시 오브젝트 스토리지 + 다른 지역 복사 |
| Mock PG | 해당 없음 | 외부 시스템 역할 |

---

## 4. 앱 명세 (`app/`)

### 4.1 기술
Python 3.14, FastAPI, Uvicorn, SQLAlchemy 2.x, psycopg 3, pydantic v2, prometheus-client, pytest, ruff.
컨테이너 1개 이미지로 `api`와 `worker`를 실행합니다 (`command`만 다름).

### 4.2 웹훅 형식 (자체 정의)
**요청**: `POST /webhooks/payments`
| 헤더 | 값 |
|---|---|
| `Content-Type` | `application/json` |
| `X-HB-Timestamp` | 유닉스 시간(초) |
| `X-HB-Key-Id` | 서명 키 ID (예: `k1`, `k2`) |
| `X-HB-Signature` | `hex(HMAC_SHA256(secret[key_id], "{timestamp}.{raw_body}"))` |

```json
{
  "event_id": "evt-20261125-000001",
  "event_type": "payment.approved",
  "merchant_id": "m-0001",
  "order_id": "ord-000001",
  "amount": 12000,
  "currency": "KRW",
  "occurred_at": "2026-11-25T20:00:00+09:00"
}
```
- `event_type`: `payment.approved`, `payment.canceled`
- `amount`: 1 이상의 정수 (원)

**검증 순서와 응답**
| 순서 | 검사 | 실패 시 응답 | 지표 label |
|---|---|---|---|
| 1 | 헤더 존재, key_id가 허용 목록에 있음 | 401 | `bad_signature` |
| 2 | 타임스탬프가 현재 ±300초 이내 (재전송 공격 차단) | 401 | `stale` |
| 3 | HMAC 비교 (`hmac.compare_digest`) | 401 | `bad_signature` |
| 4 | JSON 스키마 검증 | 400 | `invalid` |
| 5 | `INSERT ... ON CONFLICT (event_id) DO NOTHING` | 200 `{"status":"duplicate"}` | `duplicate` |
| 성공 | | 200 `{"status":"accepted"}` | `accepted` |

- 서명 원문은 **파싱 전 raw body**로 계산합니다.
- 키 교체용으로 `WEBHOOK_SECRETS="k2:<값>,k1:<값>"`처럼 여러 키를 받습니다. 교체할 때는 새 키를 추가하고, 일정 시간이 지나면 옛 키를 제거합니다.
- 모든 응답에 `X-Served-By: <NODE_NAME>` 헤더를 붙입니다 (시연 영상에서 페일오버를 보여 주는 용도).

### 4.3 처리 모드 (개선 전후 비교용)
| 환경 변수 | 값 | 동작 |
|---|---|---|
| `PROCESSING_MODE` | `sync` (개선 전) | 웹훅 요청 안에서 정산 집계까지 처리한 뒤 응답 |
| | `async` (개선 후, 기본값) | 저장만 하고 바로 200 응답. 집계는 워커가 처리 |
| `VERIFY_WITH_PG` | `false` (S4 개선 전) / `true` (S4 개선 후) | 워커가 정산 전에 Mock PG 재확인 API로 진짜 결제인지 확인 |

예상 병목: `sync` 모드에서 같은 가맹점의 정산 행(row)에 잠금 경합이 생겨 p95가 늘어날 것으로 예상합니다. **실제 병목은 부하 테스트로 확인한 뒤 리포트에 적습니다.**

### 4.4 DB 스키마 (`app/sql/001_init.sql`)
```sql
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
```
- DB 계정 분리: `hb_app`(앱, 위 테이블 DML만), `hb_readonly`(모니터링·조회), `hb_admin`(마이그레이션). 비밀번호는 `.env`에만 둡니다.

### 4.5 워커
```
반복:
  BEGIN
  SELECT * FROM payment_events
   WHERE status = 'received'
   ORDER BY received_at
   LIMIT 50
   FOR UPDATE SKIP LOCKED;
  각 이벤트:
    (VERIFY_WITH_PG=true) Mock PG 재확인 → 없거나 금액 불일치면 status='rejected', reject_reason 기록
    정산 UPSERT: approved면 +amount, canceled면 -amount (settle_date = occurred_at의 KST 날짜)
    status='processed', processed_at=now()
  COMMIT
  처리할 게 없으면 200ms 대기
```
- 워커 2개(app-1, app-2)가 동시에 돌아도 `SKIP LOCKED` 때문에 같은 이벤트를 두 번 처리하지 않습니다.
- 이벤트 상태 변경과 정산 UPSERT를 **같은 트랜잭션**에서 처리합니다 → 중복 반영 0.

### 4.6 DB 접속 (페일오버 대응)
- libpq 멀티 호스트 접속: `host=db-1,db-2 port=5432,5432 target_session_attrs=read-write`
  → 쓰기 가능한(Primary) 쪽에 자동 접속합니다. (Phase 1: `creator`로 libpq 접속 문자열을 넘기는 방식으로 구현. 두 호스트 간 실제 전환은 Phase 6 M5에서 확인)
- `pool_pre_ping=True`, 짧은 `connect_timeout`(3초) → 페일오버 후 끊긴 커넥션을 자동으로 교체합니다.
- **개선 전(S1 비교용)**: `DB_HOSTS=db-1` 단일 호스트.

### 4.7 API 목록
| 메서드·경로 | 인증 | 설명 |
|---|---|---|
| `POST /webhooks/payments` | HMAC 서명 | 4.2 |
| `GET /healthz` | 없음 | 프로세스 살아 있음 (HAProxy 헬스체크) |
| `GET /readyz` | 없음 | DB 쓰기 가능 여부까지 확인 |
| `GET /metrics` | 내부망만 (HAProxy에서 외부 차단) | Prometheus 지표 |
| `GET /api/admin/stats` | `X-Admin-Key` | 누적 수신·처리 건수, 큐 길이, 처리 지연, 노드별 수신 건수, 최근 1분 RPS |
| `GET /api/admin/events?status=&limit=50` | `X-Admin-Key` | 최근 이벤트 목록 |
| `GET /api/admin/settlements?date=&merchant_id=` | `X-Admin-Key` | 정산 조회 |
| `GET /api/admin/reconcile?run_id=` | `X-Admin-Key` | Mock PG 발송 기록과 DB를 대조 → 보낸 건수, 저장 건수, 유실, 중복, 거부 |

- 관리자 API는 호출할 때마다 `admin_audit_log`에 기록합니다 (보안: 접근 기록).
- 관리자 API 키는 `ADMIN_API_KEY` 환경 변수로 받습니다.

### 4.8 지표 (prometheus-client)
| 지표 | 종류 | label |
|---|---|---|
| `hb_webhook_requests_total` | Counter | `result`, `node` |
| `hb_webhook_latency_seconds` | Histogram | `node` |
| `hb_events_processed_total` | Counter | `result`(processed/rejected), `node` |
| `hb_queue_depth` | Gauge | (status='received' 건수, 워커가 10초마다 갱신) |
| `hb_processing_lag_seconds` | Gauge | (가장 오래된 미처리 이벤트의 나이) |
| `hb_pg_verify_failures_total` | Counter | `reason` |

### 4.9 환경 변수 (`.env.example`)
```
NODE_NAME=app-1
DB_HOSTS=db-1,db-2
DB_NAME=hookbook
DB_USER=hb_app
DB_PASSWORD=CHANGE_ME
WEBHOOK_SECRETS=k1:CHANGE_ME
ADMIN_API_KEY=CHANGE_ME
PROCESSING_MODE=async
VERIFY_WITH_PG=false
MOCK_PG_BASE_URL=https://bastion:8443
```

### 4.10 테스트 (`app/tests/`)
- 서명 정상, 서명 틀림, 키 ID 없음, 타임스탬프 만료, 같은 event_id 두 번 → duplicate
- 워커: 승인·취소 집계, 동시 워커 2개에서 중복 반영 0 (테스트 DB는 docker compose의 PostgreSQL 사용)
- 키 교체: k1, k2 둘 다 허용되는 구간과 k1 제거 후 거부

---

## 5. 화면 명세 (시연 영상용)

빌드 도구 없이 **정적 HTML + 순수 JavaScript**로 만듭니다. 차트가 필요하면 Chart.js(MIT) 파일을 저장소에 포함하고 `THIRD_PARTY.md`에 적습니다. 데이터는 2초마다 polling합니다.

### 5.1 관리자 대시보드 (`app/static/admin/`, `https://<VIP>/admin`)
| 영역 | 보여줄 것 | 영상에서 쓰는 장면 |
|---|---|---|
| 상단 카드 | 누적 수신, 처리 완료, 대기 큐, 처리 지연(초), 최근 1분 RPS | 부하 테스트 중 숫자 변화 |
| 노드 패널 | app-1, app-2별 최근 수신 건수와 마지막 응답 시각 (`served_by` 기준) | app-1을 끄면 app-2로 넘어가는 장면 |
| 실시간 그래프 | 초당 수신 건수, 에러 건수 (최근 5분) | 페일오버 순간의 짧은 에러 구간 |
| 이벤트 목록 | 최근 50건 (event_id, 가맹점, 금액, 상태, 처리 노드). `rejected`는 빨간색 | 위조 웹훅이 거부되는 장면 (S4) |
| 정산 조회 | 날짜·가맹점 선택 → 합계, 승인·취소 건수 | 정산 금액이 맞는지 확인 |
| 대사 결과 | run_id 입력 → 보낸 건수 / 저장 건수 / 유실 / 중복 / 거부 | "유실 0, 중복 0" 증명 |

- 처음 열 때 관리자 키를 입력받아 `sessionStorage`에만 저장합니다 (사용 중 저장이 막히면 메모리 변수로 대체).

### 5.2 가상 쇼핑몰 + Mock PG 콘솔 (`mock-pg/static/`, `http://<bastion>:8080`)
| 영역 | 동작 |
|---|---|
| 상품 3개 + 결제 버튼 | `POST /api/pay` → Mock PG가 웹훅 발송 |
| 연속 결제 | 건수(예: 500)·초당 속도 입력 → `POST /api/burst` (run_id 자동 생성) |
| 발송 현황 표 | 발송 성공, 재시도 중, 최종 실패, 시도 횟수 (`GET /api/sent?run_id=`) |
| 보안 시연 (S4) | `위조 웹훅: 잘못된 서명`, `위조 웹훅: 유출된 더미 키로 서명` 버튼 → `POST /api/forge` |

### 5.3 Mock PG API (`mock-pg/`, FastAPI + SQLite)
| 경로 | 설명 |
|---|---|
| `POST /api/pay` | 결제 1건 생성 → 웹훅 비동기 발송. 실패 시 1, 2, 4, 8, 16, 32초 뒤로는 60초 간격으로 재시도, 최대 20회 (재시도 창 약 15분, S1 대응 목표 10분보다 길게) 【가정 → 2026-11-23 사용자 확정】 |
| `POST /api/burst` | N건을 초당 R건 속도로 발송 |
| `POST /api/forge` | `mode=bad_signature` 또는 `mode=leaked_key` (존재하지 않는 결제를 `DUMMY-LEAK-` 키로 서명) |
| `GET /api/sent?run_id=` | 발송 기록 요약과 목록 |
| `GET /api/payments/{event_id}` | 결제 재확인: 존재 여부, 금액, 가맹점 (위조 건은 404) |

### 5.4 시연 영상 흐름 (3~5분)
1. 구성도 → Grafana 대시보드 소개 (20초)
2. 쇼핑몰에서 결제 1건 → 관리자 화면에 반영 (30초)
3. 연속 결제 500건 진행 중에 app-1 정지 → 노드 패널이 app-2로 넘어감 → 대사 결과 유실 0 (60초)
4. DB Primary 정지 → 승격 → 처리 재개 → 유실 0 (60초)
5. 위조 웹훅 2종 → 개선 후 거부(빨간색) + 알림 (40초)
6. `terraform destroy` → `apply` 재생성 장면 (빨리 감기, 30초)

---

## 6. Terraform 명세 (`terraform/`)

### 6.1 Provider
- `terraform-provider-openstack/openstack` 【확인 필요: Solid Cloud가 OpenStack 기반인지, 인증 방식(clouds.yaml / application credential)】
- 인증 정보는 `clouds.yaml`(커밋 금지) + 환경 변수 `OS_CLOUD`. `.tf` 파일에 인증 값을 넣지 않습니다.
- state는 로컬 파일로 두고, 커밋하지 않습니다.

### 6.2 파일 구성
| 파일 | 내용 |
|---|---|
| `versions.tf` | terraform·provider 버전 고정 |
| `providers.tf` | provider 설정 (`cloud = var.os_cloud`) |
| `variables.tf` | 아래 6.3 변수 |
| `network.tf` | 네트워크, 서브넷 3개, 라우터, 외부망 연결 |
| `security.tf` | 보안 그룹 (bastion, app, db, vrrp). `delete_default_rules = true`로 기본 egress 전체 허용 규칙 제거 |
| `ports.tf` | VIP 포트(장치 없음, 고정 IP), app 포트의 `allowed_address_pairs = [VIP]`, VIP에 floating IP 연결 |
| `compute.tf` | VM 5대 (`app_count`로 app 수 조절), `user_data = templatefile("cloud-init/*.yaml.tftpl")` |
| `storage.tf` | DB 데이터 볼륨, 백업 볼륨, 연결(attach) |
| `outputs.tf` | bastion floating IP, VIP floating IP, 내부 IP 목록, SSH config 예시 |
| `cloud-init/` | 공통(시간대, 계정, SSH 강화), app(Docker), db(PGDG PostgreSQL 17, pgBackRest), bastion(Docker) |
| `terraform.tfvars.example` | 예시 값만 (`CHANGE_ME`) |
| `policy/*.rego` | Conftest 정책 (8장) |

### 6.3 변수
| 변수 | 예시 | 비고 |
|---|---|---|
| `os_cloud` | `"solidcloud"` | clouds.yaml 안의 이름 |
| `image_name` | `"Ubuntu-24.04"` | 【확인 필요】 |
| `flavor_small`, `flavor_medium` | | 【확인 필요】 |
| `external_network_name` | | 【확인 필요】 |
| `admin_cidrs` | `["<VPN 대역>"]` | 【확인 필요】. `0.0.0.0/0` 금지 (정책으로 검사) |
| `app_count` | `2` | 확장 시연 |
| `bootstrap_egress_open` | `true` → 설치 끝나면 `false` | 부트스트랩 중에만 외부 통신 허용 |
| `webhook_source_cidrs` | `["10.10.1.0/24"]` | 웹훅을 보낼 수 있는 대역 (Mock PG 구역) |
| `ssh_public_key` | | 공개키만. 개인키는 저장소에 두지 않음 |
| `common_tags` | `{ project = "hookbook", owner = "<학번>", env = "dev" }` | OpenStack `metadata`·`tags`로 붙임. 정책으로 필수 검사 |

### 6.4 주의 사항 (OpenStack에서 keepalived 쓸 때)
- VIP 주소를 app 포트의 `allowed_address_pairs`에 넣지 않으면 포트 보안 때문에 VIP 트래픽이 버려집니다.
- 멀티캐스트가 막혀 있을 수 있으므로 keepalived는 **unicast**(`unicast_peer`)로 설정합니다.
- 보안 그룹에 VRRP(프로토콜 112)를 app 보안 그룹끼리만 허용합니다.
- Octavia(LBaaS)를 쓸 수 있으면 대안으로 리포트에 비교만 적습니다 【확인 필요: 지원 여부】.

### 6.5 Terraform이 만들지 않는 것 (스크립트로 대체)
| 대상 | 방법 | 이유 |
|---|---|---|
| 앱 컨테이너 배포 | `scripts/deploy-app.ps1` (PC에서 이미지 빌드 → `docker save` → bastion 경유로 전달 → `docker load`, `docker compose up`) | VM의 외부 통신을 닫아 두기 위해 레지스트리를 쓰지 않음 |
| PostgreSQL 복제 설정 | `config/db/setup-primary.sh`, `setup-replica.sh` | 인프라 자원이 아니라 서버 내부 설정 |
| 모니터링 스택 | `config/monitoring/docker-compose.yml` | 위와 같음 |

리포트에는 "인프라 자원은 전부 Terraform, 서버 내부 설정은 cloud-init + 스크립트"라고 구분해서 적습니다.

---

## 7. 서버 설정 (`config/`)

| 경로 | 내용 |
|---|---|
| `config/app/docker-compose.yml` | haproxy, api, worker (+ node_exporter) |
| `config/app/haproxy.cfg` | TLS 종료(자체 서명 인증서, 개인키는 VM에서 생성·커밋 금지), `/webhooks`는 `webhook_source_cidrs`만, `/admin`·`/api/admin`은 `admin_cidrs`만, `/metrics`는 외부 차단, 헬스체크 `/readyz` 2초 간격, 지표 `:8405` |
| `config/app/keepalived.conf.tmpl` | unicast VRRP, `track_script`로 HAProxy 프로세스 확인, app-1 priority 110 / app-2 100 |
| `config/db/setup-primary.sh` | `wal_level=replica`, 복제 계정, `pg_hba.conf`(app 서브넷, db 서브넷만), `archive_command = pgbackrest ... archive-push` |
| `config/db/setup-replica.sh` | `pg_basebackup -R`로 Replica 구성 |
| `config/db/promote.sh` | Replica 승격 + 승격 시각 기록 (RTO 측정용) |
| `config/db/rejoin-old-primary.sh` | 옛 Primary를 `pg_rewind` 또는 재구축으로 Replica로 되돌림 (split-brain 방지: 옛 Primary를 그대로 다시 켜지 않음) |
| `config/db/sync-mode.sh on|off` | `synchronous_standby_names` 전환 (트레이드오프 측정용: Replica가 죽으면 쓰기가 멈추는 문제 포함) |
| `config/backup/pgbackrest.conf` | 전체 백업 + WAL 아카이브, 보존 정책 |
| `config/monitoring/` | Prometheus(수집 대상), Alertmanager, Grafana 프로비저닝(대시보드 JSON 포함) |
| `config/monitoring/alerts.yml` | 8.4 알림 규칙 |
| `config/security/egress-watch/` | app VM의 nftables 규칙: 허용 목록 밖으로 나가는 새 연결을 `HB-EGRESS` 접두어로 로그 → 1분마다 건수를 node_exporter textfile(`hb_unexpected_egress_total`)로 내보냄 |

---

## 8. DevSecOps

### 8.1 정적 분석
| 도구 | 실행 | 결과 저장 |
|---|---|---|
| tflint | `tflint --init; tflint` | `evidence/03-static/tflint.txt` |
| Trivy | `trivy config terraform/` | `evidence/03-static/trivy.txt` |
| Checkov (선택) | `checkov -d terraform/` | `evidence/03-static/checkov.txt` |

조치 내역과 조치하지 않은 항목의 사유는 `docs/static-analysis.md`에 표로 적습니다 (항목, 심각도, 조치/미조치, 사유).

### 8.2 Policy as Code (Conftest, `terraform/policy/`)
2026-12-12 구현 (`terraform/policy/terraform.rego`). CloudStack이라 보안 그룹 대신 Network ACL을 검사합니다.

| 규칙 | 내용 |
|---|---|
| ① SSH | ACL ingress에서 22번(포트 범위·protocol all 포함)이 `0.0.0.0/0`에 열릴 수 있으면 거부 |
| ② DB 5432 | DB 티어 5432 출발지가 app 티어, public 티어(bastion 백업), DB 티어 안 /32(db-1↔db-2 복제)가 아니면 거부 |
| ③ 태그 | VM(`cloudstack_instance`)에 `project`, `env`, `role` 태그가 없으면 거부 (12/12 사용자 요청으로 `owner` 대신 `role`) |

- CI: `conftest test --parser hcl2 --combine -p terraform/policy terraform/*.tf` (plan 없이 HCL 직접 검사. 변수·locals가 여러 파일에 있어 `--combine`)
- 로컬(VPN): `terraform plan -out tf.plan; terraform show -json tf.plan > plan.json; conftest test plan.json`
- `terraform/policy/testdata/`에 **일부러 규칙을 어긴 예시**를 두고 실제로 걸러지는지 캡처합니다.

### 8.3 파이프라인 (`.github/workflows/ci.yml`)
push·PR마다 실행: `terraform fmt -check` → `terraform init -backend=false` → `validate` → tflint → trivy config → conftest → gitleaks → ruff → pytest.
apply는 파이프라인에서 하지 않고, VPN에 연결한 PC에서 사람이 plan을 확인한 뒤 실행합니다.

### 8.4 알림 규칙 (Alertmanager)
| 알림 | 조건 (2026-12-12 확정), S1·S4에서 동작 확인 |
|---|---|
| `AppInstanceDown` | `up{job="app"} == 0` 30초 |
| `WebhookErrorRateHigh` | 5xx 비율 1% 초과 1분 |
| `QueueLagHigh` | `hb_processing_lag_seconds > 30` 1분 |
| `PostgresPrimaryDown` | `pg_up == 0` (Primary) 30초 |
| `ReplicationLagHigh` | 복제 지연 30초 초과 |
| `BadSignatureSpike` | `bad_signature` 분당 20건 초과 |
| `ForgedEventRejected` | `hb_pg_verify_failures_total` 증가 |
| `UnexpectedEgress` | `hb_unexpected_egress_total` 증가 |

알림 수신: Alertmanager → 로그용 webhook 수신 컨테이너(기록만 함). Slack 연동은 선택이며, 웹훅 URL은 `.env`에만 둡니다.

### 8.5 시크릿·라이선스
- pre-commit 훅에 gitleaks, CI에 gitleaks.
- `THIRD_PARTY.md`: FastAPI(MIT), SQLAlchemy(MIT), psycopg(LGPL-3.0), PostgreSQL(PostgreSQL License), HAProxy(GPL-2.0, 수정 없이 사용), keepalived(GPL-2.0), Prometheus(Apache-2.0), Grafana(AGPL-3.0, 수정 없이 사용), k6(AGPL-3.0, 도구로만 사용), pgBackRest(MIT), Chart.js(MIT) 등 — **버전은 실제 설치한 것으로 채우기**.

---

## 9. 측정 계획

| # | 측정 | 방법 | 증거 파일 |
|---|---|---|---|
| M1 | 부하: RPS, p95, 에러율 (개선 전 `sync`) | k6 `constant-arrival-rate` 10 → 50 → 100 → 150 RPS, 단계별 3분 | `evidence/04-load/before-*.png`, k6 요약 JSON |
| M2 | 병목 분석 | Grafana에서 CPU, DB 커넥션, 잠금 대기, 응답 시간 동시 확인 | `evidence/04-load/bottleneck-*.png` |
| M3 | 부하: 개선 후 (`async` + 인덱스·커넥션 풀 조정) | M1과 같은 조건 | `evidence/04-load/after-*.png` |
| M4 | App 페일오버 | 100 RPS 중 app-1의 HAProxy 정지 → VIP 이동 시간, 에러 건수 | `evidence/05-failover/app-*.png` |
| M5 | DB 페일오버 | 30 RPS 중 db-1 정지 → 승격, 처리 재개까지 시간, 유실 | `evidence/05-failover/db-*.png` |
| M6 | 복제 모드 트레이드오프 | 비동기와 동기에서 p95, RPO 비교 + 동기 모드에서 Replica 정지 시 쓰기 멈춤 확인 | `evidence/05-failover/sync-*.png` |
| M7 | 백업·복구 | 전체 백업 → 이벤트 추가 → 특정 시각으로 PITR 복구 → 복구 시간(RTO), 잃은 데이터(RPO) | `evidence/06-backup/*.png` |
| M8 | SLO 달성 여부 | 시험 기간 동안의 SLI를 Grafana 패널로 → 목표 대비 달성/미달 | `evidence/07-slo/*.png` |
| M9 | 재현성 | `terraform destroy` → `apply` → 배포 스크립트 → `/readyz` 정상까지 걸린 시간 | `evidence/02-terraform/*.png` |
| M10 | 비용 | 같은 사양을 상용 클라우드 요금으로 환산 → 월 비용, 가맹점 1곳당 비용 【확인 필요: 기준 요금표와 날짜】 | `docs/REPORT.md` 표 |

k6는 bastion에서 실행합니다 (Mock PG 구역 = 웹훅 허용 대역). 스크립트: `tests/k6/webhook-load.js`
- event_id를 `{RUN_ID}-{VU}-{ITER}` 형식으로 만들어서 대사할 수 있게 합니다.
- 2xx가 아니면 같은 event_id로 최대 3회 재시도합니다.
- thresholds: `http_req_duration p(95)<300`, `http_req_failed rate<0.001` (2026-12-12 확정), SLO와 같음

---

## 10. 시나리오

### S1 장애: 새벽 결제 처리 중 DB Primary와 app-1이 멈춘다
| 항목 | 내용 |
|---|---|
| 상황 | 새벽 3시(가정), 30 RPS로 웹훅이 들어오는 중에 db-1 VM이 멈추고, 잠시 뒤 app-1도 멈춤 |
| 대응 목표 | 10분 안에 정상 처리 재개, **유실 0건** — SCOPE.md S1(진입점 장애)로 대체, 확정 목표는 "1분 안에 수신 재개" (2026-12-12 확정), 유실 0건 확인 (2026-12-12 재측정, Mock PG 360건 대사, 중단 6.0초) |
| 개선 전 구성 | 앱이 `DB_HOSTS=db-1` 단일 호스트, 승격은 문서 없이 수동, DB 다운 알림 없음 |
| 재현 | k6 30 RPS 시작 → db-1 VM 정지(콘솔 또는 `openstack server stop`, 장애 주입용) → 2분 뒤 app-1 정지 |
| 대응 | 알림 확인 → `promote.sh` → (개선 전) 앱 설정 변경 후 재시작 / (개선 후) 앱이 자동으로 새 Primary에 접속 |
| 개선 설계 | 멀티 호스트 DSN + `pool_pre_ping`, `PostgresPrimaryDown` 알림, 승격 runbook(`scenarios/S1/runbook.md`), 옛 Primary 복귀 절차 |
| 전후 수치 | RTO, 5xx 건수, Mock PG 재시도 건수, 최종 유실 건수: 전 TBD → 후 TBD |
| 기록 | `scenarios/S1/timeline.md`(분 단위), `postmortem.md`, 증거 캡처, 관련 Terraform·설정 diff |

### S4 보안 사고: 웹훅 서명 키 유출과 비정상 외부 통신
| 항목 | 내용 |
|---|---|
| 상황 | 개발 중 `DUMMY-LEAK-` 웹훅 키가 커밋됨. 이 키로 서명한 위조 웹훅(존재하지 않는 결제)이 들어오고, app-1의 의심 프로세스가 외부 주소로 주기적으로 통신함 |
| 안전 규칙 | 키는 가짜 값. 커밋은 **제출용·공개용 저장소가 아닌 별도의 로컬 연습 저장소**에서만 재현. 외부 통신 대상은 문서용 예약 주소 `203.0.113.10`(TEST-NET-3, 실제 시스템 아님). 의심 프로세스는 직접 만든 더미 스크립트(주기적으로 연결만 시도) |
| 대응 목표 | 위조 이벤트가 정산에 반영되는 것을 0건으로, 탐지부터 키 교체까지 30분 이내 (2026-12-12 확정) |
| 개선 전 구성 | 키 1개 고정, 웹훅 출발지 제한 없음, 결제 재확인 없음(`VERIFY_WITH_PG=false`), egress 전체 허용 |
| 재현 | 연습 저장소에서 gitleaks 탐지 캡처 → `/api/forge mode=leaked_key`로 위조 웹훅 20건 → 정산 금액이 틀어진 것을 확인 → 더미 비콘 실행 |
| 탐지 | gitleaks, 대사 불일치(Mock PG에 없는 결제), `ForgedEventRejected`·`UnexpectedEgress` 알림 (개선 후) |
| 대응 | ① 새 키 k2 추가 → Mock PG를 k2로 전환 → k1 제거 (교체 중 정상 웹훅 실패 0건 확인) ② `VERIFY_WITH_PG=true` ③ Terraform: 웹훅 출발지 제한, `bootstrap_egress_open=false` ④ 잘못 반영된 정산 보정 SQL (`scenarios/S4/fix-settlement.sql`) |
| 전후 수치 | 위조 반영 건수 TBD → 0, 탐지까지 걸린 시간, 키 교체 중 실패 건수, egress 시도 차단 건수 |
| 기록 | `scenarios/S4/timeline.md`, `postmortem.md`, Terraform diff, 증거 캡처 |

---

## 11. 저장소 구조
```
<학번>_<이름>_최종과제/
├─ README.md               # 소개, 구성도, 주요 수치, 실행 방법, 공개 저장소 주소(+2점)
├─ CLAUDE.md               # AI 작업 규칙
├─ ai-log.md               # AI 활용 기록
├─ THIRD_PARTY.md          # 오픈소스 이름·버전·라이선스·출처
├─ .gitignore  .env.example  .pre-commit-config.yaml
├─ .github/workflows/ci.yml
├─ docs/
│  ├─ PLAN.md  REPORT.md  REPORT.pdf  static-analysis.md
│  └─ diagrams/            # 구성도, 요청 흐름, 배포 흐름, 시나리오 대응 흐름
├─ app/                    # api + worker + 관리자 화면
│  ├─ hookbook/  static/admin/  sql/  tests/
│  ├─ Dockerfile  pyproject.toml
├─ mock-pg/                # 가상 PG + 쇼핑몰 화면
├─ terraform/              # *.tf, cloud-init/, policy/, terraform.tfvars.example
├─ config/                 # app/, db/, backup/, monitoring/, security/
├─ scripts/                # deploy-app.ps1, package.ps1(제출 zip 생성, 제외 목록 적용)
├─ tests/k6/
├─ docker-compose.local.yml  # PC에서 전체를 한 번에 띄우는 개발용
├─ scenarios/S1/  scenarios/S4/
└─ evidence/               # 01-plan … 08-scenario (IP·키·계정은 가린 캡처)
```

---

## 12. Phase별 작업

일정은 3주 기준입니다 【가정: 마감일은 LMS 게시물로 확인 필요】.

### 1주차 (11/23~11/29)

#### Phase 0. 저장소 뼈대
- [x] 폴더 구조, `.gitignore`, `.env.example`, `README.md`·`THIRD_PARTY.md`·`ai-log.md` 틀
- [x] pre-commit: gitleaks, ruff, terraform fmt (훅 등록 완료, 첫 커밋 때 동작 확인)
- **완료 조건**: `gitleaks detect` 통과, 빈 저장소 구조가 11장과 일치
- **사람이 할 일**: GitHub 저장소 생성(공개 여부 결정), pre-commit 설치

#### Phase 1. 앱 (로컬)
- [x] `app/`: 웹훅 수신, 서명 검증, 중복 방지, 워커, 관리자 API, 지표 (4장 전체)
- [x] `mock-pg/`: API (5.3), 재시도, SQLite 발송 기록
- [x] `docker-compose.local.yml`: postgres + api×2 + worker×2 + mock-pg (테스트 DB는 `docker-compose.test.yml`)
- [x] 테스트 (4.10)
- **완료 조건**: `ruff`·`pytest` 통과, 로컬에서 Mock PG 결제 100건 → 대사 결과 유실 0·중복 0
- **사람이 할 일**: 로컬 실행 후 결과 확인, ai-log 검증 칸 작성

#### Phase 2. 화면
- [x] 관리자 대시보드 (5.1), 쇼핑몰·Mock PG 콘솔 (5.2) (그래프는 Chart.js 대신 SVG로 직접 그림. 로컬에서는 쇼핑몰을 `127.0.0.1:8443/`로 제공)
- **완료 조건**: 로컬에서 5.4의 1~3번 장면 재현 가능
- **사람이 할 일**: 화면 확인, 캡처

#### Phase 3. Terraform + 정적 분석 + 정책 + CI
- [x] 6장 전체, `terraform.tfvars.example`
- [x] `docs/static-analysis.md`, `terraform/policy/` + 위반 예시
- [x] `.github/workflows/ci.yml` (12/12)
- **완료 조건**: fmt·validate·tflint·trivy·conftest 통과(또는 미조치 사유 기록), CI 녹색
- **사람이 할 일**: 【확인 필요】 항목 채우기(이미지, flavor, 외부망, VPN 대역), VPN 연결 → `terraform plan` → 확인 → `apply`, `bootstrap_egress_open=false`로 바꿔서 다시 apply

### 2주차 (11/30~12/6)

#### Phase 4. 서버 설정과 배포
- [x] 7장 전체 (스크립트 이름은 `scripts/deploy.ps1`)
- **완료 조건**: VIP의 `/readyz` 정상, 쇼핑몰 결제 → VM 환경에서 반영, Grafana에 전 노드 지표, 복제 상태 정상
- **사람이 할 일**: 스크립트 실행, 인증서 생성, 캡처

#### Phase 5. 부하 테스트와 병목 개선 (M1~M3)
- [x] `tests/k6/webhook-load.js`, Grafana 부하 패널
- **완료 조건**: 개선 전후 결과 JSON과 캡처가 `evidence/04-load/`에 있음
- **사람이 할 일**: k6 실행, 병목 판단, 수치 기록

#### Phase 6. 페일오버·SLO·백업 (M4~M9)
- [x] 측정 절차서 `docs/measure.md` (명령, 순서, 기록할 칸)
- **완료 조건**: M4~M9 수치와 캡처가 모두 있음
- **사람이 할 일**: 장애 주입, 측정, `destroy` → `apply` 재현

### 3주차 (12/7~12/13)

#### Phase 7. 시나리오 S1
- [x] 개선 전 설정으로 재현 → 개선 → 재측정, `scenarios/S1/` 문서
- **사람이 할 일**: 재현, 타임라인 기록 (Claude는 기록을 바탕으로 포스트모템 초안만)

#### Phase 8. 시나리오 S4
- [x] `/api/forge`, 정산 보정 SQL, `scenarios/S4/` 문서 (더미 비콘·egress-watch는 하지 않고 외부 통신 차단 확인으로 대신, REPORT 8.2)
- **사람이 할 일**: 연습 저장소에서 재현, 키 교체, Terraform 변경 apply, 기록

#### Phase 9. 리포트와 제출
- [x] `docs/REPORT.md`, 도식 4종(`docs/diagrams/`), README 주요 수치
- [x] zip 생성은 `scripts/package.ps1` 대신 `git archive`로 (git이 관리하는 파일만 들어가 아래 제외 목록이 자동 적용). 제외 목록(`.terraform/`, `*.tfstate*`, 실제 tfvars, `.env`, 키 파일, `node_modules/`) 적용해서 `학번_이름_최종과제.zip` 생성
- **완료 조건**: zip 안에서 gitleaks 통과, PDF와 MD 내용 일치, 모든 `TBD`가 채워짐
- **사람이 할 일**: 수치 확인, PDF 변환, 시연 영상 녹화(5.4), LMS 제출, 자원 `destroy`

---

## 13. 리포트 목차와 채점 기준 대응

| 리포트 장 | 내용 | 채점 항목 |
|---|---|---|
| 1. 서비스 소개 | 고객, 문제, 차별점 | ① 문제와 사용자(2), ⑦ 문제 선택(2) |
| 2. 우선순위와 요구사항 | 1·2순위, 트레이드오프, 2장 표 | ① 우선순위·수치 목표(3), 규모 가정(3) |
| 3. 아키텍처 | 구성도, 흐름도 3종, SPOF 표, 대안 비교 (Kafka/RabbitMQ vs PG 큐, Octavia vs keepalived, 동기 vs 비동기 복제, VM vs k8s) | ② 전체(20) |
| 4. 구축 | Terraform 구성, 재현 방법과 시간, 배포 스크립트 | ③ 전체(12) |
| 5. 보안·DevSecOps | 네트워크 분리, 최소 권한(DB 계정, 보안 그룹), 정적 분석·조치, 정책·CI, 시크릿·라이선스 | ⑤ 전체(10) |
| 6. 측정 결과 | M1~M9 표와 그래프, SLO 달성 여부 | ④ 전체(15) |
| 7. 시나리오 | S1, S4 (설정, 타임라인, 조치, 전후 수치, 포스트모템) | ⑧ 전체(20) |
| 8. 비용과 상용화 | 월 비용, 가맹점당 비용, 규모가 10배·100배일 때 바뀌는 점과 위험 | ⑦ 비용(3), 확장 위험(2) |
| 9. AI 활용 | CLAUDE.md·PLAN.md로 먼저 정한 규칙, 검증 방법, 틀린 사례 2건 이상 | ⑥ 전체(8) |
| 10. 회고 | | |

근거(캡처, 수치, 코드)가 없는 항목은 미충족 처리되므로, 각 장마다 `evidence/` 파일 경로를 적습니다.

---

## 14. 확인 필요 목록 (시작 전에 채우기)
| # | 항목 | 확인 방법 | 값 |
|---|---|---|---|
| 1 | Solid Cloud가 OpenStack 기반인지, Terraform 인증 방식 | 수업 자료, 콘솔의 API 접근 메뉴 | |
| 2 | VM·vCPU·RAM·볼륨·floating IP 할당량 | 콘솔 프로젝트 개요 화면. 부족하면 슬랙 #민원상담 | |
| 3 | 사용할 이미지 이름, flavor 이름, 외부망 이름 | 콘솔 | |
| 4 | VPN 접속 후 PC의 IP 대역 | VPN 접속 후 확인 | |
| 5 | Octavia(LBaaS) 지원 여부 | 콘솔 메뉴 | |
| 6 | 포트 보안·allowed_address_pairs·VRRP 허용 여부 | 시험용 VM 2대로 확인 | |
| 7 | 제출 마감일 | LMS 게시물 | |
| 8 | 서비스 이름 중복 여부 | 검색 | |

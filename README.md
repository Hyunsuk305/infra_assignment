# HookBook(가칭) — 결제 웹훅 수신·정산 서버

> 인프라 설계 및 구축 · 2026학년도 2학기 · 최종 과제 (개인)
> 서비스 이름은 【확인 필요: 실제 회사·서비스 이름과 겹치는지 검색 후 확정】

## 소개
온라인 쇼핑몰을 운영하는 소상공인(가맹점)을 위해, 결제대행사가 보내는 "결제 완료" 웹훅을
**빠짐없이(유실 0), 한 번만(중복 0)** 저장하고 진짜 결제인지 확인한 뒤 가맹점별·날짜별 정산 금액을 계산합니다.

| 우선순위 | 내용 |
|---|---|
| 1순위 | 가용성 — 수신 서버와 DB가 멈춰도 유실 없이 복구 |
| 2순위 | 보안·규제 — 서명 검증, 시크릿 교체, 접근 경로 분리, 관리자 접근 기록 |

## 구성도
TBD (`docs/diagrams/`)

## 주요 수치
| 항목 | 목표 | 측정값 |
|---|---|---|
| 웹훅 수신 지연 p95 @ 100 RPS | 300ms 이하 | TBD(측정 필요) |
| 유실 건수 | 0건 | TBD(측정 필요) |
| 중복 처리 건수 | 0건 | TBD(측정 필요) |
| App 장애 시 서비스 중단 | 10초 이하 | TBD(측정 필요) |
| DB 장애 시 RTO | 5분 이하 | TBD(측정 필요) |
| `destroy` → `apply` → `/readyz` 정상까지 | — | TBD(측정 필요) |

## 실행 방법 (로컬, Windows PowerShell)
| 할 일 | 명령 |
|---|---|
| 1. 가상환경 + 의존성 | `python -m venv .venv; .\.venv\Scripts\pip install -e "app[dev]"` |
| 2. 정적 검사 | `.\.venv\Scripts\ruff check app/ mock-pg/` |
| 3. 테스트 DB 시작 → 테스트 | `docker compose -f docker-compose.test.yml up -d` → `.\.venv\Scripts\pytest -q` |
| 4. 전체 실행 | `.env.example`을 `.env`로 복사해 `CHANGE_ME`를 바꾼 뒤 `docker compose -f docker-compose.local.yml up -d --build` |
| 5. 결제 100건 | `Invoke-RestMethod -Method Post http://127.0.0.1:8443/api/burst -ContentType 'application/json' -Body '{"count":100,"rate":50}'` |
| 6. 대사 | `Invoke-RestMethod -Headers @{'X-Admin-Key'='<관리자 키>'} "http://127.0.0.1:8001/api/admin/reconcile?run_id=<run_id>"` |

`.env`의 `WEBHOOK_SECRETS=k1:<값>`과 `MOCKPG_SECRET=<값>`은 같은 값이어야 합니다 (Mock PG가 그 키로 서명).

| 로컬 주소 | 내용 |
|---|---|
| `http://127.0.0.1:8001`, `:8002` | api-1, api-2 |
| `http://127.0.0.1:8002/admin/` | 관리자 대시보드 (처음에 `ADMIN_API_KEY` 입력) |
| `http://127.0.0.1:8443/` | 가상 쇼핑몰 + Mock PG 콘솔 (API도 같은 포트) |

로컬에는 VIP가 없어서, app-1 정지 장면은 관리자 화면을 **app-2 주소(:8002)** 로 열어 둔 채 `docker stop <api-1 컨테이너>`로 재현합니다.

## 저장소 구조
| 폴더 | 내용 |
|---|---|
| `app/` | api + worker + 관리자 화면 |
| `mock-pg/` | 가상 결제대행사 + 쇼핑몰 화면 |
| `terraform/` | 인프라 코드, cloud-init, 정책 |
| `config/` | 서버 설정 (app, db, backup, monitoring, security) |
| `scripts/` | 배포·패키징 스크립트 |
| `tests/k6/` | 부하 테스트 |
| `scenarios/` | 시나리오 S1, S4 기록 |
| `evidence/` | 캡처 (IP·키·계정은 가림) |
| `docs/` | 명세(PLAN), 리포트, 정적 분석 기록 |

## 문서
- 명세: [docs/PLAN.md](docs/PLAN.md)
- AI 작업 규칙: [CLAUDE.md](CLAUDE.md) · AI 활용 기록: [ai-log.md](ai-log.md)
- 오픈소스 목록: [THIRD_PARTY.md](THIRD_PARTY.md)

## 공개 저장소
TBD (GitHub 주소)

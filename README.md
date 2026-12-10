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

## VM 화면 접속 (SSH 터널)
bastion의 Mock PG(8080)·Grafana(3000)·Prometheus(9090)는 공인 IP로는 접속할 수 없습니다 (Mock PG는 VPC 안 app 티어에서만 `10.10.1.10:8080`으로 API 호출 가능). VPN 연결 후 PC에서 SSH 터널을 열어 둔 채 접속합니다 (`~/.ssh/config`에 `terraform output -raw ssh_config` 결과가 등록되어 있어야 함).

```powershell
ssh -N -L 18080:127.0.0.1:8080 -L 13000:127.0.0.1:3000 -L 19090:127.0.0.1:9090 hb-bastion
```

| PC 주소 | 내용 |
|---|---|
| `http://127.0.0.1:18080/` | 가상 쇼핑몰 + Mock PG 콘솔 |
| `http://127.0.0.1:13000/` | Grafana (admin / bastion `.env`의 `GRAFANA_ADMIN_PASSWORD`) |
| `http://127.0.0.1:19090/` | Prometheus (Status → Targets에서 수집 상태 확인) |
| `https://<entry_public_ip>/admin/` | 관리자 대시보드, `entry_mode="direct"`일 때 (터널 없이 바로, 자체 서명 인증서 경고는 무시) |
| `https://127.0.0.1:9443/admin/` | 관리자 대시보드, `entry_mode="lb"`일 때. LB가 출발지를 바꿔 진입점으로는 403이므로 bastion을 거쳐 app-1에 직접: `ssh -N -L 9443:10.10.2.11:443 hb-bastion` (app-1이 죽었으면 `10.10.2.12`) |

PC 쪽 포트를 8080 대신 18080처럼 바꾼 이유: PC의 8080은 다른 프로그램이 쓰고 있을 수 있음. 창을 닫으면 터널도 닫힙니다.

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

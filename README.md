# HookBook — 결제 웹훅 수신·정산 서버

> 인프라 설계 및 구축 · 2026학년도 2학기 · 최종 과제 (개인) · 32212274 송현석
> 공개 저장소: https://github.com/Hyunsuk305/infra_assignment
> 리포트: [docs/REPORT.pdf](docs/REPORT.pdf) · [docs/REPORT.md](docs/REPORT.md)

## 소개
온라인 쇼핑몰을 운영하는 소상공인(가맹점)을 위해, 결제대행사가 보내는 "결제 완료" 웹훅을
**빠짐없이(유실 0), 한 번만(중복 0)** 저장하고 진짜 결제인지 확인한 뒤 가맹점별·날짜별 정산 금액을 계산합니다.
학교 Solid Cloud(CloudStack)에 Terraform으로 VM 6대(bastion, app 3대, DB Primary·Replica)와 진입 LB를 만들어 운영했습니다.
결제대행사는 직접 만든 Mock PG로 대신하고, 데이터는 모두 더미입니다. HookBook은 과제용 이름입니다.

| 우선순위 | 내용 |
|---|---|
| 1순위 | 가용성 — app·DB 한 대가 멈춰도 웹훅을 잃지 않고 이어서 받음 |
| 2순위 | 보안 — 서명 검증, 시크릿 교체, 접근 경로 분리, 관리자 접근 기록 |

## 구성도
![전체 구성도](docs/diagrams/architecture.png)

요청 처리·배포·시나리오 대응 흐름은 `docs/diagrams/`와 리포트 4장에 있습니다.

## 주요 수치 (2026-12-09 ~ 12-12 측정)
| 항목 | 목표 | 측정값 |
|---|---|---|
| 웹훅 수신 p95 @ 100 RPS | 300 ms 이하 | 37.6 ms (async 전환 후 150~450 RPS 전체 25.7 ms) |
| 처리량 | 150 RPS | 시험한 최대 450 RPS까지 첫 시도 실패 0 |
| 유실 / 중복 | 0 / 0 | 0 / 0 (DB 페일오버 3,000건, S1 재측정 360건 대사) |
| app 장애 시 수신 중단 | 10초 이하 | 6.0초 (LB 전환 전 94.2초) |
| DB 장애 시 RTO | 5분 이하 | 7.79초 (쓰기 재개 3.15초) |
| 백업 복구 | RPO·RTO 측정 | RPO 5분(백업 주기), 35만 건 복원 13.49초 |
| `destroy` → `apply` 완료 | 재현 가능 | 3분 23초 (서비스 확인까지 약 42분, 리포트 5.4) |
| S4 키 유출 대응 | 30분 안에 키 교체 | 3분 14초, 위조 정산 반영 25건 → 0건 |

측정 원본: `evidence/04-load/*-summary.*`, `scenarios/S1/`, `scenarios/S4/`, 캡처는 `evidence/`.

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
| `docs/` | 리포트(REPORT.md, REPORT.pdf), 구성도(diagrams), 명세(PLAN), 정적 분석·재생성·페일오버 기록 |
| `.github/workflows/` | CI (Terraform fmt·validate·tflint·Trivy·Conftest, ruff·pytest, gitleaks) |

## 문서
- 리포트: [docs/REPORT.pdf](docs/REPORT.pdf) (평가 기준), [docs/REPORT.md](docs/REPORT.md)
- 명세: [docs/PLAN.md](docs/PLAN.md)
- AI 작업 규칙: [CLAUDE.md](CLAUDE.md) · AI 활용 기록: [ai-log.md](ai-log.md)
- 오픈소스 목록: [THIRD_PARTY.md](THIRD_PARTY.md)

## 공개 저장소
https://github.com/Hyunsuk305/infra_assignment

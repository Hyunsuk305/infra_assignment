# THIRD_PARTY.md — 사용한 오픈소스

버전은 **실제 설치한 것**으로 채웁니다. 아직 설치하지 않은 항목은 `TBD`로 둡니다.

| 이름 | 버전 | 라이선스 | 출처 | 사용 방식 |
|---|---|---|---|---|
| FastAPI | 0.165.0 | MIT | https://github.com/fastapi/fastapi | 라이브러리 (app, mock-pg) |
| Starlette | 1.10.0 (FastAPI 의존성) | BSD-3-Clause | https://github.com/encode/starlette | 라이브러리 |
| Uvicorn | 0.54.0 | BSD-3-Clause | https://github.com/encode/uvicorn | ASGI 서버 |
| pydantic | 2.14.4 | MIT | https://github.com/pydantic/pydantic | 라이브러리 |
| SQLAlchemy | 2.1.9 | MIT | https://github.com/sqlalchemy/sqlalchemy | 라이브러리 |
| psycopg | 3.3.9 | LGPL-3.0 | https://github.com/psycopg/psycopg | 라이브러리 (수정 없이 동적 링크) |
| prometheus-client | 0.26.0 | Apache-2.0 | https://github.com/prometheus/client_python | 라이브러리 |
| httpx | 0.28.1 | BSD-3-Clause | https://github.com/encode/httpx | 라이브러리 (Mock PG 재확인, 웹훅 발송) |
| pytest | 9.2.0 | MIT | https://github.com/pytest-dev/pytest | 개발 도구 |
| PostgreSQL | 17 (Docker 이미지 `postgres:17`, 로컬) / 17.12 (`postgres:17.12`, VM) | PostgreSQL License | https://www.postgresql.org | 서버 |
| Python | 3.14 (Docker 이미지 `python:3.14-slim`) | PSF-2.0 | https://www.python.org | 런타임 |
| HAProxy | 3.4.9 (Docker 이미지 `haproxy:3.4.9`) | GPL-2.0 | https://www.haproxy.org | 서버 (수정 없이 사용) |
| Prometheus | v3.16.0 (Docker 이미지 `prom/prometheus:v3.16.0`) | Apache-2.0 | https://github.com/prometheus/prometheus | 서버 |
| Grafana | 13.3.2 (Docker 이미지 `grafana/grafana:13.3.2`) | AGPL-3.0 | https://github.com/grafana/grafana | 서버 (수정 없이 사용) |
| k6 | 1.8.3 (Docker 이미지 `grafana/k6:1.8.3`) | AGPL-3.0 | https://github.com/grafana/k6 | 도구로만 사용 |
| gitleaks | 8.30.1 (PC 설치본) / v8.21.2 (pre-commit 훅) | MIT | https://github.com/gitleaks/gitleaks | 개발 도구 (pre-commit, CI) |
| ruff | 0.17.6 | MIT | https://github.com/astral-sh/ruff | 개발 도구 (pre-commit, CI) |
| pre-commit | 4.7.0 | MIT | https://github.com/pre-commit/pre-commit | 개발 도구 |
| Terraform | 1.17.1 | BUSL-1.1 | https://github.com/hashicorp/terraform | 개발 도구 (수정 없이 사용) |
| Terraform CloudStack Provider (`cloudstack/cloudstack`) | 0.7.0 | Apache-2.0 | https://github.com/apache/cloudstack-terraform-provider | Terraform provider. **12/10부터 로컬 패치 2줄**(LB 규칙 Read·Update의 nil 확인, `terraform/provider-patch/`, `scripts/build-provider.ps1`로 PC에서 빌드, docs/provider-patch.md). 변경 파일에 Apache-2.0 고지 유지 |
| Go 빌드 이미지 (`golang`) | 1.26.12-bookworm | BSD-3-Clause (Go) | https://hub.docker.com/_/golang | 개발 도구 (provider 패치 빌드용, PC에서만) |
| tflint | 0.66.0 (ruleset.terraform 0.17.0 내장) | MPL-2.0 | https://github.com/terraform-linters/tflint | 개발 도구 (정적 분석) |
| Trivy | 0.77.0 | Apache-2.0 | https://github.com/aquasecurity/trivy | 개발 도구 (`trivy config`) |
| Conftest (Open Policy Agent) | 0.71.1 (OPA 1.21.1 내장, Docker 이미지 `openpolicyagent/conftest:v0.71.1`) | Apache-2.0 | https://github.com/open-policy-agent/conftest | 개발 도구 (정책 검사, `terraform/policy/`, PC·CI) |
| GitHub Actions 공식 액션 (`actions/checkout`, `actions/setup-python`) | v5, v6 | MIT | https://github.com/actions | CI (`.github/workflows/ci.yml`) |
| Docker Engine (`docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-compose-plugin`, download.docker.com 저장소) | 29.10.2 (VM) | Apache-2.0 | https://github.com/moby/moby | 서버 (cloud-init으로 설치, 수정 없이 사용) |
| node_exporter (`prom/node-exporter`) | v1.13.1 | Apache-2.0 | https://github.com/prometheus/node_exporter | 서버 (컨테이너, 수정 없이 사용) |

## 컨테이너 이미지 (VM 배포, 2026-12-07 고정)
PC에서 `docker pull` → `docker save` → VM에서 `docker load`로만 반입합니다 (`scripts/load-images.ps1`). 이미지를 수정하거나 재배포하지 않습니다.
각 이미지에는 기반 OS(Debian/Alpine 등)의 패키지도 들어 있으며, 그 라이선스는 각 이미지 출처 페이지의 안내를 따릅니다.

| 이미지 | 버전(태그) | 라이선스 (안의 소프트웨어) | 이미지 출처 | 소스 | 들어가는 VM |
|---|---|---|---|---|---|
| `postgres` | 17.12 | PostgreSQL License | https://hub.docker.com/_/postgres | https://www.postgresql.org | db-1, bastion(pg_dump·pg_restore용) |
| `haproxy` | 3.4.9 | GPL-2.0 | https://hub.docker.com/_/haproxy | https://www.haproxy.org | app-1, app-2 |
| `prom/prometheus` | v3.16.0 | Apache-2.0 | https://hub.docker.com/r/prom/prometheus | https://github.com/prometheus/prometheus | bastion |
| `grafana/grafana` | 13.3.2 | AGPL-3.0 | https://hub.docker.com/r/grafana/grafana | https://github.com/grafana/grafana | bastion |
| `grafana/k6` | 1.8.3 | AGPL-3.0 | https://hub.docker.com/r/grafana/k6 | https://github.com/grafana/k6 | bastion |
| `prom/node-exporter` | v1.13.1 | Apache-2.0 | https://hub.docker.com/r/prom/node-exporter | https://github.com/prometheus/node_exporter | bastion, app-1, app-2, db-1 |
| `prometheuscommunity/postgres-exporter` | v0.21.1 | Apache-2.0 | https://hub.docker.com/r/prometheuscommunity/postgres-exporter | https://github.com/prometheus-community/postgres_exporter | bastion (DB 연결 수·잠금 대기·복제 지표, 12/10 추가) |

GPL·AGPL 이미지(HAProxy, Grafana, k6)는 수정 없이 실행만 하고, 수정본을 배포하지 않으므로 소스 공개 의무가 생기지 않는 사용 방식입니다.

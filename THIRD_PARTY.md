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
| PostgreSQL | 17 (Docker 이미지 `postgres:17`, 로컬) | PostgreSQL License | https://www.postgresql.org | 서버 |
| Python | 3.14 (Docker 이미지 `python:3.14-slim`) | PSF-2.0 | https://www.python.org | 런타임 |
| HAProxy | TBD | GPL-2.0 | https://www.haproxy.org | 서버 (수정 없이 사용) |
| keepalived | TBD | GPL-2.0 | https://www.keepalived.org | 서버 (수정 없이 사용) |
| Prometheus | TBD | Apache-2.0 | https://github.com/prometheus/prometheus | 서버 |
| Grafana | TBD | AGPL-3.0 | https://github.com/grafana/grafana | 서버 (수정 없이 사용) |
| k6 | TBD | AGPL-3.0 | https://github.com/grafana/k6 | 도구로만 사용 |
| pgBackRest | TBD | MIT | https://github.com/pgbackrest/pgbackrest | 서버 |
| gitleaks | 8.30.1 (PC 설치본) / v8.21.2 (pre-commit 훅) | MIT | https://github.com/gitleaks/gitleaks | 개발 도구 (pre-commit, CI) |
| ruff | 0.17.6 | MIT | https://github.com/astral-sh/ruff | 개발 도구 (pre-commit, CI) |
| pre-commit | TBD | MIT | https://github.com/pre-commit/pre-commit | 개발 도구 |
| Terraform | 1.17.1 | BUSL-1.1 | https://github.com/hashicorp/terraform | 개발 도구 (수정 없이 사용) |
| Terraform CloudStack Provider (`cloudstack/cloudstack`) | 0.7.0 | Apache-2.0 | https://github.com/apache/cloudstack-terraform-provider | Terraform provider (수정 없이 사용) |
| tflint | 0.66.0 (ruleset.terraform 0.17.0 내장) | MPL-2.0 | https://github.com/terraform-linters/tflint | 개발 도구 (정적 분석) |
| Trivy | 0.77.0 | Apache-2.0 | https://github.com/aquasecurity/trivy | 개발 도구 (`trivy config`) |
| Docker Engine (`docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-compose-plugin`, download.docker.com 저장소) | TBD | Apache-2.0 | https://github.com/moby/moby | 서버 (cloud-init으로 설치, 수정 없이 사용) |
| node_exporter (`prom/node-exporter`) | TBD | Apache-2.0 | https://github.com/prometheus/node_exporter | 서버 (컨테이너, 수정 없이 사용) |

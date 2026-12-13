# ai-log.md — AI 활용 기록

- 도구: Claude Code (데스크톱 앱), 자동 승인 끔
- 사전 지침: `CLAUDE.md`(작업 규칙·금지 사항·통과 조건), `docs/PLAN.md`(명세·Phase별 작업)
- 각 항목의 "확인한 방법"과 "AI가 틀린 부분"은 사람이 직접 작성합니다.

---

### [2026-11-22] Phase 0 - 저장소 뼈대
- 맡긴 일: 11장 저장소 구조, `.gitignore`, `.env.example`, README·THIRD_PARTY·ai-log 틀, pre-commit 설정
- AI가 만든 것: `.gitignore`, `.env.example`, `.pre-commit-config.yaml`, `README.md`, `THIRD_PARTY.md`, `ai-log.md`, 폴더 구조(빈 폴더는 `.gitkeep`), `CLAUDE.md`·`docs/PLAN.md` 복사
- 실행한 검증: `git check-ignore`로 시크릿 파일 무시 규칙 확인. 사람이 `gitleaks detect --no-git --no-banner` 실행 → no leaks found (2026-11-23)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-11-23] Phase 0 - 명세 Python 버전 변경 (3.12 → 3.14)
- 맡긴 일: 로컬 PC Python(3.14)과 명세(3.12)가 달라서, 명세를 3.14로 맞춤 (사용자 승인 후 진행)
- AI가 만든 것: `CLAUDE.md` 5장, `docs/PLAN.md` 4.1 수정. `pre-commit install`로 git 훅 등록
- 실행한 검증: 저장소에 `3.12` 표기가 남지 않았는지 검색으로 확인. 라이브러리 3.14 설치 가능 여부는 Phase 1에서 확인 예정
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-11-23] Phase 1 - 앱 (로컬)
- 맡긴 일: PLAN 4장 앱(웹훅 수신·서명 검증·중복 방지·워커·관리자 API·지표), 5.3 Mock PG, 로컬 compose, 4.10 테스트
- AI가 만든 것:
  - `app/hookbook/` (config, db, signature, schemas, metrics, processing, webhook, admin, main, worker), `app/Dockerfile`, `app/pyproject.toml`
  - `app/sql/001_init.sql`, `002_roles.sql`(DB 계정 분리), `initdb-local.sh`
  - `app/tests/` (conftest, test_signature, test_webhook, test_worker, test_admin)
  - `mock-pg/mockpg/` (main, sender, store), `mock-pg/Dockerfile`, `mock-pg/pyproject.toml`
  - `docker-compose.local.yml`, `docker-compose.test.yml`, `.gitleaks.toml`, `.env.example`(compose용 변수 추가), README 실행 방법, THIRD_PARTY 버전
- 사용자에게 물어서 정한 것: Mock PG 재시도 = 1,2,4,8,16,32초 뒤 60초 간격, 최대 20회 (PLAN 5.3 【가정】의 "간격 6개 vs 최대 8회" 불일치 해소). 워커 지표 포트 8001을 PLAN 3.3 포트 표에 추가 (기존 포트와 겹치지 않음 확인 후 승인)
- 실행한 검증:
  - `ruff check app/ mock-pg/` → All checks passed (처음엔 4건: 줄 길이, import 순서 등 → 수정)
  - `pytest -q` → 24 passed (경고 1: starlette TestClient의 httpx 사용 deprecated)
  - compose 전체 실행 → Mock PG 100건 → 대사 sent 100 / stored 100 / missing 0 / duplicate 0 / settlement_mismatch 0, app-1·app-2 각 50건
  - api 2대 정지 중 20건 발송 → 20건 모두 retrying → 재시작 후 delivered 20, missing 0
  - 위조(bad_signature) 2건 → 401, 관리자 키 틀림 → 401
  - `gitleaks detect --no-git` → 처음엔 `.venv` 안 SQLAlchemy 코드 2건 오탐 → `.gitleaks.toml`로 `.venv` 제외 → no leaks found
- AI가 스스로 잡은 실수: 테스트 DB를 같은 compose 파일의 profile로 넣었더니 시크릿 필수 변수 검사 때문에 시작 안 됨 → 별도 파일로 분리. 재시도 시험 때 `docker compose stop`이 같은 이유로 조용히 실패해서 API가 멈추지 않은 채 "성공"으로 보였음 → `docker stop`으로 다시 시험
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-11-23] Phase 2 - 화면
- 맡긴 일: PLAN 5.1 관리자 대시보드, 5.2 가상 쇼핑몰·Mock PG 콘솔 (정적 HTML + 순수 JS, 2초 polling)
- AI가 만든 것:
  - `app/static/admin/` (index.html, admin.css, admin.js), `app/hookbook/main.py`(`/admin` 정적 제공), `app/hookbook/admin.py`(노드별 `recent_10s` 추가), `app/Dockerfile`
  - `mock-pg/static/` (index.html, shop.css, shop.js), `mock-pg/mockpg/main.py`(`/` 정적 제공), `mock-pg/mockpg/sender.py`(재시도 대상 선택 수정), `mock-pg/Dockerfile`
  - `app/tests/test_admin.py` 테스트 2개 추가, README 로컬 주소, THIRD_PARTY에서 Chart.js 행 삭제
- 정한 것: 그래프는 Chart.js 파일을 내려받지 않고 SVG로 직접 그림 (5장 "필요하면"이라 선택 사항, 외부 파일·라이선스 관리 줄임). 그래프의 "에러" = 화면의 조회 실패 + 새로 거부된 이벤트 수 (웹훅 401은 DB에 남지 않아 화면에서 셀 수 없음)
- 실행한 검증:
  - `ruff check app/ mock-pg/` → All checks passed, `pytest -q` → 26 passed
  - 로컬 compose(별도 프로젝트 이름, 임시 시크릿)로 브라우저 확인: 쇼핑몰 결제 2건 → 관리자 화면에 processed로 표시, 위조(bad_signature) → 401
  - 5.4 3번 장면: 500건(초당 50) 발송 4초 뒤 api-1 정지 → 노드 패널에서 app-1 마지막 수신이 멈추고 app-2만 증가
    - 1차: 3분 넘게 1~2건이 재시도 중으로 남음 (아래 발견 참고)
    - sender 수정 후 2차: api-1 정지 약 10초 뒤 500건 모두 저장 → 대사 sent 500 / stored 500 / missing 0 / duplicate 0 / settlement_mismatch 0, 정산 조회 승인 건수 = 누적 수신 건수
- AI가 스스로 잡은 실수/발견: 시각이 "12시 34분 28초"로 표시돼 HH:MM:SS로 수정. 로컬 Mock PG가 주소 2개를 공용 순번으로 번갈아 쓰다 보니, 동시에 재시도하는 이벤트끼리 순번이 맞물려 한 이벤트가 멈춘 api-1로만 9번 연속 감 → 이벤트마다 재시도할 때 다음 주소로 넘기도록 수정 (VM은 VIP 1개라 원래 해당 없음). PC 8080 포트를 다른 프로젝트가 쓰고 있어 로컬 쇼핑몰은 8443으로 제공
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-05] Phase 3-0 - CloudStack 연결 시험 코드 (terraform/smoke)
- 맡긴 일: CLAUDE.md 맨 위 안내를 "SCOPE.md 우선, 먼저 읽기"로 정리. `terraform/smoke/`에 cloudstack/cloudstack provider로 VPC 1 + 티어 1 + Network ACL(22번은 VPN 대역만) + VM 1대 + SSH 키페어 + 공인 IP 1 + 포트 포워딩 22 작성. 인증은 환경 변수로만
- AI가 만든 것: `CLAUDE.md`, `terraform/smoke/` (versions.tf, variables.tf, main.tf, outputs.tf, terraform.tfvars.example, .terraform.lock.hcl), `THIRD_PARTY.md`(Terraform 1.17.1, CloudStack provider 0.7.0)
- 정한 것:
  - provider 0.7.0에서 `cloudstack_network_acl_rule`이 deprecated 경고 → `cloudstack_network_acl_ruleset`으로 바꿈
  - 실수 방지 검증 2개: `vpn_cidr`가 0.0.0.0/0이면 거부, 키 경로는 `.pub`만 허용
  - VM `expunge = true` (destroy 때 바로 삭제)
  - lock 파일에 windows·linux 해시를 둘 다 넣음 (CI용)
- 실행한 검증: `terraform fmt -recursive -check` 통과, `terraform validate` 통과 (경고 0). tflint·trivy는 PC에 설치되어 있지 않아 실행 못 함
- 참고: 요청에 적힌 "SCOPE.md 2.0"은 현재 docs/SCOPE.md에 없음 (요청에 적힌 자원 목록대로 작성). 템플릿·티어 offering 이름은 아직 미정이라 tfvars.example에 CHANGE_ME
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-06] Phase 3 - 전체 Terraform (terraform/, entry_mode="direct")
- 맡긴 일: SCOPE.md + PLAN.md 6장 기준으로 VPC 1 + 티어 3(public/app/db) + 티어별 Network ACL + VM 4대(bastion, app×app_count, db-1) + 데이터 디스크 2 + 공인 IP 2(bastion 22·3000·8080, 진입점 443 direct/lb) + cloud-init(Docker, PostgreSQL 17). fmt·validate 후 tflint·trivy 첫 실행 결과만 보고하고 멈춤
- AI가 만든 것: `terraform/` (versions.tf, providers.tf, variables.tf, network.tf, acl.tf, compute.tf, storage.tf, entry.tf, outputs.tf, terraform.tfvars.example, .terraform.lock.hcl, cloud-init/docker.yaml.tftpl, cloud-init/db.yaml.tftpl), `THIRD_PARTY.md`(tflint, Trivy, Docker Engine)
- 정한 것:
  - entry_mode 값은 요청대로 "direct" / "lb"(cloudstack_loadbalancer_rule). SCOPE.md 2.2의 "vip"(keepalived)와 다름
  - app 443 출발지: admin_cidrs + webhook_source_cidrs(기본 public 티어 10.10.1.0/24)
  - egress: VPC 안은 항상 허용, 외부(0.0.0.0/0)는 bootstrap_egress_open = true일 때만. public 티어는 진입점 공인 IP 443으로 나가는 규칙 추가 (Mock PG 웹훅)
  - 사설 IP 고정: bastion .1.10, app-N .2.(10+N), db-1 .3.11
  - 데이터 디스크 포맷·마운트는 Phase 4 스크립트로 미룸
- 실행한 검증: `terraform fmt -check` 통과, `terraform validate` 통과 (경고 0), tflint 0.66.0 문제 0건, trivy 0.77.0 `trivy config terraform/` 문제 0건 (root, smoke 모두)
- 참고: 템플릿 이름은 요청에 `<smoke에 쓴 이름>`으로 와서 CHANGE_ME로 둠. trivy에는 CloudStack 자원 검사 규칙이 거의 없어 0건이 "안전하다"는 뜻은 아님
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-06] Phase 3 - 학교 방화벽 허용 목록 대응 (cloud-init Docker 공식 저장소만, 이미지 오프라인 반입)
- 맡긴 일: cloud-init이 apt(Ubuntu 미러)에서 멈춤 → 학교 방화벽이 허용 목록 방식(download.docker.com, get.docker.com만 열림)임을 사람이 확인. cloud-init을 Docker 공식 저장소만 쓰게 바꾸고, db-1도 Docker만 설치(PostgreSQL은 postgres:17 컨테이너), 이미지 반입 스크립트 초안 작성, SCOPE.md에 제약과 결정 기록
- AI가 만든 것: `terraform/cloud-init/docker.yaml.tftpl`, `terraform/cloud-init/db.yaml.tftpl`, `terraform/compute.tf`(db에도 ssh_user 전달), `scripts/load-images.ps1`, `docs/SCOPE.md`(1장 표, 2.1, 2.4 추가), `THIRD_PARTY.md`(Docker CE 패키지, node_exporter)
- 정한 것:
  - Ubuntu 24.04는 기본 저장소가 `sources.list.d/ubuntu.sources`라서 `Dir::Etc::sourcelist`만으로는 부족 → `Dir::Etc::sourceparts=-`, `APT::Get::List-Cleanup=0`도 함께 사용. install에도 같은 옵션
  - `--no-install-recommends`(받을 수 없는 추천 패키지 제외), `DPkg::Lock::Timeout=300`(부팅 직후 apt-daily 잠금 대기)
  - load-images.ps1: 외부 이미지 태그는 임시로 latest/lts, Phase 4에서 고정 필요(【확인 필요】 표시)
- 앞선 원인 분석: ACL은 bootstrap 때 protocol all로 열려 있어 80·53도 허용 상태였음. 80만 실패한 원인은 VPC 밖(학교 방화벽)
- 실행한 검증: `terraform fmt -check` 통과, `terraform validate` 통과, cloud-init 템플릿을 별도 폴더에서 렌더링해 `$${...}` 이스케이프 확인, load-images.ps1 PowerShell 구문 검사 오류 0 (실행은 안 함)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-06] Phase 3 - VPC 내부 ICMP 허용 (SSH KEXINIT 끊김, MTU 의심)
- 맡긴 일: bastion → app-1 SSH가 KEXINIT 직후 끊김(curve25519-sha256이면 접속됨). VPC 내부 ICMP를 모든 티어에 허용하고, 필요하면 MTU 낮추는 방법 제안
- AI가 만든 것: `terraform/acl.tf` (모든 티어 ingress rule 400: icmp type/code -1, 출발지 vpc_cidr)
- 정한 것: egress는 기존 `inside vpc`(protocol all, vpc_cidr)에 ICMP가 이미 포함되어 추가하지 않음. MTU 낮추기(cloud-init bootcmd + Docker daemon.json mtu)는 제안만 하고 적용 안 함
- 실행한 검증: `terraform fmt -check` 통과, `terraform validate` 통과
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-06] Phase 3 - VM MTU 1450 (PMTUD 블랙홀 대응)
- 맡긴 일: ping 결과 1450 성공·1500 무응답(블랙홀) 확인 → 두 cloud-init 템플릿에 MTU 1450 반영(bootcmd로 매 부팅 NIC MTU, Docker daemon.json mtu), SCOPE.md 2.4에 기록
- AI가 만든 것: `terraform/cloud-init/docker.yaml.tftpl`, `terraform/cloud-init/db.yaml.tftpl`, `docs/SCOPE.md`(2.4 제목 변경, "VM 사이 경로 MTU 1450" 표 추가)
- 정한 것: daemon.json에 `"mtu": 1450`에 더해 `default-network-opts`(bridge mtu 1450)도 넣음. `mtu`는 기본 docker0에만 적용되고 compose가 만드는 네트워크에는 적용되지 않기 때문
- 실행한 검증: `terraform fmt -check` 통과, `terraform validate` 통과, 두 템플릿을 렌더링해 YAML·daemon.json(JSON) 파싱 확인
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-06] Phase 3 - ACL 맨 끝 deny 규칙 (CloudStack egress 기본 허용 차단)
- 맡긴 일: bootstrap 규칙 제거 후에도 app VM에서 외부(download.docker.com) 200 → CloudStack이 규칙에 안 걸린 egress를 기본 허용. 티어 3개 ruleset 끝에 egress·ingress deny all 추가
- AI가 만든 것: `terraform/acl.tf` (rule 900 egress deny 0.0.0.0/0 all, rule 910 ingress deny 0.0.0.0/0 all, allow 규칙 수 precondition)
- 정한 것: 번호 순서 ingress allow 10~390 < ICMP 400 < egress allow 500~890(bootstrap 510, webhook to entry 510/520) < deny 900·910. 번호가 겹치지 않도록 lifecycle precondition(티어별 allow 39개 이하) 추가
- 실행한 검증: `terraform fmt -check`(.tf 파일) 통과, `terraform validate` 통과, tflint 0건, trivy 0건
- 참고: `terraform fmt -check .`(폴더 전체)는 사람이 만든 terraform/terraform.tfvars 줄 맞춤 때문에 exit 3 (파일은 열지 않음)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-06] Phase 3 - 오늘 작업 정리·커밋 (SCOPE.md 2.4 보강)
- 맡긴 일: 오늘 Phase 3 변경(전체 Terraform, 방화벽 대응 cloud-init, ICMP·MTU, ACL deny)을 커밋·push. CloudStack ACL이 규칙에 안 걸린 egress를 기본 허용한다는 내용을 SCOPE.md 2.4에 추가
- AI가 만든 것: `docs/SCOPE.md`(2.4 "Network ACL 기본 동작"), 커밋
- 실행한 검증: gitleaks no leaks, 커밋 대상에 tfvars·tfstate·.terraform 없음 확인, pre-commit 훅 통과
- 참고: `bootstrap_egress_open` 값 변경은 사람의 terraform.tfvars에서 한 것이라 커밋 대상 아님 (코드의 기본값은 false 그대로)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-07] Phase 4 - VM 배포 파일과 스크립트 (이미지 오프라인 반입)
- 맡긴 일: SCOPE.md 기준 Phase 4. 외부 인터넷이 막힌 VM에 save→scp→load로만 이미지 반입(pull_policy: never, VM 빌드 없음), 이미지 태그 고정, 역할별 compose·.env.example, scripts/deploy.ps1(scp + docker compose up -d), DB는 db-1(10.10.3.11), Mock PG 웹훅은 진입점 공인 IP 443, 시크릿은 VM별 .env만, 컨테이너 MTU 1450 확인
- AI가 만든 것:
  - `config/app/` (docker-compose.yml, haproxy.cfg, admin_src.lst, webhook_src.lst, .env.example)
  - `config/db/` (docker-compose.yml, pg_hba.conf, .env.example), `config/common/mount-data-disk.sh`
  - `config/bastion/` (docker-compose.yml, .env.example), `config/monitoring/` (prometheus.yml, grafana datasource 프로비저닝)
  - `scripts/deploy.ps1`, `scripts/load-images.ps1`(태그 고정), `.gitignore`(.deploy/), `THIRD_PARTY.md`(버전)
- 정한 것:
  - 이미지 태그(사람 승인): postgres:17.12, haproxy:3.4.9(lts와 같은 digest), prom/node-exporter:v1.13.1, prom/prometheus:v3.16.0, grafana/grafana:13.3.2, grafana/k6:1.8.3
  - TLS: deploy.ps1이 PC에서 openssl로 자체 서명 인증서 생성(SAN = 진입점 IP), `.deploy/tls/`(커밋 금지). PLAN 7장의 "개인키는 VM에서 생성"과 다름 → app 2대가 같은 인증서를 써야 하고 Mock PG가 신뢰해야 해서 PC에서 한 번 만듦
  - Mock PG는 `SSL_CERT_FILE`로 자체 서명 인증서를 신뢰 (httpx 0.28.1이 이 환경 변수를 읽는 것을 소스에서 확인)
  - haproxy: 컨테이너 8443 → VM 443, 개인키 소유자 uid 99(공식 Dockerfile에서 확인), 백엔드는 양쪽 app api(:8000), /readyz 2초
  - 시크릿 파일 위치: `.deploy/hb-<호스트>.env` (gitignore), VM에는 `/srv/hookbook/.env`(600)
  - 데이터 디스크: mount-data-disk.sh가 비어 있을 때만 ext4 포맷 (파티션 있는 장치·다른 파일시스템은 거부). 기본 장치 /dev/vdb
  - pg_hba: app 티어 → hb_app, public 티어 → hb_readonly(백업)만
  - MOCK_PG_BASE_URL은 http://10.10.1.10:8080 (S4에서 ACL 추가 필요)
- 실행한 검증: `docker compose config` 3개 통과(.env 인라인 주석 처리·pull_policy·mtu 1450 확인), PowerShell 구문 검사 2개 오류 0, ruff 통과, gitleaks no leaks. pytest는 5 passed / 21 errors — Docker Desktop이 시작되지 않아("unable to start") 테스트 DB가 없음 (앱 코드는 이번에 바꾸지 않음). 컨테이너 MTU와 `haproxy -c`도 같은 이유로 로컬 실행 확인 못 함
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-07] Phase 4 - 배포 보완 (TLS 결정 기록, bastion SSH 터널, node-exporter, 이미지 라이선스, 여러 DB 호스트 확인)
- 맡긴 일: TLS를 PC에서 만드는 결정(사람 승인)의 이유 기록, bastion에 node-exporter 추가 + 수집 대상 등록, bastion 8080·3000·9090을 127.0.0.1에만 바인딩하고 SSH 터널 명령을 README에, app .env.example에 관리자 허용 IP 10.0.0.10/32(VPN NAT) 주석, 컨테이너 이미지를 THIRD_PARTY.md에, 앱이 psycopg 3 여러 호스트 형식을 받는지 확인(동작은 그대로)
- AI가 만든 것: `config/bastion/docker-compose.yml`, `config/monitoring/prometheus.yml`, `config/app/.env.example`, `config/app/admin_src.lst`, `config/app/haproxy.cfg`, `README.md`("VM 화면 접속"), `THIRD_PARTY.md`("컨테이너 이미지" 표), `docs/SCOPE.md`(2.5 VM 배포 결정)
- TLS를 PC에서 만드는 이유 (SCOPE.md 2.5):
  1. app-1·app-2가 같은 인증서를 써야 진입점이 옮겨 가도(S1) 신뢰가 유지됨 (VM마다 만들면 서로 다른 인증서)
  2. Mock PG가 그 인증서를 SSL_CERT_FILE로 신뢰해야 하므로 원본이 한곳에 있어야 함
  3. VM에 외부 인터넷이 없어 공인 인증서(ACME)를 받을 수 없음
  - PLAN.md 7장 "개인키는 VM에서 생성"과 다름. 12/7 사람이 승인
- 정한 것:
  - 관리자 허용 IP는 .env가 아니라 haproxy의 `admin_src.lst`에서 정하므로, .env.example에는 그 위치와 10.0.0.10/32가 필요하다는 주석을 달고 admin_src.lst에도 같은 주석
  - SSH 터널의 PC 쪽 포트는 18080·13000·19090 (PC의 8080은 다른 프로그램이 쓰고 있던 적이 있음)
  - Mock PG가 127.0.0.1에만 열려서 S4의 VERIFY_WITH_PG=true 때는 bastion compose 포트와 ACL을 함께 바꿔야 함 (.env.example 주석)
  - haproxy: `option httplog`를 defaults에서 https frontend로 옮김 (metrics frontend의 "log format ignored" 경고 제거)
- 여러 DB 호스트 확인: `app/hookbook/db.py`의 `build_conninfo`가 DB_HOSTS를 쉼표로 나눠 `host=a,b port=5432,5432 target_session_attrs=read-write`를 만듦. DB_HOSTS=10.10.3.11,10.10.3.12로 실제 생성 결과를 확인. 코드 수정 없이 내일 .env만 바꾸면 됨 (오늘은 db-1만)
- 실행한 검증: ruff 통과, pytest 26 passed (테스트 DB 기동 후), gitleaks no leaks, `docker compose config` 통과(127.0.0.1 바인딩 확인), `haproxy -c`(3.4.9) 경고 0, `promtool check config` 통과, compose 네트워크(driver_opts mtu 1450)에서 컨테이너 eth0 MTU 1450 확인
- 참고: Terraform의 bastion 포트 포워딩 3000·8080과 ACL 규칙은 이제 쓰지 않음 (그대로 둠)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-07] Phase 4 - bastion 3000·8080 포트 포워딩·ACL 제거
- 맡긴 일: SSH 터널로 바꾸면서 쓰지 않게 된 bastion 3000·8080 포트 포워딩과 public 티어 ACL 허용 규칙을 Terraform에서 지우기
- AI가 만든 것: `terraform/entry.tf`(bastion 포워딩 22만), `terraform/acl.tf`(public ingress 22만), `terraform/outputs.tf`·`terraform/variables.tf`(설명 문구), `docs/SCOPE.md` 2.5(22번만 남긴다는 내용)
- 실행한 검증: `terraform fmt -check`(.tf) 통과, `terraform validate` 통과, tflint 0건, trivy 0건
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-07] Phase 4 - 사례: VM 배포에서 DB 역할 초기화 누락
- 맡긴 일: VM의 api가 DB에 접속하지 못함(`/readyz` → `{"db_writable":false}`, postgres 로그 `Role "hb_app" does not exist`, pg_hba 8번 줄 일치). 로컬과 같은 방식으로 역할·권한·스키마가 만들어지게 고치고, 이미 초기화된 데이터 폴더를 비우고 다시 초기화하는 절차 추가. 웹훅 미도착 확인 명령 정리
- 증상 → 원인
  - 사람의 가설: VM용 config/db compose에 초기화가 빠짐
  - 실제: `config/db/docker-compose.yml`에는 로컬과 같은 init(`./sql` → `/hb-sql`, `initdb-local.sh` → `/docker-entrypoint-initdb.d`)이 이미 있었음. 빠진 것이 아니라 **첫 초기화가 실패했고, 재시작 때 건너뛴 것**으로 판단
  - postgres 이미지는 init 스크립트가 실패해도 데이터 폴더를 남기고, `restart: unless-stopped`로 다시 뜰 때 "Database directory appears to contain a database; Skipping initialization"을 내고 init을 건너뜀 → hb_admin만 있고 hb_app·테이블이 없는 DB
  - 로컬 재현: 001_init.sql 맨 앞을 일부러 깨뜨림 → 같은 로그, 역할은 hb_admin만 (VM 증상과 같음)
  - VM에서 첫 실패의 정확한 이유는 확인 못 함 (첫 실행 로그 필요). 후보: scp로 올린 SQL 파일을 postgres(uid 999)가 읽지 못함, 첫 배포 중 디스크 마운트 전후 순서 문제 등
- AI가 만든 것: `config/db/check-init.sh`(역할 2개·테이블 존재 확인, 최대 2분 대기, 실패 시 원인 확인 명령과 -ResetDb 안내), `scripts/deploy.ps1`(`-ResetDb`: RESET 입력 확인 → /srv/data 마운트 확인 → postgres 컨테이너 제거 → /srv/data/pgdata 비움 → 다시 초기화. db 배포 때 SQL·pg_hba 읽기 권한 보정, compose up 뒤 check-init.sh 자동 실행, 완료 문구를 SSH 터널 기준으로 수정)
- 정한 것: init SQL(app/sql)은 로컬과 같은 파일을 그대로 씀 (로컬 동작을 바꾸지 않음). .env 변수는 이미 있는 HB_ADMIN/HB_APP/HB_READONLY_PASSWORD로 충분해서 늘리지 않음
- 실행한 검증: 로컬에서 config/db와 같은 구성(postgres:17.12, 데이터만 named volume)으로 ① 정상 초기화 → check-init 통과 ② init 실패 → 재시작 시 "Skipping initialization", hb_admin만 남음 → check-init 실패(exit 1) ③ 데이터 삭제 후 재초기화 → 통과. deploy.ps1 구문 오류 0, ruff 통과, pytest 26 passed, gitleaks no leaks
- 배운 점(초안): 컨테이너 DB의 init 훅은 "처음 한 번"만 돌기 때문에 실패가 조용히 묻힘 → 배포 뒤 역할·스키마를 직접 확인하는 단계가 필요
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-07] Phase 4 - app 443 ingress를 출발지별 두 규칙으로 분리 (bastion → app 443 차단)
- 맡긴 일: bastion → app-1 443이 안 됨. 사람이 확인한 사실: app-1 tcpdump에 SYN 0개(nc timed out), 콘솔의 app ACL 10번 규칙 CIDR은 10.10.1.0/24,10.0.0.10/32, CIDR 하나인 22·8000 규칙은 bastion에서 되고 PC(10.0.0.10)에서는 443이 됨. → CloudStack VR이 CIDR 여러 개 묶인 규칙을 제대로 적용하지 못하는 것으로 보고, 시험 삼아 443을 admin_cidrs용·webhook_source_cidrs용 두 규칙으로 분리
- 앞선 판단(AI): 사람이 처음 제안한 "bastion 티어 egress에 10.10.2.0/24 443 추가"는 기존 500번(inside vpc, all, 10.10.0.0/16)에 이미 포함되어 효과가 없다고 보고 적용하지 않음. 대신 app 티어 ingress와 SYN 도착 여부 확인을 제안 → SYN 미도착으로 VR의 ingress 쪽 문제로 좁혀짐
- AI가 만든 것: `terraform/acl.tf` (app ingress 10번 = 443 admin_cidrs, 15번 = 443 webhook_source_cidrs. `num`으로 번호를 직접 지정해 다른 규칙 번호 20~60은 그대로 유지)
- 다른 티어 점검: 지금 CIDR을 두 개 이상 묶은 규칙은 app 443 하나뿐이었음. 단 `admin_cidrs`가 목록 변수라 값을 2개 이상 넣으면 public 22·app 443(admin) 규칙도 여러 CIDR이 됨
- 실행한 검증: `terraform fmt -check`(.tf) 통과, `terraform validate` 통과, tflint 0건, trivy 0건, 번호 계산식을 별도 폴더에서 평가해 10·15·20~60 확인
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-07] 사례 1 - VM DB 초기화: init SQL 읽기 권한 거부
- 증상: VM의 api `/readyz` → `{"db_writable":false}`. db-1 로그 `password authentication failed for user "hb_app"` / `Role "hb_app" does not exist`
- 처음 가설(사람): VM용 config/db compose에 역할·스키마 초기화가 빠짐 → 확인해 보니 init 설정(`./sql` → `/hb-sql`, `initdb-local.sh`)은 로컬과 같게 들어 있었음
- 확인된 원인: 첫 초기화 때 postgres 컨테이너(uid 999)가 scp로 올린 SQL 파일을 읽지 못함(권한 거부) → init 스크립트 실패 → 데이터 폴더는 남음 → `restart: unless-stopped`로 다시 뜰 때 "Skipping initialization" → hb_admin만 있는 DB
- 로그 원문: (사람이 붙여 넣기)
- 조치: deploy.ps1이 db 배포 때 `chmod -R a+rX sql`, `chmod a+r pg_hba.conf`. compose up 뒤 `config/db/check-init.sh`로 역할·테이블 확인(없으면 실패). `-ResetDb`(RESET 입력 확인)로 데이터 폴더 비우고 재초기화
- 재발 방지: 컨테이너 DB의 init 훅은 처음 한 번만 돌고 실패가 조용히 묻힘 → 배포 뒤 결과(역할·스키마)를 직접 확인하는 단계를 둠
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-07] 사례 2 - CloudStack ACL 다중 CIDR 규칙 일부 미적용 (처음엔 hairpin으로 잘못 추정)
- 증상: Mock PG(bastion) 웹훅이 진입점에 도착하지 않음 (haproxy 로그에 bastion 출발 요청 없음)
- 잘못 짚은 추정
  - AI: bastion이 같은 VPC의 공인 IP(진입점)로 다시 들어오는 hairpin NAT 문제일 수 있다고 안내
  - 사람: 12/6의 맨 끝 deny 때문에 bastion 티어 egress에 app 티어 443 허용이 빠졌다고 추정 → AI가 확인해 보니 egress 500번(inside vpc, all, 10.10.0.0/16)에 이미 포함되어 있어 적용하지 않음
- 좁혀 간 과정: bastion → app-1 사설 IP로 8000은 OPEN, 443은 막힘 → app-1에서 `https://localhost/readyz`는 403(정상) → tcpdump로 bastion의 SYN이 app-1에 0개 도착 → 문제는 app 티어 ingress → 콘솔의 app ACL 10번 규칙 CIDR은 `10.10.1.0/24,10.0.0.10/32`로 정상, CIDR 하나인 22·8000 규칙은 되고 두 개 묶은 443만 bastion 쪽이 안 됨(PC 10.0.0.10은 됨)
- 원인(관찰): CloudStack VR이 규칙 하나에 묶인 CIDR 여러 개 중 일부를 적용하지 않음
- 조치: app 443을 10번(admin_cidrs)·15번(webhook_source_cidrs)으로 분리. docs/SCOPE.md 2.4에 "규칙당 CIDR 하나" 기록
- 배운 점(초안): 연결 문제는 "도착했는가(tcpdump)"부터 확인하면 추정(hairpin, egress)을 빨리 버릴 수 있음
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-09] Phase 6 - DB 이중화(db-2 필수), 페일오버, 5분 백업
- 맡긴 일: SCOPE 2단계의 db-2를 필수로 올림. Terraform(db-2, 복제 ACL, ssh_config), 스트리밍 복제(hb_repl, pg_basebackup -R, 동기/비동기 전환), 승격 스크립트(단계별 시각), 앱 재접속 확인, 스플릿 브레인 방지 문서, bastion 5분 pg_dump + 보관 개수, 복구 시험 스크립트, load-images·deploy·prometheus에 db-2
- AI가 만든 것: terraform/compute.tf·storage.tf(db를 for_each로, `moved`로 db-1은 다시 만들지 않음)·acl.tf(5432 db-1 /32, db-2 /32 규칙 2개)·outputs.tf, config/db/(docker-compose.yml, pg_hba.conf, .env.example, setup-primary.sh, init-standby.sh, sync-mode.sh, failover.sh), scripts/failover.ps1, config/backup/(lib.sh, backup.sh, restore.sh, hb-backup.service, hb-backup.timer), config/bastion/.env.example, config/app/(.env.example, docker-compose.yml 기본 DB_HOSTS), config/monitoring/prometheus.yml, scripts/deploy.ps1·load-images.ps1, app/sql/002_roles.sql(한 줄), docs/db-failover.md, docs/SCOPE.md
- 실행한 검증:
  - Terraform fmt·validate 통과, tflint 0, trivy 0 (root, smoke)
  - ruff 통과, pytest 26 passed, gitleaks detect no leaks (gitleaks dir은 .gitignore된 .deploy/의 실제 키 5건만 잡음)
  - PowerShell 구문 오류 0 (3개), db·app compose config 통과
  - 로컬 모의 VM(dind 컨테이너 3개, 실제와 같은 IP 10.10.3.11/12, 10.10.1.10)에서 스크립트 원본 실행:
    - init-standby → streaming/async
    - 30 RPS 웹훅 중 failover(fence → promote) 양방향: 1141/1141, 873/873건 저장·처리, 쓰기 실패 구간 약 2~3초, api·worker 코드 수정 없이 재접속
    - 펜싱된 db-1을 compose up → 읽기 전용(INSERT 거부)
    - `--rebuild`로 db-1을 db-2의 복제본으로 되살림
    - 동기 모드에서 복제본 정지 → 쓰기 멈춤(5초 타임아웃) → async로 풀림
    - 백업 4회(보관 3개 시험값) → 가장 오래된 1개 삭제
    - restore.sh 행 수 모두 일치
  - 모의 환경이라 VM 측정값으로 쓰지 않음
- 고친 점(AI 실수):
  - ① `hb_readonly`에 시퀀스 조회 권한이 없어 pg_dump 실패 → 002_roles.sql에 GRANT 추가, 기존 DB는 setup-primary.sh가 부여
  - ② `docker compose exec`/`ps`가 표준 입력을 읽어 `--rebuild` 확인 입력(REBUILD)을 삼킴 → `</dev/null`
  - ③ 승격 직후 timeline을 pg_control_checkpoint()로 읽어 옛 값(1)이 나옴 → 현재 WAL 파일 이름에서 읽음
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-09] Phase 3 보완 - 새 VM 첫 부팅 MTU 1500에서 user-data 수신 실패
- 맡긴 일: 새 VM이 MTU 1500 상태에서 user-data를 받지 못하는 문제(MTU 설정이 user-data 안에 있음)를 처음부터 해결. 티어 MTU 지정·gzip 방법을 provider 0.7.0에서 되는지 확인, 안 되면 수동 단계 문서화
- AI가 만든 것: terraform/compute.tf(user-data를 주석 제거 + base64gzip, 1000바이트 상한 precondition), docs/vm-mtu.md, docs/SCOPE.md 2.4 한 줄
- 실행한 검증:
  - provider v0.7.0 소스 확인: cloudstack_network·cloudstack_vpc에 MTU 인자 없음, getUserData는 base64 값이면 그대로 전달
  - terraform console로 VM 5대 user_data 렌더링 → gzip 771바이트, 1f8b 시작, 풀었을 때 YAML 정상·셔뱅·bootcmd 유지
  - fmt·validate 통과, tflint 0, trivy 0, ruff 통과, gitleaks no leaks
  - VM에서 실제 부팅 확인은 못 함 (사람이 재생성 때 확인)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-09] 사례 3 - 보안을 좁히면서 서비스 경로(Mock PG API)까지 막음
- 증상: 관리자 화면 대사가 `HTTP 502: Mock PG 발송 기록 조회 실패: timed out`
- 확인(사람): app `.env`의 `MOCK_PG_BASE_URL=http://10.10.1.10:8080`, bastion `ss -ltnp`에 `127.0.0.1:8080`만 LISTEN(docker-proxy), app-1 → 10.10.1.10:8080 CLOSED
- 원인: 12/7(Phase 4) 외부 노출을 줄이려고 Mock PG·Grafana·Prometheus를 한꺼번에 127.0.0.1에만 바인딩하고 SSH 터널로 접속하게 함. 그런데 8080은 사람용 화면이면서 app이 대사와 S4 `VERIFY_WITH_PG`에 쓰는 **서비스 간 API**이기도 했음. AI가 바꿀 때 포트를 "누가 쓰는가(사람/서비스)"로 나누지 않았고, `MOCK_PG_BASE_URL` 기본값(10.10.1.10:8080)과 충돌하는 것을 놓침
- 조치: bastion compose에서 Mock PG를 `127.0.0.1:8080`과 `10.10.1.10:8080` 둘 다에 바인딩(공인 IP 포트 포워딩 없음). public 티어 ingress ACL 20번에 app 티어(10.10.2.0/24) → tcp 8080 (규칙당 CIDR 하나, 910 deny보다 앞). Grafana 3000·Prometheus 9090은 127.0.0.1 그대로
- 실행한 검증: fmt·validate 통과, tflint 0, trivy 0, `docker compose config`에서 8080이 127.0.0.1과 10.10.1.10 두 곳에 바인딩되는 것 확인. VM 반영·대사 재시험은 못 함
- 배운 점(초안): 노출 면을 줄이는 변경은 그 포트를 쓰는 모든 호출자(사람, 다른 서비스, 설정 기본값)를 먼저 목록으로 만들고 나서 해야 함. 바꾼 뒤에는 서비스 간 경로(대사 같은 기능)까지 시험
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-09] 사례 4 - 새 VM이 첫 부팅 MTU 1500 때문에 user-data를 받지 못함
- 증상: 새로 만든 db-2에서 cloud-init이 user-data를 받다가 시간 초과로 실패. NIC MTU를 손으로 1450으로 바꾸자 `/latest/user-data`가 200으로 받아짐
- 원인: VM↔가상 라우터 경로 MTU는 1450(블랙홀, 12/6 사례)인데, 새 VM은 NIC MTU 1500으로 부팅함. user-data 응답(약 2.3KB)의 1450보다 큰 패킷이 사라짐. MTU 1450 설정(`bootcmd`)이 user-data 안에 있어서 "받아야 고칠 수 있는데 고쳐야 받을 수 있는" 순환이 생김. 12/6에는 이미 만든 VM에서만 확인해서 새 VM 첫 부팅을 놓침
- 검토: 티어 MTU 지정은 provider 0.7.0에 인자가 없어 불가(`cloudstack_network`·`cloudstack_vpc` 소스 확인). user-data gzip은 가능(provider가 base64 값을 그대로 넘기고 cloud-init이 gzip을 풂)
- 조치: compute.tf에서 템플릿의 주석 줄을 빼고 `base64gzip()` → 771바이트(HTTP 헤더를 더해도 패킷 하나). 1000바이트 상한 precondition. 실패할 때의 수동 단계는 docs/vm-mtu.md
- 배운 점(초안): 네트워크 설정을 고친 뒤에는 "이미 있는 VM"뿐 아니라 "새로 만든 VM의 첫 부팅"도 시험해야 함. 고치는 수단(user-data)이 고장 난 경로를 지나면 안 됨
- 확인한 방법: (사람이 작성, 재생성한 VM에서 `cloud-init status --long` 결과 등)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-09] 사례 5 - PowerShell Select-String 인자 순서 실수
- 증상: (사람이 작성: 실행한 명령과 나온 결과/오류)
- 원인(일반적인 동작, 실제 명령으로 확인 필요): `Select-String`은 이름 없이 쓰면 첫 번째 값이 `-Pattern`, 두 번째 값이 `-Path`임. `Select-String <파일> <찾을 말>`처럼 grep 습관대로 쓰면 파일 이름을 패턴으로, 찾을 말을 파일 경로로 해석해 "경로를 찾을 수 없음" 오류가 나거나 아무것도 찾지 못함 → "없다"로 잘못 판단할 수 있음
- 조치: 인자 이름을 붙여서 씀 `Select-String -Path <파일> -Pattern <찾을 말>` (scripts/deploy.ps1도 이 형식). 파이프로 넘길 때는 `Get-Content <파일> | Select-String -Pattern <찾을 말>`
- 배운 점(초안): 확인 명령이 "결과 없음"을 낼 때는 명령 자체가 맞는지(인자 해석)를 먼저 의심. Windows/Linux 명령을 오갈 때 인자 이름을 생략하지 않기
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-09] 사례 6 - pg_hba 추가 명령의 grep이 AI가 써 둔 주석 줄에 걸려 건너뜀
- 증상: 페일오버 뒤 db-1을 db-2의 복제본으로 되살리는 첫 시도에서 pg_basebackup이 `no pg_hba.conf entry`로 실패
- 원인: AI가 안내한 추가 명령 `grep -q '10.10.3.11/32' pg_hba.conf || echo '...' >> pg_hba.conf`에서, grep이 pg_hba.conf 14번 주석 줄("...db-2에 10.10.3.11/32 줄을 추가...")에 걸림 → "이미 있음"으로 판단해 실제 허용 줄을 추가하지 않음. 그 주석도 AI가 같은 날 직접 써 넣은 것. 안내에 `pg_hba_file_rules` 확인 단계가 있었지만 결과를 보기 전에 다음 단계로 넘어갈 수 있는 순서였음
- 조치:
  - grep 조건을 `^host[[:space:]]+replication[[:space:]].*10\.10\.3\.11/32`로 좁힘 (docs/db-failover.md 4장). 옛 pg_hba로 시험해서 주석 줄에는 걸리지 않음을 확인
  - config/db/pg_hba.conf에 복제 허용을 10.10.3.11/32, 10.10.3.12/32 두 줄로 넣음 (페일오버하면 역할이 바뀌므로). 손으로 추가하는 단계는 옛 버전으로 배포된 VM에서만 필요
- 배운 점(초안): "있으면 건너뛰기" 검사는 찾는 대상을 실제 설정 줄 형식으로 좁혀야 함(주석·설명 문구에 같은 값이 들어갈 수 있음). 설정 변경 뒤에는 적용 결과(`pg_hba_file_rules`)를 먼저 확인하고 다음 단계로
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-10] Phase 6 - 측정 준비(k6, SLO 규칙, Grafana 대시보드)와 S1 측정 스크립트
- 맡긴 일: 대시보드 provisioning(수신 RPS, p95, 에러율, 큐, 처리 지연, CPU, DB 연결 수·잠금 대기), SLO 기록·알림 규칙(Alertmanager 없음), bastion k6 부하 스크립트와 실행 명령, sync/async 개선 전후·복제 동기/비동기 비교 절차, S1(direct → lb) 측정 스크립트와 LB 헬스체크 확인
- AI가 만든 것:
  - tests/k6/webhook-load.js, tests/k6/run.sh (bastion /srv/hookbook/k6/)
  - config/monitoring/rules/slo.yml (기록 규칙 11개 + 알림 10개, 목표값은 PLAN.md 2.2·8.4의 【가정】 값)
  - config/monitoring/grafana/provisioning/dashboards/hookbook.yml, config/monitoring/grafana/dashboards/hookbook.json (패널 14개)
  - config/monitoring/postgres-exporter/queries.yaml (잠금 대기 세션 수), bastion compose에 pg-exporter-db1·db2 (prometheuscommunity/postgres-exporter v0.21.1), prometheus.yml에 rule_files와 postgres job
  - tests/s1/probe.py, scripts/s1.ps1 (scenarios/S1/<시각>-<모드>-<장애>/timeline.md 작성)
  - docs/measure.md (측정 순서, 결과 표는 모두 TBD(측정 필요))
  - 수정: scripts/deploy.ps1(bastion 파일 추가, Prometheus·Grafana 재시작), scripts/load-images.ps1, THIRD_PARTY.md
- 실행한 검증:
  - 로컬 Docker: 앱+DB+postgres-exporter+Prometheus에 k6 20→60 RPS → 서명 통과, 단계별 RPS·p95·실패율 파일 저장, 1579건 모두 처리
  - promtool check rules 21개 SUCCESS, check config SUCCESS. 대시보드 쿼리 전부 Prometheus에서 오류 없이 실행, 규칙 health 모두 ok. DB를 멈추면 PostgresPrimaryDown 조건이 1이 되는 것 확인
  - Grafana 13.3.2에 provisioning으로 대시보드(패널 14개)가 HookBook 폴더에 올라오고 데이터 소스 쿼리 200
  - probe.py를 TLS HAProxy 뒤 앱에 돌리고 중간에 api를 멈춤 → 503·연결 실패 기록, s1.ps1의 중단 시간 계산식으로 8.2초 계산 확인
  - terraform fmt(.tf) 통과, validate 통과, tflint 0, trivy 0, ruff 통과, pytest 26 passed, gitleaks: 7건 모두 gitignore된 .deploy/ 안 (커밋 대상 없음)
  - 사람 환경(VM)에서는 아직 실행하지 않음
- 메모: `terraform fmt -recursive -check`가 사람의 terraform.tfvars, smoke/terraform.tfvars(커밋 안 됨) 서식 때문에 실패. 시크릿 파일이라 AI는 열지 않았고 .tf 파일만 따로 검사함
- 메모: S1의 `drop` 장애는 처음에 INPUT 체인으로 썼다가, Docker가 연 포트는 FORWARD(DOCKER-USER)를 지나 INPUT 규칙이 듣지 않는다는 점을 고쳐 DOCKER-USER + conntrack 원래 포트로 바꿈 (VM에서 미확인)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-10] Phase 6 보완 - 사례 7: bastion 재배포 뒤 SLO 규칙·대시보드가 안 보임 (파일 권한)
- 맡긴 일: Prometheus Alerts "No rules found", Grafana에 HookBook 대시보드 없음 (Targets는 postgres까지 UP). 마운트·경로·권한 확인 후 수정
- 증상: (사람이 작성 — 재시작 로그, `ls -ld` 결과)
- 원인(로컬 재현으로 확인): 새로 올린 monitoring/rules, grafana/dashboards, grafana/provisioning/dashboards를 컨테이너 사용자(Prometheus 65534, Grafana 472)가 읽을 수 없으면
  - Prometheus: rule_files glob이 아무것도 못 찾아 **오류 로그 없이** 규칙 0개 ("No rules found")
  - Grafana: `can't read dashboard provisioning files ... permission denied` 로그, 대시보드 없음
  - 경로·마운트 설정은 맞았음 (같은 파일로 로컬 Prometheus 21개 규칙, Grafana 대시보드 확인). DB 쪽은 이미 `chmod -R a+rX sql`을 하고 있었는데, 12/10에 bastion에 새 폴더를 넣으면서 같은 처리를 빠뜨림 (AI 누락)
- AI가 만든 것: scripts/deploy.ps1 (bastion 준비 단계에 `chmod -R a+rX monitoring k6`, 재시작 뒤 컨테이너 사용자로 `promtool check rules`와 Grafana 파일 읽기 확인 — 못 읽으면 배포가 실패), docs/measure.md 1장 (바로 고치는 명령)
- 실행한 검증: 로컬 Docker 볼륨에서 uid 1000 소유 700/600으로 재현 → Prometheus 규칙 그룹 0개, Grafana 검색 결과 없음 + permission denied 로그. `chmod -R a+rX` 뒤 Prometheus 2그룹(11+10개), Grafana HookBook 폴더 확인. deploy.ps1 문법 검사 오류 0. VM에서는 미확인
- 배운 점(초안): 컨테이너에 마운트하는 새 설정 폴더를 추가할 때는 컨테이너 uid가 읽을 수 있는지를 배포 단계에 넣고, "조용히 0개"가 되는 도구는 배포 뒤 개수·읽기를 직접 확인
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-10] Phase 6 보완 - 사례 8: entry_mode=lb 전환 뒤 웹훅 전부 403 (LB가 출발지를 바꿈)
- 맡긴 일: lb 전환 뒤 웹훅 403 대응(허용 목록), 관리자 화면 영향 확인, LB 규칙의 출발지 CIDR 옵션 확인, 한계 기록
- 증상: app-1·app-2 모두 요청은 받지만 HAProxy 로그 출발지가 `10.10.2.1`(app 티어 가상 라우터)이고 `PR--`(http-request deny)로 403. measure.md 4.3에 미리 적어 둔 위험과 같음
- 원인: CloudStack 가상 라우터 LB가 TCP 연결을 대신 맺음(프록시) → 원래 출발지(bastion 10.10.1.x)가 HAProxy까지 오지 않음
- AI가 만든 것: config/app/webhook_src.lst(`10.10.2.1/32` 추가), docs/SCOPE.md 2.2 "실제 구현과 한계" (출발지 소실, 남는 보호 장치, cidrlist 옵션, provider panic)
- 확인한 것: provider 0.7.0 소스의 `cloudstack_loadbalancer_rule`에 `cidrlist`(Optional, ForceNew)가 있음. PROXY protocol·X-Forwarded-For 인자는 없음. app 티어 ACL 443은 admin_cidrs·webhook_source_cidrs만 허용(가상 라우터가 원래 출발지로 검사하는지는 미확인)
- 관리자 화면: admin_src.lst(10.0.0.10/32)도 같은 이유로 LB를 거치면 403 → 대안 제안만 하고 수정은 사람 결정 대기
- 실행한 검증: 설정·문서만 변경. gitleaks(바뀐 파일 3개) 유출 없음. VM에서는 미확인
- 메모: provider 패치 작업은 사용자 요청으로 중단. 중단 때 남은 빈 패치 파일(terraform/provider-patch/)은 AI가 지움
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-10] Phase 6 보완 - 관리자 화면 접속 경로 (lb 모드)
- 맡긴 일: 사례 8의 관리자 화면 403 대안 중 "bastion 경유 터널" 적용
- AI가 만든 것: config/app/admin_src.lst(bastion 10.10.1.10/32 추가, LB 주소 10.10.2.1은 일부러 제외), README.md 접속 표, scripts/deploy.ps1 완료 안내, docs/SCOPE.md 2.2 결정 기록
- 실행한 검증: Terraform 변경 없음 (app 티어 ACL 443은 이미 webhook_source_cidrs 10.10.1.0/24 허용, VPC 안 egress 전체 허용 확인). deploy.ps1 문법 검사, gitleaks. VM에서는 미확인
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-10] Phase 3 보완 - 사례 9: provider v0.7.0 LB 규칙 Read panic → 로컬 패치 빌드
- 맡긴 일: entry_mode=lb apply 중 panic(`resource_cloudstack_loadbalancer_rule.go:274`) 원인 확인, state 맞추는 방법, 버전 변경 검토 → 사람이 "패치한 provider(A)" 선택. 함께 .gitignore에 `*.plan`, deploy.ps1이 HAProxy 설정·허용 목록이 바뀌면 재시작
- 원인: Read가 `listAutoScaleVmGroups` 실패 시 경고만 남기고 nil 결과의 길이를 읽음(Update 403번 줄도 같음). 설정으로 피할 수 없음. v0.6.0도 같은 코드, v0.5.0 이하는 `cloudstack_network_acl_ruleset`이 없어 못 씀, main도 미수정 (GitHub 소스 비교)
- AI가 만든 것: terraform/provider-patch/0001-lb-rule-asg-nil-check.patch(2줄), scripts/build-provider.ps1(Docker 안 Go로 v0.7.0 태그 커밋 확인 → 패치 → Windows 빌드, dev_overrides 설정 파일 생성), docs/provider-patch.md(import 절차), THIRD_PARTY.md, docs/SCOPE.md, .gitignore(`*.plan`, `.provider-build/`), scripts/deploy.ps1(app: 올리기 전후 haproxy.cfg·*_src.lst 해시 비교 → 바뀌면 `haproxy -c` 검사 후 HAProxy 재시작)
- 실행한 검증: 패치가 깨끗한 v0.7.0에 적용됨(git apply --check), 로컬 빌드 성공(45.1MB), dev_overrides로 `terraform validate` 통과 + 패치 전후 `providers schema -json` 동일. fmt(.tf)·validate·tflint 0·trivy 0·ruff·pytest 26 passed·gitleaks(커밋 대상 없음). 실제 CloudStack에서 Read·import는 미확인 (VPN 필요, 사람이 실행)
- 메모: 첫 빌드는 docker에 bash 스크립트를 인자로 넘겨 exit 125 → 스크립트를 파일로 넘기게 고침
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-10] Phase 3 보완 - LB import 뒤 replace 대응 (ignore_changes)
- 맡긴 일: import 성공 뒤 plan이 `network_id` forces replacement, description 빈 값 → `lifecycle { ignore_changes = [network_id, description] }`로 No changes, 이유 기록, 새로 만들 때 network_id가 쓰이는지 확인
- 확인한 원인(provider 0.7.0 소스): Read는 network_id를 state에 값이 있을 때만 채우고, description은 아예 읽지 않음 → import한 자원은 두 값이 빈 채로 남음. "VPC LB를 못 읽는다"기보다 import한 자원을 채우지 않는 동작
- AI가 만든 것: terraform/entry.tf(lifecycle + 주석), docs/provider-patch.md 7장
- 실행한 검증: provider Create가 설정의 network_id를 그대로 넘기는 것 확인(소스). 별도 임시 폴더에서 `terraform_data` + ignore_changes로 "만들 때는 설정값, 이후 변경은 무시" 확인. fmt(.tf)·validate·tflint 0·trivy 0. 실제 plan No changes는 사람이 확인
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-11] Phase 8·9 - S4 준비, tflint preset all, 최종 재생성 준비(app 3대)
- 맡긴 일: S4(유출 → 위조 → 탐지 → 대응 → Terraform 출발지 제한) 측정 스크립트와 타임라인, LB cidrlist로 출발지 제한 가능 여부 판단, tflint `preset = "all"` 조치와 기록, 최종 재생성 절차(app_count=3, lb, 패치한 provider, 캡처 지점), app 3대 대응
- AI가 만든 것:
  - S4: scripts/s4.ps1(leak·before·attack·detect·fix·verify·rotate·note), scenarios/S4/fix-settlement.sql, docs/s4.md, terraform `entry_lb_restrict_source`(→ LB `cidrlist = webhook_source_cidrs`), bastion compose·.env.example에 FORGE_LEAKED_KEY_ID/SECRET 전달
  - tflint: terraform/.tflint.hcl(preset all), providers.tf → main.tf 이름 변경, docs/static-analysis.md
  - app 3대: scripts/hb-common.ps1(app 수를 terraform output에서 읽음), deploy.ps1(HAProxy server 줄·Prometheus 대상 생성), load-images.ps1, config/app/haproxy.cfg(`# >>> app servers` 표시), prometheus.yml(app 수집을 file_sd `targets/apps.yml` + 포트 relabel로), bastion compose(targets 마운트)
  - docs/rebuild.md, docs/vm-mtu.md 링크, docs/SCOPE.md 2.2, config/app/.env.example(옛 설명 정리)
- 실행한 검증:
  - 정산 보정 SQL: 임시 PostgreSQL에 정상 2·위조 4(그중 1건은 이미 rejected) → 보정 후 위조 3건 rejected, 위조만 있던 가맹점 정산 행 삭제, 불일치 0
  - s4.ps1 HMAC 서명이 app `signature.sign`과 같음(한글 포함 본문), .env 값 교체 로직, 문법 검사
  - gitleaks가 연습 저장소의 `WEBHOOK_SECRET=DUMMY-LEAK-...`를 generic-api-key로 탐지
  - app 3대 생성 결과: HAProxy `haproxy -c` 통과, Prometheus가 app-1~3 × 4개 job 대상을 file_sd로 찾음
  - tflint preset all: 조치 전 root 1건(main.tf 없음) → 0, smoke 0. fmt·validate(registry·패치 provider 둘 다)·trivy 0·ruff·pytest 26 passed·promtool check config·gitleaks(커밋 대상 없음, 7건 모두 .deploy/)
  - VM·실제 CloudStack에서는 미확인 (cidrlist가 VPC LB에서 실제로 막는지 포함)
- 메모: PowerShell에서 `"$n대"`처럼 변수 뒤에 한글이 붙으면 변수 이름으로 읽혀 값이 빠짐 → `${n}대`로 고침 (2곳, 실행해서 발견)
- 메모: `tflint --recursive`가 PC 메모리 부족("paging file is too small")으로 실패 → 캡처 명령을 모듈별 실행으로 바꿈
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-11] Phase 8 - S4 rotate 집계 보완
- 맡긴 일: rotate의 burst run_id를 state.json·timeline에 남기기, Mock PG 재배포 뒤에도 첫 run 기록이 남는지 확인, `-Phase rotate-check`(저장된 run_id 재집계 → timeline·results.md) 추가
- AI가 만든 것: scripts/s4.ps1 (Save-RotateRuns, Get-RotateSummary, rotate-check), docs/s4.md 7단계
- 실행한 검증:
  - mock-pg 코드 확인: 발송 기록은 이름 있는 볼륨 `mockpg:/data`의 SQLite, deploy.ps1은 `compose up -d`만 하므로 재배포 뒤에도 기록 유지. 재시작 때 pending·retrying은 이어서 보냄. 단 burst의 남은 생성은 멈춤
  - `/api/sent`는 모르는 run_id에 404가 아니라 0건 → 0건이면 "기록 없음"으로 표시
  - 가짜 응답으로 Get-RotateSummary 시험 (합계·"기록 없음" 표시), scripts/*.ps1 구문 검사 0, ruff 통과, pytest 26 passed
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-11] Phase 8 - s4.ps1 leak 단계 오류 수정
- 맡긴 일: `-Phase leak` 실행 때 Get-Leak에서 "유출 키는 DUMMY-LEAK- 로 시작해야 합니다"로 실패한 것 고치기, 같은 패턴이 scripts/*.ps1에 더 있는지 찾기
- 오류: `.deploy/s4-leak.env`가 한 줄이라 `Get-Content`가 배열이 아닌 문자열 하나를 돌려주고, 문자열에 쓴 `-match`가 줄 대신 `True`를 돌려줘 키 값이 "True"가 됨 (사람이 실행해서 발견, 원인도 사람이 짚음)
- AI가 만든 것: scripts/s4.ps1 Get-Leak을 `@(Get-Content $LeakFile) -match ...`로 수정
- 실행한 검증:
  - scripts/*.ps1의 `-match`/`-notmatch`/`-replace` 전부 확인: 나머지는 원래 문자열 하나를 검사(참·거짓)하거나 바꾸는 곳이라 문제없음. `.Count`·`[0]`도 `@()`로 감싸져 있음
  - Get-Leak 시험: 한 줄 파일 → 키 값, 여러 줄 파일 → 키 값, DUMMY-LEAK- 아닌 값 → 거부 (옛 코드는 한 줄 파일에서 "True")
  - scripts/*.ps1 구문 검사 7개 모두 오류 0
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-11] Phase 8 - S4 알림 미발생·k6 거부·낮은 RPS 실패 수정
- 맡긴 일: S4 before·rotated에서 알림이 안 뜬 원인 수정(라벨별 카운터 0 초기화), VERIFY_WITH_PG=true에서 k6 결제가 전부 거부돼 ForgedEventRejected가 뜬 것 수정(검증 우회 없이 k6 결제를 Mock PG에 먼저 등록), run.sh 5 RPS "maxVUs can't be less than preAllocatedVUs" 수정, 문서 값 맞추기
- 원인 (사람이 S4 결과와 slo.yml로 짚음):
  - 공격 직전 app 재배포 → bad_signature 시계열이 공격 중에 처음 생겨 increase()가 첫 값을 놓침
  - k6 결제는 Mock PG에 없어 워커 재확인에서 not_found로 거부
  - k6 options: preAllocatedVUs = max(50, RPS), maxVUs = RPS×4 → RPS < 13이면 maxVUs < preAllocatedVUs (기존 measure.md·s4.md·rebuild.md의 "5:20"은 처음부터 실행 불가였음)
- AI가 만든 것:
  - app/hookbook/metrics.py `init_label_series` (웹훅 result 6개 × node, 재확인 실패 reason 4개를 0으로), main.py·worker.py 시작 때 호출, app/tests/test_webhook.py 테스트 1개
  - mock-pg: `POST /api/payments` 등록 API(발송 안 함, status='registered'라 재시작 때 다시 보내지 않음, 같은 event_id 무시), `/api/sent` 요약에 registered
  - tests/k6/webhook-load.js: 웹훅 전에 결제 등록(kind:register 태그, 웹훅 지표는 kind:webhook만), register_failed 집계, maxVUs = max(50, RPS)×4
  - tests/k6/run.sh: k6를 compose 네트워크 hookbook_hb에 붙이고 MOCKPG_URL=http://mock-pg:8443
  - docs/s4.md 9단계, docs/rebuild.md 17·18단계, docs/measure.md
- 실행한 검증:
  - Mock PG 등록 API를 TestClient로: 등록 200, 같은 id 재등록 200, 잘못된 id 422, 조회 200·없는 id 404, unfinished 0건
  - k6 1.8.3를 STAGES=5:4로 로컬 Mock PG에 실행: maxVUs 오류 없음, 반복 19회 = 등록 19건, register_failed 0, requests는 웹훅만 셈 (대상은 일부러 /healthz라 웹훅 실패율 1)
  - ruff 통과, pytest 27 passed, scripts/*.ps1 구문 검사 7개 오류 0, run.sh `bash -n` 통과
  - VM에서는 미확인 (알림이 실제로 뜨는지, hookbook_hb 네트워크 이름)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-11] Phase 8 - SLI에서 4xx 제외 (S4 공격이 오류 예산을 태운 문제)
- 맡긴 일: ErrorBudgetFastBurn이 S4 뒤 25분째 firing(50.7배). 원인(사람이 짚음): 수신 성공률·오류 예산이 bad_signature·stale·invalid(4xx, 보낸 쪽 잘못)를 실패로 셈. SLI를 "4xx는 분모·분자에서 빼고 5xx만 실패"로 바꾸고 PLAN.md 2.2·주석에 보안은 BadSignatureSpike가 맡는다고 적기, Grafana 확인
- AI가 만든 것:
  - config/monitoring/rules/slo.yml: `hb:webhook_success_ratio:rate5m` = 2xx ÷ (2xx + 5xx), `hb:error_budget_burn_rate:1h` = 5xx ÷ (2xx + 5xx) ÷ 0.001, `hb:webhook_5xx_ratio:rate1m`(WebhookErrorRateHigh)도 같은 분모. `hb:webhook_4xx_ratio:rate1m`은 참고용으로 전체 대비 그대로
  - docs/PLAN.md 2.2 SLI 정의(2026-12-11 변경 표시), docs/measure.md 5장 표
  - Grafana: 성공률(1번)·오류 예산(4번) 패널은 기록 규칙을 그대로 써서 자동 반영. 에러율 패널의 5xx 줄은 직접 계산하던 식이라 같은 분모로 고치고 범례에 기준 표시
- 실행한 검증:
  - promtool check rules: 21 rules SUCCESS, check config SUCCESS
  - promtool test rules (임시 테스트): 정상 10건/초 + 서명 오류 50건/초 → 성공률 1, 소진 0, ErrorBudgetFastBurn 없음, BadSignatureSpike 발생 / 정상 98 + 5xx 2 → 성공률 0.98, 소진 20배로 ErrorBudgetFastBurn 발생
  - VM의 Prometheus·Grafana에서는 미확인
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-11] Phase 8 - S4 결과 정리, 재생성 출발지 제한 확정
- 맡긴 일: results.md 표 정리(값 그대로), 키 교체 중 재시도 12건 원인 조회 준비, docs/s4.md 5장 결과 채우기와 발견 3개·재측정 기록, rebuild.md에 `entry_lb_restrict_source = true` 확정, 검사와 커밋 메시지 초안
- AI가 만든 것:
  - scenarios/S4/1211/results.md: 공격 결과 5줄을 위 표로 모으고 키 교체 표는 아래로 (값 변경 없음), redeploy 설명 1줄, 재시도 원인 표 자리(TBD)
  - scenarios/S4/retry-detail.py: Mock PG에서 재시도된 이벤트의 시도 수·마지막 응답·생성/전달 시각·키 교체 단계를 표로 출력
  - docs/s4.md 5장(결과·소요 시간, timeline 값), 6장(발견 3개와 재측정), 7장(재시도 원인 조회 명령)
  - docs/rebuild.md, terraform/terraform.tfvars.example: 최종 구성 `entry_lb_restrict_source = true`
- 메모: Mock PG는 시도마다 기록하지 않고 마지막 시도만 덮어써 남김 → 중간 시도 응답 코드는 Mock PG로 알 수 없어 app HAProxy 로그(option httplog)로 보게 함. 중간 시도 시각은 재시도 간격으로 계산한 추정값
- 실행한 검증: fmt·validate·tflint(preset all, 모듈 2개)·trivy 0·ruff(scenarios 포함)·pytest 27 passed·promtool check rules 21개·scripts/*.ps1 구문 검사·retry-detail.py 가짜 DB 시험·gitleaks(발견 9건 모두 gitignore 대상 .deploy/ 등, 커밋 대상 0건, DUMMY-LEAK 값 커밋 대상에 없음, 연습 보고서는 REDACTED)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-12] Phase 9 - SLO 목표값 확정 표시, 재시도 분석 준비
- 맡긴 일: 사용자가 확정한 SLO 목표 6개(수신 성공률 99.9%, 수신 p95 300ms, 처리 지연 p95 5초, 앱 장애 중단 10초, DB RTO 5분, S4 탐지→키 교체 30분)의 【가정】을 "2026-12-12 확정"으로 바꾸기, 재시도 12건 분석 명령 안내
- AI가 만든 것: docs/PLAN.md 2.2 표 5개·S4 대응 목표 1개, config/monitoring/rules/slo.yml 머리 주석, docs/s4.md 5장(같은 30분 목표)
- 그대로 둔 【가정】: RPO(PLAN.md 2.2), 알림 조건(PLAN.md 8.4·slo.yml 3줄), k6 thresholds(PLAN.md 9장), 용량 산정·서브넷 값 — 이번 확정 목록에 없음
- 실행한 검증: 변경은 문서와 YAML 주석 한 줄뿐 (git diff 확인). Docker Desktop이 꺼져 있어 promtool은 다시 돌리지 않음 (주석만 바뀌어 규칙 영향 없음)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-12] Phase 9 - 재시도 12건 원인 정리, 나머지 【가정】 확정
- 맡긴 일: 사람이 실행한 retry-detail.py·HAProxy 로그 결과를 results.md 표로 정리, 나머지 【가정】(RPO, 알림 조건, k6 기준값, 용량 산정, 서브넷)을 "2026-12-12 확정"으로
- AI가 만든 것:
  - scenarios/S4/1211/results.md: 단계별 요약 표, 이벤트별 대조 표(Mock PG 12건 ↔ HAProxy 503·502, UTC→KST), 원인, 개선안(적용 안 함)
  - docs/s4.md 5장 재시도 줄
  - 【가정】 → 확정: docs/PLAN.md(용량 6곳, RPO, 서브넷 3곳(상자 폭 유지), 알림 조건 표, k6 thresholds), slo.yml 3줄, Grafana 패널 설명 2개, docs/measure.md 2곳, tests/k6/webhook-load.js 주석
- 분석 결과: 재시도 12건 = app 재배포 중 api 컨테이너 재시작(app-2 ①, app-1·app-2 ③). 헬스체크가 DOWN으로 표시하기 전 요청이 그 서버로 가서 503 SC(연결 거부, 같은 서버 재시도 3회 후 약 3초) 11건, 502 SH 1건 → Mock PG 2회째 200. ② Mock PG 재시작은 재시도 0. HAProxy 실패 17건 중 5건(① app-1 재시작)은 rotate run 밖 — 같은 시각 verify 공격의 burst로 추정, 그 run은 조회 안 함
- 그대로 둔 【가정】: S1 대응 목표(PLAN.md 9장 S1, SCOPE.md S1), 일정(PLAN.md 마감일) — 이번 목록에 없음
- 실행한 검증: Grafana JSON 파싱, 서브넷 상자 줄 표시 폭 비교(변경 전과 같음). 규칙은 주석만 바뀜
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-12] Phase 9 - S1 대응 목표 확정
- 맡긴 일: S1 대응 목표 【가정】 확정
- AI가 만든 것: docs/SCOPE.md S1 "1분 안에 수신 재개, 유실 0건 (2026-12-12 확정)", docs/PLAN.md 10장 S1에 "SCOPE.md S1로 대체, 확정 목표 1분" 표시
- 판단: PLAN.md(10분, DB+app 장애)와 SCOPE.md(1분, 진입점 장애)가 달랐음. CLAUDE.md 규칙대로 SCOPE.md를 따름. 근거 측정값은 scenarios/S1/1210-225034-lb-drop 중단 4.0초
- 실행한 검증: 문서 변경만
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-12] Phase 9 - 최종 재생성 실행 기록
- 맡긴 일: 사람이 실행한 최종 재생성(12/12) 결과 기록, "ubuntu login:이면 -replace" 대처법과 PowerShell -replace 인자 따옴표 주의를 rebuild.md에 추가, 검사 후 커밋·push
- 결과 (사람이 측정): destroy 23개 20:21:56 완료, apply 24개 20:25:19 완료, 공인 IP 그대로. cloud-init·MTU 1450·Docker 6대, readyz 200×3, db-2 streaming, k6 rebuild-check 99건 실패 0, Targets 18 UP, 알림 10 Inactive, 21:05 백업, plan No changes
- 문제 (사람이 겪고 해결):
  - 새 VPC에서 VM 6대가 첫 부팅 때 메타데이터를 못 받음(콘솔 "ubuntu login:", SSH Permission denied), 재부팅으로 안 풀림 → `terraform apply -replace`로 bastion 먼저, 나머지 5대 다시 만듦
  - 새 PowerShell 창에서 TF_CLI_CONFIG_FILE 없이 plan → 원래 provider가 LB Read에서 panic (패치 필요성 재확인)
- AI가 만든 것: docs/rebuild.md 3장(-replace 대처, 주소·따옴표), 4장(12/12 실행 기록), 8번 줄에 3장 안내
- 실행한 검증: PowerShell 7.7에서 `'-replace=cloudstack_instance.db["db-1"]'`가 terraform에 그대로 넘어가는 것 확인 (`\"`로 쓰면 백슬래시까지 넘어감 → 문서에 반영). fmt·validate·tflint·trivy·ruff·pytest·gitleaks는 아래 커밋 전에 실행
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-12] Phase 9 - S1 lb 유실 재측정 준비 (Mock PG burst + 대사)
- 맡긴 일: 12/10 S1 lb 측정에 대사 기록이 없고 k6 gave_up=50이어서 유실 0건이 확인되지 않음 → s1.ps1에 Mock PG burst·대사 옵션, SCOPE·PLAN의 S1 유실 0건을 "미확인 (대사 기록 없음)"으로, 12/10 timeline에 한계 기록
- AI가 만든 것:
  - scripts/s1.ps1 `-WithBurst`(-BurstRate 2, -BurstSec 180, -DrainTimeoutSec 1200): 장애 전 Mock PG burst 시작 → 복구 뒤 Mock PG 재시도가 끝날 때까지(만든 결제 = 요청 수, 재시도 중·대기 0) 기다림 → 대사 API로 burst·k6 run 대조 → results.md. 시각을 HH:mm:ss로(중단 시간은 probe 밀리초로 계산), timeline에 "k6는 3회만 재시도" 설명
  - 대사 API 호출: bastion → app-2 api:8000, 관리자 키는 .deploy/hb-app-1.env에서 읽어 curl stdin(-H @-)으로만 전달
  - tests/s1/probe.py: 보내기 전에 결제를 Mock PG에 등록 (VERIFY_WITH_PG=true에서 probe 웹훅 거부·ForgedEventRejected 오탐 방지)
  - docs/SCOPE.md·PLAN.md S1 대응 목표: 수신 재개 1분은 확정 유지, 유실 0건은 미확인
  - scenarios/S1/1210-225034-lb-drop/timeline.md "한계": 대사 안 함, gave_up=50의 저장 여부 미확인, 재생성으로 DB 삭제
- 실행한 검증: scripts/*.ps1 구문 검사 0, ruff 통과, pytest 27 passed(Docker 켠 뒤), probe 등록을 로컬 Mock PG로 시험(등록·조회 200), 관리자 키 줄 파싱 시험(주석 제거). VM에서는 미실행
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-12] Phase 9 - S1 lb 재측정 결과 반영
- 맡긴 일: S1 재측정 결과로 SCOPE·PLAN의 "유실 0건: 미확인"을 확인으로 바꾸기, s1.ps1 timeline 숫자 빠짐 버그 수정과 이번 timeline 줄 고치기, 검사 후 커밋·push
- 결과 (사람이 측정, scenarios/S1/1212-215059-lb-drop): 중단 6.0초, Mock PG burst 360/360 저장, missing 0, duplicate 0, 정산 불일치 0 (burst 재시도 발생 7, 최종 실패 0). k6 missing 32 = k6가 3회 재시도 후 포기한 32건 (k6 요약 gave_up과 같음)
- AI가 만든 것: docs/SCOPE.md·PLAN.md S1 "유실 0건 확인 (2026-12-12 재측정, Mock PG 360건 대사, 중단 6.0초)", scripts/s1.ps1 `${BurstRate}건`·`${burstCount}건`, 이번 timeline.md burst 줄(360건, results.md 근거와 고친 이유 표시)
- 오류: PowerShell 문자열에서 `$BurstRate건`처럼 변수 뒤에 한글이 붙어 변수 이름으로 읽혀 값이 빠짐 (12/11 s4.ps1과 같은 종류, 사람이 결과에서 발견). scripts/*.ps1 전체를 다시 검색해 이 2곳뿐임을 확인
- 실행한 검증: 고친 문자열을 PowerShell로 출력해 "2건/초 × 180초 = 360건" 확인, 검사는 아래 커밋 전에 실행
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-12] Phase 9 - GitHub Actions CI, Conftest 정책 3개, THIRD_PARTY 정리
- 맡긴 일: push·PR CI(fmt, init -backend=false + validate, tflint preset all, trivy, conftest, gitleaks, ruff, pytest + PostgreSQL 서비스 컨테이너, 시크릿 없음), Conftest 정책 ①SSH 0.0.0.0/0 ②DB 5432 출발지 ③VM 태그 project·env·role + 위반 예시, THIRD_PARTY.md 정리, static-analysis.md에 결과
- 결정 (사람이 선택): ② 정책은 app 티어 외에 public 티어(bastion 백업)와 DB 티어 /32(복제)를 이름 붙인 예외로 허용
- AI가 만든 것: .github/workflows/ci.yml, terraform/policy/terraform.rego, terraform/policy/testdata/{ssh-world,db-external,vm-no-tags}/main.tf(.gitkeep 삭제), THIRD_PARTY.md(keepalived·pgBackRest 삭제, pre-commit 4.7.0, Docker Engine 29.10.2, Conftest·GitHub 액션 추가), docs/static-analysis.md(Conftest·CI 절), docs/PLAN.md 8.2(구현 내용, `--combine`), docs/SCOPE.md(Conftest 12/12 추가)
- 명세와 다른 점: PLAN.md 8.2의 태그는 project·owner·env였지만 사용자 요청대로 project·env·role. conftest 명령에 `--combine` 추가(변수·locals가 여러 파일에 있음). CLAUDE.md 4장의 `conftest test ... terraform/`(폴더 전체)는 testdata 위반 예시까지 읽어 실패하므로 `terraform/*.tf`로 실행
- 오류: 첫 정책에서 `db_allowed`가 자기 자신을 불러 OPA가 거부(rego_recursion_error) → 목록 검사 규칙을 따로 나눠 해결
- 실행한 검증: conftest(Docker 0.71.1) 실제 설정 3 passed / 위반 예시 3개 모두 exit 1(3·3·2건) / 실제 설정 복사본을 일부러 고치면 ①②③ 각 1건 실패. CI 이미지 그대로 깨끗한 복사본에서 fmt·validate(root, smoke, 레지스트리 provider)·tflint·trivy 모두 exit 0, gitleaks 컨테이너(safe.directory) 전체 이력 no leaks, ruff 통과. PC tflint·validate는 메모리 부족(paging file)으로 실패, pytest는 Docker Desktop 일시정지로 DB를 못 띄워 이번엔 미실행(앱 코드 변경 없음, 같은 날 27 passed) → GitHub Actions 결과로 확인
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-12-13] Phase 9 - 최종 README·리포트·증거 반영, S1 응답 노드 이름 메모
- 맡긴 일: docs/README.new.md로 루트 README.md 교체(README.new.md 삭제), static-analysis.md CI 캡처 TBD 채우기, evidence/·docs/REPORT.md·REPORT.pdf·docs/diagrams/ 커밋, S1 timeline 3개에 NODE_NAME 메모 추가
- AI가 만든 것: README.md(README.new.md 내용 그대로), scenarios/S1/{1210-221527-direct-drop,1210-225034-lb-drop,1212-215059-lb-drop}/timeline.md 맨 아래 메모, 이 항목
- 함께 커밋한 사람 작성분: docs/REPORT.md·REPORT.pdf, docs/diagrams/ 4종, evidence/ 전체, docs/PLAN.md(최종 상태 표, Phase 3~9 체크), docs/SCOPE.md·db-failover.md·measure.md(측정값 위치를 REPORT로 안내), docs/static-analysis.md(CI 캡처 `evidence/03-static/ci-actions-run1.png`, 이미 채워져 있어 그대로 둠)
- 사람 실수: hb-app-2.env NODE_NAME=app-1 (S1 기록의 응답 노드 이름만 영향)
- 실행한 검증: S1 CSV 3개의 served_by에 app-2가 한 번도 없음(app-1·app-3·빈칸만) → 메모와 일치. 중단 시간은 probe의 code·epoch로만 계산(scripts/s1.ps1)하고 대사는 건수 비교라 이름 오류와 무관함을 코드로 확인. gitleaks(스테이징) 결과는 커밋 전 실행. 이미지·PDF 안의 글자는 gitleaks가 검사하지 못함
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

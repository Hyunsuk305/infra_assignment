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

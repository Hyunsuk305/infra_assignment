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

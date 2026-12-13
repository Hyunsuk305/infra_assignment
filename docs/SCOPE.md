# SCOPE.md — 축소 범위 (12/5 결정, PLAN.md보다 우선)

> 남은 기간에 맞춰 작업 범위를 줄였습니다. **이 문서와 PLAN.md가 다르면 이 문서를 따릅니다.**
> 마감: 12/13(일) 23:59. 필수(1단계)를 12/11까지 끝내고, 남는 시간에 2단계를 합니다.
> **12/9 변경: 2단계 1번(db-2 Replica + DB 페일오버)을 필수로 올림.** 아래 표의 VM·DB·측정 줄과 2.1, 3장, 7·8장을 그에 맞춰 고쳤습니다. 절차는 `docs/db-failover.md`.

## 1. 바뀐 점 요약

| 항목 | PLAN.md (원래) | 축소안 (이 문서) |
|---|---|---|
| VM | 5대 (bastion, app×2, db×2) | **5대** (bastion, app-1, app-2, db-1, db-2) — 12/9 db-2 필수로 |
| 진입점 | 처음부터 VIP + keepalived | **처음엔 floating IP를 app-1에 직접 연결** → S1 개선으로 VIP + keepalived 추가 |
| DB | Primary/Replica, 승격 스크립트 | **db-1(Primary) + db-2(스트리밍 복제, 기본 비동기)**, 승격 스크립트 (12/9 필수로) |
| 백업 | pgBackRest + WAL + PITR | **`pg_dump` 5분 주기** (bastion에서 실행, bastion 볼륨에 저장) |
| 모니터링 | Prometheus + Grafana + Alertmanager + egress 감시 | **Prometheus + Grafana** (Alertmanager는 2단계) |
| DevSecOps | Conftest + CI | **CI만** (fmt, validate, tflint, trivy, gitleaks, ruff, pytest). Conftest는 2단계 → 12/12 추가 |
| S1 | DB Primary 장애 | **진입점 장애** (app-1 다운) |
| S4 | 키 유출 + 위조 + egress 비콘 | 키 유출 + 위조 웹훅. **egress 비콘 제외** |
| 측정 | M1~M10 | M1~M10 (12/9: M6 동기/비동기 복제 비교 다시 포함, 보고서 7.4) |
| 시연 영상 | 권장 | 제외 (시간 남으면) |
| 서버 설치 | cloud-init으로 apt 설치 (Docker, PGDG PostgreSQL) | **Docker 공식 저장소만** 사용, 이미지는 PC에서 `docker save` → VM에서 `docker load` (2.4, 12/6 추가) |

앱 코드(Phase 1~2)는 바꾸지 않습니다. `DB_HOSTS=10.10.3.11,10.10.3.12` + `target_session_attrs=read-write`(멀티 호스트 DSN)로 쓰기 가능한 DB에 붙습니다 (12/9 로컬 확인: 승격 뒤 api·worker 모두 코드 수정 없이 새 Primary로 재접속).
(12/9 예외: 백업 계정이 시퀀스를 읽을 수 있게 `app/sql/002_roles.sql`에 `GRANT SELECT ON ALL SEQUENCES ... TO hb_readonly` 한 줄 추가)

## 2. 인프라 (Terraform)

### 2.1 VM
| VM | 역할 | 사양 |
|---|---|---|
| bastion | SSH 관문, Mock PG, k6, Prometheus·Grafana, 백업 저장소(볼륨) | 2 vCPU / 4GB |
| app-1, app-2 (12/12에 app-3 추가) | HAProxy + api + worker (Docker Compose) | 계획 2 vCPU / 2~4GB → 실제 Small (1 vCPU / 2GB) |
| db-1 | PostgreSQL 17 (`postgres:17` 컨테이너, 2.4), 데이터 볼륨. 처음 Primary (10.10.3.11) | 2 vCPU / 4GB |
| db-2 | db-1과 같음. 스트리밍 복제본 (10.10.3.12), 12/9 추가 | 2 vCPU / 4GB |

서브넷 3개(Public / App / DB)와 보안 그룹 원칙은 PLAN.md 3.3을 그대로 따릅니다. DB 5432는 App 서브넷에서만, 백업용으로 bastion에서만 추가 허용합니다. db-1 ↔ db-2 복제용 5432는 서로의 /32만 허용합니다 (규칙당 CIDR 하나, 2.4).

### 2.2 진입점 전환 변수 (S1 전후 비교용)
| 변수 | 값 | 만들어지는 것 |
|---|---|---|
| `entry_mode` | `"direct"` (처음, S1 개선 전) | floating IP → app-1 포트에 직접 연결. keepalived 없음 |
| | `"vip"` (S1 개선 후) | VIP 포트(고정 IP) + floating IP → VIP, app 포트 `allowed_address_pairs = [VIP]`, app 보안 그룹끼리 VRRP(프로토콜 112) 허용 |

- `entry_mode`를 바꾸는 `terraform plan` diff가 S1의 "Terraform 변경 내역" 증거가 됩니다.
- keepalived 설정은 `config/app/keepalived.conf.tmpl` (unicast, `track_script`로 HAProxy 확인, app-1 priority 110 / app-2 100).

#### 실제 구현과 한계: `entry_mode = "lb"` (12/10)
- 실제 Terraform 값은 `"vip"`가 아니라 `"lb"`(CloudStack 가상 라우터 로드 밸런서, `cloudstack_loadbalancer_rule`, round-robin 443)입니다 (Phase 3).
- **출발지가 사라짐**: 가상 라우터 LB가 연결을 대신 맺어 app의 HAProxy에는 모든 요청이 `10.10.2.1`(app 티어 가상 라우터)에서 온 것으로 보입니다. 전환 직후 웹훅이 전부 403(`PR--`)이었고, `config/app/webhook_src.lst`에 `10.10.2.1/32`를 추가했습니다. 그래서 **LB 뒤에서는 HAProxy의 출발지 IP 허용 목록이 사실상 의미가 없습니다** (LB를 지나온 요청은 모두 같은 주소).
- 남는 보호 장치:
  | 층 | 내용 | 상태 |
  |---|---|---|
  | Network ACL (app 티어 443) | `admin_cidrs`, `webhook_source_cidrs`만 허용. 가상 라우터가 LB로 넘기기 전에 원래 출발지로 검사하는 것으로 추정 | 추정, 미확인 |
  | LB 규칙 `cidrlist` | provider 0.7.0에 있음 (`Optional`, `ForceNew` = 바꾸면 LB를 지우고 다시 만듦). 지금은 비어 있음 | 12/11: `entry_lb_restrict_source = true`로 `cidrlist = webhook_source_cidrs` (S4 대응 ③, docs/s4.md 2장). 가상 라우터가 실제로 막는지는 S4에서 실측 |
  | 앱 | HMAC 서명 + 타임스탬프 ±300초 + event_id 중복 차단, 관리자 API 키 | 동작 |
- 관리자 화면 (12/10 결정): `admin_src.lst`에 LB 주소를 넣지 않고 bastion `10.10.1.10/32`를 추가. lb 모드에서는 `ssh -N -L 9443:10.10.2.11:443 hb-bastion`으로 LB를 거치지 않고 app에 직접 접속 → 관리자 경로의 출발지 제한(SSH 키 + IP)이 유지됨. 대가: app-1이 죽으면 터널 주소를 app-2(10.10.2.12)로 바꿔야 함
- 원래 출발지를 HAProxy까지 넘기는 방법(PROXY protocol, X-Forwarded-For)은 가상 라우터 LB 설정에 없어 쓸 수 없습니다 (provider 인자는 `algorithm`, 포트, `protocol`, `cidrlist`, `member_ids`, `certificate_id`뿐).
- provider 0.7.0 버그: LB 규칙 Read가 자동 확장 그룹 조회(`listAutoScaleVmGroups`) 실패 시 nil을 읽어 panic → apply 중 LB는 만들어졌지만 state에 없음. 대응: v0.7.0에 nil 확인 두 줄을 패치해 PC에서 빌드하고(dev_overrides) LB를 import (docs/provider-patch.md, 12/10 승인).

### 2.3 확장 증거
`app_count`(기본 2)를 3으로 바꾼 `terraform plan` 결과를 캡처합니다(② 부하 분산·확장). apply까지는 하지 않아도 됩니다.

### 2.4 학교 클라우드 네트워크 제약: 방화벽 허용 목록, MTU 1450 (12/6 확인)

#### 방화벽 허용 목록
VM에서 밖으로 나가는 통신은 학교 방화벽이 **허용 목록 방식**으로 막습니다. VPC의 Network ACL(`bootstrap_egress_open = true`)을 열어도 아래 "막힘"은 쓸 수 없습니다.

| 구분 | 대상 |
|---|---|
| 열림 | `https://download.docker.com`, `https://get.docker.com` |
| 막힘 | Ubuntu 미러 전부 (HTTP는 403), Docker Hub(`registry-1.docker.io`), GitHub, `apt.postgresql.org`, PyPI |

결정:
| 항목 | 방법 |
|---|---|
| Docker 설치 | cloud-init에서 Docker 공식 apt 저장소만 사용 (`docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-compose-plugin`). `apt-get`은 `-o Dir::Etc::sourcelist=sources.list.d/docker.list -o Dir::Etc::sourceparts=-`로 `docker.list`만 읽음. `get.docker.com` 스크립트는 Ubuntu 저장소도 업데이트하므로 쓰지 않음 |
| PostgreSQL 17 | 패키지(PGDG) 대신 `postgres:17` 컨테이너로 db-1에서 실행 |
| 이미지 | PC에서 build/pull → `docker save` → bastion 경유 `scp` → VM에서 `docker load` (`scripts/load-images.ps1`). 앱 이미지는 VM에서 pip을 못 쓰므로 PC에서 빌드 |
| 그 외 Ubuntu 패키지 | 설치하지 않음. 필요한 도구(pg_dump, k6 등)는 컨테이너로 실행 |

리포트에는 "제약: 외부 허용 목록 → 대응: 이미지 오프라인 반입"으로 적고, 상용화 시 사내 레지스트리·apt 미러(프록시)를 두는 방안을 대안으로 비교합니다.

#### VM 사이 경로 MTU 1450 (PMTUD 블랙홀)
| 항목 | 내용 |
|---|---|
| 증상 | bastion → app-1 SSH가 KEXINIT 직후 끊김. `KexAlgorithms=curve25519-sha256`(키 교환 패킷이 작음)이면 접속됨 |
| 확인 | VPC 내부 ICMP 허용 후 `ping -M do`: 1450바이트(-s 1422) 성공, 1500바이트(-s 1472) 응답 없이 100% 손실 → 경로 MTU 1450, "Fragmentation Needed"도 오지 않음(블랙홀) |
| 원인(추정) | VM 사이 통신이 터널(VXLAN 등)로 포장되어 약 50바이트가 줄어드는데, VM NIC는 1500으로 설정됨 |
| 결정 | cloud-init `bootcmd`로 부팅할 때마다 NIC MTU 1450. Docker는 `/etc/docker/daemon.json`의 `"mtu": 1450`(docker0)과 `default-network-opts`(compose bridge 네트워크)로 1450 |
| ACL | 진단용으로 VPC 내부(10.10.0.0/16) ICMP를 모든 티어 ingress에 허용 (`acl.tf` rule 400) |
| 첫 부팅 (12/9) | 새 VM은 NIC MTU 1500으로 부팅해 user-data(2.3KB)를 받지 못함 → user-data를 **주석 제거 + gzip(771B)** 으로 줄여 패킷 하나에 들어가게 함 (`compute.tf`, 1000B 상한 검사). 티어 MTU 지정은 provider 0.7.0에 인자가 없어 쓰지 않음. 절차·수동 대처: `docs/vm-mtu.md` |

리포트 "트러블슈팅"에 증상 → 가설 → 확인(ping 크기 비교) → 조치 순서로 적습니다.

#### Network ACL 기본 동작
- CloudStack VPC Network ACL은 **규칙에 걸리지 않은 egress를 기본으로 허용**합니다 (bootstrap 허용 규칙을 지워도 app VM에서 `download.docker.com`이 200으로 나감, 12/6 확인). 그래서 티어마다 맨 끝에 `deny 0.0.0.0/0 all` 규칙을 둡니다 (egress 900, ingress 910, `acl.tf`).
- CloudStack ACL은 **규칙 하나에 CIDR을 여러 개 넣으면 일부가 적용되지 않습니다** (app 443 규칙에 `10.10.1.0/24,10.0.0.10/32`를 묶었더니 PC는 되고 bastion은 SYN이 app-1에 도착하지 않음, 12/7 확인). → **규칙당 CIDR 하나**로 씁니다 (app 443: 10번 admin, 15번 webhook). `admin_cidrs`·`webhook_source_cidrs`에 값을 2개 이상 넣을 때도 규칙을 나눠야 합니다.

### 2.5 VM 배포 결정 (12/7, Phase 4)
| 항목 | 결정 | 이유 |
|---|---|---|
| TLS 인증서 | **PC에서 생성** (`scripts/deploy.ps1`이 openssl로 자체 서명, SAN = 진입점 공인 IP, 30일). 인증서+개인키는 `.deploy/tls/`(커밋 금지) → app-1·app-2에는 pem, bastion에는 인증서만 | ① app-1·app-2가 **같은 인증서**를 써야 진입점이 옮겨 가도(S1) 클라이언트 쪽 신뢰가 유지됨. VM마다 따로 만들면 서로 다른 인증서가 됨 ② Mock PG(bastion)가 그 인증서를 **신뢰 목록(`SSL_CERT_FILE`)** 에 넣어야 하므로, 인증서 원본이 한곳에 있어야 함 ③ VM에는 외부 인터넷이 없어 공인 인증서(ACME)를 받을 수 없음. PLAN.md 7장의 "개인키는 VM에서 생성"과 다르며 12/7 승인됨 |
| bastion 화면 포트 | Mock PG 8080, Grafana 3000, Prometheus 9090은 VM의 `127.0.0.1`에 바인딩, PC에서 **SSH 터널**로 접속 (README "VM 화면 접속"). **12/9 수정: Mock PG 8080은 `10.10.1.10`에도 바인딩**하고 ACL로 app 티어(10.10.2.0/24)만 허용 — app이 대사·`VERIFY_WITH_PG`에 Mock PG API를 쓰기 때문 (공인 IP 포트 포워딩 없음) | 포트 포워딩·ACL을 새로 열지 않아 외부 노출 면을 줄임. 접속 인증은 SSH 키로 대신함. 그래서 Terraform의 bastion 포트 포워딩과 ACL은 **22번만** 남김 (3000·8080 제거, PLAN.md 3.3의 "VPN → bastion 22, 3000, 8080"을 대신함) |
| 이미지 | 태그 고정(THIRD_PARTY.md "컨테이너 이미지"), compose는 `pull_policy: never`, VM에서 빌드하지 않음 | 2.4 방화벽 허용 목록 |
| 시크릿 | PC의 `.deploy/hb-<호스트>.env` → VM `/srv/hookbook/.env`(600) | 저장소에는 `.env.example`만 |

## 3. 백업·복구
| 항목 | 내용 |
|---|---|
| 방법 | bastion의 systemd timer(`hb-backup.timer`, 5분마다)가 `postgres:17.12` 컨테이너로 `pg_dump -Fc` → `/srv/backup/pg`, 최근 24개 보존(`BACKUP_KEEP`) |
| 대상 | `10.10.3.11,10.10.3.12` + `target_session_attrs=read-write` → 그때의 Primary에서 덤프 (페일오버 뒤에도 그대로) |
| 계정 | `hb_readonly` (비밀번호는 bastion `.env`의 `BACKUP_DB_PASSWORD`, 커밋 금지) |
| 행 수 기록 | 덤프와 같은 스냅숏(`pg_export_snapshot` → `pg_dump --snapshot`)에서 테이블별 행 수를 `.counts`로 저장 |
| 복구 시험 | `restore.sh`: 임시 컨테이너 DB에 `pg_restore` → `.counts`와 행 수 비교 → 단계별 시간 출력. "원본(지금)" 열과의 차이 = 그 백업으로 복구하면 잃는 행 수 |
| 스크립트 | `config/backup/backup.sh`, `config/backup/restore.sh`, `lib.sh`, `hb-backup.service`, `hb-backup.timer` |

## 4. 모니터링
- bastion: Prometheus + Grafana (Docker Compose)
- 수집: node_exporter(전 VM), 앱 `/metrics`(api 8000, worker 8001), HAProxy 지표(8405)
- Grafana 대시보드: 수신 RPS, p95, 에러율, 노드별 수신, 처리 지연, CPU·메모리 → SLO 패널 포함

## 5. 시나리오

### S1 진입점 장애 — 새벽에 app-1이 멈춘다
| 항목 | 내용 |
|---|---|
| 상황 | 30 RPS로 웹훅이 들어오는 중 app-1 VM 정지 |
| 대응 목표 | 1분 안에 수신 재개 (2026-12-12 확정, lb 구성 측정 중단 4.0초), 유실 0건 확인 (2026-12-12 재측정, Mock PG 360건 대사, 중단 6.0초) |
| 개선 전 (`entry_mode="direct"`) | floating IP가 app-1에 직접 붙어 있어서 서비스 전체 중단 → 사람이 Terraform으로 floating IP를 app-2로 옮김 (수동 RTO 측정). Mock PG 재시도로 유실은 0 기대 |
| 개선 (`entry_mode="vip"`) | Terraform으로 VIP 포트·VRRP 규칙 추가 + keepalived 설치 |
| 개선 후 | 같은 장애 → VIP가 app-2로 자동 이동 (자동 RTO 측정) |
| 수치 | 중단 시간(수동 vs 자동), Mock PG 재시도 건수, 최종 유실·중복 |
| 기록 | `scenarios/S1/` 타임라인, 포스트모템, plan diff |

7.3 App 페일오버 측정(M4)은 S1 개선 후 결과로 함께 씁니다.

### S4 보안 사고 — 웹훅 키 유출
| 항목 | 내용 |
|---|---|
| 상황 | `DUMMY-LEAK-` 웹훅 키가 커밋됨(**로컬 연습 저장소에서만** 재현) → 그 키로 서명한 위조 웹훅이 서명 검증을 통과 |
| 개선 전 | 키 1개, `VERIFY_WITH_PG=false`, 웹훅 출발지 제한 없음 → 위조 결제가 정산에 반영됨 |
| 탐지 | gitleaks, 대사 불일치(Mock PG에 없는 결제) |
| 대응 | 키 교체(k2 추가 → Mock PG 전환 → k1 제거), `VERIFY_WITH_PG=true`, **Terraform으로 443 웹훅 출발지를 bastion 대역만 허용**, 정산 보정 SQL |
| 수치 | 위조 반영 건수(전→후 0), 키 교체 중 정상 웹훅 실패 건수, 탐지 시간 |

## 6. 일정 (Phase 재정의)

| 날짜 | Phase | 할 일 | 완료 조건 |
|---|---|---|---|
| 12/5 (토) | 3-0 | Solid Cloud 확인(PLAN 14장), `terraform/smoke/`로 VM 1대 apply → destroy | 연결 성공 |
| 12/6 (일) | 3 | 전체 Terraform(`entry_mode="direct"`), tflint·trivy **조치 전 캡처 → 조치**, CI. **재생성 예행연습**(배포 전 destroy → apply) | apply 완료 |
| 12/7 (월) | 4 | 배포 스크립트, HAProxy, DB, Prometheus·Grafana, 백업 timer | VM에서 결제 반영 |
| 12/8 (화) | 5·6 | k6 개선 전(sync) → 후(async), 백업 복구 측정, SLO | 7.2, 7.5, 7.6 |
| 12/9 (수) | 7 | S1 (direct → vip) | 8.1, 7.3 |
| 12/10 (목) | 8 | S4 | 8.2 |
| 12/11 (금) | — | 최종 코드로 destroy → apply 재생성(시간 측정, 첫 부팅 MTU 확인은 `docs/vm-mtu.md` "12/11 전체 재생성 때 순서"), `app_count=3` plan, 리포트 1차 | 필수 완료 |
| 12/12 (토) | 2단계 | 아래 7장 순서대로, 되는 만큼 | — |
| 12/13 (일) | 9 | 리포트 마무리, zip + gitleaks, 제출, destroy | 제출 |

## 7. 2단계 (점수 올리기, 이 순서로)
1. ~~db-2 Replica + DB 페일오버~~ → 12/9 필수로 올림 (`docs/db-failover.md`)
2. ~~Conftest 정책 2개~~ → 12/12 3개(SSH 0.0.0.0/0, DB 5432 출발지, VM 태그) + 위반 예시 + CI에 포함 (`docs/static-analysis.md`)
3. **Alertmanager** 알림 규칙 (AppInstanceDown, WebhookErrorRateHigh)
4. 시연 영상

## 8. 리포트 반영
- 3.4 SPOF 표: DB는 "db-2 스트리밍 복제 + 승격 스크립트(사람이 실행)로 보강" (12/9 갱신)
- 3.6 대안 비교: pg_dump vs pgBackRest(PITR), Alertmanager 미사용 이유
- 캡처 목록에서 제외된 것: `09-security/06·07-conftest` (2단계 하면 복구), S4의 egress 관련. (`05-failover/04-db-promote`, `06·07-sync-*`는 12/9 다시 포함)

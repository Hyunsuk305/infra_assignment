# HookBook 결제 웹훅 수신·정산 서버 — 인프라 설계 및 구축 최종 리포트

| 항목 | 내용 |
| --- | --- |
| 과목 | 인프라 설계 및 구축 (2026학년도 2학기) |
| 학번 / 이름 | 32212274 / 송현석 |
| 제출일 | 2026-12-13 |
| 공개 저장소 | https://github.com/Hyunsuk305/infra_assignment |

## 0. 요약

소상공인 쇼핑몰의 결제 웹훅을 받아 정산하는 서버(HookBook)를 학교 Solid Cloud에 Terraform으로 구성했다. 1순위는 가용성, 2순위는 보안이다. 웹훅을 한 건도 잃지 않는 것을 목표로 app 3대, DB Primary·Replica, 진입 LB를 두었고, 장애(S1)와 보안 사고(S4) 두 시나리오를 직접 재현해 고쳤다.

| 지표 | 목표 | 결과 |
| --- | --- | --- |
| 웹훅 수신 p95 (100 RPS) | 300 ms 이하 | 37.6 ms. async 전환 후 150~450 RPS 전체 25.7 ms |
| 처리량 | 150 RPS (에러율 0.1% 이하) | 시험한 최대 450 RPS까지 첫 시도 실패 0 |
| 유실 / 중복 | 0 / 0 | 0 / 0 (DB 페일오버 3,000건, S1 재측정 360건 대사) |
| app 장애 시 수신 중단 | 10초 이하 | 6.0초 (개선 전 94.2초) |
| DB 장애 RTO | 5분 이하 | 7.79초 (쓰기 재개 3.15초) |
| 백업 복구 | RPO·RTO 측정 | RPO 5분(백업 주기), 35만 건 복원 13.49초 |
| destroy 후 재생성 | 재현 가능 | destroy 끝 → apply 끝 3분 23초, 서비스 확인까지 약 42분 |
| 정적 분석 | 발견 항목 조치 | tflint 1건 발견·조치, Trivy 0건, Conftest 정책 3개 통과 |
| 월 비용 (AWS 환산) | 산정 | 약 $208, 가맹점당 약 $0.21 |

## 1. 서비스 소개

### 1.1 고객과 문제

고객은 온라인 쇼핑몰을 운영하는 소상공인(가맹점)이다. 결제가 끝나면 결제대행사(PG)가 가맹점 서버로 웹훅을 보내고, 가맹점은 이 웹훅으로 주문 상태와 정산 금액을 맞춘다. 여기서 세 가지 문제가 생긴다.

| 문제 | 내용 |
| --- | --- |
| 유실 | 서버 장애, 배포 중 재시작, DB 장애로 웹훅을 못 받고 PG 재시도까지 끝나면 그 결제는 정산에서 빠진다 |
| 중복 | PG는 응답을 못 받으면 다시 보내므로 같은 웹훅이 두 번 오는 것은 정상이다. 두 번 처리하면 이중 정산이 된다 |
| 위조 | 위조 웹훅이 들어오면 결제하지 않은 주문이 결제 완료로 처리된다 |

### 1.2 서비스가 하는 일

가상 쇼핑몰에서 결제하면 Mock PG가 웹훅을 보낸다. 서버는 서명과 시각을 확인해 저장하고 바로 200을 준다. 같은 event_id는 다시 저장하지 않는다. 워커는 Mock PG에 결제를 다시 확인한 뒤 가맹점·날짜별 정산에 더하고, 관리자는 대사 API로 보낸 건수와 저장된 건수를 맞춰 본다.

![가상 쇼핑몰과 Mock PG 콘솔 (단건 결제, 연속 결제, S4 위조 버튼)](../evidence/11-app/04-shop-console.png)

그림 1. 가상 쇼핑몰과 Mock PG 콘솔 (단건 결제, 연속 결제, S4 위조 버튼)

### 1.3 차별점

- PG가 응답을 못 받으면 다시 보낸다는 점을 설계에 그대로 썼다. 수신은 저장만 하고 바로 답하고, 정산은 워커가 따로 한다. 그래서 450 RPS에서도 실패가 없었다(7.2).
- "유실 0, 중복 0"을 대사로 직접 세었다. DB 장애 중 3,000건, app 장애 중 360건을 맞춰 봤다(7.3, 8.1).

### 1.4 범위

웹훅 수신·검증·정산, 대사 API, 관리자 화면, Mock PG와 가상 쇼핑몰을 만들었다. 실제 결제·카드 처리(과제 규칙), 회원가입·OAuth(관리 API 키로 대신), 메시지 브로커(3.6), 쿠버네티스·오토스케일링(기간과 자원 한도)은 뺐다.

## 2. 우선순위와 요구사항

### 2.1 우선순위와 트레이드오프

| 순위 | 항목 | 고른 이유 |
| --- | --- | --- |
| 1 | 가용성 | 서버가 오래 멈추면 PG 재시도가 끝나 웹훅을 잃고, 가맹점이 바로 손해를 본다 |
| 2 | 보안·규제 | 위조 웹훅 한 건이 공짜 출고로 이어진다 |
| 3 | 성능·확장 | 목표 RPS를 만족하는 정도까지만 챙겼다 |
| 4 | 비용 효율 | 학교 자원 한도 안에서 VM 수를 줄였다 |

| 결정 | 얻은 것 | 양보한 것 |
| --- | --- | --- |
| 수신과 정산 처리를 분리 | 수신 지연이 짧아지고, DB가 잠깐 멈춰도 PG 재시도로 유실을 막는다 | 정산 반영이 조금 늦어진다 (측정 최대 37 ms) |
| DB 비동기 복제 | 쓰기 지연이 낮고, Replica가 죽어도 서비스는 계속된다 | RPO가 0이 아니다 (7.4) |
| bastion에 여러 역할 | VM 한 대를 아꼈다 | bastion이 관리 경로의 단일 장애점이 된다 (3.4) |
| 오토스케일링 없음 | 구성이 단순하고 기간 안에 끝낼 수 있다 | 요청이 급증하면 사람이 `app_count`를 바꿔야 한다 |

### 2.2 규모 가정과 산정 근거

실제 서비스 데이터가 없어서 규모는 가정했고, 가정마다 근거를 적었다.

| 항목 | 값 | 근거 |
| --- | --- | --- |
| 가맹점 수 | 1,000곳 | 서비스를 처음 열 때의 규모로 가정 |
| 가맹점당 하루 결제 | 평균 300건 | 작은 쇼핑몰의 하루 주문에 취소 웹훅까지 넉넉히 더한 값 |
| 하루 웹훅 | 300,000건 | 1,000 × 300 |
| 평균 RPS | 약 3.5 | 300,000 ÷ 86,400초 |
| 피크 시간 RPS | 약 12.5 | 20~22시(7,200초)에 하루의 30%가 몰린다고 봄: 90,000 ÷ 7,200 |
| 타임세일 순간 RPS | 약 100 | 피크의 8배. 세일이 열리자마자 몇 분간 주문이 몰리는 경우 |
| 설계 목표 | 100 RPS 지속, 150 RPS 순간 | 재시도 여유로 1.5배 |
| 데이터량 | 하루 약 300MB, 30일 약 9GB | 이벤트 원문과 인덱스를 합쳐 건당 약 1KB로 봄 (12/10 부하 시험 뒤 356,593건의 압축 덤프가 13MB였다) |
| 보존 | 처리 완료 원문 30일, 정산은 계속 보관 | DB 디스크 크기 산정용 |

### 2.3 기능 요구사항

| ID | 요구사항 | 구현 위치 |
| --- | --- | --- |
| F1 | 서명된 웹훅만 받는다 (HMAC-SHA256, 시각 ±300초) | `app/hookbook/signature.py`, `webhook.py` |
| F2 | 같은 event_id는 한 번만 저장·정산한다 | `app/sql/001_init.sql` UNIQUE, `ON CONFLICT DO NOTHING` |
| F3 | 수신은 바로 200, 정산은 워커가 처리한다 | `worker.py`, `processing.py` |
| F4 | 가맹점·날짜별 정산을 조회한다 | `admin.py` |
| F5 | Mock PG 발송 기록과 DB를 대사한다 | `admin.py` `/api/admin/reconcile` |
| F6 | 관리자 접근을 기록한다 | `admin_audit_log` 테이블 |

### 2.4 비기능 요구사항 (SLI·SLO)

| SLI | SLO | 측정 방법 |
| --- | --- | --- |
| 웹훅 수신 성공률 | 99.9% (30일 기준 약 43분 중단 허용) | Prometheus `hb_webhook_requests_total`. 성공률 = 2xx ÷ (2xx + 5xx). 4xx(서명 오류 등)는 보낸 쪽 문제라 빼고 보안 알림으로 따로 본다 |
| 수신 지연 p95 | 300 ms 이하 (100 RPS) | k6, `hb_webhook_latency_seconds` |
| 유실 / 중복 | 0 / 0 | 대사 API |
| 처리 지연 p95 | 5초 이하 | `hb_processing_lag_seconds` |
| app 장애 시 수신 중단 | 10초 이하 | k6 probe 실패 구간 |
| DB 장애 RTO / RPO | 5분 이하 / 비동기 1분 이하 | 페일오버 시험 (7.3, 7.4) |

성공률에서 4xx를 뺀 것은 S4를 하면서 바꿨다(8.2).

### 2.5 보안 요구사항

| 고객 쪽 요구 | 보안 요구사항 | 대응 |
| --- | --- | --- |
| 결제 데이터 위변조 방지 | 서명 검증, 재전송 차단, PG 재확인 | 6.2, 8.2 |
| 내부자 오남용 방지 | 관리 경로 분리, 접근 기록, DB 계정 분리 | 6.1 |
| 시크릿 유출 대응 | 무중단 키 교체, 시크릿 스캔 | 6.6, 8.2 |

## 3. 아키텍처 설계

### 3.1 전체 구성도

![전체 구성도 · 티어 3개, VM 6대, 진입 LB](diagrams/architecture.png)

전체 구성도 · 티어 3개, VM 6대, 진입 LB

웹훅은 Mock PG → 진입 LB → app 3대 → DB 한 방향으로만 흐르고, 관리 경로는 bastion을 거친다. 모니터링 수집 경로는 그림에서 뺐다.

### 3.2 구성 요소와 역할

플랫폼은 학교 Solid Cloud(Apache CloudStack, zone DKU)이고 모든 자원을 Terraform으로 만들었다.

| VM | 역할 | 사양 | 추가 디스크 | 티어 |
| --- | --- | --- | --- | --- |
| bastion | SSH 관문, Mock PG, k6, Prometheus·Grafana, 백업 저장 | Medium (2 vCPU, 4GB) | 백업용 5GB | public 10.10.1.0/24 |
| app-1~3 | HAProxy, api, worker (Docker Compose) | Small (1 vCPU, 2GB) | - | app 10.10.2.0/24 |
| db-1, db-2 | PostgreSQL 17 Primary와 비동기 Replica | Medium (2 vCPU, 4GB) | 데이터용 20GB씩 | db 10.10.3.0/24 |

6대가 vCPU 9개, 메모리 18GB를 쓴다(할당량 vCPU 16, 메모리 32GiB).

![계정 할당량 (VM 4대 운영 중). db-2와 app-3을 더해도 한도 안](../evidence/02-terraform/00-quota.png)

그림 2. 계정 할당량 (VM 4대 운영 중). db-2와 app-3을 더해도 한도 안

### 3.3 네트워크와 접근 경로 분리

VPC 하나(10.10.0.0/16)를 티어 세 개로 나누고, 티어마다 Network ACL로 필요한 포트만 열었다. 목록 맨 끝에는 ingress·egress 모두 deny를 두었다(6.3). 규칙 전체는 `terraform/acl.tf`에 있다.

| 경로 | 허용 범위 | 구현 |
| --- | --- | --- |
| 관리 SSH | VPN 게이트웨이 주소 하나 | bastion 공인 IP 포트 포워딩 + public ACL |
| app·db SSH | bastion을 거칠 때만 | ProxyJump (`terraform output ssh_config`) |
| Grafana·Prometheus·쇼핑몰 | SSH 터널 | bastion의 127.0.0.1에만 열고 PC에서 `ssh -L`로 접속 |
| 관리자 화면 | SSH 터널 | bastion을 거쳐 app의 443으로 `ssh -L` |
| 웹훅 | 진입점 공인 IP 443, 출발지는 bastion 티어만 | 가상 라우터 LB 규칙 `cidrlist` (8.2) |
| DB | app 티어, bastion(백업), DB끼리(복제) | db ACL, Conftest 정책으로 검사 (6.4) |
| 외부로 나가는 통신 | Docker 설치 중에만 | `bootstrap_egress_open` 변수 |

학교 환경이 예상과 달라 바꾼 것들이 있다.

| 문제 | 조치 |
| --- | --- |
| VPN 사용자의 출발지가 게이트웨이 주소 하나로 보임 | SSH는 그 주소 /32만 허용하고 실제 보호는 키 인증이 맡음 |
| 학교 방화벽이 Docker 저장소만 허용 | 모든 서비스를 컨테이너로, 이미지는 PC에서 `docker save` → `scp`로 반입 |
| 1500바이트 패킷이 소리 없이 버려짐 | cloud-init으로 MTU 1450 고정 |
| CIDR 두 개를 묶은 ACL 규칙이 한쪽만 적용됨 (tcpdump로 확인) | 규칙 하나에 CIDR 하나만 씀 |

![수정 전: bastion → app-1 443 연결 시간 초과, tcpdump 0 packets](../evidence/02-terraform/11-acl-multicidr-1.png)

그림 3. 수정 전: bastion → app-1 443 연결 시간 초과, tcpdump 0 packets

![규칙을 CIDR별로 나눈 뒤: 연결 성공, 진입점 공인 IP 403(허용 목록 밖의 정상 차단)](../evidence/02-terraform/11-acl-multicidr-2.png)

그림 4. 규칙을 CIDR별로 나눈 뒤: 연결 성공, 진입점 공인 IP 403(허용 목록 밖의 정상 차단)

### 3.4 이중화와 단일 장애점(SPOF)

| 구성 요소 | 멈추면 | 대응 | 검증 |
| --- | --- | --- | --- |
| 진입점 | 처음 구성에서는 app-1이 멈추면 전체 중단 | 가상 라우터 LB로 app 3대에 분산 | 8.1 (94.2초 → 6.0초) |
| api·worker | 다른 app이 처리 | 3대, 상태를 갖지 않음, 큐는 `FOR UPDATE SKIP LOCKED`로 나눠 가짐 | 8.1 |
| 웹훅 전달 | PG가 재시도 | Mock PG 재시도 1, 2, 4, 8, 16, 32초 뒤 60초 간격, 최대 20회 | 7.3, 8.1 |
| DB Primary | 쓰기 중단, 웹훅은 재시도로 대기 | Replica 승격(`failover.sh`), 앱은 다중 호스트 연결로 새 Primary를 찾음, 5분 백업 | 7.3, 7.5 |
| VPC 가상 라우터 | 티어 간 통신과 진입점 중단 | 남겨 둠. 학교 플랫폼이 관리해 직접 이중화할 수 없음 | - |
| bastion | 관리·모니터링·백업만 멈춤, 서비스 영향 없음 | 남겨 둠. 서비스 경로가 아니다 | - |

### 3.5 부하 분산·확장·캐시

부하 분산은 두 단계다. 가상 라우터 LB가 app VM 3대로 roundrobin 분산하고, 각 VM의 HAProxy가 TLS를 풀어 api로 넘긴다. HAProxy는 2초마다 `/readyz`를 보고 두 번 실패하면 그 서버를 뺀다(`inter 2s fall 2 rise 2`). 가상 라우터 LB에는 provider가 지원하지 않아 헬스 체크가 없다(8.1).

확장은 `app_count` 변수 하나로 한다. 2대에서 3대로 늘릴 때 plan에는 VM 1대 추가와 LB 멤버 변경만 나왔고, HAProxy 서버 목록과 수집 대상은 배포 스크립트가 맞춰 만든다.

캐시는 쓰지 않았다. 웹훅은 모두 쓰기라 캐시할 읽기가 거의 없고, 부하 시험에서도 병목은 읽기가 아니라 정산 행 잠금이었다(7.2). 정산 조회는 관리자만 쓴다.

### 3.6 대안 비교와 트레이드오프

| 결정 | 고른 것 | 대안 | 이유와 양보한 점 |
| --- | --- | --- | --- |
| 네트워크 분리 | VPC + 티어 3개 + Network ACL | 네트워크 하나 + 호스트 방화벽 | 티어 단위 접근을 Terraform으로 관리. 대신 가상 라우터라는 SPOF가 생김 |
| 진입점 이중화 | 가상 라우터 LB 규칙 | HAProxy 2대 + keepalived | Terraform 자원 하나로 됨. 헬스 체크가 없어 app 장애 때 몇 초 실패 |
| 메시지 처리 | PostgreSQL 큐 (`SKIP LOCKED`) | RabbitMQ, Kafka | 구성 요소가 하나 줄고 DB가 큐도 보관. 처리량 상한이 DB에 묶임 |
| DB 가용성 | Primary + 비동기 Replica + 5분 백업 | 동기 복제, Patroni 자동 페일오버 | 복제본이 한 대라 동기는 복제본 장애 때 쓰기가 멈춤(7.4). 페일오버는 사람이 스크립트로 |
| 백업 | `pg_dump` 주기 백업 | pgBackRest + WAL 보관 | 구성이 단순. 특정 시점 복구는 못 함 |
| 배포 | 이미지를 `docker save`로 전달 | 컨테이너 레지스트리 | VM의 외부 통신을 닫아 두기 위해 |
| 알림 | Prometheus 알림 규칙 10개 | Alertmanager로 메신저 전송 | 기간 문제. 사람이 화면을 봐야 안다 |

### 3.7 설계와 구현의 일치

| 설계 요소 | 코드·설정 위치 | 확인한 곳 |
| --- | --- | --- |
| VPC와 티어 3개 | `terraform/network.tf` | 5.4 재생성 |
| 티어별 접근 제한 | `terraform/acl.tf` | 3.3, 6.3 |
| 진입 LB와 출발지 제한 | `terraform/entry.tf` | 8.1, 8.2 |
| VM 6대 | `terraform/compute.tf` (`app_count`) | 5.4 |
| DB 데이터·백업 디스크 | `terraform/storage.tf` | 7.5 |
| HAProxy 분산·헬스 체크·허용 목록 | `config/app/haproxy.cfg`, `webhook_src.lst` | 8.1 |
| DB 복제·승격 | `config/db/init-standby.sh`, `failover.sh`, `sync-mode.sh` | 7.3, 7.4 |
| 서명 검증·중복 제거 | `app/hookbook/signature.py`, `webhook.py` | 6.2, 8.2 |
| 알림 규칙 | `config/monitoring/rules/slo.yml` | 7.6, 8장 |

## 4. 워크플로우

### 4.1 요청 처리 흐름

![요청 처리 흐름 · 수신과 정산 분리, 실패 시 재시도](diagrams/request-flow.png)

요청 처리 흐름 · 수신과 정산 분리, 실패 시 재시도

1. Mock PG가 본문에 서명(HMAC-SHA256)과 보낸 시각을 붙여 진입점 443으로 보낸다.
2. 가상 라우터 LB가 app 하나로 보내고, 그 app의 HAProxy가 TLS를 풀어 api로 넘긴다.
3. api는 서명과 시각(±300초)을 확인하고 `payment_events`에 저장한 뒤 200을 돌려준다. 같은 event_id는 저장하지 않는다.
4. 워커가 `FOR UPDATE SKIP LOCKED`로 이벤트를 꺼내 Mock PG에 결제를 다시 확인한다. 맞으면 정산에 더해 processed, 없는 결제면 rejected로 남긴다.
5. 어느 단계에서든 2xx를 못 받으면 Mock PG가 같은 event_id로 다시 보낸다(최대 20회).

### 4.2 배포 흐름

![배포 흐름 · 8단계](diagrams/deploy-flow.png)

배포 흐름 · 8단계

VM이 메타데이터를 못 받으면 `-replace`로 그 VM만 다시 만든다(5.4). 외부 출구는 Docker 설치에만 열고 배포 전에 닫는다. 정적 분석과 정책 검사는 CI가, plan·apply는 사람이 VPN에 연결한 PC에서 한다.

### 4.3 시나리오 대응 흐름

![시나리오 대응 흐름 · 5단계와 재시험](diagrams/incident-flow.png)

시나리오 대응 흐름 · 5단계와 재시험

두 시나리오 모두 대사로 유실·중복 0을 확인한 뒤 끝냈고, 고친 뒤에는 같은 장애를 다시 넣어 전후를 비교했다.

## 5. 구축과 재현성 (Terraform)

### 5.1 Terraform 구성

| 파일 | 내용 |
| --- | --- |
| `versions.tf`, `main.tf` | provider `cloudstack/cloudstack` 0.7.0, 인증은 환경 변수 |
| `network.tf` | VPC, 티어 3개 |
| `acl.tf` | 티어별 Network ACL과 규칙, 맨 끝 deny |
| `entry.tf` | 공인 IP 2개, 진입점(`entry_mode`: `direct` 또는 `lb`), bastion 포트 포워딩 |
| `compute.tf` | SSH 키페어, VM 6대 (`app_count`) |
| `storage.tf` | 데이터 디스크 3개 (bastion 백업, db-1·db-2 데이터) |
| `cloud-init/*.tftpl` | Docker 설치(Docker 저장소만 사용), MTU 1450 고정 |
| `variables.tf` | 변수와 검증 (`CHANGE_ME`, `0.0.0.0/0` 금지, 공개키만 받음) |
| `outputs.tf` | 공인 IP, 내부 IP, `ssh_config` |
| `terraform.tfvars.example` | 예시 값만 (실제 tfvars·tfstate는 커밋하지 않음) |
| `policy/` | Conftest 정책과 위반 예시 (6.4) |

생성되는 자원은 24개다(`terraform state list`). fmt는 커밋할 때 pre-commit이, fmt·validate는 push할 때 CI가 확인한다.

### 5.2 변수 분리와 시크릿

- 실제 값은 `terraform.tfvars`에 두고 커밋하지 않는다. 저장소에는 `terraform.tfvars.example`만 있다.
- 클라우드 API 키는 저장소 밖 PC의 환경 변수 파일에서 불러온다.
- state 파일은 PC에만 두고 커밋·제출하지 않는다.

![git check-ignore로 .env, terraform.tfvars, clouds.yaml이 커밋 대상에서 빠지는 것 확인](../evidence/09-security/00-gitignore-check.png)

그림 5. `git check-ignore`로 .env, terraform.tfvars, clouds.yaml이 커밋 대상에서 빠지는 것 확인

### 5.3 배포 절차

| 단계 | 명령 (PowerShell, VPN 연결 후) |
| --- | --- |
| 0 | `terraform.tfvars.example`과 각 `.env.example`을 복사해 값 입력, 클라우드 API 키 환경 변수, `.\scripts\build-provider.ps1` 후 `TF_CLI_CONFIG_FILE` 설정 |
| 1 | `terraform -chdir=terraform plan -out tf.plan`으로 바뀌는 것 확인 |
| 2 | `terraform -chdir=terraform apply tf.plan` |
| 3 | VM 6대 cloud-init, MTU, Docker 확인 |
| 4 | `bootstrap_egress_open = false`로 바꿔 다시 plan → apply |
| 5 | `.\scripts\load-images.ps1` → `.\scripts\deploy.ps1 -PrimaryDb 10.10.3.11` |
| 6 | `/readyz`, 결제 1건, Prometheus Targets 확인. 정리는 `terraform -chdir=terraform destroy` |

![외부 출구를 닫는 plan: 0 to add, 3 to change, 0 to destroy](../evidence/02-terraform/03-plan.png)

그림 6. 외부 출구를 닫는 plan: 0 to add, 3 to change, 0 to destroy

![레지스트리 없이 PC → VM으로 이미지 반입](../evidence/02-terraform/10-image-load.png)

그림 7. 레지스트리 없이 PC → VM으로 이미지 반입

### 5.4 destroy 후 재생성

12/12에 전체를 지우고 다시 만들면서 app을 3대로 늘렸다.

| 단계 | 시각 | 결과 |
| --- | --- | --- |
| `terraform destroy` 완료 | 20:21:56 | 자원 23개 삭제 |
| `terraform apply` 완료 | 20:25:19 | 자원 24개 생성, 공인 IP 그대로 |
| VM 다시 만들기 (`-replace`) | 20:42~20:49 | 메타데이터 문제 (아래) |
| 배포·확인 | 약 21:02~21:03 | cloud-init·MTU·Docker 6대 정상, db-2 streaming, `/readyz` 3대 200 |
| 정상 결제 확인 (k6 5 RPS × 20초) | 21:04 | 99건, 실패 0, 모두 processed |
| 모니터링·백업·마지막 plan | 21:05~21:10 | 수집 대상 18개 UP, 알림 10개 Inactive, 백업 생성, plan `No changes` |

destroy 완료부터 서비스 확인까지 약 42분이었고, 대부분은 메타데이터 문제를 푸는 시간이었다. apply 직후 콘솔에 `ubuntu login:`이 떠서 VM이 호스트 이름과 SSH 키를 받지 못한 것을 알았다. 새 가상 라우터가 준비되기 전에 VM이 부팅한 것으로 보고, 재부팅으로 안 풀려 `-replace`로 다시 만들었다(`docs/rebuild.md`).

![destroy 완료, apply 완료, 마지막 plan No changes (12/12 재생성)](../evidence/02-terraform/14-rebuild-destroy-apply.png)

그림 8. destroy 완료, apply 완료, 마지막 plan No changes (12/12 재생성)

### 5.5 Terraform으로 만들지 않은 것

| 대상 | 방법 | 이유 |
| --- | --- | --- |
| 앱 컨테이너 배포 | `scripts/load-images.ps1`, `scripts/deploy.ps1` | 인프라 자원이 아니라 애플리케이션 배포 |
| PostgreSQL 복제·승격·백업 | `config/db/*.sh`, `config/backup/` | 서버 안의 설정 |
| 모니터링 스택 | `config/monitoring/` | 서버 안의 설정 |
| LB 헬스 체크 | 만들지 못했고 각 app의 HAProxy 헬스 체크로 보완 | provider가 가상 라우터 LB의 헬스 체크를 지원하지 않음 |
| provider 버그 우회 | `terraform/provider-patch/`, `scripts/build-provider.ps1` | LB 규칙을 읽을 때 provider가 nil 참조로 멈췄다(12/10). 2줄을 고쳐 PC에서 빌드했다. LB 자원 자체는 Terraform으로 만든다 |

### 5.6 서비스 동작 확인

쇼핑몰에서 결제하면 관리자 화면에서 processed가 되는 것을 확인했다. 아래 연속 결제 5건은 ACL 문제로 재시도 중이다가 ACL을 고친 뒤 자동 전달됐고, 최종 실패 1건은 고치기 전에 재시도를 다 쓴 건이다.

![쇼핑몰 발송 현황 (VM 환경)](../evidence/02-terraform/09-service-working-1.png)

그림 9. 쇼핑몰 발송 현황 (VM 환경)

![관리자 화면: 결제가 processed로 반영됨](../evidence/02-terraform/09-service-working-2.png)

그림 10. 관리자 화면: 결제가 processed로 반영됨

![Prometheus 수집 대상 모두 UP](../evidence/11-app/06-prometheus-targets-2.png)

그림 11. Prometheus 수집 대상 모두 UP

![pytest 전부 통과](../evidence/11-app/01-pytest.png)

그림 12. pytest 전부 통과

## 6. 보안·DevSecOps

### 6.1 접근 제어·최소 권한·네트워크 분리

네트워크 분리와 접근 경로는 3.3에 있다. DB 계정은 용도별로 나눴다.

| DB 계정 | 권한 | 쓰는 곳 |
| --- | --- | --- |
| `hb_app` | 테이블 읽기·쓰기만 (감사 로그는 추가만) | api, worker |
| `hb_readonly` | 조회만 | 백업, 모니터링 |
| `hb_admin` | 스키마 변경 | 초기화·마이그레이션 |

![DB 역할과 테이블 권한 (\du, \dp)](../evidence/09-security/04-db-roles.png)

그림 13. DB 역할과 테이블 권한 (`\du`, `\dp`)

![관리자 접근 기록 admin_audit_log](../evidence/09-security/05-audit-log.png)

그림 14. 관리자 접근 기록 `admin_audit_log`

### 6.2 애플리케이션 보안

| 위협 | 대응 | 확인 |
| --- | --- | --- |
| 웹훅 위조 | HMAC-SHA256 서명, `compare_digest`로 비교 | 잘못된 서명 401 (아래 그림, 8.2) |
| 재전송 공격 | 시각 ±300초 밖이면 거부 | `test_signature.py` |
| 유출된 키로 만든 위조 | 워커가 PG에 결제를 다시 확인 (`VERIFY_WITH_PG`) | 8.2 |
| 전송 구간 도청 | HAProxy TLS | 진입점은 443만 연다 |
| 관리자 키 추측 | 틀리면 401과 접근 기록 | 아래 그림 |

![위조 웹훅(잘못된 서명) 전송 → 401](../evidence/09-security/03-bad-signature-401-1.png)

그림 15. 위조 웹훅(잘못된 서명) 전송 → 401

![401 카운터가 올라가고 DB에는 저장되지 않음](../evidence/09-security/03-bad-signature-401-2.png)

그림 16. 401 카운터가 올라가고 DB에는 저장되지 않음

![틀린 관리자 키 → 401](../evidence/09-security/03-bad-signature-401-3.png)

그림 17. 틀린 관리자 키 → 401

### 6.3 Terraform 정적 분석과 조치

tflint와 Trivy 첫 실행은 둘 다 0건이었다. Trivy 규칙은 상용 클라우드 위주라 CloudStack 자원을 거의 보지 않아서, tflint preset all을 켜고 변수 검증으로 `0.0.0.0/0`과 `CHANGE_ME`를 막고 Conftest 정책을 따로 썼다(6.4).

| 도구 | 첫 실행 | 조치 후 |
| --- | --- | --- |
| tflint 기본 규칙 | 0건 | - |
| Trivy (`terraform/`, `smoke/`) | 0건 | - |
| tflint preset all | 1건 (`terraform_standard_module_structure`: main.tf 없음, Warning) | 0건. `providers.tf`를 `main.tf`로 이름만 바꿨다 (커밋 67d4312) |

조치하지 않은 경고는 없다(`docs/static-analysis.md`).

![tflint·Trivy 첫 실행과 tflint preset all 조치 전후](../evidence/03-static/static-analysis-tflint-trivy.png)

그림 18. tflint·Trivy 첫 실행과 tflint preset all 조치 전후

정적 분석과 plan으로 못 잡은 문제도 있었다. 외부 출구 규칙을 지운 뒤에도 app-1에서 `curl https://download.docker.com`이 200이었다. 이 CloudStack은 규칙에 안 걸린 egress를 막지 않아서, 티어마다 ACL 맨 끝에 `0.0.0.0/0` deny를 넣었다.

| 확인 | 수정 전 | 수정 후 |
| --- | --- | --- |
| app-1 → 외부 | 200 (나감) | 000 (차단) |
| app-1 → db-1 ping | 성공 | 성공 |
| bastion 경유 db-1 SSH | 성공 | 성공 |

![출구 규칙을 지운 뒤에도 외부로 200](../evidence/09-security/13-egress-open-before-1.png)

그림 19. 출구 규칙을 지운 뒤에도 외부로 200

![deny 규칙 추가 후: 외부 차단, 내부 ping·SSH 정상](../evidence/09-security/14-egress-closed-after-1.png)

그림 20. deny 규칙 추가 후: 외부 차단, 내부 ping·SSH 정상

그 뒤로는 ACL을 바꾸면 curl로 직접 확인했다.

### 6.4 Policy as Code (Conftest)

정책은 `terraform/policy/terraform.rego`에 썼다. HCL을 직접 읽어 VPN이나 클라우드 키 없이도 돈다.

| 정책 | 막는 것 | 위반 예시 (`policy/testdata/`) |
| --- | --- | --- |
| ① SSH | 22번을 0.0.0.0/0에 여는 규칙, 그런 값을 막지 않는 변수 | `ssh-world/` |
| ② DB 5432 | 허용 출발지(app 티어, bastion 백업, DB끼리 복제) 밖에서 5432를 여는 규칙 | `db-external/` |
| ③ 태그 | VM에 project, env, role 태그가 빠짐 | `vm-no-tags/` |

| 대상 (12/12) | 결과 |
| --- | --- |
| 실제 설정 `terraform/*.tf` | 3 passed, 0 failures |
| 위반 예시 3개 | 8 failures, 모두 의도한 규칙에서 걸림 |
| 실제 설정 복사본을 일부러 고침 | 3 failures, ①②③ 각 1건 |

한계는 HCL 식을 글자 그대로 읽어 계산된 값은 못 본다는 점이다. 그러려면 plan JSON을 써야 한다.

### 6.5 파이프라인 (GitHub Actions)

`.github/workflows/ci.yml`이 push와 PR마다 돈다. 시크릿은 쓰지 않는다(`permissions: contents: read`).

| job | 단계 |
| --- | --- |
| terraform | fmt → validate(`init -backend=false`) → tflint(preset all) → Trivy → Conftest(실제 설정은 통과, 위반 예시는 모두 실패해야 통과) |
| python | PostgreSQL 17.12 서비스 컨테이너 → ruff → pytest |
| gitleaks | 전체 커밋 이력 검사 |

첫 실행에서 세 job이 모두 통과했다(40초). 학교 클라우드는 VPN 안에서만 닿아 plan·apply는 CI에서 하지 않는다.

![GitHub Actions 첫 실행: terraform, python, gitleaks 모두 통과](../evidence/03-static/ci-actions-run1.png)

그림 21. GitHub Actions 첫 실행: terraform, python, gitleaks 모두 통과

### 6.6 시크릿 관리

| 시크릿 | 보관 위치 | 저장소 |
| --- | --- | --- |
| DB 비밀번호, 웹훅 키, 관리자 키 | 각 VM의 `.env` (배포 스크립트로 전달) | 제외 (`.env.example`만) |
| 클라우드 API 키 | PC의 환경 변수 파일 (저장소 밖) | 제외 |
| SSH 개인키 | PC | 제외 (공개키만 변수로) |
| TLS 개인키 | VM에서 생성 | 제외 |

커밋 때 pre-commit이, push 때 CI가 gitleaks를 돌린다. S4의 유출 키는 `DUMMY-LEAK-`로 시작하는 가짜 값이다.

![gitleaks: no leaks found](../evidence/09-security/09-gitleaks-pass.png)

그림 22. gitleaks: no leaks found

### 6.7 라이선스

`THIRD_PARTY.md`에 쓴 오픈소스의 이름, 버전, 라이선스, 출처를 정리했다. 조건이 있는 것은 아래와 같다.

| 이름 | 라이선스 | 사용 방식 |
| --- | --- | --- |
| Grafana, k6 | AGPL-3.0 | 수정 없이 도구로만 사용, 배포하지 않음 |
| HAProxy | GPL-2.0 | 수정 없이 사용 |
| psycopg | LGPL-3.0 | 라이브러리로 동적 사용 |
| Terraform | BUSL-1.1 | 수정 없이 사용 |
| CloudStack provider | Apache-2.0 | 2줄 패치. 패치 파일과 고지를 저장소에 남김 |

## 7. 측정 결과

### 7.1 측정 환경

2026-12-09~12-12에 Solid Cloud에서 쟀다. 부하 시험 때는 app 2대(1 vCPU·2GB), DB 2 vCPU·4GB였고 최종 구성은 app 3대다. 부하는 bastion의 k6 1.8.3(constant-arrival-rate)으로 만들었고, 스크립트와 원본은 `tests/k6/`, `evidence/04-load/`에 있다.

### 7.2 부하 테스트와 병목 분석

같은 부하(150 → 450 RPS)에서 수신 p95가 sync 394.6 ms에서 async 25.7 ms로 줄었다. 느려진 원인은 수신 요청이 정산 행을 바로 갱신하면서 생긴 DB 행 잠금 대기였다. 첫 시도 실패는 모든 시험에서 0이었다.

시험은 12/10에 진입점 하나(app-1)로 했다. 기본 시험(sync, 10 → 150 RPS 3분씩)은 55,729건, p95가 단계별 46.3 / 38 / 37.6 / 33.6 ms였다. 스트레스 시험은 150 → 450 RPS를 2분씩 sync와 async로 한 번씩 돌렸다.

| 목표 RPS | sync 달성 | sync p95 (ms) | async 달성 | async p95 (ms) |
| --- | --- | --- | --- | --- |
| 150 | 150 | 1,810.7 | 150 | 22.5 |
| 250 | 249.6 | 72.4 | 249.6 | 20.8 |
| 350 | 349.6 | 97.7 | 349.6 | 23.7 |
| 450 | 447.8 | 771.1 | 449.6 | 110.1 |
| 전체 | 143,632건 | 394.6 | 143,847건 | 25.7 |

| 관찰 | 근거 | 판단 |
| --- | --- | --- |
| sync 스트레스 첫 단계에 p95 약 4초 | Grafana p95와 DB 잠금 대기 패널 | 같은 시각 잠금 대기 21~22개. 같은 정산 행을 요청마다 갱신해 잠금이 몰림 |
| sync 450 RPS에서 CPU app-1 약 80%, app-2 약 75%, db-2 약 55% | Grafana CPU 패널 | app-1은 진입점까지 맡아 더 높음 |
| async 후 잠금 대기 최대 1, 큐 최대 12건, 처리 지연 최대 37 ms | Grafana 큐·처리 지연 패널 | 워커가 순서대로 갱신해 경합이 사라짐 |
| async 450 RPS p95 110.1 ms (순간 약 650 ms) | p95 패널, bastion k6 CPU 약 30% | 남은 병목은 모든 TLS를 받던 app-1 하나라 LB로 바꿈(8.1) |

조치는 `PROCESSING_MODE=async`다. 수신은 저장만 하고 정산은 워커가 한다. 설정 한 줄로 바꿀 수 있게 해 같은 조건으로 비교했고, 대신 처리 지연을 SLI로 따로 본다.

![개선 전(sync) 스트레스 시험 k6 결과](../evidence/04-load/01-before-k6-2.png)

그림 23. 개선 전(sync) 스트레스 시험 k6 결과

![병목 구간 응답 p95 (21:46~21:49)](../evidence/04-load/03-bottleneck-1.png)

그림 24. 병목 구간 응답 p95 (21:46~21:49)

![같은 구간 DB 잠금 대기 세션 21~22개](../evidence/04-load/03-bottleneck-2.png)

그림 25. 같은 구간 DB 잠금 대기 세션 21~22개

![개선 후(async) 같은 조건 k6 결과](../evidence/04-load/04-after-k6-1.png)

그림 26. 개선 후(async) 같은 조건 k6 결과

![개선 후 Grafana (아래쪽 패널)](../evidence/04-load/05-after-grafana-2.png)

그림 27. 개선 후 Grafana (아래쪽 패널)

### 7.3 장애 주입과 페일오버

| 시험 (날짜) | 주입 | 부하 | 중단 시간 | 유실 / 중복 |
| --- | --- | --- | --- | --- |
| DB Primary 장애 (12/9) | db-1 정지 → db-2 승격 (`failover.ps1`) | 30 RPS | 쓰기 재개 3.15초, app `/readyz` 200까지 7.79초 | 0 / 0 (3,000건 대사, 재시도 58건) |
| app 장애, 개선 전 (12/10) | app-1 컨테이너 포트 차단, 진입점 = app-1 | k6 probe | 94.2초 | 대사 안 함 |
| app 장애, 개선 후 (12/10) | 같은 주입, 진입점 = LB | k6 probe | 4.0초 (probe 853건 중 5건 실패) | 대사 안 함 |
| app 장애, 최종 구성 (12/12) | 같은 주입, app 3대 | Mock PG 360건 + k6 | 6.0초 | 0 / 0 (Mock PG 360건 대사) |

새 Primary가 적용한 WAL 위치(0/3183E88)가 옛 Primary의 마지막 위치(0/3181888)보다 뒤라 빠진 WAL이 없었다. 페일오버는 사람이 스크립트를 돌리는 반자동이고, 앱은 다중 호스트 연결로 새 Primary를 찾는다.

![DB 페일오버 스크립트 출력: 쓰기 재개 3.15초, /readyz 7.79초](../evidence/05-failover/04-db-promote-1.png)

그림 28. DB 페일오버 스크립트 출력: 쓰기 재개 3.15초, /readyz 7.79초

![페일오버 후 대사: 3,000건 유실 0, 중복 0](../evidence/05-failover/05-reconcile.png)

그림 29. 페일오버 후 대사: 3,000건 유실 0, 중복 0

### 7.4 복제 모드 비교 (비동기 vs 동기)

| 항목 (12/11, 150·300 RPS, 총 53,923건) | 비동기 | 동기 |
| --- | --- | --- |
| p95 (150 / 300 / 전체) | 22.4 / 20.8 / 21.8 ms | 26.3 / 22.2 / 24.7 ms |
| Primary 장애 시 유실 | 아직 복제되지 않은 WAL만큼 가능 (12/9 측정에서는 0) | 0 (커밋이 복제본 확인을 기다림) |
| 복제본 장애 시 쓰기 | 계속됨 | 멈춤 (설계상 동작, 시험은 안 함) |

동기로 바꿔도 p95는 3 ms 정도만 늘었지만 비동기를 골랐다. 복제본이 하나라 동기에서는 복제본이 죽으면 쓰기가 멈추기 때문이다. 비동기의 작은 RPO는 PG 재시도와 대사가 메운다.

![동기 복제 k6 결과](../evidence/05-failover/06-sync-compare-1.png)

그림 30. 동기 복제 k6 결과

![비동기 복제 k6 결과 (같은 조건)](../evidence/05-failover/06-sync-compare-2.png)

그림 31. 비동기 복제 k6 결과 (같은 조건)

### 7.5 백업·복구와 RPO·RTO

| 항목 | 값 |
| --- | --- |
| 방식 | `hb-backup.timer`가 5분마다 `pg_dump` (읽기 전용 계정, Primary를 자동으로 찾음). bastion의 별도 디스크에 저장 |
| 보존 | 최근 24개 (약 2시간) |
| 복구 시험 | `restore.sh`가 임시 DB에 복원하고 백업 때 적어 둔 테이블별 행 수와 비교 |
| 1차 (12/9) | 이벤트 6건, 덤프 12K, 3.40초 |
| 2차 (12/10) | 이벤트 356,593건, 덤프 13M, 13.49초 (임시 DB 3.78 + 복원 9.51 + 비교 0.20), 행 수 모두 일치 |
| RPO | 백업만으로 복구하면 최대 5분. 평소에는 복제본 승격으로 0 (7.3) |
| RTO | 데이터 복원 13.49초. VM까지 새로 만들면 5.4의 재생성 시간이 더해짐 |

백업이 같은 클라우드에만 있어 클라우드 전체 장애에는 대비하지 못한다(10.2).

![백업·복구 2차 (35만 건): 13.49초, 행 수 일치](../evidence/06-backup/03-restore-2.png)

그림 32. 백업·복구 2차 (35만 건): 13.49초, 행 수 일치

### 7.6 SLI·SLO 달성 여부

측정 기간은 2026-12-09~12-12의 시험 기간이다. 30일 운영 데이터는 없다.

| SLI | SLO | 실측 | 달성 |
| --- | --- | --- | --- |
| 수신 성공률 | 99.9% | 부하 시험 55,729건 실패 0 | 시험 범위에서 달성 |
| 수신 p95 | 300 ms | async 25.7 ms / sync 394.6 ms | async로 달성 (sync는 DB 잠금으로 미달, 7.2) |
| 유실 / 중복 | 0 / 0 | DB 페일오버 3,000건, S1 360건 대사 모두 0 / 0 | 달성 |
| 처리 지연 p95 | 5초 | 최대 37 ms | 달성 |
| app 장애 중단 | 10초 | 최종 구성 6.0초 (개선 전 94.2초) | LB 전환 후 달성 (8.1) |
| DB RTO | 5분 | 7.79초 | 달성 |

알림은 Prometheus 규칙 10개다. 진입점 장애는 서버 지표에 잡히지 않아 S1에서는 k6 probe로 따로 쟀고, 바깥에서 재는 probe 알림은 아직 없다.

![알림 규칙 10개, 평상시 Inactive](../evidence/07-slo/03-alerts.png)

그림 33. 알림 규칙 10개, 평상시 Inactive

## 8. 시나리오 대응

S1 장애와 S4 보안 사고를 골랐다. 원본 기록은 `scenarios/S1/`, `scenarios/S4/`에 있다.

### 8.1 S1 장애: 진입점 app-1이 멈추면 웹훅을 하나도 못 받음

같은 장애(app-1의 컨테이너 포트 전체 차단)에서 수신 중단이 94.2초에서 4.0초로 줄었고, 최종 구성 재측정에서는 6.0초 동안 Mock PG 360건을 한 건도 잃지 않았다.

| 항목 | 내용 |
| --- | --- |
| 상황 | 웹훅이 들어오는 중에 app-1의 컨테이너 포트가 모두 막힘 (`scripts/s1.ps1 -Fault drop`) |
| 대응 목표 | 1분 안에 수신 재개, 유실 0 |
| 개선 전 구성 | 진입점이 포트 포워딩으로 app-1 한 대에만 연결 (`entry_mode = "direct"`) |

#### 타임라인 (개선 전, 2026-12-10)

| 시각 | 본 것 | 한 일 |
| --- | --- | --- |
| 22:15:55 | - | app-1 포트 차단 (장애 주입) |
| 22:16:10 | AppInstanceDown pending, 수신 0 | - |
| 22:16:40 | AppInstanceDown firing | 원인 확인: 진입점이 app-1 하나 |
| 22:17:30 | 수신 재개, 알림 해제 | 차단 규칙 제거 |

![개선 전(direct) s1.ps1 출력: 중단 94.2초](../evidence/08-scenario/S1-02-before-errors-1.png)

그림 34. 개선 전(direct) s1.ps1 출력: 중단 94.2초

![개선 전 Grafana: 장애 동안 app-1·app-2 모두 수신 0](../evidence/08-scenario/S1-02-before-errors-2.png)

그림 35. 개선 전 Grafana: 장애 동안 app-1·app-2 모두 수신 0

![AppInstanceDown 알림 기록 (그래프 시각은 UTC)](../evidence/08-scenario/S1-02-before-errors-3.png)

그림 36. AppInstanceDown 알림 기록 (그래프 시각은 UTC)

#### 조치와 설계 변경

| 변경 | 내용 |
| --- | --- |
| 진입 LB | 가상 라우터 LB 규칙이 app 전체로 나눠 보냄. `entry_mode = "lb"` 변수로 전환 (`entry.tf`) |
| provider 버그 | apply가 provider panic으로 끝나 provider를 고쳐 빌드하고 `terraform import` (5.5) |
| 출발지 403 | LB를 거치면 출발지가 가상 라우터 주소로 바뀌어 웹훅이 403. 전환 직후 20건은 최종 실패, 허용 목록을 고친 뒤 20건은 모두 전달. 출발지 제한은 S4에서 LB `cidrlist`로 다시 걸었다 |
| app 확장 | 12/12에 `app_count`를 3으로 |

#### 전후 비교

| 지표 | 개선 전 (12/10, direct) | 개선 후 (12/10, lb) | 최종 구성 (12/12, lb, app 3대) |
| --- | --- | --- | --- |
| 수신 중단 | 94.2초 | 4.0초 | 6.0초 |
| 장애 중 트래픽 | 모두 0 | app-2가 약 35 RPS를 받음 | - |
| probe 실패 | 장애 내내 | 853건 중 5건 | 838건 중 5건 |
| 대사 (Mock PG, 재시도 최대 20회) | 안 함 | 안 함 | 360건 중 missing 0, duplicate 0, 재시도 7건, 정산 불일치 0 |
| k6 배경 부하 (재시도 3회) | - | 포기 50건 | 5,677건 중 저장 5,645, 포기 32건 |

20번까지 다시 보내는 Mock PG는 한 건도 잃지 않았고, 3번 만에 포기하는 k6는 32건을 잃었다. 이 서비스가 PG 재시도에 기대고 있다는 뜻이다. 12/12 중단이 더 길었던 원인은 두 번 측정으로는 확정하지 못했다. 기록의 응답 노드 이름(served_by)은 app-2의 NODE_NAME을 app-1로 잘못 넣어 app-2가 app-1로 찍혔다. 이름만 틀린 것이라 중단 시간과 대사 결과에는 영향이 없다.

![개선 후(lb) s1.ps1 출력: 중단 4.0초 (12/10)](../evidence/08-scenario/S1-05-after-alert-promote-1.png)

그림 37. 개선 후(lb) s1.ps1 출력: 중단 4.0초 (12/10)

![개선 후 Grafana: app-1이 멈춘 동안 app-2가 받음](../evidence/08-scenario/S1-05-after-alert-promote-2.png)

그림 38. 개선 후 Grafana: app-1이 멈춘 동안 app-2가 받음

![최종 구성 재측정 (12/12): Mock PG 360/360 전달, 최종 실패 0](../evidence/08-scenario/S1-07-remeasure-lb.png)

그림 39. 최종 구성 재측정 (12/12): Mock PG 360/360 전달, 최종 실패 0

#### 포스트모템

| 항목 | 내용 |
| --- | --- |
| 영향 | 개선 전 94.2초 수신 불가. PG 재시도로 지연에 그쳤을 가능성이 크지만 12/10에는 대사를 하지 않아 확인하지 못했다 |
| 근본 원인 | 서버는 이중화했지만 들어오는 길은 하나였다. 수신 성공률을 서버 지표로만 재서 진입점 장애가 SLI에 드러나지 않았다 |
| 잘된 점 | AppInstanceDown이 45초 안에 알렸다. 진입점을 변수 하나로 바꿔 같은 조건으로 비교했다 |
| 아쉬운 점 | 바깥에서 재는 probe가 없다. 12/10에 대사를 빠뜨려 유실 여부를 12/12에 다시 쟀다 |
| 재발 방지 | LB 진입점(적용), app 3대(적용), 대사를 포함한 재측정(완료), 외부 probe 알림(미적용) |

### 8.2 S4 보안 사고: 웹훅 서명 키 유출과 위조 웹훅

유출된 키로 서명한 위조 웹훅 25건이 개선 전에는 모두 정산에 들어갔고, 방어 세 가지를 켠 뒤에는 0건이 됐다. 사고 판단에서 키 교체 완료까지 3분 14초였고, 교체 중 정상 웹훅 636건은 최종 실패가 없었다.

| 항목 | 내용 |
| --- | --- |
| 상황 | 설정 파일에 커밋된 웹훅 서명 키가 유출됨. 공격자가 그 키로 없는 결제의 웹훅(990,000원)을 보내 정산을 부풀림 |
| 안전 규칙 | 키는 `DUMMY-LEAK-` 가짜 값, 유출 커밋은 저장소 밖 연습 저장소에서만, 공격 대상은 내 진입점뿐 |
| 대응 목표 | 위조 정산 반영 0건, 탐지부터 키 교체까지 30분 안, 교체 중 정상 웹훅 최종 실패 0건 |
| 개선 전 구성 | 키 1개 고정, 서명만 검사(`VERIFY_WITH_PG=false`), LB 출발지 제한 없음 |
| 공격 조건 (매번 같음) | 정상 결제 초당 2건 × 60초, 잘못된 서명 30건, 유출 키 위조 20건(bastion) + 5건(허용 밖 출발지인 PC) |

카드의 "비정상 외부 통신"은 따로 재현하지 않고 6.3의 외부 통신 차단으로 대신했다. 같은 공격을 다섯 번, 방어를 하나씩 켜면서 보냈다.

| 단계 (시작 시각) | 바꾼 것 | bastion 위조 | PC 위조 | 위조 저장 / 정산 반영 / 거부 | 알림 |
| --- | --- | --- | --- | --- | --- |
| before (20:00:33) | 개선 전 | 200×20 | 200×5 | 25 / 25 / 0 | 없음 |
| verify (20:02:57) | PG 재확인 켬 | 200×20 | 200×5 | 25 / 0 / 25 | 없음 |
| rotated (20:09:05) | 키 교체 | 401×20 | 401×5 | 0 / 0 / 0 | 없음 |
| restricted (20:14:53) | LB 출발지 제한 | 401×20 | 연결 실패×5 | 0 / 0 / 0 | BadSignatureSpike |
| redeploy (20:34:09) | 알림 수정 후 재배포 직후 | 401×20 | 연결 실패×5 | 0 / 0 / 0 | BadSignatureSpike (공격 2초 뒤) |

잘못된 서명 30건은 매번 401이었다. PG 재확인은 정산 전에, 키 교체는 수신 단계에서, 출발지 제한은 연결 단계에서 막는다.

| 지표 | 값 |
| --- | --- |
| 유출 커밋 → gitleaks 탐지 | 1초 (19:59:27 → 19:59:28) |
| 공격 시작 → 대사로 위조 확인 | 1분 21초. 처리된 145건 중 Mock PG에 없는 결제 25건 |
| 정산 보정 | 위조 25건을 빼고 정산 불일치 0 (20:02:04) |
| 사고 판단(대사, 20:01:54) → 키 교체 완료 | 3분 14초 (목표 30분) |
| 사고 판단 → 출발지 제한 적용 | 10분 17초. LB 재생성 apply 15초 |
| 키 교체 중 정상 웹훅 | 636건 모두 전달, 재시도 12건, 최종 실패 0 |
| 제한 뒤 정상 경로 (k6 30 RPS × 30초) | 899건, 실패 0, p95 31.1 ms |

키 교체는 받는 쪽부터 바꿨다. app이 새 키와 옛 키를 둘 다 받게 하고, Mock PG를 새 키로 바꾼 뒤, app에서 옛 키를 뺐다. 그래서 서명 불일치로 실패한 웹훅은 없었다. 재시도 12건은 api 컨테이너가 다시 뜰 때 HAProxy가 그 서버를 빼기 전 2~4초 동안 생긴 503·502였고(HAProxy 로그로 확인), 모두 두 번째 시도에서 전달됐다. `option redispatch`는 개선안으로 남겼다.

#### 타임라인 (2026-12-11)

| 시각 | 본 것 | 한 일 |
| --- | --- | --- |
| 19:59:27 | - | 연습 저장소에 가짜 키 커밋 (유출 재현) |
| 19:59:28 | gitleaks 탐지 1건 | - |
| 20:00:46 | 위조 25건이 모두 processed | - |
| 20:01:54 | 대사: Mock PG에 없는 결제 25건 | 사고로 판단 |
| 20:02:04 | 정산 불일치 0 | 정산 보정 SQL |
| 20:02:52 | - | PG 재확인 배포 |
| 20:03:33~20:05:08 | - | 키 교체 3단계 |
| 20:08:55 | 교체 중 정상 웹훅 636건 모두 전달 | - |
| 20:11:56~20:12:11 | - | `terraform apply` (LB `cidrlist`) |
| 20:34:12 | 재배포 직후에도 BadSignatureSpike firing | - |

![유출 커밋 1초 뒤 gitleaks 탐지](../evidence/08-scenario/S4-01-gitleaks.png)

그림 40. 유출 커밋 1초 뒤 gitleaks 탐지

![개선 전 공격: 위조 25건 모두 정산 반영, 알림 없음](../evidence/08-scenario/S4-02-attack-before.png)

그림 41. 개선 전 공격: 위조 25건 모두 정산 반영, 알림 없음

![키 교체 집계(636건, 최종 실패 0)와 교체 뒤 공격(모두 401)](../evidence/08-scenario/S4-09-10-rotate-and-rotated-attack.png)

그림 42. 키 교체 집계(636건, 최종 실패 0)와 교체 뒤 공격(모두 401)

![출발지 제한 plan: cidrlist 변경으로 LB 규칙 교체 (1 add, 1 destroy)](../evidence/08-scenario/S4-11-plan.png)

그림 43. 출발지 제한 plan: cidrlist 변경으로 LB 규칙 교체 (1 add, 1 destroy)

![apply: LB 삭제 3초, 생성 3초](../evidence/08-scenario/S4-11b-apply.png)

그림 44. apply: LB 삭제 3초, 생성 3초

![출발지 제한 뒤 공격: PC 위조는 연결 실패](../evidence/08-scenario/S4-13-restricted-attack.png)

그림 45. 출발지 제한 뒤 공격: PC 위조는 연결 실패

![제한 뒤 정상 경로 k6: 899건, 실패 0](../evidence/08-scenario/S4-12-k6-after-restrict.png)

그림 46. 제한 뒤 정상 경로 k6: 899건, 실패 0

측정하면서 문제 세 가지를 더 찾았다.

| 문제 | 원인 | 조치 | 다시 잰 결과 |
| --- | --- | --- | --- |
| 재배포 직후 공격에 보안 알림이 안 뜸 | 카운터가 공격 중에 처음 생겨 `increase()`가 증가로 안 셈 | 앱 시작 때 카운터를 0으로 만듦 | 공격 2초 뒤 firing |
| PG 재확인을 켜자 부하 테스트 899건이 모두 rejected | k6가 Mock PG에 없는 결제를 보냄 | k6가 결제를 먼저 등록한 뒤 웹훅을 보냄 | 등록 실패 0, rejected 0 |
| 공격 트래픽이 가용성 오류 예산을 태움 (ErrorBudgetFastBurn 50.7배) | 성공률 계산에 4xx가 들어감 | 성공률을 2xx ÷ (2xx + 5xx)로 바꾸고 4xx는 보안 알림이 맡음 | 알림 10개 모두 Inactive |

![재배포 직후 /metrics에 0으로 미리 만든 카운터](../evidence/08-scenario/S4-16-metrics-zero.png)

그림 47. 재배포 직후 /metrics에 0으로 미리 만든 카운터

![재배포 직후 공격에도 2초 뒤 알림](../evidence/08-scenario/S4-17-redeploy-attack.png)

그림 48. 재배포 직후 공격에도 2초 뒤 알림

![SLI 수정 전: 공격 4xx 때문에 ErrorBudgetFastBurn firing](../evidence/08-scenario/S4-20-errorbudget-firing.png)

그림 49. SLI 수정 전: 공격 4xx 때문에 ErrorBudgetFastBurn firing

![SLI 수정 후 알림 10개 모두 Inactive](../evidence/08-scenario/S4-21-alerts-inactive.png)

그림 50. SLI 수정 후 알림 10개 모두 Inactive

#### 조치와 설계 변경 (커밋 67d4312)

| 변경 | 파일 |
| --- | --- |
| 키 교체 절차 (여러 키 허용 → 발신 전환 → 옛 키 제거) | `scripts/s4.ps1`, `WEBHOOK_SECRETS` |
| 워커의 PG 재확인 | `VERIFY_WITH_PG=true`, `worker.py` |
| LB 출발지 제한 (Terraform) | `terraform/entry.tf` `cidrlist`, 변수 `entry_lb_restrict_source` |
| 잘못 반영된 정산 보정 | `scenarios/S4/fix-settlement.sql` |
| 알림 개선 | `metrics.py`, `slo.yml` |
| 부하 테스트 수정 | `webhook-load.js`, Mock PG `main.py` |

#### 포스트모템

| 항목 | 내용 |
| --- | --- |
| 영향 | 위조 정산 25건, 24,750,000원 (더미). 보정 후 불일치 0. 정상 결제는 영향 없음 |
| 근본 원인 | 서명 하나만 믿어 키가 새면 막을 수단이 없었다. LB 뒤에서 앱이 원래 출발지를 못 봐 허용 목록이 소용없었다 |
| 잘된 점 | 대사로 위조 결제를 바로 찾았다. 받는 쪽을 먼저 바꾸는 순서로 정상 웹훅이 하나도 실패하지 않았다 |
| 아쉬운 점 | 개선 전 공격 세 번 모두 알림이 없어 탐지를 대사에 기댔다 |
| 재발 방지 | pre-commit 시크릿 탐지, PG 재확인 유지, 키 교체 스크립트, LB `cidrlist`, 알림 카운터 초기화, SLI에서 4xx 제외 (모두 적용) |
| 남은 한계 | `cidrlist`는 bastion 티어만 허용한다. 실제 PG라면 공개된 발신 IP 대역으로 바꿔야 한다 |

## 9. AI 활용

자세한 작업 기록은 `ai-log.md`에 있다.

### 9.1 활용 범위와 방법

| 단계 | AI에게 맡긴 일 | 내가 한 일 |
| --- | --- | --- |
| 기획 | 주제 후보 비교, 명세(`docs/PLAN.md`) 초안 | 주제 결정, 가정값 확정 |
| 앱 | 코드·테스트 작성 | 실행해 보고 리뷰 |
| Terraform | 변수 구조, ACL, LB, cloud-init, provider 패치 | VPN에서 plan 확인, apply·destroy, 콘솔로 VM 상태 확인 |
| 측정·시나리오 | 스크립트, 포스트모템 초안 | 실제 측정, 결과 확인 |

작업 전에 `CLAUDE.md`에 하지 말 것(시크릿 파일 읽기, apply·destroy, VM 접속, 수치 지어내기)과 통과 조건(fmt, validate, tflint, Trivy, Conftest, ruff, pytest, gitleaks)을 정했다. AI는 `docs/PLAN.md`의 Phase 하나씩 작업했고, 명령은 내가 보고 승인했다.

### 9.2 AI 결과를 확인한 방법

| 방법 | 언제 | 근거 |
| --- | --- | --- |
| ruff, pytest | 앱을 바꿀 때마다 | 5.6 |
| fmt, validate, tflint, Trivy, Conftest | Terraform을 바꿀 때마다 | 6.3, 6.4, CI |
| plan 직접 확인 | apply 전 | 5.4, 6.3 |
| 대사로 유실·중복 세기 | 시험마다 | 7.3, 8장 |
| 화면·로그·패킷 직접 확인 | 배포 뒤, 시나리오 중 | 관리자 화면, Prometheus 알림, tcpdump(3.3) |
| gitleaks | 커밋마다 | 6.6 |

### 9.3 AI가 틀린 사례

#### 사례 1. Mock PG 재시도 대상 선택 버그

| 항목 | 내용 |
| --- | --- |
| 틀린 것 | 재시도할 주소를 모든 이벤트가 같이 쓰는 순번으로 고르게 만들었다 |
| 발견 | 500건을 보내는 중 api-1을 멈추는 시험에서 1~2건이 3분 넘게 재시도 중으로 남았다 |
| 원인 | 동시에 재시도하는 이벤트 수와 주소 수가 맞물리면 어떤 이벤트는 매번 멈춘 api-1만 받았다. 단위 테스트는 이벤트 하나로만 돌려 드러나지 않았다 |
| 수정 | 이벤트마다 시도 횟수에 따라 다음 주소로 넘기게 바꿈 (`git diff 4c60467 5a8d318 -- mock-pg/mockpg/sender.py`) |
| 확인 | 같은 시험을 다시 돌려 500건이 모두 저장되고 대사 missing 0인 것을 봤다 |

![수정 전 버전으로 재현: 재시도 9번째인데 계속 retrying](../evidence/10-ai/01-retry-bug-before-repro-4.png)

그림 51. 수정 전 버전으로 재현: 재시도 9번째인데 계속 retrying

![수정 후 같은 시험: 500건 전달, 대사 missing 0](../evidence/10-ai/02-retry-bug-after-2.png)

그림 52. 수정 후 같은 시험: 500건 전달, 대사 missing 0

#### 사례 2. 장애를 넣는 명령이 조용히 실패했는데 시험이 성공으로 보임

| 항목 | 내용 |
| --- | --- |
| 틀린 것 | API를 멈추는 `docker compose stop`이 시크릿 변수 검사에 걸려 실행되지 않았는데, 시험은 성공으로 보였다 |
| 발견 | Claude Code가 시험 중에 API가 멈추지 않은 것을 스스로 알아챘다 |
| 원인 | 장애 주입이 실제로 됐는지 확인하지 않았다 |
| 수정 | `docker stop`으로 직접 멈추고 다시 시험 |
| 배운 점 | 검증 절차도 검증해야 한다. DB 초기화가 조용히 실패한 일도 같은 원인이라 배포 뒤 확인 단계(`check-init.sh`)를 넣었다 |

#### 사례 3. 웹훅 시간 초과의 원인을 두 번 잘못 짚음 (12/7)

| 항목 | 내용 |
| --- | --- |
| 틀린 것 | 웹훅 시간 초과를 AI는 헤어핀 NAT 문제로 짚었고, 나는 bastion egress 누락을 의심했다 |
| 발견 | egress는 이미 열려 있었고, app-1 tcpdump에 bastion 패킷이 아예 오지 않았다. 내부 주소로 보내도 막혀 헤어핀도 아니었다 |
| 원인 | CIDR 두 개를 묶은 ACL 규칙이 한쪽만 적용됐다. AI는 패킷을 보기 전에 설정대로 동작한다고 가정했다 |
| 수정 | 규칙 하나에 CIDR 하나만 쓰게 `acl.tf`를 바꿈 (3.3 그림) |

#### 그 밖의 작은 사례

| 날짜 | AI가 틀린 것 | 어떻게 알았나 | 고친 것 |
| --- | --- | --- | --- |
| 12/9 | 보안을 이유로 Mock PG를 127.0.0.1에만 열자고 제안 | 대사가 `HTTP 502`. app → bastion 호출 방향을 놓침 | 내부 주소에도 열고 ACL 추가 |
| 12/11 | `s4.ps1`이 한 줄짜리 파일을 "True"로 읽음 | 첫 실행 오류 | `@(Get-Content …)`로 항상 배열 |
| 12/10 | S1 개선 전 측정 뒤 "알림이 안 떴다"고 설명 | Prometheus 알림 그래프에 pending·firing이 찍혀 있었음 | 그래프 값으로 고침 |
| 12/12 | S1 결과에 "유실 0건"을 근거 없이 적음 | 12/10 측정에는 대사가 없었음 | 재측정해 360건 missing 0 확인 (8.1) |
| 12/12 | 사람이 하기로 한 `terraform plan`을 Claude Code가 실행 | 승인 창을 보고 알았음. 읽기만 하는 명령이라 영향 없음 | 이후 plan은 직접 실행 |
| 12/12 | 보고서 초안에 CI가 이미 있는 것처럼 씀 | 저장소의 `.github/workflows/`가 비어 있었음 | CI를 만들고 통과를 확인한 뒤 다시 씀 |

## 10. 비용과 상용화 검토

### 10.1 월 비용

학교 Solid Cloud는 무료라 실제로 낸 비용은 없다. 같은 구성을 AWS 서울 리전에 올린다고 보고 계산했다(온디맨드, 한 달 730시간, 2026-12-12 기준).

| 항목 | 환산 | 수량 | 단가 | 월 합계 |
| --- | --- | --- | --- | --- |
| app VM | t3.small | 3 | $0.026/시간 | $56.94 |
| db VM, bastion | t3.medium | 3 | $0.052/시간 | $113.88 |
| 디스크 | gp3 165GB (루트 20GB×6, DB 20GB×2, 백업 5GB) | 165GB | 약 $0.08/GB | $13.20 |
| 공인 IPv4 | bastion, 진입점 | 2 | $0.005/시간 | $7.30 |
| 로드 밸런서 | ALB 시간 요금 | 1 | 약 $0.0225/시간 | $16.43 |
| 합계 | | | | 약 $208 |

| 지표 | 값 | 계산 |
| --- | --- | --- |
| 가맹점당 월 비용 | 약 $0.21 | $208 ÷ 1,000곳 |
| 웹훅 100만 건당 | 약 $23 | $208 ÷ 월 900만 건 |

gp3와 ALB는 서울 단가를 찾지 못해 요금 페이지의 예시 단가를 썼고, 들어오는 트래픽이라 전송 요금은 뺐다. 목표가 100 RPS라 app과 bastion은 더 작게 줄일 여지가 있다.

출처: [t3.small](https://www.doit.com/compute/spot/ap-northeast-2/t3.small), [t3.medium](https://www.doit.com/compute/spot/ap-northeast-2/t3.medium), [AWS 공인 IPv4 요금](https://aws.amazon.com/blogs/aws/new-aws-public-ipv4-address-charge-public-ip-insights), [EBS](https://aws.amazon.com/ebs/pricing), [ALB](https://aws.amazon.com/elasticloadbalancing/pricing)

### 10.2 규모가 커질 때

| 규모 | 바뀌는 점 | 위험 요소 |
| --- | --- | --- |
| 10배 (가맹점 1만, 순간 1,000 RPS) | `app_count`로 app을 늘리고 DB 앞에 커넥션 풀러를 둔다. DB 테이블 큐 대신 메시지 브로커를 다시 검토한다 | 쓰기는 Primary 한 대가 받아 병목이 된다. 정산 행 잠금 경합이 다시 생길 수 있다 (7.2) |
| 100배 | 이벤트·정산 테이블을 날짜별로 나누고 가용 영역을 여러 개 쓴다. 백업은 다른 리전으로, 페일오버는 자동으로 바꾼다 | 사람이 스크립트를 돌리는 지금 방식으로는 새벽 장애에 RTO를 지키기 어렵다 |
| 공통 | 접근 기록 보존, 변경 승인 기록, 온콜 | PG가 발신 IP를 바꾸면 LB `cidrlist`도 같이 고쳐야 한다. 놓치면 정상 웹훅까지 막힌다 |

## 11. 회고

고치기 전에 먼저 재는 순서는 끝까지 지켰다. 부하 시험으로 DB 잠금 병목을 찾아 async로 바꿨고, S1·S4는 같은 조건으로 전후를 비교했다. "유실 0"도 대사로 직접 셌다.

아쉬운 건 학교 환경 문제를 푸느라 자동 페일오버, 오토스케일링, 알림 전송까지는 못 한 점이다. S1에서 대사를 빠뜨려 다시 재야 했고, 알림 설계 오류는 S4를 하면서야 보였다.

다시 한다면 첫날 작은 VM 하나로 네트워크(MTU, 방화벽, 메타데이터)부터 확인하겠다. 측정 스크립트에는 처음부터 대사를 넣고, 알림 규칙도 미리 시험해 두겠다.

가장 크게 배운 건 plan이 맞아도 실제로는 다르게 동작할 수 있다는 점이다. 닫았다고 생각한 egress가 열려 있었고, ACL 규칙은 절반만 적용돼 있었다. 서버를 두 대 둔다고 가용성이 생기는 것도 아니었다. S1에서 보듯 들어오는 길이 하나면 소용이 없었고, 재시도와 대사가 같이 있어야 유실 0을 말할 수 있었다. AI가 만든 코드도 실제로 돌려 봐야 틀린 곳이 보였다.

## 부록. 추가 캡처

본문에 넣지 않은 캡처를 주제별로 묶었다. 각 그림 안의 번호와 제목이 원래 캡처 하나다. 원본은 저장소 `evidence/`에 있고, 사용자 이름·공인 IP·자원 id는 가렸다.

![로컬 검증(대사·재시도), ruff, 관리자 화면, 수집 대상](../evidence/99-appendix/B1-local-app.png)

그림 53. 로컬 검증(대사·재시도), ruff, 관리자 화면, 수집 대상

![출구 규칙을 지운 뒤 ACL 화면과 deny 추가 후 확인 (6.3)](../evidence/99-appendix/B3-egress.png)

그림 54. 출구 규칙을 지운 뒤 ACL 화면과 deny 추가 후 확인 (6.3)

![개선 전(sync) 기본 시험 k6 결과와 Grafana (7.2)](../evidence/99-appendix/B4-load-before.png)

그림 55. 개선 전(sync) 기본 시험 k6 결과와 Grafana (7.2)

![스트레스 시험 Grafana와 부하 발생기 상태 (7.2)](../evidence/99-appendix/B5-load-stress.png)

그림 56. 스트레스 시험 Grafana와 부하 발생기 상태 (7.2)

![DB 페일오버 구간, db-1 복제본 복귀, 백업·복구 1차 (7.3, 7.5)](../evidence/99-appendix/B6-db.png)

그림 57. DB 페일오버 구간, db-1 복제본 복귀, 백업·복구 1차 (7.3, 7.5)

![S1 알림과 LB 전환 직후 403 대사, S4 apply 뒤 plan과 k6 오탐 (8.1, 8.2)](../evidence/99-appendix/B7-s1-s4.png)

그림 58. S1 알림과 LB 전환 직후 403 대사, S4 apply 뒤 plan과 k6 오탐 (8.1, 8.2)

![AI 사례: 재시도 버그 재현과 수정 (9.3)](../evidence/99-appendix/B9-ai-retry.png)

그림 59. AI 사례: 재시도 버그 재현과 수정 (9.3)

![AI 사례: MTU 고정, DB 역할 누락과 보정 (9.3)](../evidence/99-appendix/B10-ai-env.png)

그림 60. AI 사례: MTU 고정, DB 역할 누락과 보정 (9.3)


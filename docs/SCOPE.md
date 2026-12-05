# SCOPE.md — 축소 범위 (12/5 결정, PLAN.md보다 우선)

> 시험 기간이라 남은 작업을 줄였습니다. **이 문서와 PLAN.md가 다르면 이 문서를 따릅니다.**
> 마감: 12/13(일) 23:59. 필수(1단계)를 12/11까지 끝내고, 남는 시간에 2단계를 합니다.

## 1. 바뀐 점 요약

| 항목 | PLAN.md (원래) | 축소안 (이 문서) |
|---|---|---|
| VM | 5대 (bastion, app×2, db×2) | **4대** (bastion, app-1, app-2, db-1) |
| 진입점 | 처음부터 VIP + keepalived | **처음엔 floating IP를 app-1에 직접 연결** → S1 개선으로 VIP + keepalived 추가 |
| DB | Primary/Replica, 승격 스크립트 | **db-1 1대** (Replica는 2단계) |
| 백업 | pgBackRest + WAL + PITR | **`pg_dump` 5분 주기** (bastion에서 실행, bastion 볼륨에 저장) |
| 모니터링 | Prometheus + Grafana + Alertmanager + egress 감시 | **Prometheus + Grafana** (Alertmanager는 2단계) |
| DevSecOps | Conftest + CI | **CI만** (fmt, validate, tflint, trivy, gitleaks, ruff, pytest). Conftest는 2단계 |
| S1 | DB Primary 장애 | **진입점 장애** (app-1 다운) |
| S4 | 키 유출 + 위조 + egress 비콘 | 키 유출 + 위조 웹훅. **egress 비콘 제외** |
| 측정 | M1~M10 | M6(동기/비동기 복제 비교) 제외 |
| 시연 영상 | 권장 | 제외 (시간 남으면) |

앱 코드(Phase 1~2)는 바꾸지 않습니다. `DB_HOSTS=db-1` 한 개로 동작하고, 멀티 호스트 DSN은 그대로 둡니다.

## 2. 인프라 (Terraform)

### 2.1 VM
| VM | 역할 | 사양 【확인 필요】 |
|---|---|---|
| bastion | SSH 관문, Mock PG, k6, Prometheus·Grafana, 백업 저장소(볼륨) | 2 vCPU / 4GB |
| app-1, app-2 | HAProxy + api + worker (Docker Compose) | 2 vCPU / 2~4GB |
| db-1 | PostgreSQL 17 (Docker 또는 패키지), 데이터 볼륨 | 2 vCPU / 4GB |

서브넷 3개(Public / App / DB)와 보안 그룹 원칙은 PLAN.md 3.3을 그대로 따릅니다. DB 5432는 App 서브넷에서만, 백업용으로 bastion에서만 추가 허용합니다.

### 2.2 진입점 전환 변수 (S1 전후 비교용)
| 변수 | 값 | 만들어지는 것 |
|---|---|---|
| `entry_mode` | `"direct"` (처음, S1 개선 전) | floating IP → app-1 포트에 직접 연결. keepalived 없음 |
| | `"vip"` (S1 개선 후) | VIP 포트(고정 IP) + floating IP → VIP, app 포트 `allowed_address_pairs = [VIP]`, app 보안 그룹끼리 VRRP(프로토콜 112) 허용 |

- `entry_mode`를 바꾸는 `terraform plan` diff가 S1의 "Terraform 변경 내역" 증거가 됩니다.
- keepalived 설정은 `config/app/keepalived.conf.tmpl` (unicast, `track_script`로 HAProxy 확인, app-1 priority 110 / app-2 100).

### 2.3 확장 증거
`app_count`(기본 2)를 3으로 바꾼 `terraform plan` 결과를 캡처합니다(② 부하 분산·확장). apply까지는 하지 않아도 됩니다.

## 3. 백업·복구
| 항목 | 내용 |
|---|---|
| 방법 | bastion의 systemd timer(또는 cron)가 5분마다 `pg_dump -Fc` → 백업 볼륨, 최근 24개 보존 |
| 계정 | 백업 전용 계정 또는 `hb_readonly` (비밀번호는 bastion의 `.env`/`.pgpass`, 커밋 금지) |
| 복구 시험 | 결제 발송 중 마지막 백업 시각 기록 → DB 데이터 삭제(또는 새 DB) → `pg_restore` → 복구 시간(RTO), 잃은 건수(RPO) 측정 |
| 스크립트 | `config/backup/backup.sh`, `config/backup/restore.sh` |

## 4. 모니터링
- bastion: Prometheus + Grafana (Docker Compose)
- 수집: node_exporter(전 VM), 앱 `/metrics`(api 8000, worker 8001), HAProxy 지표(8405)
- Grafana 대시보드: 수신 RPS, p95, 에러율, 노드별 수신, 처리 지연, CPU·메모리 → SLO 패널 포함

## 5. 시나리오

### S1 진입점 장애 — 새벽에 app-1이 멈춘다
| 항목 | 내용 |
|---|---|
| 상황 | 30 RPS로 웹훅이 들어오는 중 app-1 VM 정지 |
| 대응 목표 | 1분 안에 수신 재개, 유실 0건 【가정】 |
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
| 12/11 (금) | — | 최종 코드로 destroy → apply 재생성(시간 측정), `app_count=3` plan, 리포트 1차 | 필수 완료 |
| 12/12 (토) | 2단계 | 아래 7장 순서대로, 되는 만큼 | — |
| 12/13 (일) | 9 | 리포트 마무리, zip + gitleaks, 제출, destroy | 제출 |

## 7. 2단계 (점수 올리기, 이 순서로)
1. **db-2 Replica + DB 페일오버** (② SPOF 제거 보강)
2. **Conftest 정책 2개** (`deny_ssh_world`, `require_tags`) + 위반 예시
3. **Alertmanager** 알림 규칙 (AppInstanceDown, WebhookErrorRateHigh)
4. 시연 영상

## 8. 리포트 반영
- 3.4 SPOF 표: DB는 "남겨 둠 — 이유: 기간·자원, 대신 5분 백업으로 RPO 5분 이하" (2단계 하면 갱신)
- 3.6 대안 비교: pg_dump vs pgBackRest(PITR), Alertmanager 미사용 이유
- 캡처 목록에서 제외된 것: `05-failover/04-db-promote`, `06·07-sync-*`, `09-security/06·07-conftest` (2단계 하면 복구), S4의 egress 관련

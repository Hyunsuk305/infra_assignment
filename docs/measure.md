# 측정 절차 (Phase 6 측정 + S1) — 12/10

측정 당시(12/10) 상태: **Primary = db-2 (10.10.3.12)**, 복제본 = db-1. 그래서 모든 재배포 명령에 `-PrimaryDb 10.10.3.12`를 붙입니다.
모든 수치는 사람이 측정한 값만 적습니다. 이 문서는 측정 전에 쓴 절차서이고, **결과는 `docs/REPORT.md` 7장·8.1과 `evidence/04-load/`, `scenarios/S1/`에 정리했습니다** (아래 결과 표 칸은 그쪽을 가리킵니다).

## 0. 만든 것

| 파일 | 하는 일 |
|---|---|
| `tests/k6/webhook-load.js` | HMAC 서명 웹훅을 단계별 RPS로 보냄. event_id `{RUN_ID}-{VU}-{ITER}`, 보내기 전에 결제를 Mock PG `POST /api/payments`로 등록(VERIFY_WITH_PG=true 대비, 웹훅 지표와 분리), 2xx가 아니면 최대 3회 재시도. 단계별 RPS·p95·실패율을 파일로 저장 |
| `tests/k6/run.sh` (bastion `/srv/hookbook/k6/run.sh`) | bastion `.env`에서 `ENTRY_PUBLIC_IP`, `MOCKPG_KEY_ID`, `MOCKPG_SECRET`를 읽어 k6 컨테이너 실행. 결과는 `/srv/hookbook/k6-results/<RUN_ID>-summary.{txt,json}` |
| `config/monitoring/rules/slo.yml` | SLI 기록 규칙 + 알림 규칙 (PLAN.md 2.2, 8.4 목표값, 2026-12-12 확정) |
| `config/monitoring/grafana/dashboards/hookbook.json` | 대시보드 "HookBook 측정 (Phase 6)": SLO 현재값 4칸 + 수신 RPS, p95, 에러율, 큐, 처리 지연, CPU, DB 연결 수, 잠금 대기, 복제 지연, 수집 상태 (같은 시간축) |
| `config/monitoring/postgres-exporter/queries.yaml` + bastion compose `pg-exporter-db1/db2` | DB 연결 수·잠금 대기·복제 지표 (계정 `hb_readonly` = 백업과 같은 `BACKUP_DB_PASSWORD`) |
| `tests/s1/probe.py` (bastion `/srv/hookbook/s1/probe.py`) | 0.2초마다 서명된 웹훅 1건, 응답 코드·`X-Served-By`·시각(ms)을 CSV로 |
| `scripts/s1.ps1` | S1 전체 진행: 부하+probe 시작 → app-1 장애 → 복구 → `scenarios/S1/<시각>-<모드>-<장애>/timeline.md` 작성 |

## 1. 측정 전에 한 번

```powershell
.\scripts\load-images.ps1 -Hosts hb-bastion        # postgres-exporter 이미지 추가 (bastion만)
```
```powershell
.\scripts\deploy.ps1 -Hosts hb-bastion -PrimaryDb 10.10.3.12
```

확인 (PC에서 터널 `ssh -N -L 13000:127.0.0.1:3000 -L 19090:127.0.0.1:9090 hb-bastion` 연 뒤):

| 볼 곳 | 정상 |
|---|---|
| http://127.0.0.1:19090/targets | `postgres` 2개(db-1, db-2) UP |
| http://127.0.0.1:19090/alerts | 알림 규칙 10개, 모두 Inactive (초록) |
| http://127.0.0.1:13000 → HookBook 폴더 → "HookBook 측정 (Phase 6)" | 패널 14개, "수집 상태"에 db-2 Primary 여부 = 1 |

Alerts가 "No rules found"이거나 대시보드가 없으면 파일 권한 문제입니다 (12/10 실제 발생). 컨테이너 사용자(Prometheus 65534, Grafana 472)가 못 읽으면 Prometheus는 **오류 로그 없이** 규칙 0개로 뜹니다. 재배포하면 고쳐지고, 바로 고치려면 bastion에서:
```bash
cd /srv/hookbook && ls -ld monitoring/rules monitoring/grafana/dashboards monitoring/grafana/provisioning/dashboards
chmod -R a+rX monitoring k6 && docker compose restart prometheus grafana
docker compose exec -T prometheus promtool check rules /etc/prometheus/rules/slo.yml
```

VM 시계 확인 (타임라인 비교용, 각 VM에서):
```bash
timedatectl | grep -E "synchronized|Local time"
```

## 2. 개선 전후: PROCESSING_MODE sync(전) → async(후)

같은 조건 = 같은 단계(10→50→100→150 RPS, 단계별 180초), 같은 진입점 방식(`direct`), 같은 DB 상태(db-2 Primary, 복제 비동기).

PC에서 모드 바꾸기 (app 두 대 `.env` 모두):
```powershell
foreach ($h in "hb-app-1","hb-app-2") { $f=".deploy\$h.env"; (Get-Content $f) -replace '^PROCESSING_MODE=.*','PROCESSING_MODE=sync' | Set-Content $f -Encoding utf8 }
```
```powershell
.\scripts\deploy.ps1 -Hosts hb-app-1,hb-app-2 -PrimaryDb 10.10.3.12
```

bastion에서:
```bash
bash /srv/hookbook/k6/run.sh before-sync
```

끝나면 `async`로 바꿔 같은 두 명령을 다시 실행하고, bastion에서:
```bash
bash /srv/hookbook/k6/run.sh after-async
```

결과 가져오기 (PC):
```powershell
New-Item -ItemType Directory -Force evidence\04-load | Out-Null; scp "hb-bastion:/srv/hookbook/k6-results/*-summary.*" evidence\04-load\
```

- 실행마다 Grafana 화면을 같은 시간 범위로 캡처합니다 (`evidence/04-load/`).
- 단계가 끝날 때마다 다음 단계 전에 큐가 0으로 돌아왔는지 "큐 대기 건수" 패널로 확인합니다.
- k6 종료 코드가 0이 아니어도(기준 미달) 결과 파일은 저장됩니다. 기준 미달도 결과로 적습니다.

| 모드 | 목표 RPS | 실제 RPS | p95(ms) | 1차 실패율 | 처리 지연 최대(초) |
|---|---|---|---|---|---|
| sync (전) | 10 / 50 / 100 / 150 | REPORT 7.2 | REPORT 7.2 | REPORT 7.2 | - |
| sync·async 스트레스 | 150 / 250 / 350 / 450 | REPORT 7.2 | REPORT 7.2 | REPORT 7.2 | REPORT 7.2 |

## 3. 복제 비교 (M6): 비동기 vs 동기

앱은 `async`로 둡니다. Primary(db-2)에서 모드를 바꾸고 같은 k6를 돌립니다. 시간이 부족하면 단계를 줄여도 되지만 두 번 모두 같은 단계로 합니다.

```bash
ssh hb-db-2 bash /srv/hookbook/sync-mode.sh async     # PC에서 실행. status로 확인
```
```bash
bash /srv/hookbook/k6/run.sh repl-async "30:120,100:180"    # bastion
```
```bash
ssh hb-db-2 bash /srv/hookbook/sync-mode.sh sync
```
```bash
bash /srv/hookbook/k6/run.sh repl-sync "30:120,100:180"     # bastion
```
```bash
ssh hb-db-2 bash /srv/hookbook/sync-mode.sh async     # 끝나면 반드시 비동기로 되돌림
```

> 동기 모드에서 복제본(db-1)이 멈추면 Primary의 쓰기가 멈춥니다 (12/9 로컬 확인). 측정 중 db-1을 건드리지 않습니다.

| 복제 | 목표 RPS | 실제 RPS | p95(ms) | 1차 실패율 | 복제 지연 최대 |
|---|---|---|---|---|---|
| async | 150 / 300 (실제 측정 조건) | REPORT 7.4 | REPORT 7.4 | REPORT 7.4 | - |
| sync | 150 / 300 (실제 측정 조건) | REPORT 7.4 | REPORT 7.4 | REPORT 7.4 | - |

## 4. S1 진입점 장애 (app-1 다운)

### 4.1 개선 전: `entry_mode = "direct"`
```powershell
.\scripts\s1.ps1 -Mode direct -Fault drop
```
- 기본: 기준 30초 → app-1 장애 90초(사람이 알아채고 복구하는 시간 가정) → 복구 후 60초. 배경 부하 30 RPS.
- 예상: 장애 90초 동안 전부 실패 → 중단 시간 ≈ 장애 유지 시간 + 앱 재시작 시간.
- `-Fault stop`(app-1 컨테이너 정지)도 되지만, "VM이 응답 없음"에 가까운 것은 `drop`입니다.

### 4.2 진입점 전환 (사람이 Terraform)
```powershell
terraform -chdir=terraform plan -var entry_mode=lb -out s1-lb.plan
```
- 이 plan 결과(포트 포워딩 삭제 → LB 규칙 생성)가 S1의 "Terraform 변경 내역" 증거입니다. `scenarios/S1/`에 저장합니다.
- 확인 뒤 사람이 apply. tfvars를 쓰고 있다면 `entry_mode = "lb"`로 바꿔 같은 방식으로.
- SCOPE.md 2.2는 `"vip"`(keepalived)였지만 실제 Terraform 값은 `"lb"`(CloudStack 가상 라우터 LB)입니다 (Phase 3에서 바꾼 내용).

### 4.3 전환 직후 확인 (중요: 403 위험)
CloudStack 가상 라우터 LB는 TCP를 대신 받아 다시 연결(프록시)하는 방식일 가능성이 큽니다. 그러면 app의 HAProxy가 보는 출발지가 bastion(10.10.1.x)이 아니라 **가상 라우터의 주소**가 되어, `webhook_src.lst`(10.10.1.0/24) 검사에서 모든 웹훅이 **403**이 됩니다.

bastion에서:
```bash
bash /srv/hookbook/k6/run.sh lb-check "5:20"
```
app-1에서 출발지 주소 보기:
```bash
cd /srv/hookbook && docker compose logs --since 2m haproxy | tail -5
```

| 결과 | 뜻 / 할 일 |
|---|---|
| `first_try_fail_rate=0`, 로그 출발지가 10.10.1.10 | 출발지 유지됨. 그대로 4.4 진행 |
| 403, 로그 출발지가 10.10.2.x (가상 라우터) | `config/app/webhook_src.lst`에 그 주소 /32를 추가하고 app 재배포. 보고서에 "LB 뒤에서는 출발지 제한이 가상 라우터 주소 단위로 약해짐"을 트레이드오프로 적음. **주소를 알려 주시면 파일 수정은 제가 합니다** |

### 4.4 개선 후: `entry_mode = "lb"`
```powershell
.\scripts\s1.ps1 -Mode lb -Fault drop
```
- 예상: 장애 동안 응답이 app-2로 넘어감 (`X-Served-By`는 api 노드라서 app-1·app-2가 섞여 보임. 진입 HAProxy가 어느 VM인지는 HAProxy 로그로 봄).

### 4.5 LB 헬스체크 설정 확인 결과
| 확인 | 결과 |
|---|---|
| Terraform provider 0.7.0 | `cloudstack_loadbalancer_rule`에는 `algorithm`, 포트, `member_ids`만 있고 **헬스체크 자원·인자가 없음** (provider 바이너리의 자원 목록으로 확인) |
| CloudStack 가상 라우터 LB | 헬스체크 정책 API(`createLBHealthCheckPolicy`)는 있지만 provider로 만들 수 없고, 콘솔에서 만드는 것은 과제 규칙상 하지 않음 |
| 그래서 | 헬스체크가 있는지는 **실측으로 판단**: 4.4에서 장애 동안 실패가 잠깐 뒤 멈추면 LB가 app-1을 빼는 것(헬스체크 있음). 장애 내내 약 절반이 실패하면 LB가 죽은 app-1로 계속 보내는 것(헬스체크 없음) |
| 헬스체크 없음일 때 | 보고서에 한계로 적고, 개선안으로 SCOPE 원안의 VIP + keepalived(`track_script`로 HAProxy 확인)를 적음. 이번 마감 안에는 하지 않음 |
| 앱 안쪽 | app의 HAProxy는 `/readyz` 2초 간격, 2번 실패 시 제외(`inter 2s fall 2 rise 2`). 그래서 api만 죽은 경우는 반대편 app의 api로 넘어감 |

| 방식 | 장애 | 중단 시간 (첫 실패 → 다시 성공) | 장애 중 성공률 | 헬스체크 판단 |
|---|---|---|---|---|
| direct (전) | drop 90초 | 94.2초 | REPORT 8.1 | - |
| lb (후) | drop 90초 | 4.0초 (12/12 재측정 6.0초) | REPORT 8.1 | REPORT 8.1 |

## 5. SLO와 알림 (Prometheus Alerts 화면)

목표값은 모두 PLAN.md 2.2·8.4 값입니다 (2026-12-12 확정).

| SLI (기록 규칙) | 목표 | 알림 |
|---|---|---|
| `hb:webhook_success_ratio:rate5m` 수신 성공률 = 2xx ÷ (2xx + 5xx), 4xx 제외 (보안은 `BadSignatureSpike`) | ≥ 99.9% | `ErrorBudgetFastBurn` (1시간 소진 속도 > 14.4) |
| `hb:webhook_latency_p95:rate1m` 수신 p95 | ≤ 300ms | `WebhookLatencyP95High` (2분) |
| `hb:processing_lag_p95:5m` 처리 지연 p95 | ≤ 5초 | `QueueLagHigh` (지연 > 30초 1분) |
| `hb:webhook_5xx_ratio:rate1m` | - | `WebhookErrorRateHigh` (> 1% 1분) |
| `up{job="api"}` | - | `AppInstanceDown` (30초) — S1에서 울려야 함 |
| `pg_up`, `pg_replication_is_replica` | - | `PostgresPrimaryDown`, `PostgresTwoPrimaries` |
| `pg_replication_lag_seconds` | - | `ReplicationLagHigh` (> 30초) |
| `hb_webhook_requests_total{result="bad_signature"}` | - | `BadSignatureSpike` (분당 20건, S4) |
| `hb_pg_verify_failures_total` | - | `ForgedEventRejected` (S4) |

- PLAN.md 8.4의 `up{job="app"}`은 실제 수집 job 이름에 맞춰 `job="api"`로 썼습니다.
- 진입점 자체가 죽으면 앱에 요청이 오지 않아 앱 지표에는 실패가 안 보입니다. S1 중단 시간은 probe·k6 결과로 잽니다.
- S1 중에 `AppInstanceDown`이 Pending → Firing 되는 화면을 캡처합니다 (`evidence/07-slo/`).

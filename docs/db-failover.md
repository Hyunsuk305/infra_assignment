# DB 이중화·페일오버·백업 절차 (12/9, docs/SCOPE.md 1장·3장)

| 항목 | 값 |
|---|---|
| Primary (처음) | db-1 `10.10.3.11` |
| 복제본 | db-2 `10.10.3.12`, PostgreSQL 스트리밍 복제 (물리), 기본 **비동기** |
| 복제 계정 | `hb_repl` (REPLICATION LOGIN). 비밀번호는 db `.env`의 `HB_REPL_PASSWORD` |
| 복제 접속 허용 | pg_hba: `replication hb_repl` 줄 2개 (`10.10.3.11/32`, `10.10.3.12/32`, 줄마다 주소 하나, 12/9 변경 — 페일오버하면 역할이 바뀌므로). ACL: db 티어 5432를 db-1 /32, db-2 /32 규칙 2개로 허용 (규칙당 CIDR 하나) |
| 앱 접속 | `DB_HOSTS=10.10.3.11,10.10.3.12` → `target_session_attrs=read-write`로 쓰기 가능한 쪽만 고름 |
| 승격 | 사람이 `scripts/failover.ps1` 실행 (자동 승격 없음) |

스크립트 (VM의 `/srv/hookbook/`에 `scripts/deploy.ps1`이 올림)

| 파일 | 실행 위치 | 하는 일 |
|---|---|---|
| `config/db/setup-primary.sh` | Primary (deploy.ps1이 자동 실행) | `hb_repl` 생성·비밀번호 맞춤, `hb_readonly` 시퀀스 조회 권한. 복제본에서는 건너뜀 |
| `config/db/init-standby.sh <Primary IP> [--rebuild]` | 복제본 (deploy.ps1이 hb-db-2에 자동 실행) | 데이터 폴더가 비어 있으면 `pg_basebackup -R -X stream`으로 복사 후 시작 |
| `config/db/sync-mode.sh status\|sync\|async` | Primary | 동기/비동기 전환 (`synchronous_standby_names`) |
| `config/db/failover.sh fence\|promote\|status` | 각 DB VM | 페일오버 단계. 시각을 `date +%T.%3N`으로 찍음 |
| `scripts/failover.ps1` | PC | db-1 fence → db-2 promote → app-1 `/readyz` 200 대기 |
| `config/backup/backup.sh`, `restore.sh` | bastion | 5분 백업, 복구 시험 |

## 1. 처음 구성

| 순서 | 어디서 | 명령 |
|---|---|---|
| 1 | PC | `.deploy/hb-db-2.env`를 `hb-db-1.env`와 같은 내용으로 만들고, 두 파일에 `HB_REPL_PASSWORD` 추가 |
| 2 | PC | `.\scripts\deploy.ps1 -Hosts hb-db-1,hb-db-2` (db-1: up → check-init → setup-primary, db-2: init-standby) |
| 3 | PC | `ssh hb-db-1 bash /srv/hookbook/sync-mode.sh status` → `10.10.3.12 \| streaming \| async` 이면 성공 |

## 2. 동기/비동기 비교 (보고서 7.4, M6)

| 모드 | 명령 (Primary에서) | 커밋이 끝나는 시점 | 예상 |
|---|---|---|---|
| 비동기 (기본) | `bash /srv/hookbook/sync-mode.sh async` | Primary WAL 기록 | 지연 낮음. Primary 장애 시 아직 안 넘어간 몇 건 유실 가능 (RPO > 0) |
| 동기 | `bash /srv/hookbook/sync-mode.sh sync` | 복제본 WAL 기록(flush)까지 | 지연 높음. RPO 0. **복제본이 멈추면 Primary 쓰기도 멈춤** |

- `synchronous_standby_names = '*'` (접속한 복제본 아무거나 1대). 복제본이 db-2 하나라 이름을 맞추지 않습니다.
- 측정값은 `docs/REPORT.md` 7.3(12/9 페일오버)·7.4(12/11 복제 모드 비교)에 있습니다.
- 동기 모드에서 복제본 정지 → 쓰기 멈춤을 확인한 뒤에는 반드시 `async`로 되돌립니다.

## 3. 페일오버 (db-1 → db-2, M5)

```powershell
.\scripts\failover.ps1
```

| 단계 | VM | 하는 일 | 찍히는 시각 |
|---|---|---|---|
| fence 1~2 | db-1 | 중지 직전 WAL 위치 출력 → `docker compose stop postgres` (정상 종료) | 시작, 중지 완료 |
| fence 3 | db-1 | 데이터 폴더에 `standby.signal` 생성 (아래 펜싱) | 펜싱 완료 |
| promote 1~3 | db-2 | 받은·적용한 WAL 위치 출력 → `pg_promote(true, 60)` → `pg_is_in_recovery() = false` 확인 | 승격 시작, 완료, 쓰기 가능 |
| promote 4 | db-2 | `synchronous_standby_names` 해제 (복제본이 없는데 동기 설정이 남아 있으면 모든 커밋이 멈춤) | 해제 |
| 확인 | app-1 | `/readyz`가 200이 될 때까지 0.5초 간격 | 200 시각 |

- RPO 확인: fence의 "중지 직전 WAL 위치" ≤ promote의 "받은 WAL"이면 넘어가지 못한 WAL이 없습니다.
- 앱 쪽: api는 쓰기 실패 동안 503 → Mock PG가 같은 `event_id`로 재시도, worker는 DB 오류 시 1초 쉬고 재시도. 커넥션 풀은 `pool_pre_ping=True`라 끊긴 커넥션을 버리고 새로 접속하며, 새 접속은 `target_session_attrs=read-write`로 승격된 db-2를 고릅니다. **코드 수정 없음.**
- VM 시계가 다르면 단계 사이 간격이 틀어집니다. 측정 전 `timedatectl`로 확인합니다.
- db-1 VM 자체가 죽어 접속할 수 없으면 `.\scripts\failover.ps1 -SkipFence`. 이때 db-1이 돌아오면 **켜지기 전에** 4장의 펜싱을 해야 합니다.

## 4. 스플릿 브레인 방지 (승격 뒤 db-1이 다시 켜질 때)

스플릿 브레인: db-1과 db-2가 둘 다 쓰기 가능한 Primary가 되어, 앱 일부는 db-1에, 일부는 db-2에 쓰는 상태. 두 DB의 데이터가 갈라져서 합칠 수 없습니다.

| 겹 | 방법 | 막는 것 |
|---|---|---|
| ① 펜싱 | `failover.sh fence`가 db-1 데이터 폴더에 `standby.signal`을 둠 | 누가 `docker compose up`(또는 `deploy.ps1 -Hosts hb-db-1`)을 해도 db-1은 recovery(읽기 전용)로 뜸 |
| ② 자동 재시작 막기 | `docker compose stop`으로 멈춤 → `restart: unless-stopped`여도 VM 재부팅 뒤 자동으로 켜지지 않음 | 재부팅으로 옛 Primary가 그대로 살아나는 것 |
| ③ 앱 쪽 확인 | `target_session_attrs=read-write` | 읽기 전용 DB에는 앱이 붙지 않음 (①과 함께 동작) |
| ④ 절차 | db-1은 아래 "되살리기"로만 다시 씀. `-ResetDb`, `docker compose up`을 db-1에 바로 하지 않음. 페일오버 뒤 `deploy.ps1`은 `-PrimaryDb 10.10.3.12`로 실행 | 사람 실수 |

확인: `ssh hb-db-1 bash /srv/hookbook/failover.sh status` → "복제본(recovery)" 또는 "postgres 멈춤, standby.signal 있음(펜싱됨)"이어야 합니다.

①은 db-1 VM에 접속할 수 있을 때만 됩니다. 접속할 수 없는 장애라면, db-1이 돌아왔을 때 컨테이너가 켜져 있는지부터 보고 바로 `failover.sh fence`를 실행합니다. 상용 환경이라면 이 부분을 사람 대신 해 줄 장치(전원 차단 STONITH, Patroni 같은 합의 기반 관리자)를 둡니다.

### db-1을 db-2의 복제본으로 되살리기

| 순서 | 어디서 | 명령 |
|---|---|---|
| 1 | db-2 (지금 Primary) | 아래 "1번 명령". 저장소 `config/db/pg_hba.conf`에는 두 주소가 모두 있으므로, 12/9 이후 버전으로 배포한 VM이면 줄이 이미 있어 추가되지 않고 reload만 됨 |
| 2 | db-1 | `bash /srv/hookbook/init-standby.sh 10.10.3.12 --rebuild` → `REBUILD` 입력. db-1 데이터 폴더를 비우고 db-2에서 다시 복사 (pg_rewind 대신 전체 복사: 데이터가 작아 단순한 쪽 선택) |
| 3 | db-2 | `bash /srv/hookbook/sync-mode.sh status` → `10.10.3.11 \| streaming` |

1번 명령 (db-2에서, bash):
```bash
cd /srv/hookbook
# 조건을 'replication ... 주소'로 좁힘: 주소만으로 찾으면 주석 줄에 걸려 추가를 건너뛸 수 있음 (12/9 사례)
grep -qE '^host[[:space:]]+replication[[:space:]].*10\.10\.3\.11/32' pg_hba.conf \
  || echo 'host    replication  hb_repl   10.10.3.11/32  scram-sha-256' >> pg_hba.conf
chmod a+r pg_hba.conf
docker compose exec -T postgres psql -U hb_admin -d hookbook -tAc "SELECT pg_reload_conf()"
# 적용 확인: 10.10.3.11, 10.10.3.12 두 줄이 보이고 error 칸이 비어 있어야 함
docker compose exec -T postgres psql -U hb_admin -d hookbook -c "SELECT line_number, address, error FROM pg_hba_file_rules WHERE 'hb_repl' = ANY(user_name)"
```
`config/db/pg_hba.conf`에 두 주소가 모두 있으므로 `deploy.ps1`로 다시 배포해도 복제 허용 줄은 사라지지 않습니다.

## 5. 백업·복구 시험 (bastion)

| 항목 | 내용 |
|---|---|
| 주기 | `hb-backup.timer` 5분 (`OnCalendar=*:0/5`). 설치·활성화는 `deploy.ps1`의 bastion 준비 단계 |
| 대상 | `BACKUP_DB_HOSTS`(기본 `10.10.3.11,10.10.3.12`) 중 쓰기 가능한 쪽 |
| 저장 | `/srv/backup/pg/hookbook-YYYYmmdd-HHMMSS.dump` + `.counts` (같은 스냅숏의 테이블별 행 수) |
| 보관 | 최신 `BACKUP_KEEP`개 (기본 24 = 2시간) |
| 로그 | `journalctl -u hb-backup --no-pager -n 20` |

복구 시험:
```bash
sudo bash /srv/hookbook/backup/restore.sh            # 가장 최근 백업
```
- 운영 DB는 건드리지 않고, 포트를 열지 않는 임시 컨테이너(`hb-restore-test`)에 복원한 뒤 지웁니다.
- 출력: 테이블별 "백업 시점 / 복원 결과 / 일치 / 원본(지금)", 걸린 시간(임시 DB 준비 + 복원 + 행 수 확인).
- RTO에 쓸 값은 "복원" 시간(데이터 크기에 따라 늘어남), RPO는 "원본(지금) − 백업 시점" 행 수입니다. 수치는 `docs/REPORT.md` 7.5 (2차 12/10: 35만 건 복원 13.49초, 행 수 일치).

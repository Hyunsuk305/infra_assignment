#!/bin/bash
# backup.sh·restore.sh 공용: bastion의 /srv/hookbook/.env에서 값을 읽고 DB 접속 환경 변수를 만듭니다.

ENV_FILE="${ENV_FILE:-/srv/hookbook/.env}"
PG_IMAGE="${PG_IMAGE:-postgres:17.12}"
BACKUP_DIR="${BACKUP_DIR:-/srv/backup/pg}"

# .env에서 KEY=값 읽기 (docker compose처럼 공백 뒤 # 주석은 무시)
env_get() {
  sed -n "s/^$1=//p" "$ENV_FILE" | tail -1 | sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//'
}

# 테이블별 행 수 (public 스키마의 모든 테이블, "테이블|행 수" 형식). 백업 시점과 복원 결과를 같은 쿼리로 셈
COUNT_SQL="SELECT table_name || '|' || (xpath('/row/c/text()',
  query_to_xml(format('SELECT count(*) AS c FROM %I.%I', table_schema, table_name), false, true, '')))[1]::text
  FROM information_schema.tables
 WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
 ORDER BY table_name"

# 원본 DB 접속: 두 DB 중 쓰기 가능한(Primary) 쪽 → 페일오버 뒤에도 그대로 동작
export PGHOST="$(env_get BACKUP_DB_HOSTS)"
export PGHOST="${PGHOST:-10.10.3.11,10.10.3.12}"
export PGPORT=5432 PGDATABASE=hookbook PGUSER=hb_readonly PGTARGETSESSIONATTRS=read-write PGCONNECT_TIMEOUT=3
PGPASSWORD="$(env_get BACKUP_DB_PASSWORD)"
export PGPASSWORD
[ -n "$PGPASSWORD" ] || { echo "$ENV_FILE 에 BACKUP_DB_PASSWORD가 없습니다." >&2; exit 1; }

# 접속 정보는 환경 변수로만 컨테이너에 넘김 (명령줄·파일에 비밀번호를 남기지 않음)
PG_ENV_ARGS=(-e PGHOST -e PGPORT -e PGDATABASE -e PGUSER -e PGPASSWORD -e PGTARGETSESSIONATTRS -e PGCONNECT_TIMEOUT)

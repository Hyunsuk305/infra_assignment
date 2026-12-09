#!/bin/bash
# 복제본(standby) 시작: Primary에서 pg_basebackup -R로 데이터 폴더를 받아 온 뒤 docker compose up.
#   bash init-standby.sh <Primary IP>            # 데이터 폴더가 비어 있을 때만 복사, 이미 있으면 그대로 시작
#   bash init-standby.sh <Primary IP> --rebuild  # 데이터 폴더를 비우고 다시 복사 (확인 입력 필요, 데이터 삭제)
# 처음 구성: db-2에서 `bash init-standby.sh 10.10.3.11` (scripts/deploy.ps1이 hb-db-2 배포 때 실행)
# 페일오버 뒤 db-1을 db-2의 복제본으로: docs/db-failover.md 4장
set -euo pipefail
cd "$(dirname "$0")"

PRIMARY="${1:?사용법: bash init-standby.sh <Primary IP> [--rebuild]}"
REBUILD="${2:-}"
PGDATA_HOST=/srv/data/pgdata

ts() { date +%T.%3N; }
# stdin을 막음: 막지 않으면 docker compose exec가 아래 확인 입력(REBUILD)까지 읽어 버림
psql_admin() { docker compose exec -T postgres psql -U hb_admin -d hookbook -tAX "$@" </dev/null; }

findmnt /srv/data >/dev/null || { echo "/srv/data가 마운트되어 있지 않습니다 (deploy.ps1의 준비 단계 확인)." >&2; exit 1; }
sudo mkdir -p "$PGDATA_HOST"

if [ "$REBUILD" = "--rebuild" ]; then
  # 지금 이 VM이 쓰기 가능한 Primary면 거부 (Primary 데이터를 지우는 사고 방지)
  if docker compose ps --status running --services 2>/dev/null </dev/null | grep -qx postgres \
     && [ "$(psql_admin -c 'SELECT pg_is_in_recovery()' 2>/dev/null)" = "f" ]; then
    echo "이 VM의 postgres가 쓰기 가능한 Primary로 실행 중입니다. 복제본으로 다시 만들 수 없습니다." >&2
    exit 1
  fi
  echo "$(hostname)의 $PGDATA_HOST 를 비우고 $PRIMARY 에서 다시 복사합니다. 이 VM의 DB 데이터는 사라집니다."
  read -r -p "계속하려면 REBUILD 입력: " answer
  [ "$answer" = "REBUILD" ] || { echo "취소했습니다."; exit 1; }
  docker compose rm -s -f postgres
  sudo find "$PGDATA_HOST" -mindepth 1 -delete
fi

if [ -n "$(sudo ls -A "$PGDATA_HOST")" ]; then
  echo "[$(ts)] 데이터 폴더가 이미 있음 → 복사하지 않고 시작합니다."
else
  echo "[$(ts)] pg_basebackup 시작: $PRIMARY → $PGDATA_HOST"
  # 컨테이너 안 postgres 사용자(uid 999)가 쓸 수 있게 소유자를 맞춤
  sudo chown 999:999 "$PGDATA_HOST"
  sudo chmod 700 "$PGDATA_HOST"
  # -R: standby.signal + primary_conninfo(postgresql.auto.conf) 작성
  # -X stream: 복사하는 동안 생긴 WAL도 함께 받음, -c fast: Primary에서 바로 체크포인트
  # 비밀번호는 컨테이너 환경 변수 HB_REPL_PASSWORD(.env)에서 읽음
  docker compose run --rm --no-deps -T --user postgres --entrypoint sh postgres -c \
    'PGPASSWORD="$HB_REPL_PASSWORD" exec pg_basebackup -h "$0" -p 5432 -U hb_repl \
       -D /var/lib/postgresql/data -R -X stream -c fast --progress' "$PRIMARY"
  echo "[$(ts)] pg_basebackup 완료"
fi

docker compose up -d

# 복제본으로 떴는지 확인 (최대 60초)
for _ in $(seq 1 30); do
  state=$(psql_admin -c "SELECT pg_is_in_recovery()::text || ',' || coalesce((SELECT status FROM pg_stat_wal_receiver), 'none')" 2>/dev/null || true)
  case "$state" in
    true,streaming) echo "[$(ts)] 복제본 동작 중: recovery=true, wal_receiver=streaming"; exit 0 ;;
    false,*) echo "[$(ts)] 이 VM은 쓰기 가능한 Primary입니다 (승격된 상태). 복제본이 아닙니다."; exit 0 ;;
  esac
  sleep 2
done
echo "복제 상태를 확인하지 못했습니다 (마지막 값: ${state:-접속 실패})." >&2
echo "  docker compose logs postgres | tail -50 으로 원인을 보세요 (비밀번호, pg_hba, ACL 5432)." >&2
exit 1

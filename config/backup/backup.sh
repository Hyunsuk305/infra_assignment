#!/bin/bash
# bastion: 5분마다 pg_dump -Fc → /srv/backup/pg, 최근 BACKUP_KEEP개(기본 24 = 2시간)만 보관 (docs/SCOPE.md 3장)
# systemd timer(hb-backup.timer)가 실행. 손으로 한 번 실행: sudo bash /srv/hookbook/backup/backup.sh
# 결과: hookbook-<시각>.dump (복원용) + hookbook-<시각>.counts (덤프와 같은 스냅숏의 테이블별 행 수, restore.sh가 비교)
set -euo pipefail
source "$(dirname "$0")/lib.sh"

KEEP="$(env_get BACKUP_KEEP)"; KEEP="${KEEP:-24}"
NAME="hookbook-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP_DIR"
start=$(date +%s.%N)
# 실패하면 이번 회차의 쓰다 만 파일을 지움
trap 'rm -f "$BACKUP_DIR/$NAME".*.tmp' EXIT

# 행 수와 덤프를 같은 스냅숏에서 얻기:
#   psql로 REPEATABLE READ 트랜잭션을 열어 pg_export_snapshot() → 그 안에서 행 수 → pg_dump --snapshot
docker run --rm -i "${PG_ENV_ARGS[@]}" -e NAME="$NAME" -e COUNT_SQL="$COUNT_SQL" \
  -v "$BACKUP_DIR:/backup" --entrypoint bash "$PG_IMAGE" -s <<'INNER'
set -euo pipefail
coproc PSQL { psql -qAtX -v ON_ERROR_STOP=1; }
echo "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SELECT pg_export_snapshot();" >&"${PSQL[1]}"
read -r -t 30 SNAP <&"${PSQL[0]}"
echo "$COUNT_SQL; SELECT '__end__';" >&"${PSQL[1]}"
: > "/backup/$NAME.counts.tmp"
while read -r -t 120 line <&"${PSQL[0]}"; do
  [ "$line" = "__end__" ] && break
  echo "$line" >> "/backup/$NAME.counts.tmp"
done
pg_dump -Fc --snapshot="$SNAP" --no-owner --no-privileges -f "/backup/$NAME.dump.tmp"
echo "COMMIT;" >&"${PSQL[1]}"
exec {PSQL[1]}>&-
wait
# 다 쓴 뒤에 이름을 바꿈 → restore.sh가 쓰다 만 파일을 고르지 않음
mv "/backup/$NAME.counts.tmp" "/backup/$NAME.counts"
mv "/backup/$NAME.dump.tmp" "/backup/$NAME.dump"
INNER

elapsed=$(awk -v s="$start" -v e="$(date +%s.%N)" 'BEGIN{printf "%.1f", e-s}')
size=$(du -h "$BACKUP_DIR/$NAME.dump" | cut -f1)
echo "[$(date +%T.%3N)] 백업 완료 $NAME.dump ($size, ${elapsed}초) 행 수: $(tr '\n' ' ' < "$BACKUP_DIR/$NAME.counts")"

# 보관 개수 제한: 최신 KEEP개만 남기고 짝(.counts)과 함께 지움. 실패로 남은 .tmp도 정리
ls -1t "$BACKUP_DIR"/hookbook-*.dump 2>/dev/null | tail -n +"$((KEEP + 1))" | while read -r old; do
  rm -f "$old" "${old%.dump}.counts"
  echo "  보관 개수($KEEP) 초과로 삭제: $(basename "$old")"
done
find "$BACKUP_DIR" -name '*.tmp' -mmin +10 -delete

#!/bin/bash
# 복구 시험 (bastion): 백업을 별도 임시 DB(컨테이너)에 복원 → 백업 시점 행 수와 비교 → 걸린 시간 출력
#   sudo bash /srv/hookbook/backup/restore.sh                 # 가장 최근 백업
#   sudo bash /srv/hookbook/backup/restore.sh hookbook-20261209-153000.dump
# 운영 DB(db-1·db-2)는 건드리지 않습니다. 임시 컨테이너는 끝나면 지웁니다.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

ts() { date +%T.%3N; }
secs() { awk -v s="$1" -v e="$2" 'BEGIN{printf "%.2f", e-s}'; }

DUMP="${1:-$(ls -1t "$BACKUP_DIR"/hookbook-*.dump 2>/dev/null | head -1)}"
[ -n "$DUMP" ] || { echo "$BACKUP_DIR 에 백업이 없습니다." >&2; exit 1; }
DUMP="$BACKUP_DIR/$(basename "$DUMP")"
COUNTS="${DUMP%.dump}.counts"
[ -f "$DUMP" ] && [ -f "$COUNTS" ] || { echo "$DUMP 또는 $COUNTS 가 없습니다." >&2; exit 1; }

C=hb-restore-test
docker rm -f "$C" >/dev/null 2>&1 || true
trap 'docker rm -f "$C" >/dev/null 2>&1 || true' EXIT

echo "[$(ts)] 복구 시험 시작: $(basename "$DUMP") ($(du -h "$DUMP" | cut -f1))"
t0=$(date +%s.%N)
# 포트를 열지 않는 임시 DB. 컨테이너 안 소켓으로만 접속하므로 비밀번호 없이(trust) 띄움
docker run -d --name "$C" -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=hookbook \
  -v "$BACKUP_DIR:/backup:ro" "$PG_IMAGE" >/dev/null
for _ in $(seq 1 60); do
  # 초기화 중 임시 서버가 아니라 최종 서버가 뜰 때까지 (initdb 끝난 뒤 로그에 두 번째 ready 문구)
  if [ "$(docker logs "$C" 2>&1 | grep -c 'database system is ready to accept connections')" -ge 2 ] \
     && docker exec "$C" pg_isready -U postgres -d hookbook >/dev/null 2>&1; then break; fi
  sleep 0.5
done
t1=$(date +%s.%N)
echo "[$(ts)] 임시 DB 준비 ($(secs "$t0" "$t1")초)"

docker exec "$C" pg_restore -U postgres -d hookbook --no-owner --no-privileges --exit-on-error \
  "/backup/$(basename "$DUMP")"
t2=$(date +%s.%N)
echo "[$(ts)] pg_restore 완료 ($(secs "$t1" "$t2")초)"

restored=$(docker exec "$C" psql -U postgres -d hookbook -qAtX -c "$COUNT_SQL")
t3=$(date +%s.%N)

# 원본 지금 행 수 (참고: 백업 뒤에 들어온 건수 = 이 백업으로 복구하면 잃는 양)
live=$(docker run --rm "${PG_ENV_ARGS[@]}" "$PG_IMAGE" psql -qAtX -c "$COUNT_SQL" 2>/dev/null || echo "")

echo
printf '%-18s %14s %14s %8s %14s\n' "테이블" "백업 시점" "복원 결과" "일치" "원본(지금)"
ok=1
while IFS='|' read -r table expected; do
  got=$(echo "$restored" | awk -F'|' -v t="$table" '$1==t{print $2}')
  now=$(echo "$live" | awk -F'|' -v t="$table" '$1==t{print $2}')
  if [ "$got" = "$expected" ]; then mark=OK; else mark=다름; ok=0; fi
  printf '%-18s %14s %14s %8s %14s\n' "$table" "$expected" "${got:-없음}" "$mark" "${now:-접속 실패}"
done < "$COUNTS"

echo
echo "걸린 시간: 임시 DB 준비 $(secs "$t0" "$t1")초 + 복원 $(secs "$t1" "$t2")초 + 행 수 확인 $(secs "$t2" "$t3")초 = 합계 $(secs "$t0" "$t3")초"
backup_time=$(basename "$DUMP" .dump | sed -E 's/hookbook-([0-9]{4})([0-9]{2})([0-9]{2})-([0-9]{2})([0-9]{2})([0-9]{2})/\1-\2-\3 \4:\5:\6/')
echo "백업 시각: $backup_time (원본(지금) - 백업 시점 = 이 백업으로 복구하면 잃는 행 수)"
if [ "$ok" = 1 ]; then echo "결과: 복원 성공, 백업 시점 행 수와 모두 일치"; else echo "결과: 행 수 불일치" >&2; exit 1; fi

#!/bin/bash
# 복제 모드 전환 (Primary에서 실행). 보고서 7.4의 동기/비동기 비교용.
#   bash sync-mode.sh status   # 지금 모드와 복제본 상태
#   bash sync-mode.sh sync     # 동기: 커밋이 복제본의 WAL 기록(flush)까지 기다림 → RPO 0, 지연↑
#   bash sync-mode.sh async    # 비동기(기본): 커밋은 Primary에서만 끝남 → 지연↓, 장애 시 마지막 몇 건 유실 가능
# 주의: 동기 모드에서 복제본이 멈추면 Primary의 쓰기(커밋)도 멈춥니다. 되돌리려면 async로 바꾸면 됩니다.
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-status}"
psql_admin() { docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U hb_admin -d hookbook -tAX "$@" </dev/null; }

if [ "$(psql_admin -c 'SELECT pg_is_in_recovery()')" = "t" ]; then
  echo "이 VM은 복제본입니다. Primary에서 실행하세요." >&2
  exit 1
fi

case "$MODE" in
  # '*' = 접속한 복제본 아무거나 1대 (복제본이 db-2 하나뿐이므로 이름을 맞출 필요 없음)
  sync)  psql_admin -c "ALTER SYSTEM SET synchronous_standby_names = '*'" -c "SELECT pg_reload_conf()" >/dev/null ;;
  async) psql_admin -c "ALTER SYSTEM RESET synchronous_standby_names" -c "SELECT pg_reload_conf()" >/dev/null ;;
  status) ;;
  *) echo "사용법: bash sync-mode.sh status|sync|async" >&2; exit 1 ;;
esac

sleep 1  # reload 반영 대기
echo "[$(date +%T.%3N)] synchronous_standby_names = '$(psql_admin -c 'SHOW synchronous_standby_names')'"
echo "복제본 (client_addr | state | sync_state | replay_lag):"
psql_admin -F ' | ' -c "SELECT client_addr, state, sync_state, coalesce(replay_lag::text, '0') FROM pg_stat_replication" \
  | sed 's/^/  /'
[ -n "$(psql_admin -c 'SELECT 1 FROM pg_stat_replication LIMIT 1')" ] || echo "  (연결된 복제본 없음)"

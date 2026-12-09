#!/bin/bash
# DB 페일오버 단계 (VM 안에서 실행). 단계마다 시각을 date +%T.%3N으로 찍습니다.
# 보통은 PC에서 scripts/failover.ps1이 순서대로 부릅니다:
#   1) db-1: bash failover.sh fence    # Primary 중지 + 다시 켜져도 쓰기 불가(standby.signal)로 만듦
#   2) db-2: bash failover.sh promote  # 복제본 승격 → 쓰기 가능
#   bash failover.sh status            # 이 VM의 역할(Primary/복제본)과 WAL 위치
# 스플릿 브레인 방지와 db-1 되살리기: docs/db-failover.md
set -euo pipefail
cd "$(dirname "$0")"

STEP="${1:-status}"
PGDATA_HOST=/srv/data/pgdata
NODE=$(hostname)

ts() { echo "[$(date +%T.%3N)] $NODE: $*"; }
psql_admin() { docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U hb_admin -d hookbook -tAX "$@" </dev/null; }
running() { docker compose ps --status running --services 2>/dev/null </dev/null | grep -qx postgres; }

case "$STEP" in
  fence)
    ts "1/3 Primary 중지 시작"
    if running; then
      # 중지 직전 WAL 위치 (승격 쪽 replay 위치와 비교하면 넘어가지 못한 WAL이 있는지 알 수 있음)
      ts "    중지 직전 WAL 위치: $(psql_admin -c 'SELECT pg_current_wal_lsn()' 2>/dev/null || echo '읽기 실패')"
      # stop은 정상 종료(체크포인트) → restart: unless-stopped여도 VM 재부팅 뒤 자동으로 켜지지 않음
      docker compose stop -t 30 postgres
    else
      ts "    postgres가 이미 멈춰 있음"
    fi
    ts "2/3 Primary 중지 완료"
    # 펜싱: 누가 docker compose up을 해도 recovery(읽기 전용)로 뜨게 standby.signal을 둠
    #   → 앱의 target_session_attrs=read-write가 이 DB를 고르지 않음
    sudo touch "$PGDATA_HOST/standby.signal"
    sudo chown 999:999 "$PGDATA_HOST/standby.signal"
    ts "3/3 펜싱 완료 ($PGDATA_HOST/standby.signal 생성)"
    ;;

  promote)
    ts "1/4 승격 시작"
    if [ "$(psql_admin -c 'SELECT pg_is_in_recovery()')" != "t" ]; then
      ts "이미 쓰기 가능한 Primary입니다. 승격할 필요 없음"
      exit 0
    fi
    ts "    승격 전 받은 WAL: $(psql_admin -c 'SELECT pg_last_wal_receive_lsn()'), 적용한 WAL: $(psql_admin -c 'SELECT pg_last_wal_replay_lsn()')"
    # pg_promote(wait => true, wait_seconds => 60): 승격이 끝날 때까지 기다림
    [ "$(psql_admin -c 'SELECT pg_promote(true, 60)')" = "t" ] || { ts "pg_promote 실패"; exit 1; }
    ts "2/4 pg_promote 완료"
    for _ in $(seq 1 60); do
      [ "$(psql_admin -c 'SELECT pg_is_in_recovery()')" = "f" ] && break
      sleep 0.5
    done
    [ "$(psql_admin -c 'SELECT pg_is_in_recovery()')" = "f" ] || { ts "30초 안에 쓰기 가능 상태가 되지 않음"; exit 1; }
    ts "3/4 쓰기 가능 (pg_is_in_recovery = false), timeline $(psql_admin -c "SELECT ('x' || substr(pg_walfile_name(pg_current_wal_lsn()), 1, 8))::bit(32)::int")"
    # 동기 모드 설정이 basebackup으로 같이 넘어왔다면, 복제본이 없는 지금은 모든 커밋이 멈춤 → 비동기로
    psql_admin -c "ALTER SYSTEM RESET synchronous_standby_names" -c "SELECT pg_reload_conf()" >/dev/null
    ts "4/4 synchronous_standby_names 해제 (복제본 없음 → 비동기)"
    ;;

  status)
    if ! running; then
      ts "postgres 멈춤$( [ -f "$PGDATA_HOST/standby.signal" ] && echo ', standby.signal 있음(펜싱됨)')"
      exit 0
    fi
    if [ "$(psql_admin -c 'SELECT pg_is_in_recovery()')" = "t" ]; then
      ts "복제본(recovery). 받은 WAL $(psql_admin -c 'SELECT pg_last_wal_receive_lsn()'), 적용 $(psql_admin -c 'SELECT pg_last_wal_replay_lsn()'), wal_receiver $(psql_admin -c "SELECT coalesce((SELECT status FROM pg_stat_wal_receiver), 'none')")"
    else
      ts "Primary(쓰기 가능). 현재 WAL $(psql_admin -c 'SELECT pg_current_wal_lsn()'), 복제본 $(psql_admin -c 'SELECT count(*) FROM pg_stat_replication')대"
    fi
    ;;

  *) echo "사용법: bash failover.sh fence|promote|status" >&2; exit 1 ;;
esac

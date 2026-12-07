#!/bin/bash
# db-1: 역할(hb_app, hb_readonly)과 스키마(payment_events)가 만들어졌는지 확인합니다.
# scripts/deploy.ps1이 docker compose up 뒤에 실행. 초기화 중일 수 있어 최대 2분 기다립니다.
#
# postgres 이미지는 init 스크립트(/docker-entrypoint-initdb.d)가 실패해도 데이터 폴더를 남기고,
# 재시작(restart: unless-stopped) 때 "이미 초기화됨"으로 보고 init을 건너뜁니다.
# 그러면 hb_admin만 있고 hb_app·테이블이 없는 DB가 됩니다. 이 스크립트가 그 상태를 잡아냅니다.
set -uo pipefail
cd "$(dirname "$0")"

SQL="SELECT (SELECT count(*) FROM pg_roles WHERE rolname IN ('hb_app','hb_readonly'))::text
        || ',' || (to_regclass('public.payment_events') IS NOT NULL)::text"
out=""
for _ in $(seq 1 60); do
  out=$(docker compose exec -T postgres psql -U hb_admin -d hookbook -tAc "$SQL" 2>/dev/null || true)
  if [ "$out" = "2,true" ]; then
    echo "DB 초기화 확인: 역할 hb_app·hb_readonly 있음, 테이블 있음"
    exit 0
  fi
  sleep 2
done

echo "DB 초기화가 안 되어 있습니다 (결과: ${out:-접속 실패})." >&2
echo "  1) 원인 확인: docker compose logs postgres | grep -iE 'error|fatal|skipping initialization|initdb'" >&2
echo "  2) 데이터가 없으면 PC에서: .\\scripts\\deploy.ps1 -Hosts hb-db-1 -ResetDb" >&2
exit 1

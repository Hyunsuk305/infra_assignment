#!/bin/bash
# Primary 준비 (여러 번 실행해도 됨). scripts/deploy.ps1이 db 배포 때 check-init.sh 다음에 실행합니다.
#   1) 복제 전용 역할 hb_repl을 만들거나 비밀번호를 .env 값으로 맞춤
#   2) 백업 계정 hb_readonly에 시퀀스 조회 권한 (pg_dump에 필요, 002_roles.sql 추가 전에 초기화한 DB용)
# 복제본(recovery 중)에서는 아무것도 하지 않습니다 (Primary의 변경이 복제로 넘어옴).
set -euo pipefail
cd "$(dirname "$0")"

psql_admin() { docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U hb_admin -d hookbook -tAX "$@" </dev/null; }

if [ "$(psql_admin -c 'SELECT pg_is_in_recovery()')" = "t" ]; then
  echo "복제본(recovery 중)이라 Primary 준비를 건너뜁니다."
  exit 0
fi

# 비밀번호는 컨테이너 환경 변수(HB_REPL_PASSWORD, .env에서 옴)로 넘기고, 화면·명령줄에 남기지 않음
docker compose exec -T postgres sh -c 'psql -v ON_ERROR_STOP=1 -U hb_admin -d hookbook -qtAX -v pw="$HB_REPL_PASSWORD"' <<'SQL'
SELECT format(
  CASE WHEN EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'hb_repl')
       THEN 'ALTER ROLE hb_repl WITH REPLICATION LOGIN PASSWORD %L'
       ELSE 'CREATE ROLE hb_repl WITH REPLICATION LOGIN PASSWORD %L' END,
  :'pw') \gexec
SQL
psql_admin -c "GRANT SELECT ON ALL SEQUENCES IN SCHEMA public TO hb_readonly" >/dev/null
echo "Primary 준비 완료: hb_repl(REPLICATION LOGIN, 접속 허용은 pg_hba.conf의 replication 줄), hb_readonly 시퀀스 조회"

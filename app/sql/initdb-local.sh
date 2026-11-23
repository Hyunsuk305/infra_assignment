#!/bin/bash
# docker-compose.local.yml 전용: postgres 컨테이너 첫 실행 때 스키마와 계정을 만듭니다.
set -euo pipefail
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -f /hb-sql/001_init.sql
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
  -v app_password="$HB_APP_PASSWORD" \
  -v readonly_password="$HB_READONLY_PASSWORD" \
  -f /hb-sql/002_roles.sql

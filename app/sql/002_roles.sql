-- DB 계정 분리 (PLAN.md 4.4). 비밀번호는 psql 변수로 받습니다 (파일에 값 없음).
--   psql -v app_password="$HB_APP_PASSWORD" -v readonly_password="$HB_READONLY_PASSWORD" -f 002_roles.sql
-- hb_admin(마이그레이션)은 이 스크립트를 실행하는 소유자 계정입니다.
CREATE ROLE hb_app LOGIN PASSWORD :'app_password';
CREATE ROLE hb_readonly LOGIN PASSWORD :'readonly_password';

GRANT USAGE ON SCHEMA public TO hb_app, hb_readonly;

-- hb_app: 필요한 DML만. DELETE 없음, 감사 로그는 추가만 가능(수정·삭제·조회 불가)
GRANT SELECT, INSERT, UPDATE ON payment_events, settlements TO hb_app;
GRANT INSERT ON admin_audit_log TO hb_app;
GRANT USAGE ON SEQUENCE payment_events_id_seq, admin_audit_log_id_seq TO hb_app;

-- hb_readonly: 조회 + postgres_exporter용 모니터링 권한
-- 시퀀스 조회는 pg_dump(백업)가 시퀀스 현재 값을 읽을 때 필요
GRANT SELECT ON ALL TABLES IN SCHEMA public TO hb_readonly;
GRANT SELECT ON ALL SEQUENCES IN SCHEMA public TO hb_readonly;
GRANT pg_monitor TO hb_readonly;

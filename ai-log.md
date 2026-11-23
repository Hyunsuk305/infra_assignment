# ai-log.md — AI 활용 기록

- 도구: Claude Code (데스크톱 앱), 자동 승인 끔
- 사전 지침: `CLAUDE.md`(작업 규칙·금지 사항·통과 조건), `docs/PLAN.md`(명세·Phase별 작업)
- 각 항목의 "확인한 방법"과 "AI가 틀린 부분"은 사람이 직접 작성합니다.

---

### [2026-11-22] Phase 0 - 저장소 뼈대
- 맡긴 일: 11장 저장소 구조, `.gitignore`, `.env.example`, README·THIRD_PARTY·ai-log 틀, pre-commit 설정
- AI가 만든 것: `.gitignore`, `.env.example`, `.pre-commit-config.yaml`, `README.md`, `THIRD_PARTY.md`, `ai-log.md`, 폴더 구조(빈 폴더는 `.gitkeep`), `CLAUDE.md`·`docs/PLAN.md` 복사
- 실행한 검증: `git check-ignore`로 시크릿 파일 무시 규칙 확인. 사람이 `gitleaks detect --no-git --no-banner` 실행 → no leaks found (2026-11-23)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-11-23] Phase 0 - 명세 Python 버전 변경 (3.12 → 3.14)
- 맡긴 일: 로컬 PC Python(3.14)과 명세(3.12)가 달라서, 명세를 3.14로 맞춤 (사용자 승인 후 진행)
- AI가 만든 것: `CLAUDE.md` 5장, `docs/PLAN.md` 4.1 수정. `pre-commit install`로 git 훅 등록
- 실행한 검증: 저장소에 `3.12` 표기가 남지 않았는지 검색으로 확인. 라이브러리 3.14 설치 가능 여부는 Phase 1에서 확인 예정
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

### [2026-11-23] Phase 1 - 앱 (로컬)
- 맡긴 일: PLAN 4장 앱(웹훅 수신·서명 검증·중복 방지·워커·관리자 API·지표), 5.3 Mock PG, 로컬 compose, 4.10 테스트
- AI가 만든 것:
  - `app/hookbook/` (config, db, signature, schemas, metrics, processing, webhook, admin, main, worker), `app/Dockerfile`, `app/pyproject.toml`
  - `app/sql/001_init.sql`, `002_roles.sql`(DB 계정 분리), `initdb-local.sh`
  - `app/tests/` (conftest, test_signature, test_webhook, test_worker, test_admin)
  - `mock-pg/mockpg/` (main, sender, store), `mock-pg/Dockerfile`, `mock-pg/pyproject.toml`
  - `docker-compose.local.yml`, `docker-compose.test.yml`, `.gitleaks.toml`, `.env.example`(compose용 변수 추가), README 실행 방법, THIRD_PARTY 버전
- 사용자에게 물어서 정한 것: Mock PG 재시도 = 1,2,4,8,16,32초 뒤 60초 간격, 최대 20회 (PLAN 5.3 【가정】의 "간격 6개 vs 최대 8회" 불일치 해소). 워커 지표 포트 8001을 PLAN 3.3 포트 표에 추가 (기존 포트와 겹치지 않음 확인 후 승인)
- 실행한 검증:
  - `ruff check app/ mock-pg/` → All checks passed (처음엔 4건: 줄 길이, import 순서 등 → 수정)
  - `pytest -q` → 24 passed (경고 1: starlette TestClient의 httpx 사용 deprecated)
  - compose 전체 실행 → Mock PG 100건 → 대사 sent 100 / stored 100 / missing 0 / duplicate 0 / settlement_mismatch 0, app-1·app-2 각 50건
  - api 2대 정지 중 20건 발송 → 20건 모두 retrying → 재시작 후 delivered 20, missing 0
  - 위조(bad_signature) 2건 → 401, 관리자 키 틀림 → 401
  - `gitleaks detect --no-git` → 처음엔 `.venv` 안 SQLAlchemy 코드 2건 오탐 → `.gitleaks.toml`로 `.venv` 제외 → no leaks found
- AI가 스스로 잡은 실수: 테스트 DB를 같은 compose 파일의 profile로 넣었더니 시크릿 필수 변수 검사 때문에 시작 안 됨 → 별도 파일로 분리. 재시도 시험 때 `docker compose stop`이 같은 이유로 조용히 실패해서 API가 멈추지 않은 채 "성공"으로 보였음 → `docker stop`으로 다시 시험
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")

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

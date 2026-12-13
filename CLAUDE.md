# CLAUDE.md — 작업 규칙 (Claude Code가 매 세션 먼저 읽는 파일)

이 저장소는 "인프라 설계 및 구축" 최종 과제(개인 과제)입니다.

**`docs/SCOPE.md`가 `docs/PLAN.md`보다 우선합니다 (2026-12-05 범위 축소).**
1. 작업 전에 `docs/SCOPE.md`를 먼저 읽습니다.
2. 그다음 `docs/PLAN.md`에서 해당 Phase의 전체 명세를 읽습니다.
3. 두 문서가 다르면 SCOPE.md를 따릅니다.

## 1. 대화·설명 방식
- 설명은 한국어, 쉬운 말로 합니다.
- 명령어와 단계는 표나 코드 블록으로 보여 줍니다.
- 사용자 PC는 Windows입니다. 로컬에서 실행할 명령은 PowerShell 기준으로 적고, VM 안에서 실행할 명령은 bash로 적습니다.

## 2. 절대 하지 말 것
| 금지 | 이유 |
|---|---|
| `.env`, `*.tfvars`(example 제외), `*.tfstate*`, `clouds.yaml`, `*.pem`, `kubeconfig` 파일을 읽거나 내용을 출력 | 시크릿 노출 시 10점 감점 |
| `terraform apply`, `terraform destroy` 실행 | 사람이 plan을 확인한 뒤 직접 실행 (과제 규칙) |
| VM에 SSH 접속해서 명령 실행 | 사람이 직접 실행. Claude는 스크립트만 작성 |
| 실제 결제대행사 이름·로고·API 형식 사용 | 라이선스·상표 규칙. 웹훅 형식은 `docs/PLAN.md` 4장의 자체 형식만 사용 |
| 실제 개인정보, 실제 카드번호 형식 데이터 사용 | 더미 데이터만 사용 (`m-0001`, `ord-000001` 같은 형식) |
| 실제 공격 도구·악성코드 작성, 외부 시스템 대상 요청 | 시나리오는 본인 환경 + 더미 시크릿 + 모의 로그로만 재현 |
| 측정 수치를 지어내기 | 리포트·README의 수치는 사람이 측정한 값만. 빈칸은 `TBD(측정 필요)`로 둠 |
| 콘솔(웹 화면)에서 자원을 만들라고 안내 | 모든 인프라 자원은 Terraform으로 생성 |

## 3. 시크릿 다루기
- 코드에는 시크릿 값을 넣지 않습니다. 앱은 환경 변수로, Terraform은 `sensitive = true` 변수로 받습니다.
- 예시 파일만 커밋합니다: `.env.example`, `terraform/terraform.tfvars.example` (값은 `CHANGE_ME`).
- 시나리오 S4에서 쓰는 "유출용 시크릿"은 반드시 `DUMMY-LEAK-` 로 시작하는 가짜 값입니다.
- `.gitignore`에 아래가 항상 있어야 합니다:
  ```
  .env
  *.tfvars
  !*.tfvars.example
  *.tfstate
  *.tfstate.*
  .terraform/
  clouds.yaml
  *.pem
  *.key
  node_modules/
  __pycache__/
  ```

## 4. 변경 후 반드시 통과시킬 것 (통과 조건)
변경한 영역에 맞춰 실행하고, 결과를 짧게 보고합니다. 실패하면 고친 뒤 다시 실행합니다.

| 영역 | 명령 |
|---|---|
| Terraform | `terraform fmt -recursive -check` → `terraform validate` → `tflint` → `trivy config terraform/` |
| 정책 | `conftest test --parser hcl2 --combine -p terraform/policy terraform/*.tf` |
| 앱 | `ruff check app/` → `pytest -q` |
| 커밋 전 | `gitleaks detect --no-banner` (또는 `gitleaks git`) |

- tflint·trivy 경고를 조치하지 않을 때는 이유를 `docs/static-analysis.md`에 적습니다.
- `terraform plan`은 사람이 VPN 연결 후 실행합니다. Claude는 plan 결과를 읽고 설명만 합니다.

## 5. 코드 스타일
- Python 3.14, FastAPI, SQLAlchemy 2.x, psycopg 3, pydantic v2.
- 앱은 상태를 갖지 않게(stateless) 만듭니다. 상태는 PostgreSQL에만 둡니다.
- 프론트엔드는 빌드 도구 없이 정적 HTML + 순수 JavaScript로 만듭니다 (`docs/PLAN.md` 5장).
- 외부 라이브러리를 새로 넣으면 `THIRD_PARTY.md`에 이름, 버전, 라이선스, 출처를 추가합니다.

## 6. 작업 기록 (ai-log.md)
작업 하나를 끝낼 때마다 `ai-log.md` 맨 아래에 다음 형식으로 초안을 추가합니다.
"확인한 방법"과 "AI가 틀린 부분"은 사람이 직접 채우므로 비워 둡니다.

```markdown
### [날짜] Phase N - 작업 이름
- 맡긴 일:
- AI가 만든 것: (파일 목록)
- 실행한 검증: (fmt/validate/pytest 등 결과 요약)
- 확인한 방법: (사람이 작성)
- AI가 틀린 부분: (사람이 작성, 없으면 "없음")
```

## 7. 진행 방식
- 한 번에 Phase 하나만 진행합니다. 끝나면 `docs/PLAN.md`의 체크박스를 갱신하고, "사람이 할 일"을 표로 알려 줍니다.
- 명세에 `【가정】` 또는 `【확인 필요】`가 붙은 값은 임의로 확정하지 말고 사용자에게 물어봅니다.
- 명세와 다르게 구현해야 할 이유가 생기면 먼저 설명하고 승인을 받습니다.

# 정적 분석 결과와 조치하지 않은 경고 (CLAUDE.md 4장)

## tflint — `preset = "all"` (12/11)
설정: `terraform/.tflint.hcl` (`plugin "terraform" { preset = "all" }`, tflint 0.66.0 + ruleset.terraform 0.17.0 내장). 이전에는 설정 파일 없이 기본 `recommended`였습니다.

| 모듈 | 경고 (조치 전) | 조치 | 조치 후 |
|---|---|---|---|
| `terraform/` | `terraform_standard_module_structure`: main.tf 없음 | `providers.tf` → `main.tf`로 이름 변경 + 파일 구성 주석 (내용·state 변화 없음) | 0 |
| `terraform/smoke/` | 없음 | - | 0 |

**조치하지 않은 경고: 없음.**

결과 캡처: `evidence/03-static/tflint-preset-all-before-after.png`(조치 전 1건 → 조치 후 0건), `evidence/03-static/tflint-trivy-first.png`(12/6 첫 실행, tflint 기본 규칙 0건·Trivy 0건)

### 캡처 명령 (PC, 저장소 루트)
조치 전 (이 변경 직전 커밋을 임시 폴더에 꺼내, 같은 설정으로 모듈 두 개를 차례로 실행):
```powershell
git worktree add ..\infra-before HEAD
```
```powershell
foreach ($m in "terraform", "terraform\smoke") { "== $m"; tflint --chdir="..\infra-before\$m" --config "$PWD\terraform\.tflint.hcl" --format compact }
```
```powershell
git worktree remove ..\infra-before --force
```
조치 후:
```powershell
foreach ($m in "terraform", "terraform\smoke") { "== $m"; tflint --chdir=$m --config "$PWD\terraform\.tflint.hcl" --format compact }
```
- `--config`를 절대 경로로 주어 두 모듈에 같은 설정(`preset = "all"`)이 적용되게 합니다.
- 조치 전 명령은 변경을 커밋하기 **전**이면 `HEAD`, 커밋한 뒤면 `HEAD~1`을 씁니다.
- `--recursive`는 `cloud-init`, `policy` 폴더마다 tflint를 따로 띄워 PC 메모리가 부족할 때 실패할 수 있어(12/11 "paging file is too small") 모듈별로 실행합니다.
- 12/11 로컬 결과: 조치 전 root 1건(exit 2), smoke 0건 → 조치 후 둘 다 0건.

## trivy config
`trivy config terraform/` — 0건 (12/11).

## Conftest (12/12)
정책: `terraform/policy/terraform.rego` (conftest 0.71.1, OPA 1.21.1). plan 없이 HCL을 직접 읽으므로 자격 증명·VPN이 필요 없습니다.

| 정책 | 거부 조건 | 위반 예시 (`terraform/policy/testdata/`) |
|---|---|---|
| ① SSH | ACL ingress의 22번(포트 범위, `protocol = "all"` 포함)이 `0.0.0.0/0`에 열릴 수 있음. 변수는 기본값이 `0.0.0.0/0`이거나, 기본값도 `0.0.0.0/0`을 막는 validation도 없으면 위반 | `ssh-world/`: 직접 `0.0.0.0/0`, 기본값이 `0.0.0.0/0`인 변수, protocol all 규칙 |
| ② DB 5432 | DB 티어 5432의 출발지가 허용 목록 밖. 허용: app 티어, public 티어(bastion 백업), DB 티어 안 `/32`(db-1↔db-2 복제) | `db-external/`: `admin_cidrs`, `10.0.0.0/8`, 포트 범위 5000-6000 + `0.0.0.0/0` |
| ③ 태그 | `cloudstack_instance`에 `project`, `env`, `role` 중 빠진 태그가 있음 (`merge(local.tags, {...})`는 `local.tags` 키 + 인라인 키로 계산) | `vm-no-tags/`: 태그 없음, `role` 없음 (+ 통과해야 하는 `ok` 1개) |

결과 (12/12, PC에서 conftest 공식 이미지로 실행):

| 대상 | 결과 |
|---|---|
| `terraform/*.tf` (실제 설정) | 3 tests, 3 passed, 0 failures (exit 0) |
| `testdata/ssh-world` | 3 failures (exit 1): ① 3건 |
| `testdata/db-external` | 3 failures (exit 1): ② 3건 (app 티어 규칙은 통과) |
| `testdata/vm-no-tags` | 2 failures (exit 1): ③ `no_tags`, `no_role` (`ok`는 통과) |
| 실제 설정 복사본을 일부러 고침 (22 → `0.0.0.0/0`, 백업 5432 → `admin_cidrs`, db VM 태그에서 role 제거) | 3 failures: ①②③ 각 1건 → 실제 설정의 규칙도 검사 대상임을 확인 |

**조치하지 않은 위반: 없음.**

### 실행 명령 (PC, 저장소 루트, Docker)
```powershell
docker run --rm -v "${PWD}:/w" -w /w --entrypoint sh openpolicyagent/conftest:v0.71.1 -c 'conftest test --no-color --parser hcl2 --combine -p terraform/policy terraform/*.tf'
```
```powershell
foreach ($d in "ssh-world", "db-external", "vm-no-tags") { "== $d"; docker run --rm -v "${PWD}:/w" -w /w --entrypoint sh openpolicyagent/conftest:v0.71.1 -c "conftest test --no-color --parser hcl2 --combine -p terraform/policy terraform/policy/testdata/$d/*.tf" }
```
- `--combine`: 변수(`variables.tf`)와 locals(`acl.tf`, `network.tf`)가 여러 파일에 나뉘어 있어 한꺼번에 읽어야 합니다. 없으면 `local.tags`의 키를 못 찾아 ③이 잘못 실패합니다.
- 대상은 `terraform/*.tf`입니다. `terraform/`(폴더 전체)로 주면 `testdata/`의 위반 예시까지 읽어 실패합니다.
- `sh -c`로 감싸는 이유: `*.tf`를 컨테이너 안에서 펼치기 위해서입니다.
- 한계: HCL 문자열 식을 그대로 읽으므로 `local` 참조는 한 단계만 풉니다. 계산 결과까지 검사하려면 plan JSON(`terraform show -json`)이 필요합니다(VPN 필요, PLAN.md 8.2).

## GitHub Actions CI (12/12)
`.github/workflows/ci.yml`, push·PR마다 실행합니다. 시크릿을 쓰지 않습니다(`permissions: contents: read`).

| job | 단계 |
|---|---|
| terraform | fmt -check -recursive → init -backend=false + validate (root, smoke, 레지스트리 provider 0.7.0) → tflint (preset all, 모듈별) → trivy config → conftest (실제 설정 통과 + 위반 예시 3개 모두 실패 확인) |
| python | PostgreSQL 17.12 서비스 컨테이너 (trust, 55432) → `pip install -e "app[dev]"` → ruff (app, mock-pg) → pytest |
| gitleaks | 전체 이력 (`fetch-depth: 0`) |

- 도구는 PC와 같은 버전의 공식 컨테이너 이미지를 씁니다 (THIRD_PARTY.md).
- provider는 레지스트리의 원본 0.7.0입니다. 로컬 패치(`terraform/provider-patch/`)는 LB Read 실행 때만 필요하고, validate는 스키마만 쓰므로 원본으로 충분합니다.
- 결과 캡처: `evidence/03-static/ci-actions-run1.png` (첫 실행, 세 job 모두 통과)

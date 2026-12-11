# 정적 분석 결과와 조치하지 않은 경고 (CLAUDE.md 4장)

## tflint — `preset = "all"` (12/11)
설정: `terraform/.tflint.hcl` (`plugin "terraform" { preset = "all" }`, tflint 0.66.0 + ruleset.terraform 0.17.0 내장). 이전에는 설정 파일 없이 기본 `recommended`였습니다.

| 모듈 | 경고 (조치 전) | 조치 | 조치 후 |
|---|---|---|---|
| `terraform/` | `terraform_standard_module_structure`: main.tf 없음 | `providers.tf` → `main.tf`로 이름 변경 + 파일 구성 주석 (내용·state 변화 없음) | 0 |
| `terraform/smoke/` | 없음 | - | 0 |

**조치하지 않은 경고: 없음.**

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

## Conftest
SCOPE.md 1장: 2단계로 미룸 (정책 파일 없음).

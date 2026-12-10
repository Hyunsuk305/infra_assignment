<#
.SYNOPSIS
  CloudStack provider v0.7.0에 terraform/provider-patch/*.patch를 적용해 Windows용으로 빌드합니다 (Go 설치 없이 Docker 안에서).
  결과: .provider-build/terraform-provider-cloudstack.exe, .provider-build/dev.tfrc (Terraform dev_overrides 설정)

.NOTES
  왜: v0.7.0의 cloudstack_loadbalancer_rule Read가 listAutoScaleVmGroups 실패 시 nil을 읽어 panic (docs/provider-patch.md)
  사용:
    .\scripts\build-provider.ps1
    $env:TF_CLI_CONFIG_FILE = "$PWD\.provider-build\dev.tfrc"   # 이 창에서 terraform이 패치한 provider를 씀
    Remove-Item Env:TF_CLI_CONFIG_FILE                          # 원래 registry provider로 돌아감
#>
$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$Out      = Join-Path $RepoRoot ".provider-build"
$PatchDir = Join-Path $RepoRoot "terraform/provider-patch"

$GoImage   = "golang:1.26.12-bookworm"   # go.mod: go 1.23.0 이상
$Tag       = "v0.7.0"
$TagCommit = "7a9e48bccf03f4e78881560203c5d09c6baabf9d"  # 태그가 옮겨졌으면 멈춤

New-Item -ItemType Directory -Force $Out | Out-Null
$build = @"
set -euo pipefail
git -c advice.detachedHead=false clone -q --depth 1 --branch $Tag https://github.com/apache/cloudstack-terraform-provider.git /src
cd /src
test "`$(git rev-parse HEAD)" = "$TagCommit" || { echo "태그 커밋이 다릅니다: `$(git rev-parse HEAD)" >&2; exit 1; }
for p in /patch/*.patch; do git apply --verbose "`$p"; done
git diff --stat
CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -trimpath -o /out/terraform-provider-cloudstack.exe .
"@
Write-Host "== provider $Tag + 패치 빌드 ($GoImage)" -ForegroundColor Cyan
# 스크립트는 파일로 넘김 (PowerShell이 따옴표·줄바꿈이 든 인자를 docker에 그대로 못 넘기는 경우가 있음)
[IO.File]::WriteAllText((Join-Path $Out "build.sh"), $build.Replace("`r`n", "`n"))
& docker run --rm -v "${PatchDir}:/patch:ro" -v "${Out}:/out" $GoImage bash /out/build.sh
if ($LASTEXITCODE -ne 0) { throw "빌드 실패 (exit $LASTEXITCODE)" }

# dev_overrides: 이 provider 주소는 registry 대신 이 폴더의 실행 파일을 씀 (terraform init 불필요, 경고 문구가 나옴)
$dir = $Out.Replace("\", "/")
$tfrc = @"
provider_installation {
  dev_overrides {
    "registry.terraform.io/cloudstack/cloudstack" = "$dir"
  }
  direct {}
}
"@
[IO.File]::WriteAllText((Join-Path $Out "dev.tfrc"), $tfrc)
$exe = Join-Path $Out "terraform-provider-cloudstack.exe"
Write-Host "완료: $exe ($([math]::Round((Get-Item $exe).Length / 1MB, 1)) MB)" -ForegroundColor Green
Write-Host "  SHA256 $((Get-FileHash $exe).Hash)"
Write-Host "다음: `$env:TF_CLI_CONFIG_FILE = `"$Out\dev.tfrc`"" -ForegroundColor Green

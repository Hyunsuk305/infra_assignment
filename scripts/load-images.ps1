<#
.SYNOPSIS
  VM에 Docker 이미지를 넣습니다 (VM은 Docker Hub에 접속할 수 없음, docs/SCOPE.md 2.4).
  PC에서 build/pull → docker save → scp(ProxyJump) → VM에서 docker load

.NOTES
  사전 준비
  1. VPN 연결
  2. terraform/에서 `terraform output -raw ssh_config` 결과를 ~/.ssh/config에 붙여 넣기
     (호스트 이름: hb-bastion, hb-app-1, hb-app-2, hb-db-1)
  3. `ssh hb-app-1 docker version`이 되는지 확인 (cloud-init으로 Docker 설치 완료)

.예시
  .\scripts\load-images.ps1                       # 모든 VM
  .\scripts\load-images.ps1 -Hosts hb-app-1       # 일부 VM만
  .\scripts\load-images.ps1 -AppCount 3           # app_count를 바꿨을 때
#>
param(
    [int]$AppCount = 2,
    [string[]]$Hosts,
    [string]$WorkDir = (Join-Path $env:TEMP "hb-images")
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot

# --- 이미지 목록 ---------------------------------------------------------------
# 우리가 빌드하는 이미지 (VM에서는 pip을 못 쓰므로 PC에서 빌드)
$BuildImages = [ordered]@{
    "hookbook-app:dev"    = "app"      # api + worker
    "hookbook-mockpg:dev" = "mock-pg"  # Mock PG + 가상 쇼핑몰
}

# 받아 오는 이미지 【확인 필요】 Phase 4에서 쓸 버전으로 태그를 고정하세요 (지금 latest는 임시)
$PostgresImage   = "postgres:17"
$HaproxyImage    = "haproxy:lts"
$NodeExporter    = "prom/node-exporter:latest"
$PrometheusImage = "prom/prometheus:latest"
$GrafanaImage    = "grafana/grafana:latest"
$K6Image         = "grafana/k6:latest"

# VM별로 넣을 이미지
$Plan = [ordered]@{
    "hb-bastion" = @("hookbook-mockpg:dev", $PostgresImage, $PrometheusImage, $GrafanaImage, $K6Image, $NodeExporter)  # postgres:17은 pg_dump/pg_restore용
    "hb-db-1"    = @($PostgresImage, $NodeExporter)
}
for ($i = 1; $i -le $AppCount; $i++) {
    $Plan["hb-app-$i"] = @("hookbook-app:dev", $HaproxyImage, $NodeExporter)
}

if ($Hosts) {
    foreach ($h in $Hosts) { if (-not $Plan.Contains($h)) { throw "알 수 없는 호스트: $h (가능: $($Plan.Keys -join ', '))" } }
    $Selected = $Hosts
} else {
    $Selected = @($Plan.Keys)
}

function Invoke-Native {
    param([string]$Exe, [string[]]$ArgList)
    & $Exe @ArgList
    if ($LASTEXITCODE -ne 0) { throw "실패 (exit $LASTEXITCODE): $Exe $($ArgList -join ' ')" }
}

function Get-TarName([string]$Image) {
    ($Image -replace '[/:]', '_') + ".tar"
}

# --- 1. 빌드·pull ---------------------------------------------------------------
$Needed = $Selected | ForEach-Object { $Plan[$_] } | Sort-Object -Unique

foreach ($img in $Needed) {
    if ($BuildImages.Contains($img)) {
        Write-Host "== build $img" -ForegroundColor Cyan
        Invoke-Native docker @("build", "--platform", "linux/amd64", "-t", $img, (Join-Path $RepoRoot $BuildImages[$img]))
    } else {
        Write-Host "== pull $img" -ForegroundColor Cyan
        Invoke-Native docker @("pull", "--platform", "linux/amd64", $img)
    }
}

# --- 2. save (이미지마다 한 번) -------------------------------------------------
New-Item -ItemType Directory -Force $WorkDir | Out-Null
foreach ($img in $Needed) {
    $tar = Join-Path $WorkDir (Get-TarName $img)
    Write-Host "== save $img -> $tar" -ForegroundColor Cyan
    Invoke-Native docker @("save", "-o", $tar, $img)
}

# --- 3. VM마다 scp → docker load ------------------------------------------------
foreach ($h in $Selected) {
    foreach ($img in $Plan[$h]) {
        $name = Get-TarName $img
        Write-Host "== $h <- $img" -ForegroundColor Green
        Invoke-Native scp @("-q", (Join-Path $WorkDir $name), "${h}:/tmp/$name")
        Invoke-Native ssh @($h, "docker load -i /tmp/$name && rm -f /tmp/$name")
    }
    Invoke-Native ssh @($h, "docker image ls --format '{{.Repository}}:{{.Tag}}'")
}

Write-Host "완료. 임시 파일을 지우려면: Remove-Item -Recurse $WorkDir" -ForegroundColor Green

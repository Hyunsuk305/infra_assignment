<#
.SYNOPSIS
  DB 페일오버: db-1 중지(펜싱) → db-2 승격 → 앱 /readyz 회복 확인. 단계마다 VM 시각(date +%T.%3N)을 찍습니다.

.NOTES
  - 측정(M5) 전에 VM 시계가 맞는지 확인: ssh hb-db-1 timedatectl, ssh hb-db-2 timedatectl
    (시각은 VM마다 따로 찍으므로, 시계가 어긋나면 단계 사이 간격이 틀어짐)
  - 앱 .env가 DB_HOSTS=10.10.3.11,10.10.3.12 여야 앱이 새 Primary로 다시 붙습니다.
  - 승격 뒤 db-1은 standby.signal로 펜싱되어, 다시 켜져도 읽기 전용입니다 (docs/db-failover.md).

.EXAMPLE
  .\scripts\failover.ps1                 # db-1 → db-2
  .\scripts\failover.ps1 -SkipFence      # db-1 VM에 접속할 수 없을 때 (db-1이 돌아오면 바로 펜싱해야 함)
#>
param(
    [string]$OldPrimary = "hb-db-1",
    [string]$NewPrimary = "hb-db-2",
    [string]$AppHost    = "hb-app-1",   # /readyz 확인할 앱 VM
    [switch]$SkipFence
)

$ErrorActionPreference = "Stop"
$Remote = "/srv/hookbook"

function Invoke-Native {
    param([string]$Exe, [string[]]$ArgList)
    & $Exe @ArgList
    if ($LASTEXITCODE -ne 0) { throw "실패 (exit $LASTEXITCODE): $Exe $($ArgList -join ' ')" }
}

Write-Host "== 페일오버 전 상태" -ForegroundColor Cyan
if (-not $SkipFence) { Invoke-Native ssh @($OldPrimary, "bash $Remote/failover.sh status") }
Invoke-Native ssh @($NewPrimary, "bash $Remote/failover.sh status")

if ($SkipFence) {
    Write-Host "== [$OldPrimary] 펜싱 건너뜀: VM이 돌아오면 바로 'bash $Remote/failover.sh fence'를 실행하세요." -ForegroundColor Yellow
} else {
    Write-Host "== [$OldPrimary] 중지 + 펜싱" -ForegroundColor Cyan
    Invoke-Native ssh @($OldPrimary, "bash $Remote/failover.sh fence")
}

Write-Host "== [$NewPrimary] 승격" -ForegroundColor Cyan
Invoke-Native ssh @($NewPrimary, "bash $Remote/failover.sh promote")

Write-Host "== [$AppHost] /readyz 200 대기 (앱이 새 Primary에 붙었는지)" -ForegroundColor Cyan
# 200이 될 때까지 0.5초 간격, 최대 60초
$probe = 'for i in $(seq 1 120); do c=$(curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:8000/readyz); ' +
         'if [ "$c" = 200 ]; then echo "[$(date +%T.%3N)] $(hostname): /readyz 200 (DB 쓰기 가능)"; exit 0; fi; sleep 0.5; done; ' +
         'echo "[$(date +%T.%3N)] $(hostname): 60초 안에 /readyz 200이 아님" >&2; exit 1'
Invoke-Native ssh @($AppHost, $probe)

Write-Host "완료. 처리 재개 확인: Grafana 수신 RPS, 또는 관리자 화면의 최근 결제" -ForegroundColor Green
Write-Host "db-1을 복제본으로 되살리는 방법: docs/db-failover.md 4장" -ForegroundColor Green

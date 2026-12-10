<#
.SYNOPSIS
  S1 진입점 장애 측정 (docs/SCOPE.md 5장 S1). app-1에 장애를 넣고 서비스 중단 구간을 잽니다.
  1) bastion: k6 30 RPS(배경 부하) + probe(0.2초마다 1건, 응답 코드·응답 노드 기록) 시작
  2) 기준 구간(-BaselineSec) 뒤 app-1 장애 주입 → -HoldSec 동안 유지 → app-1 복구
  3) probe CSV·k6 요약을 scenarios/S1/<시각>-<모드>/ 로 가져와 timeline.md 작성
  단계 시각은 각 VM에서 date +%T.%3N으로 찍습니다 (측정 전 VM 시계 확인: timedatectl).

.NOTES
  -Mode는 지금 Terraform entry_mode와 같아야 합니다 (direct: 개선 전, lb: 개선 후).
  -Fault stop : app-1의 컨테이너(haproxy, api, worker) 정지 → 443 연결 거부
  -Fault drop : app-1에서 443·8000으로 오는 패킷 버림 → VM이 멈춘 것처럼 응답 없음 (SSH 22는 유지)
                Docker가 연 포트는 INPUT이 아니라 FORWARD를 지나므로 DOCKER-USER 체인에 넣음 (conntrack 원래 목적지 포트 기준)

.EXAMPLE
  .\scripts\s1.ps1 -Mode direct            # 개선 전: app-1 장애 동안 전부 실패 → 사람이 복구(-HoldSec 뒤)
  .\scripts\s1.ps1 -Mode lb -Fault drop    # 개선 후: LB가 app-2로 넘기는지
#>
param(
    [Parameter(Mandatory)][ValidateSet("direct", "lb")][string]$Mode,
    [ValidateSet("stop", "drop")][string]$Fault = "stop",
    [int]$BaselineSec = 30,
    [int]$HoldSec = 90,
    [int]$AfterSec = 60,
    [int]$LoadRps = 30
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$Remote = "/srv/hookbook"

function Invoke-Native {
    param([string]$Exe, [string[]]$ArgList)
    $out = & $Exe @ArgList
    if ($LASTEXITCODE -ne 0) { throw "실패 (exit $LASTEXITCODE): $Exe $($ArgList -join ' ')" }
    return $out
}
function Get-VmTime([string]$h) { (Invoke-Native ssh @($h, "date +%T.%3N")).Trim() }

$tfMode = (& terraform "-chdir=$(Join-Path $RepoRoot 'terraform')" output -raw entry_mode 2>$null)
if ($LASTEXITCODE -eq 0 -and $tfMode -and $tfMode.Trim() -ne $Mode) {
    throw "Terraform entry_mode=$($tfMode.Trim()) 인데 -Mode $Mode 입니다. apply 상태를 확인하세요."
}

$total = $BaselineSec + $HoldSec + $AfterSec
$Run = (Get-Date -Format "MMdd-HHmmss") + "-$Mode-$Fault"
$OutDir = Join-Path $RepoRoot "scenarios/S1/$Run"
New-Item -ItemType Directory -Force $OutDir | Out-Null
$events = [System.Collections.Generic.List[string]]::new()
function Add-Event([string]$vmTime, [string]$what) { $events.Add("| $vmTime | $what |"); Write-Host "[$vmTime] $what" -ForegroundColor Cyan }

$faultOn  = @{ stop = "cd $Remote && docker compose stop";
               drop = "sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 443 -j DROP && sudo iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport 8000 -j DROP" }[$Fault]
$faultOff = @{ stop = "cd $Remote && docker compose start";
               drop = "sudo iptables -D DOCKER-USER -p tcp -m conntrack --ctorigdstport 443 -j DROP; sudo iptables -D DOCKER-USER -p tcp -m conntrack --ctorigdstport 8000 -j DROP" }[$Fault]

Write-Host "== S1 ${Run}: 기준 ${BaselineSec}초 → 장애 ${HoldSec}초 → 복구 후 ${AfterSec}초 (부하 $LoadRps RPS)" -ForegroundColor Green
Invoke-Native ssh @("hb-bastion", "mkdir -p $Remote/s1-results") | Out-Null
# 배경 부하와 probe를 bastion에서 백그라운드로 시작 (SSH가 끊겨도 계속)
Invoke-Native ssh @("hb-bastion", "nohup bash $Remote/k6/run.sh s1-$Mode '${LoadRps}:$($total + 10)' > $Remote/s1-results/$Run-k6.log 2>&1 &") | Out-Null
Invoke-Native ssh @("hb-bastion", "nohup python3 $Remote/s1/probe.py --seconds $total --out $Remote/s1-results/$Run.csv > $Remote/s1-results/$Run-probe.log 2>&1 &") | Out-Null
Add-Event (Get-VmTime "hb-bastion") "bastion: k6 ${LoadRps} RPS + probe 시작"

Start-Sleep -Seconds $BaselineSec
Add-Event (Get-VmTime "hb-app-1") "app-1: 장애 주입 시작 ($Fault)"
Invoke-Native ssh @("hb-app-1", $faultOn) | Out-Null
Add-Event (Get-VmTime "hb-app-1") "app-1: 장애 주입 완료"

Start-Sleep -Seconds $HoldSec
Add-Event (Get-VmTime "hb-app-1") "app-1: 복구 시작 (사람 조치 가정)"
Invoke-Native ssh @("hb-app-1", $faultOff) | Out-Null
Add-Event (Get-VmTime "hb-app-1") "app-1: 복구 명령 완료"

Start-Sleep -Seconds ($AfterSec + 15)
Add-Event (Get-VmTime "hb-bastion") "bastion: 측정 끝"

# 결과 가져오기
Invoke-Native scp @("-q", "hb-bastion:$Remote/s1-results/$Run.csv", $OutDir) | Out-Null
$k6Txt = (Invoke-Native ssh @("hb-bastion", "ls -1t $Remote/k6-results/s1-$Mode-*-summary.txt | head -1")).Trim()
if ($k6Txt) { Invoke-Native scp @("-q", "hb-bastion:$k6Txt", "hb-bastion:$($k6Txt -replace 'txt$','json')", $OutDir) | Out-Null }

# probe CSV로 중단 구간 계산: 장애 뒤 처음 실패 ~ 그 뒤 처음 다시 성공(2xx)
$rows = Import-Csv (Join-Path $OutDir "$Run.csv")
$ok = { param($r) [int]$r.code -ge 200 -and [int]$r.code -lt 300 }
$fails = @($rows | Where-Object { -not (& $ok $_) })
$firstFail = $fails | Select-Object -First 1
$recovered = $null
if ($firstFail) { $recovered = $rows | Where-Object { [double]$_.epoch -gt [double]$firstFail.epoch -and (& $ok $_) } | Select-Object -First 1 }
$lastFail = $fails | Select-Object -Last 1
$outage = if ($firstFail -and $recovered) { "{0:N1}초" -f ([double]$recovered.epoch - [double]$firstFail.epoch) } else { "계산 불가" }
$byNode = $rows | Group-Object served_by | ForEach-Object { "$(if ($_.Name) { $_.Name } else { '(응답 없음)' }) $($_.Count)건" }
$byCode = $rows | Group-Object code | ForEach-Object { "$($_.Name): $($_.Count)건" }

$md = @"
# S1 $Run

| 항목 | 값 |
|---|---|
| 진입점 방식 | $Mode (Terraform entry_mode) |
| 장애 | app-1 $Fault, ${HoldSec}초 유지 후 복구 |
| 배경 부하 | k6 $LoadRps RPS |
| probe | 0.2초마다 1건, 총 $($rows.Count)건 |
| probe 응답 코드 | $($byCode -join ', ') (0 = 연결 실패·시간 초과) |
| 응답한 앱 노드 (X-Served-By) | $($byNode -join ', ') |
| 첫 실패 | $(if ($firstFail) { $firstFail.time } else { '없음' }) |
| 다시 성공 | $(if ($recovered) { $recovered.time } else { '없음' }) |
| 마지막 실패 | $(if ($lastFail) { $lastFail.time } else { '없음' }) |
| **중단 시간 (첫 실패 → 다시 성공)** | **$outage** |

## 타임라인 (VM 시각, date +%T.%3N)
| 시각 | 사건 |
|---|---|
$($events -join "`n")
| $(if ($firstFail) { $firstFail.time } else { '-' }) | probe: 첫 실패 (code $(if ($firstFail) { $firstFail.code })) |
| $(if ($recovered) { $recovered.time } else { '-' }) | probe: 다시 성공 (served_by $(if ($recovered) { $recovered.served_by })) |

## k6 요약
``````
$(if ($k6Txt) { Get-Content (Join-Path $OutDir (Split-Path -Leaf $k6Txt)) -Raw } else { '(k6 요약 없음)' })
``````

- 원본: ``$Run.csv`` (probe 전체), k6 ``*-summary.json``
- 실패가 장애 구간 뒤에도 띄엄띄엄 남으면 LB가 죽은 app-1로 계속 보내는 것(헬스체크 없음)일 수 있음 → docs/measure.md "LB 헬스체크"
"@
[IO.File]::WriteAllText((Join-Path $OutDir "timeline.md"), $md)
Write-Host "결과: $OutDir\timeline.md (중단 시간 $outage)" -ForegroundColor Green

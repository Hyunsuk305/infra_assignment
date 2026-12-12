<#
.SYNOPSIS
  S1 진입점 장애 측정 (docs/SCOPE.md 5장 S1). app-1에 장애를 넣고 서비스 중단 구간을 잽니다.
  1) bastion: k6 30 RPS(배경 부하) + probe(0.2초마다 1건, 응답 코드·응답 노드 기록) 시작
  2) 기준 구간(-BaselineSec) 뒤 app-1 장애 주입 → -HoldSec 동안 유지 → app-1 복구
  3) probe CSV·k6 요약을 scenarios/S1/<시각>-<모드>/ 로 가져와 timeline.md 작성
  4) -WithBurst: 장애 전에 Mock PG burst 시작 → 복구 뒤 Mock PG 재시도가 끝날 때까지(대기 0) 기다림
     → 대사 API(/api/admin/reconcile)로 burst·k6 run의 보낸 건수/저장/missing/duplicate → results.md
  단계 시각은 각 VM에서 date +%T(HH:mm:ss)로 찍습니다 (측정 전 VM 시계 확인: timedatectl).

.NOTES
  -Mode는 지금 Terraform entry_mode와 같아야 합니다 (direct: 개선 전, lb: 개선 후).
  -Fault stop : app-1의 컨테이너(haproxy, api, worker) 정지 → 443 연결 거부
  -Fault drop : app-1에서 443·8000으로 오는 패킷 버림 → VM이 멈춘 것처럼 응답 없음 (SSH 22는 유지)
                Docker가 연 포트는 INPUT이 아니라 FORWARD를 지나므로 DOCKER-USER 체인에 넣음 (conntrack 원래 목적지 포트 기준)

.EXAMPLE
  .\scripts\s1.ps1 -Mode direct            # 개선 전: app-1 장애 동안 전부 실패 → 사람이 복구(-HoldSec 뒤)
  .\scripts\s1.ps1 -Mode lb -Fault drop    # 개선 후: LB가 app-2로 넘기는지
  .\scripts\s1.ps1 -Mode lb -Fault drop -WithBurst   # + Mock PG burst 2건/초 × 180초, 유실을 대사로 확인
#>
param(
    [Parameter(Mandatory)][ValidateSet("direct", "lb")][string]$Mode,
    [ValidateSet("stop", "drop")][string]$Fault = "stop",
    [int]$BaselineSec = 30,
    [int]$HoldSec = 90,
    [int]$AfterSec = 60,
    [int]$LoadRps = 30,
    [switch]$WithBurst,
    [double]$BurstRate = 2,
    [int]$BurstSec = 180,
    [int]$DrainTimeoutSec = 1200   # Mock PG 재시도 창 약 15분 (PLAN.md 5.3)보다 길게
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
function Get-VmTime([string]$h) { (Invoke-Native ssh @($h, "date +%T")).Trim() }
function Invoke-MockPg([string]$Method, [string]$Path, $Body) {
    $cmd = "curl -sS -f -X $Method http://127.0.0.1:8080$Path"
    if ($null -ne $Body) {
        $out = ($Body | ConvertTo-Json -Compress) | ssh hb-bastion "$cmd -H Content-Type:application/json --data-binary @-"
        if ($LASTEXITCODE -ne 0) { throw "Mock PG 호출 실패: $Method $Path" }
        return $out | ConvertFrom-Json
    }
    return (Invoke-Native ssh @("hb-bastion", $cmd)) | ConvertFrom-Json
}
# 대사 API: bastion → app-2 api:8000 (ACL: public 티어 → 8000). 관리자 키는 .deploy/hb-app-1.env에서 읽어 stdin으로만 넘김 (명령줄·화면에 안 나옴)
function Get-Reconcile([string]$RunId) {
    if ($RunId -notmatch '^[A-Za-z0-9._-]{1,64}$') { throw "run_id 형식 이상: $RunId" }
    $envFile = Join-Path $RepoRoot ".deploy/hb-app-1.env"
    $key = ((@(Get-Content $envFile) -match '^ADMIN_API_KEY=') -replace '^ADMIN_API_KEY=', '' -replace '\s+#.*$', '').Trim()
    if (-not $key) { throw "$envFile 에 ADMIN_API_KEY가 없습니다." }
    $out = "X-Admin-Key: $key" | ssh hb-bastion "curl -sS -f -H @- 'http://$(Get-HbAppIp 2):8000/api/admin/reconcile?run_id=$RunId'"
    if ($LASTEXITCODE -ne 0) { throw "대사 API 호출 실패 ($RunId)" }
    return $out | ConvertFrom-Json
}
. (Join-Path $PSScriptRoot "hb-common.ps1")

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
if ($WithBurst) {
    $burstCount = [int]($BurstRate * $BurstSec)
    $burst = Invoke-MockPg POST "/api/burst" @{ count = $burstCount; rate = $BurstRate; merchants = 10 }
    Add-Event (Get-VmTime "hb-bastion") "bastion: Mock PG burst 시작 (${BurstRate}건/초 × ${BurstSec}초 = ${burstCount}건, run $($burst.run_id))"
}

Start-Sleep -Seconds $BaselineSec
Add-Event (Get-VmTime "hb-app-1") "app-1: 장애 주입 시작 ($Fault)"
Invoke-Native ssh @("hb-app-1", $faultOn) | Out-Null
Add-Event (Get-VmTime "hb-app-1") "app-1: 장애 주입 완료"

Start-Sleep -Seconds $HoldSec
Add-Event (Get-VmTime "hb-app-1") "app-1: 복구 시작 (사람 조치 가정)"
Invoke-Native ssh @("hb-app-1", $faultOff) | Out-Null
Add-Event (Get-VmTime "hb-app-1") "app-1: 복구 명령 완료"

Start-Sleep -Seconds ($AfterSec + 15)
Add-Event (Get-VmTime "hb-bastion") "bastion: 측정 끝 (k6·probe)"

if ($WithBurst) {
    # Mock PG가 burst를 다 만들고, 재시도 중·대기가 0이 될 때까지
    $deadline = (Get-Date).AddSeconds($DrainTimeoutSec)
    do {
        $sum = (Invoke-MockPg GET "/api/sent?run_id=$($burst.run_id)" $null).summary
        $left = $sum.pending + $sum.retrying
        Write-Host "  Mock PG: 만든 결제 $($sum.sent)/$burstCount, 전달 $($sum.delivered), 재시도 중·대기 $left, 최종 실패 $($sum.failed)"
        if ($sum.sent -ge $burstCount -and $left -eq 0) { break }
        Start-Sleep -Seconds 15
    } while ((Get-Date) -lt $deadline)
    $drained = $sum.sent -ge $burstCount -and $left -eq 0
    Add-Event (Get-VmTime "hb-bastion") "bastion: Mock PG 재시도 $(if ($drained) { '끝 (대기 0)' } else { "기다림 시간 초과 (대기 $left)" })"
    Start-Sleep -Seconds 10   # 워커가 마지막 이벤트를 처리할 시간
}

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
| 첫 실패 | $(if ($firstFail) { $firstFail.time.Substring(0, 8) } else { '없음' }) |
| 다시 성공 | $(if ($recovered) { $recovered.time.Substring(0, 8) } else { '없음' }) |
| 마지막 실패 | $(if ($lastFail) { $lastFail.time.Substring(0, 8) } else { '없음' }) |
| **중단 시간 (첫 실패 → 다시 성공)** | **$outage** |

## 타임라인 (VM 시각 HH:mm:ss. 중단 시간은 probe의 밀리초 기록으로 계산)
| 시각 | 사건 |
|---|---|
$($events -join "`n")
| $(if ($firstFail) { $firstFail.time.Substring(0, 8) } else { '-' }) | probe: 첫 실패 (code $(if ($firstFail) { $firstFail.code })) |
| $(if ($recovered) { $recovered.time.Substring(0, 8) } else { '-' }) | probe: 다시 성공 (served_by $(if ($recovered) { $recovered.served_by })) |

## k6 요약
``````
$(if ($k6Txt) { Get-Content (Join-Path $OutDir (Split-Path -Leaf $k6Txt)) -Raw } else { '(k6 요약 없음)' })
``````

- 원본: ``$Run.csv`` (probe 전체), k6 ``*-summary.json``
- k6 ``gave_up``은 k6가 같은 event_id로 3회만 재시도하고 포기한 건수 (Mock PG는 최대 20회, 약 15분). 유실 여부는 results.md 대사로 판단$(if ($WithBurst) { '' } else { ' — 이번 측정은 -WithBurst 없이 실행해 대사 없음' })
- 실패가 장애 구간 뒤에도 띄엄띄엄 남으면 LB가 죽은 app-1로 계속 보내는 것(헬스체크 없음)일 수 있음 → docs/measure.md "LB 헬스체크"
"@
[IO.File]::WriteAllText((Join-Path $OutDir "timeline.md"), $md)
Write-Host "결과: $OutDir\timeline.md (중단 시간 $outage)" -ForegroundColor Green

if ($WithBurst) {
    $k6Json = if ($k6Txt) { Get-Content -Raw (Join-Path $OutDir (Split-Path -Leaf ($k6Txt -replace 'txt$', 'json'))) | ConvertFrom-Json }
    $recRows = @(@{ name = "Mock PG burst"; retry = "최대 20회 (약 15분)"; run = $burst.run_id })
    if ($k6Json) { $recRows += @{ name = "k6 배경 부하"; retry = "3회만 (포기 $($k6Json.total.gave_up)건)"; run = $k6Json.run_id } }
    $res = "# S1 대사 결과 ($Run)`n`n대사 시각 $(Get-Date -Format 'HH:mm:ss') (PC). 보낸 건수 = Mock PG 발송·등록 기록, 저장 = DB payment_events (event_id 기준)`n`n" +
           "| 구분 | 재시도 | run_id | 보낸 건수 | 저장 | **missing** | duplicate | rejected | 처리 대기 |`n|---|---|---|---|---|---|---|---|---|`n"
    $mismatch = $null
    foreach ($r in $recRows) {
        $x = Get-Reconcile $r.run; $mismatch = $x.settlement_mismatch
        $res += "| $($r.name) | $($r.retry) | $($r.run) | $($x.sent) | $($x.stored) | **$($x.missing)** | $($x.duplicate) | $($x.rejected) | $($x.pending) |`n"
        if ($x.missing -gt 0) { $res += "`n$($r.name) missing 예: $($x.missing_sample -join ', ')`n`n" }
    }
    $res += "`n| 항목 | 값 |`n|---|---|`n| 정산 불일치 (전체, 가맹점·날짜 수) | $mismatch |`n" +
            "| Mock PG burst 발송 | 만든 결제 $($sum.sent), 전달 $($sum.delivered), 재시도 발생 $($sum.retried_events), 최종 실패 $($sum.failed), 대기 $left |`n" +
            "`n- k6는 같은 event_id로 3회만 재시도하고 포기하므로, k6 missing은 '보낸 쪽이 포기한 건'을 뜻함. 결제대행사처럼 오래 재시도하는 Mock PG burst의 missing이 S1 유실 판단 기준`n" +
            "- k6 보낸 건수는 k6가 Mock PG에 등록한 결제 수 (등록 실패분은 빠짐, k6 요약의 register_failed)`n"
    [IO.File]::WriteAllText((Join-Path $OutDir "results.md"), $res)
    Write-Host "대사: $OutDir\results.md" -ForegroundColor Green
}

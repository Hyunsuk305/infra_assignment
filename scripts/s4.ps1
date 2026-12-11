<#
.SYNOPSIS
  S4 보안 사고(웹훅 키 유출 → 위조 웹훅) 재현·측정 (docs/SCOPE.md 5장 S4, docs/s4.md).
  단계마다 한 번씩 실행하고, 시각(HH:mm:ss)과 결과를 scenarios/S4/<MMdd>/timeline.md, results.md에 쌓습니다.

.NOTES
  -Phase
    leak    : 로컬 "연습 저장소"(%TEMP%, 제출 저장소 아님)에 DUMMY-LEAK- 키를 커밋 → gitleaks 탐지 (유출 재현)
    before  : 개선 전 구성. app·Mock PG가 유출된 키 k1 하나만 씀, VERIFY_WITH_PG=false → app·bastion 재배포
    attack  : 같은 조건의 공격 1회 (-Label 필수). 정상 결제 2건/초 + 잘못된 서명 30건 + 유출 키 위조 20건(bastion에서)
              + PC에서 유출 키로 위조 5건(허용되지 않은 출발지). 정산 반영 건수, 알림, 정상 웹훅 영향을 기록
    detect  : 대사 — 마지막 attack 이후 처리 완료된 결제 중 Mock PG에 없는 것 = 위조로 판정
    fix     : detect 결과로 정산 보정 SQL(scenarios/S4/fix-settlement.sql) 실행 → 불일치 0 확인
    verify  : VERIFY_WITH_PG=true → app 재배포 (워커가 Mock PG에 결제 재확인)
    rotate  : 키 교체 k2 추가 → Mock PG k2로 전환 → k1 제거. 그동안 정상 결제를 보내 실패 건수를 셈 (run_id는 state.json·timeline에)
    rotate-check : rotate가 저장한 run_id들을 다시 집계 → timeline, results.md (rotate 끝나고 5분 뒤, 재시도가 끝난 뒤)
    note    : 사람이 한 일(Terraform plan·apply 등)을 -Text로 타임라인에 기록
  시크릿 값은 화면·파일에 쓰지 않습니다. 유출 키(가짜)는 .deploy/s4-leak.env, 새 키는 .deploy/*.env에만 들어갑니다.

.EXAMPLE
  .\scripts\s4.ps1 -Phase attack -Label before
  .\scripts\s4.ps1 -Phase note -Text "terraform apply 완료 (entry_lb_restrict_source=true)"
#>
param(
    [Parameter(Mandatory)][ValidateSet("leak", "before", "attack", "detect", "fix", "verify", "rotate", "rotate-check", "note")][string]$Phase,
    [string]$Label,
    [string]$Text,
    [string]$Day = (Get-Date -Format "MMdd"),
    [int]$AppCount
)

$ErrorActionPreference = "Stop"
$RepoRoot  = Split-Path -Parent $PSScriptRoot
$DeployDir = Join-Path $RepoRoot ".deploy"
$OutDir    = Join-Path $RepoRoot "scenarios/S4/$Day"
$StateFile = Join-Path $OutDir "state.json"
$LeakFile  = Join-Path $DeployDir "s4-leak.env"
$Remote    = "/srv/hookbook"
$DbIps     = [ordered]@{ "hb-db-1" = "10.10.3.11"; "hb-db-2" = "10.10.3.12" }
. (Join-Path $PSScriptRoot "hb-common.ps1")
$AppCount  = Get-HbAppCount $AppCount $RepoRoot
New-Item -ItemType Directory -Force $OutDir | Out-Null

# --- 기록 ----------------------------------------------------------------------
function Add-Event([string]$What) {
    $tl = Join-Path $OutDir "timeline.md"
    if (-not (Test-Path $tl)) {
        [IO.File]::WriteAllText($tl, "# S4 타임라인 ($Day)`n`n시각은 PC 시각(HH:mm:ss). 알림 시각은 Prometheus activeAt을 PC 시간대로 바꾼 값`n`n| 시각 | 단계 | 내용 |`n|---|---|---|`n")
    }
    $t = Get-Date -Format "HH:mm:ss"
    [IO.File]::AppendAllText($tl, "| $t | $Phase$(if ($Label) { " ($Label)" }) | $($What -replace '\|', '/') |`n")
    Write-Host "[$t] $What" -ForegroundColor Cyan
}
function Get-State { if (Test-Path $StateFile) { Get-Content -Raw $StateFile | ConvertFrom-Json -AsHashtable } else { @{} } }
function Save-State($s) { [IO.File]::WriteAllText($StateFile, ($s | ConvertTo-Json -Depth 6)) }

# --- 원격 실행 -----------------------------------------------------------------
function Invoke-Remote([string]$HostName, [string]$Cmd, [string]$Stdin) {
    $out = if ($PSBoundParameters.ContainsKey("Stdin")) { $Stdin | & ssh $HostName $Cmd } else { & ssh $HostName $Cmd }
    if ($LASTEXITCODE -ne 0) { throw "실패 (exit $LASTEXITCODE): ssh $HostName $Cmd" }
    return $out
}
function Get-PrimaryHost {
    foreach ($h in $DbIps.Keys) {
        $r = & ssh $h "cd $Remote && docker compose exec -T postgres psql -U hb_admin -d hookbook -tAXc 'select pg_is_in_recovery()' </dev/null" 2>$null
        if ($LASTEXITCODE -eq 0 -and "$r".Trim() -eq "f") { return $h }
    }
    throw "쓰기 가능한(Primary) DB를 찾지 못했습니다."
}
$script:Primary = $null
function Invoke-Sql([string]$Sql) {
    if (-not $script:Primary) { $script:Primary = Get-PrimaryHost }
    Invoke-Remote $script:Primary "cd $Remote && docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U hb_admin -d hookbook -tAX -F '|' -f -" $Sql
}
function Invoke-MockPg([string]$Method, [string]$Path, $Body) {
    $cmd = "curl -sS -f -X $Method http://127.0.0.1:8080$Path"
    if ($null -ne $Body) {
        $json = $Body | ConvertTo-Json -Compress
        return (Invoke-Remote "hb-bastion" "$cmd -H Content-Type:application/json --data-binary @-" $json) | ConvertFrom-Json
    }
    return (Invoke-Remote "hb-bastion" $cmd) | ConvertFrom-Json
}
function Invoke-Deploy([string[]]$DeployHosts) {
    if (-not $script:Primary) { $script:Primary = Get-PrimaryHost }
    & (Join-Path $PSScriptRoot "deploy.ps1") -Hosts $DeployHosts -PrimaryDb $DbIps[$script:Primary] -AppCount $AppCount
}
$AppHosts = 1..$AppCount | ForEach-Object { "hb-app-$_" }

# --- .env 편집 (값은 출력하지 않음) --------------------------------------------
function Set-EnvValue([string]$HostName, [string]$Key, [string]$Value) {
    $f = Join-Path $DeployDir "$HostName.env"
    if (-not (Test-Path $f)) { throw "$f 이 없습니다." }
    $text = [IO.File]::ReadAllText($f)
    $line = "$Key=$Value"
    $pattern = "(?m)^$([regex]::Escape($Key))=.*$"
    $text = if ($text -match $pattern) { [regex]::Replace($text, $pattern, { $line }) } else { $text.TrimEnd() + "`n$line`n" }
    [IO.File]::WriteAllText($f, $text)
}
function New-Secret([string]$Prefix = "") {
    $b = [byte[]]::new(24); [Security.Cryptography.RandomNumberGenerator]::Fill($b)
    $Prefix + ([Convert]::ToBase64String($b).TrimEnd("=").Replace("+", "-").Replace("/", "_"))
}
function Get-Leak {
    if (-not (Test-Path $LeakFile)) { throw "$LeakFile 이 없습니다. 먼저 -Phase leak" }
    # @(): 한 줄짜리 파일이면 Get-Content가 문자열 하나를 돌려주고, -match가 줄 대신 True를 돌려줌
    $v = (@(Get-Content $LeakFile) -match "^S4_LEAKED_SECRET=") -replace "^S4_LEAKED_SECRET=", ""
    if (-not "$v".StartsWith("DUMMY-LEAK-")) { throw "유출 키는 DUMMY-LEAK- 로 시작해야 합니다." }
    return "$v"
}
function Save-RotateRuns([string[]]$Runs) { $s = Get-State; $s["rotate_runs"] = $Runs; Save-State $s }
function Get-RotateSummary([string[]]$Runs) {
    # /api/sent는 모르는 run_id에도 404가 아니라 0건을 돌려줌 → 0건이면 "기록 없음"(Mock PG 볼륨이 지워진 경우 등)
    $rows = @(); $t = @{ sent = 0; delivered = 0; retried = 0; failed = 0; pending = 0 }; $missing = @()
    foreach ($r in $Runs) {
        $x = (Invoke-MockPg GET "/api/sent?run_id=$r" $null).summary
        if ($x.sent -eq 0) { $missing += $r; $rows += @{ run = $r; sent = "기록 없음"; delivered = "-"; retried = "-"; failed = "-"; pending = "-" }; continue }
        $row = @{ run = $r; sent = $x.sent; delivered = $x.delivered; retried = $x.retried_events; failed = $x.failed; pending = $x.pending + $x.retrying }
        foreach ($k in "sent", "delivered", "retried", "failed", "pending") { $t[$k] += $row[$k] }
        $rows += $row
    }
    $text = "정상 결제 $($t.sent)건: 전달 $($t.delivered), 재시도 발생 $($t.retried), 최종 실패 $($t.failed), 대기 $($t.pending)" +
            $(if ($missing) { " / 기록 없음 run: $($missing -join ', ')" } else { "" }) + " (run: $($Runs -join ', '))"
    return @{ rows = $rows; total = $t; text = $text }
}
function Test-SafeId([string[]]$Ids) { foreach ($i in $Ids) { if ($i -notmatch '^[A-Za-z0-9._-]{1,100}$') { throw "event_id 형식 이상: $i" } } }
function Format-IdList([string[]]$Ids) { Test-SafeId $Ids; ($Ids | ForEach-Object { "'$_'" }) -join "," }

# --- 단계 ----------------------------------------------------------------------
switch ($Phase) {
"leak" {
    if (-not (Test-Path $LeakFile)) { [IO.File]::WriteAllText($LeakFile, "S4_LEAKED_SECRET=$(New-Secret 'DUMMY-LEAK-')`n") }
    $leak = Get-Leak
    $repo = Join-Path $env:TEMP "hb-s4-practice"   # 제출 저장소가 아닌 연습 저장소 (docs/PLAN.md S4 안전 규칙)
    if (Test-Path $repo) { Remove-Item -Recurse -Force $repo }
    New-Item -ItemType Directory $repo | Out-Null
    git -C $repo init -q; git -C $repo config user.name "s4-practice"; git -C $repo config user.email "s4-practice@example.invalid"
    [IO.File]::WriteAllText((Join-Path $repo "mockpg.env"), "WEBHOOK_KEY_ID=k1`nWEBHOOK_SECRET=$leak`n")
    git -C $repo add mockpg.env; git -C $repo commit -qm "개발용 Mock PG 설정 추가"
    Add-Event "연습 저장소($repo)에 DUMMY-LEAK- 웹훅 키 커밋 (유출)"
    $report = Join-Path $OutDir "gitleaks-practice.json"
    & gitleaks git --no-banner --redact --report-format json --report-path $report $repo 2>$null | Out-Null
    $found = @(Get-Content -Raw $report | ConvertFrom-Json)
    Add-Event "gitleaks 탐지 $($found.Count)건: $(($found | ForEach-Object { "$($_.RuleID) $($_.File):$($_.StartLine)" }) -join ', ') (보고서 gitleaks-practice.json, 값은 가림)"
}
"before" {
    $leak = Get-Leak
    foreach ($h in $AppHosts) { Set-EnvValue $h "WEBHOOK_SECRETS" "k1:$leak"; Set-EnvValue $h "VERIFY_WITH_PG" "false" }
    Set-EnvValue "hb-bastion" "MOCKPG_KEY_ID" "k1"; Set-EnvValue "hb-bastion" "MOCKPG_SECRET" $leak
    Set-EnvValue "hb-bastion" "FORGE_LEAKED_KEY_ID" "k1"; Set-EnvValue "hb-bastion" "FORGE_LEAKED_SECRET" $leak
    Add-Event "개선 전 구성 배포 시작: 키 k1(유출된 키) 하나, VERIFY_WITH_PG=false"
    Invoke-Deploy ($AppHosts + "hb-bastion")
    Add-Event "개선 전 구성 배포 완료 (Terraform entry_lb_restrict_source=false 상태여야 함)"
}
"attack" {
    if (-not $Label) { throw "-Label이 필요합니다 (예: before, verify, rotated, restricted)" }
    $leak = Get-Leak
    $t0 = [DateTimeOffset]::Now
    Add-Event "공격 시작"
    $burst = Invoke-MockPg POST "/api/burst" @{ count = 120; rate = 2; merchants = 10 }   # 정상 결제 60초
    $bad = Invoke-MockPg POST "/api/forge" @{ mode = "bad_signature"; count = 30 }
    $forged = Invoke-MockPg POST "/api/forge" @{ mode = "leaked_key"; count = 20 }
    $badCodes = ($bad.results | Group-Object status_code | ForEach-Object { "$($_.Name)x$($_.Count)" }) -join " "
    $forgeCodes = ($forged.results | Group-Object status_code | ForEach-Object { "$($_.Name)x$($_.Count)" }) -join " "
    Add-Event "bastion에서 잘못된 서명 30건 → 응답 $badCodes / 유출 키 위조 20건 → 응답 $forgeCodes"

    # PC(허용되지 않은 출발지: VPN 10.0.0.10)에서 유출 키로 직접 위조
    $entry = (& terraform "-chdir=$(Join-Path $RepoRoot 'terraform')" output -raw entry_public_ip).Trim()
    $hmac = [Security.Cryptography.HMACSHA256]::new([Text.Encoding]::UTF8.GetBytes($leak))
    $extIds = @(); $extCodes = @()
    for ($i = 1; $i -le 5; $i++) {
        $id = "s4ext-$Label-$Day-$(Get-Date -Format HHmmss)-$i"
        $body = @{ event_id = $id; event_type = "payment.approved"; merchant_id = "m-0001"; order_id = "ord-$id"
                   amount = 990000; currency = "KRW"; occurred_at = (Get-Date).ToString("yyyy-MM-ddTHH:mm:sszzz") } | ConvertTo-Json -Compress
        $ts = [string][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $sig = -join ($hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes("$ts.$body")) | ForEach-Object { $_.ToString("x2") })
        try {
            $r = Invoke-WebRequest -Method Post -Uri "https://$entry/webhooks/payments" -Body ([Text.Encoding]::UTF8.GetBytes($body)) -ContentType "application/json" `
                -Headers @{ "X-HB-Timestamp" = $ts; "X-HB-Key-Id" = "k1"; "X-HB-Signature" = $sig } -SkipCertificateCheck -TimeoutSec 5 -SkipHttpErrorCheck
            $extCodes += [string]$r.StatusCode
        } catch { $extCodes += "연결실패" }
        $extIds += $id
    }
    $extSummary = ($extCodes | Group-Object | ForEach-Object { "$($_.Name)x$($_.Count)" }) -join " "
    Add-Event "PC(VPN)에서 유출 키 위조 5건 → https://$entry 응답 $extSummary"

    # 워커 처리 대기 후 DB 확인
    $ids = @($forged.results.event_id) + $extIds
    $idList = Format-IdList $ids
    for ($i = 0; $i -lt 18; $i++) {
        Start-Sleep 5
        $pending = [int]((Invoke-Sql "SELECT count(*) FROM payment_events WHERE event_id IN ($idList) AND status = 'received';") | Select-Object -First 1)
        if ($pending -eq 0) { break }
    }
    $rows = Invoke-Sql "SELECT status, count(*) FROM payment_events WHERE event_id IN ($idList) GROUP BY 1 ORDER BY 1;"
    $by = @{ received = 0; processed = 0; rejected = 0 }
    foreach ($r in $rows) { if ($r -match '^(\w+)\|(\d+)$') { $by[$Matches[1]] = [int]$Matches[2] } }
    $stored = $by.received + $by.processed + $by.rejected
    Add-Event "위조 25건 중 DB 저장 $stored, 정산 반영(processed) $($by.processed), 거부(rejected) $($by.rejected), 대기 $($by.received)"

    # 알림 (Prometheus activeAt), 정상 결제 영향
    Start-Sleep 20
    $alerts = (Invoke-Remote "hb-bastion" "curl -s http://127.0.0.1:9090/api/v1/alerts" | ConvertFrom-Json).data.alerts |
        Where-Object { $_.labels.alertname -in @("BadSignatureSpike", "ForgedEventRejected") }
    $alertText = if ($alerts) { ($alerts | ForEach-Object { "$($_.labels.alertname) $($_.state) $(([DateTimeOffset]$_.activeAt).ToLocalTime().ToString('HH:mm:ss'))" }) -join ", " } else { "없음" }
    Add-Event "알림: $alertText"
    $sent = (Invoke-MockPg GET "/api/sent?run_id=$($burst.run_id)" $null).summary
    Add-Event "정상 결제 $($sent.sent)건: 전달 $($sent.delivered), 재시도 $($sent.retried_events), 실패 $($sent.failed), 대기 $($sent.pending)"

    $res = Join-Path $OutDir "results.md"
    if (-not (Test-Path $res)) {
        [IO.File]::WriteAllText($res, "# S4 공격 결과 ($Day) — 같은 조건: 정상 2건/초 60초, 잘못된 서명 30, 유출 키 위조 20(bastion) + 5(PC)`n`n| 라벨 | 시작 | bastion 위조 응답 | PC 위조 응답 | 위조 저장 | **정산 반영** | 거부 | 잘못된 서명 응답 | 알림 | 정상 결제 실패·재시도 |`n|---|---|---|---|---|---|---|---|---|---|`n")
    }
    [IO.File]::AppendAllText($res, "| $Label | $($t0.ToString('HH:mm:ss')) | $forgeCodes | $extSummary | $stored | **$($by.processed)** | $($by.rejected) | $badCodes | $alertText | $($sent.failed)·$($sent.retried_events) |`n")
    $s = Get-State; $s["last_attack"] = @{ label = $Label; t0 = $t0.ToUniversalTime().ToString("o"); ids = $ids }; Save-State $s
}
"detect" {
    $s = Get-State; if (-not $s["last_attack"]) { throw "먼저 -Phase attack" }
    $since = ([DateTimeOffset]$s["last_attack"].t0).AddMinutes(-1).ToUniversalTime().ToString("o")
    $ids = @(Invoke-Sql "SELECT event_id FROM payment_events WHERE status = 'processed' AND received_at >= '$since' ORDER BY id;" | Where-Object { $_ })
    Test-SafeId $ids
    # bastion에서 Mock PG 결제 조회 → 404인 것 = Mock PG에 없는 결제
    $missing = @(Invoke-Remote "hb-bastion" 'while read -r id; do c=$(curl -s -o /dev/null -w %{http_code} http://127.0.0.1:8080/api/payments/$id); [ $c = 404 ] && echo $id; done; true' ($ids -join "`n") | Where-Object { $_ })
    $s["detected"] = $missing; Save-State $s
    Add-Event "대사: $($s['last_attack'].label) 공격 이후 처리 완료 $($ids.Count)건 중 Mock PG에 없는 결제 $($missing.Count)건 (위조로 판정)"
}
"fix" {
    $s = Get-State; $ids = @($s["detected"]); if ($ids.Count -eq 0) { throw "보정할 위조 결제가 없습니다 (먼저 -Phase detect)" }
    $sql = "BEGIN;`nCREATE TEMP TABLE s4_forged(event_id text PRIMARY KEY) ON COMMIT DROP;`nINSERT INTO s4_forged VALUES " +
           (($ids | ForEach-Object { Test-SafeId $_; "('$_')" }) -join ",") + ";`n" + (Get-Content -Raw (Join-Path $RepoRoot "scenarios/S4/fix-settlement.sql"))
    Add-Event "정산 보정 SQL 실행 (위조 $($ids.Count)건)"
    $out = Invoke-Sql $sql
    $mismatch = Invoke-Sql @"
WITH calc AS (SELECT merchant_id, (occurred_at AT TIME ZONE 'Asia/Seoul')::date AS settle_date,
  sum(CASE WHEN event_type = 'payment.approved' THEN amount ELSE -amount END) AS total,
  count(*) FILTER (WHERE event_type = 'payment.approved') AS approved,
  count(*) FILTER (WHERE event_type = 'payment.canceled') AS canceled
  FROM payment_events WHERE status = 'processed' GROUP BY 1, 2)
SELECT count(*) FROM calc FULL JOIN settlements s USING (merchant_id, settle_date)
 WHERE s.total_amount IS DISTINCT FROM calc.total OR s.approved_count IS DISTINCT FROM calc.approved OR s.canceled_count IS DISTINCT FROM calc.canceled;
"@
    Add-Event "보정 완료: $((@($out) | Where-Object { $_ -match 'fixed_events' }) -join ' ') / 정산 불일치 $(@($mismatch)[0])"
}
"verify" {
    foreach ($h in $AppHosts) { Set-EnvValue $h "VERIFY_WITH_PG" "true" }
    Add-Event "VERIFY_WITH_PG=true 배포 시작"
    Invoke-Deploy $AppHosts
    Add-Event "VERIFY_WITH_PG=true 배포 완료"
}
"rotate" {
    $leak = Get-Leak
    $k2 = New-Secret
    $runs = @()
    $runs += (Invoke-MockPg POST "/api/burst" @{ count = 600; rate = 2; merchants = 10 }).run_id
    Save-RotateRuns $runs
    Add-Event "키 교체 시작 (정상 결제 2건/초 계속 발송, run $($runs[0]))"
    foreach ($h in $AppHosts) { Set-EnvValue $h "WEBHOOK_SECRETS" "k2:$k2,k1:$leak" }
    Invoke-Deploy $AppHosts
    Add-Event "① app이 k2·k1 둘 다 받음"
    Set-EnvValue "hb-bastion" "MOCKPG_KEY_ID" "k2"; Set-EnvValue "hb-bastion" "MOCKPG_SECRET" $k2
    Invoke-Deploy @("hb-bastion")
    # Mock PG가 다시 시작되면 첫 burst의 남은 발송은 멈춤. 이미 만든 결제 기록은 볼륨(SQLite)에 남고, 끝나지 않은 발송은 재시작 뒤 이어서 보냄
    $runs += (Invoke-MockPg POST "/api/burst" @{ count = 600; rate = 2; merchants = 10 }).run_id
    Save-RotateRuns $runs
    Add-Event "② Mock PG가 k2로 서명 (발송 다시 시작, run $($runs[1]))"
    foreach ($h in $AppHosts) { Set-EnvValue $h "WEBHOOK_SECRETS" "k2:$k2" }
    Invoke-Deploy $AppHosts
    Add-Event "③ app에서 k1(유출 키) 제거"
    Start-Sleep 30
    $sum = Get-RotateSummary $runs
    Add-Event "키 교체 직후 집계: $($sum.text) — 5분 뒤 -Phase rotate-check로 최종 집계"
}
"rotate-check" {
    $s = Get-State; $runs = @($s["rotate_runs"]); if ($runs.Count -eq 0) { throw "저장된 run_id가 없습니다 (먼저 -Phase rotate)" }
    $sum = Get-RotateSummary $runs
    Add-Event "키 교체 최종 집계: $($sum.text)"
    $res = Join-Path $OutDir "results.md"
    if (-not (Test-Path $res)) { [IO.File]::WriteAllText($res, "# S4 결과 ($Day)`n") }
    [IO.File]::AppendAllText($res, "`n## 키 교체 중 정상 웹훅 (rotate-check $(Get-Date -Format 'HH:mm:ss'))`n`n| run_id | 만든 결제 | 전달 | 재시도 발생 | 최종 실패 | 대기 |`n|---|---|---|---|---|---|`n")
    foreach ($r in $sum.rows) { [IO.File]::AppendAllText($res, "| $($r.run) | $($r.sent) | $($r.delivered) | $($r.retried) | $($r.failed) | $($r.pending) |`n") }
    $t = $sum.total
    [IO.File]::AppendAllText($res, "| **합계** | $($t.sent) | $($t.delivered) | $($t.retried) | **$($t.failed)** | $($t.pending) |`n`n대기 = 아직 pending·retrying (0이 아니면 몇 분 뒤 다시 실행). run별 600건 요청 중 Mock PG 재시작 전에 만든 만큼만 '만든 결제'에 잡힘.`n")
}
"note" {
    if (-not $Text) { throw "-Text가 필요합니다." }
    Add-Event $Text
}
}

<#
.SYNOPSIS
  역할별 배포 파일을 VM에 올리고 docker compose up -d 까지 실행합니다.
  순서: db-1(Primary) → db-2(복제본) → app-N → bastion

.NOTES
  사전 준비
  1. VPN 연결, ~/.ssh/config에 `terraform output -raw ssh_config` 결과 등록 (hb-bastion, hb-app-1, ...)
  2. scripts/load-images.ps1로 이미지 반입 완료 (compose는 pull_policy: never)
  3. 시크릿 파일 만들기 (커밋 금지, .gitignore의 .deploy/)
       .deploy/hb-db-1.env    ← config/db/.env.example
       .deploy/hb-db-2.env    ← hb-db-1.env와 같은 내용
       .deploy/hb-app-1.env   ← config/app/.env.example (NODE_NAME=app-1)
       .deploy/hb-app-2.env   ← config/app/.env.example (NODE_NAME=app-2)
       .deploy/hb-app-N.env   ← app_count만큼 (NODE_NAME=app-N)
       .deploy/hb-bastion.env ← config/bastion/.env.example
  4. openssl (Git for Windows에 포함)
     TLS 인증서가 없으면 이 스크립트가 .deploy/tls/에 자체 서명 인증서를 만듭니다 (SAN = 진입점 공인 IP).

.EXAMPLE
  .\scripts\deploy.ps1                         # 전체
  .\scripts\deploy.ps1 -Hosts hb-app-1         # 일부만
  .\scripts\deploy.ps1 -RenewCert              # 진입점 IP가 바뀌었을 때 인증서 다시 만들기
  .\scripts\deploy.ps1 -Hosts hb-db-1 -ResetDb # db-1 데이터 폴더를 비우고 역할·스키마부터 다시 초기화 (데이터 삭제!)
                                               # → 그 뒤 db-2는 VM에서 init-standby.sh --rebuild로 다시 복제 (docs/db-failover.md)

  DB 2대: -PrimaryDb(기본 10.10.3.11)가 Primary. 나머지 DB VM은 init-standby.sh로 복제본이 됩니다
  (데이터 폴더가 비어 있을 때만 pg_basebackup, 이미 있으면 그대로 시작). 페일오버 뒤에는 docs/db-failover.md 참고.
#>
param(
    [int]$AppCount,                   # 비우면 terraform output private_ips의 app 수
    [string[]]$Hosts,
    [string]$EntryIp,                 # 비우면 terraform output entry_public_ip
    [string]$DataDevice = "/dev/vdb", # db-1·db-2·bastion 데이터 디스크. 다르면 VM에서 lsblk로 확인 후 지정
    [string]$PrimaryDb = "10.10.3.11",# 지금 Primary인 DB의 사설 IP. 다른 DB VM은 이 주소에서 복제
    [switch]$RenewCert,
    [switch]$ResetDb                  # Primary의 /srv/data/pgdata를 지우고 다시 초기화 (확인 입력 필요)
)

$ErrorActionPreference = "Stop"
$RepoRoot  = Split-Path -Parent $PSScriptRoot
$DeployDir = Join-Path $RepoRoot ".deploy"
$TlsDir    = Join-Path $DeployDir "tls"
$Remote    = "/srv/hookbook"
. (Join-Path $PSScriptRoot "hb-common.ps1")
$AppCount  = Get-HbAppCount $AppCount $RepoRoot

function Invoke-Native {
    param([string]$Exe, [string[]]$ArgList)
    & $Exe @ArgList
    if ($LASTEXITCODE -ne 0) { throw "실패 (exit $LASTEXITCODE): $Exe $($ArgList -join ' ')" }
}

# --- 호스트와 역할 -------------------------------------------------------------
$Roles = [ordered]@{ "hb-db-1" = "db"; "hb-db-2" = "db" }
$DbIps = @{ "hb-db-1" = "10.10.3.11"; "hb-db-2" = "10.10.3.12" }  # terraform/compute.tf와 같은 값
$PrimaryHost = $DbIps.Keys | Where-Object { $DbIps[$_] -eq $PrimaryDb }
if (-not $PrimaryHost) { throw "-PrimaryDb $PrimaryDb 에 해당하는 DB VM이 없습니다 (가능: $($DbIps.Values -join ', '))." }
for ($i = 1; $i -le $AppCount; $i++) { $Roles["hb-app-$i"] = "app" }
$Roles["hb-bastion"] = "bastion"

if ($Hosts) {
    foreach ($h in $Hosts) { if (-not $Roles.Contains($h)) { throw "알 수 없는 호스트: $h (가능: $($Roles.Keys -join ', '))" } }
    $Selected = @($Roles.Keys | Where-Object { $Hosts -contains $_ })  # 순서 유지
} else {
    $Selected = @($Roles.Keys)
}

# --- 사전 확인: .env ------------------------------------------------------------
foreach ($h in $Selected) {
    $envFile = Join-Path $DeployDir "$h.env"
    if (-not (Test-Path $envFile)) { throw "$envFile 이 없습니다. config/$($Roles[$h])/.env.example을 복사해서 채우세요." }
    if (Select-String -Path $envFile -Pattern "CHANGE_ME" -Quiet) { throw "$envFile 에 CHANGE_ME가 남아 있습니다." }
}

# --- -ResetDb 확인 (데이터 삭제이므로 직접 입력을 받음) -------------------------
if ($ResetDb) {
    if ($Selected -notcontains $PrimaryHost) { throw "-ResetDb는 Primary($PrimaryHost)를 배포할 때만 씁니다 (-Hosts $PrimaryHost)." }
    Write-Host "$PrimaryHost 의 /srv/data/pgdata를 모두 지우고 다시 초기화합니다. 저장된 결제·정산 데이터가 사라지고 되돌릴 수 없습니다." -ForegroundColor Yellow
    Write-Host "초기화하면 기존 복제본은 더 이상 이어 받을 수 없으므로, 복제본 VM에서 init-standby.sh $PrimaryDb --rebuild 가 필요합니다." -ForegroundColor Yellow
    if ((Read-Host "계속하려면 RESET 입력") -cne "RESET") { throw "취소했습니다." }
}

# --- TLS 인증서 (app: 인증서+개인키, bastion: 인증서만) -------------------------
$NeedTls = $Selected | Where-Object { $Roles[$_] -in @("app", "bastion") }
$Crt = Join-Path $TlsDir "hb.crt"
$Key = Join-Path $TlsDir "hb.key"
$Pem = Join-Path $TlsDir "hb.pem"
if ($NeedTls -and ($RenewCert -or -not (Test-Path $Pem))) {
    if (-not $EntryIp) {
        $EntryIp = (& terraform "-chdir=$(Join-Path $RepoRoot 'terraform')" output -raw entry_public_ip).Trim()
        if ($LASTEXITCODE -ne 0 -or -not $EntryIp) { throw "진입점 IP를 못 읽었습니다. -EntryIp로 지정하세요." }
    }
    $openssl = (Get-Command openssl -ErrorAction SilentlyContinue).Source
    if (-not $openssl) { $openssl = "C:\Program Files\Git\usr\bin\openssl.exe" }
    if (-not (Test-Path $openssl)) { throw "openssl을 찾을 수 없습니다 (Git for Windows 설치 확인)." }

    New-Item -ItemType Directory -Force $TlsDir | Out-Null
    Write-Host "== 자체 서명 인증서 생성 (SAN IP:$EntryIp, 30일)" -ForegroundColor Cyan
    Invoke-Native $openssl @("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "30",
        "-subj", "/CN=hookbook-entry", "-addext", "subjectAltName=IP:$EntryIp",
        "-keyout", $Key, "-out", $Crt)
    # haproxy는 인증서와 개인키를 한 파일(pem)로 읽음
    $pemText = (Get-Content -Raw $Crt) + (Get-Content -Raw $Key)
    [IO.File]::WriteAllText($Pem, $pemText.Replace("`r`n", "`n"))
}

# --- 역할별로 올릴 파일 ---------------------------------------------------------
# 값: 저장소 기준 경로 → VM의 /srv/hookbook 기준 경로
function Get-Files([string]$Role) {
    switch ($Role) {
        "db" {
            [ordered]@{
                "config/db/docker-compose.yml"       = "docker-compose.yml"
                "config/db/pg_hba.conf"              = "pg_hba.conf"
                "app/sql/001_init.sql"               = "sql/001_init.sql"
                "app/sql/002_roles.sql"              = "sql/002_roles.sql"
                "app/sql/initdb-local.sh"            = "sql/initdb-local.sh"
                "config/db/check-init.sh"            = "check-init.sh"
                "config/db/setup-primary.sh"         = "setup-primary.sh"
                "config/db/init-standby.sh"          = "init-standby.sh"
                "config/db/sync-mode.sh"             = "sync-mode.sh"
                "config/db/failover.sh"              = "failover.sh"
                "config/common/mount-data-disk.sh"   = "mount-data-disk.sh"
            }
        }
        "app" {
            [ordered]@{
                "config/app/docker-compose.yml" = "docker-compose.yml"
                "config/app/haproxy.cfg"        = "haproxy.cfg"
                "config/app/admin_src.lst"      = "admin_src.lst"
                "config/app/webhook_src.lst"    = "webhook_src.lst"
                ".deploy/tls/hb.pem"            = "tls/hb.pem"
            }
        }
        "bastion" {
            [ordered]@{
                "config/bastion/docker-compose.yml"                                 = "docker-compose.yml"
                "config/monitoring/prometheus.yml"                                  = "monitoring/prometheus.yml"
                "config/monitoring/grafana/provisioning/datasources/prometheus.yml" = "monitoring/grafana/provisioning/datasources/prometheus.yml"
                "config/monitoring/grafana/provisioning/dashboards/hookbook.yml"    = "monitoring/grafana/provisioning/dashboards/hookbook.yml"
                "config/monitoring/grafana/dashboards/hookbook.json"                = "monitoring/grafana/dashboards/hookbook.json"
                "config/monitoring/rules/slo.yml"                                   = "monitoring/rules/slo.yml"
                "config/monitoring/targets/apps.yml"                                = "monitoring/targets/apps.yml"
                "config/monitoring/postgres-exporter/queries.yaml"                  = "monitoring/postgres-exporter/queries.yaml"
                "tests/k6/webhook-load.js"                                          = "k6/webhook-load.js"
                "tests/k6/run.sh"                                                   = "k6/run.sh"
                "tests/s1/probe.py"                                                 = "s1/probe.py"
                ".deploy/tls/hb.crt"                                                = "tls/hb.crt"
                "config/common/mount-data-disk.sh"                                  = "mount-data-disk.sh"
                "config/backup/lib.sh"                                              = "backup/lib.sh"
                "config/backup/backup.sh"                                           = "backup/backup.sh"
                "config/backup/restore.sh"                                          = "backup/restore.sh"
                "config/backup/hb-backup.service"                                   = "backup/hb-backup.service"
                "config/backup/hb-backup.timer"                                     = "backup/hb-backup.timer"
            }
        }
    }
}

# VM에서 compose 실행 전에 할 일
$PreUp = @{
    # postgres 컨테이너(uid 999)가 init SQL과 pg_hba.conf를 읽을 수 있게 읽기 권한을 보장
    "db"      = "chmod -R a+rX $Remote/sql && chmod a+r $Remote/pg_hba.conf && sudo bash $Remote/mount-data-disk.sh $DataDevice /srv/data && sudo mkdir -p /srv/data/pgdata"
    # 컨테이너 사용자(Prometheus·exporter 65534, Grafana 472, k6 12345)가 마운트한 설정을 읽을 수 있게 읽기 권한 보장
    # (권한이 없으면 Prometheus는 오류 없이 "No rules found", Grafana는 대시보드 없음. 시크릿 없는 폴더만)
    # 백업 볼륨 마운트 + 5분 백업 timer 설치 (config/backup/)
    "bastion" = "chmod -R a+rX $Remote/monitoring $Remote/k6 && sudo bash $Remote/mount-data-disk.sh $DataDevice /srv/backup && sudo install -m 644 $Remote/backup/hb-backup.service $Remote/backup/hb-backup.timer /etc/systemd/system/ && sudo systemctl daemon-reload && sudo systemctl enable --now hb-backup.timer"
    # haproxy 컨테이너는 uid 99(haproxy)로 실행되므로 개인키 파일 소유자를 맞춤
    "app"     = "sudo chown 99:99 $Remote/tls/hb.pem && sudo chmod 600 $Remote/tls/hb.pem"
}

# --- 배포 -----------------------------------------------------------------------
$StageRoot = Join-Path $env:TEMP "hb-deploy"
try {
foreach ($h in $Selected) {
    $role  = $Roles[$h]
    $stage = Join-Path $StageRoot "$h\hookbook"
    if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }

    # 1) 로컬 스테이징 (줄바꿈은 LF로 통일: Windows에서 만든 .env가 CRLF여도 VM에서 문제없게)
    $files = Get-Files $role
    $files[".deploy/$h.env"] = ".env"
    foreach ($src in $files.Keys) {
        $from = Join-Path $RepoRoot $src
        if (-not (Test-Path $from)) { throw "파일 없음: $from" }
        $to = Join-Path $stage $files[$src]
        New-Item -ItemType Directory -Force (Split-Path -Parent $to) | Out-Null
        [IO.File]::WriteAllText($to, (Get-Content -Raw $from).Replace("`r`n", "`n"))
    }
    # app 수에 맞춘 파일: HAProxy 백엔드 server 줄, Prometheus app 수집 대상
    if ($role -eq "app") {
        $cfgPath = Join-Path $stage "haproxy.cfg"
        $servers = (1..$AppCount | ForEach-Object { "    server app-$_ $(Get-HbAppIp $_):8000 check" }) -join "`n"
        $cfg = [regex]::Replace((Get-Content -Raw $cfgPath), '(?s)(# >>> app servers[^\n]*\n).*?(\s*# <<< app servers)', { param($m) $m.Groups[1].Value + $servers + $m.Groups[2].Value })
        if ($cfg -notmatch "server app-$AppCount ") { throw "haproxy.cfg의 '# >>> app servers' 표시를 찾지 못했습니다." }
        [IO.File]::WriteAllText($cfgPath, $cfg)
    }
    if ($role -eq "bastion") {
        $apps = (1..$AppCount | ForEach-Object { "- targets: [`"$(Get-HbAppIp $_)`"]`n  labels: { node: app-$_ }" }) -join "`n"
        [IO.File]::WriteAllText((Join-Path $stage "monitoring/targets/apps.yml"), "# scripts/deploy.ps1이 만듦 (app ${AppCount}대)`n$apps`n")
    }

    Write-Host "== [$h] 파일 올리기 ($role)" -ForegroundColor Cyan
    # 이전 배포에서 소유자가 바뀐 파일(tls/hb.pem)도 덮어쓸 수 있게 소유자를 되돌림
    Invoke-Native ssh @($h, "sudo mkdir -p $Remote && sudo chown -R `$(id -u):`$(id -g) $Remote")
    # HAProxy는 설정·허용 목록을 시작할 때만 읽고, 파일 내용만 바뀌면 compose up이 다시 만들지 않음 → 올리기 전후 비교
    $HaproxySum = "cd $Remote 2>/dev/null && cat haproxy.cfg admin_src.lst webhook_src.lst 2>/dev/null | sha256sum"
    if ($role -eq "app") { $haproxyBefore = (Invoke-Native ssh @($h, $HaproxySum)) -join "" }
    Invoke-Native scp @("-q", "-r", $stage, "${h}:/srv/")
    Invoke-Native ssh @($h, "chmod 600 $Remote/.env")

    if ($PreUp.Contains($role)) {
        Write-Host "== [$h] 준비" -ForegroundColor Cyan
        Invoke-Native ssh @($h, $PreUp[$role])
    }

    if ($role -eq "db" -and $ResetDb -and $h -eq $PrimaryHost) {
        Write-Host "== [$h] DB 데이터 폴더 비우기 (-ResetDb)" -ForegroundColor Yellow
        # postgres 컨테이너를 멈추고 지운 뒤 데이터 폴더만 비움 (/srv/data가 마운트된 상태에서만)
        Invoke-Native ssh @($h, "findmnt /srv/data >/dev/null && cd $Remote && docker compose rm -s -f postgres && sudo rm -rf /srv/data/pgdata && sudo mkdir -p /srv/data/pgdata")
    }

    if ($role -eq "db" -and $h -ne $PrimaryHost) {
        # 복제본: 데이터 폴더가 비어 있으면 Primary에서 pg_basebackup -R 뒤 시작 (이미 있으면 그대로 시작)
        Write-Host "== [$h] 복제본 시작 (Primary $PrimaryDb)" -ForegroundColor Green
        Invoke-Native ssh @($h, "bash $Remote/init-standby.sh $PrimaryDb")
    } else {
        Write-Host "== [$h] docker compose up -d" -ForegroundColor Green
        Invoke-Native ssh @($h, "cd $Remote && docker compose up -d && docker compose ps")
    }

    if ($role -eq "app" -and ((Invoke-Native ssh @($h, $HaproxySum)) -join "") -ne $haproxyBefore) {
        # 설정 검사를 먼저 해서, 틀린 설정이면 재시작하지 않고 멈춤 (지금 떠 있는 HAProxy는 그대로)
        Write-Host "== [$h] haproxy.cfg·허용 목록이 바뀜 → 설정 검사 후 HAProxy 재시작" -ForegroundColor Cyan
        Invoke-Native ssh @($h, "cd $Remote && docker compose exec -T haproxy haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg </dev/null && docker compose restart haproxy")
    }

    if ($role -eq "db") {
        Write-Host "== [$h] DB 역할·스키마 확인" -ForegroundColor Cyan
        Invoke-Native ssh @($h, "bash $Remote/check-init.sh")
        # Primary면 복제 전용 역할 hb_repl, 백업 계정 권한 준비 (복제본이면 건너뜀)
        Invoke-Native ssh @($h, "bash $Remote/setup-primary.sh")
    }

    if ($role -eq "bastion") {
        # 설정 파일만 바뀌면 compose up이 컨테이너를 다시 만들지 않으므로, 규칙·대시보드를 다시 읽게 재시작
        Write-Host "== [$h] Prometheus·Grafana 재시작 (규칙·대시보드 다시 읽기)" -ForegroundColor Cyan
        Invoke-Native ssh @($h, "cd $Remote && docker compose restart prometheus grafana")
        # 컨테이너 사용자로 실제로 읽히는지 확인 (못 읽으면 여기서 실패)
        Write-Host "== [$h] 규칙·대시보드 마운트 확인" -ForegroundColor Cyan
        Invoke-Native ssh @($h, "cd $Remote && docker compose exec -T prometheus promtool check rules /etc/prometheus/rules/slo.yml </dev/null && docker compose exec -T grafana sh -c 'id -u && test -r /etc/grafana/provisioning/dashboards/hookbook.yml && test -r /var/lib/grafana/dashboards/hookbook.json && echo grafana: dashboard files readable' </dev/null")
        Write-Host "== [$h] 백업 timer 상태" -ForegroundColor Cyan
        Invoke-Native ssh @($h, "systemctl list-timers hb-backup.timer --no-pager")
    }
}
} finally {
    # 스테이징에는 .env 사본이 있으므로 실패해도 지움
    if (Test-Path $StageRoot) { Remove-Item -Recurse -Force $StageRoot }
}

Write-Host "완료. 관리자 화면: https://<entry_public_ip>/admin/ (entry_mode=direct)" -ForegroundColor Green
Write-Host "  entry_mode=lb면: ssh -N -L 9443:10.10.2.11:443 hb-bastion 연 뒤 https://127.0.0.1:9443/admin/" -ForegroundColor Green
Write-Host "bastion 화면은 SSH 터널을 연 뒤 접속 (PC 8080 충돌을 피해 18080/13000/19090 사용):" -ForegroundColor Green
Write-Host "  ssh -N -L 18080:127.0.0.1:8080 -L 13000:127.0.0.1:3000 -L 19090:127.0.0.1:9090 hb-bastion"
Write-Host "  쇼핑몰 http://127.0.0.1:18080/  Grafana http://127.0.0.1:13000/  Prometheus http://127.0.0.1:19090/"

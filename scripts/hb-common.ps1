# deploy.ps1·load-images.ps1이 함께 쓰는 함수 (dot-source: . "$PSScriptRoot\hb-common.ps1")

# app VM 수: -AppCount를 안 주면 terraform output private_ips의 app-N 개수 (state만 읽음, VPN 불필요)
function Get-HbAppCount([int]$Given, [string]$RepoRoot) {
    if ($Given -gt 0) { return $Given }
    $json = & terraform "-chdir=$(Join-Path $RepoRoot 'terraform')" output -json private_ips 2>$null
    if ($LASTEXITCODE -eq 0 -and $json) {
        $n = @(($json | ConvertFrom-Json).PSObject.Properties.Name | Where-Object { $_ -match '^app-\d+$' }).Count
        if ($n -gt 0) { Write-Host "app VM ${n}대 (terraform output private_ips)" -ForegroundColor DarkGray; return $n }
    }
    throw "app VM 수를 terraform output에서 못 읽었습니다. -AppCount로 지정하세요."
}

# app-N 사설 IP (terraform/compute.tf: 10.10.2.(10+N))
function Get-HbAppIp([int]$N) { "10.10.2.$(10 + $N)" }

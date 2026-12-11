<#
.SYNOPSIS
    Tosca 라이선스 환경을 점검하고(선택) On-premise License Server에 연결합니다.

.DESCRIPTION
    - License Server TCP 연결(기본 7070), DNS
    - ToscaLicenseConfiguration.exe 위치(%TRICENTIS_LICENSING_HOME%)
    - (이 머신이 License Server라면) 관련 서비스 상태와 7070 리슨 여부
    - -Connect: connect-on-premise 실행 / -ReturnAll: return-all-licenses 실행 (확인 프롬프트)

.EXAMPLE
    .\Test-ToscaLicense.ps1 -LicenseServer licsrv.corp.local
.EXAMPLE
    .\Test-ToscaLicense.ps1 -LicenseServer licsrv.corp.local -Connect
.EXAMPLE
    # CI 후처리: 라이선스 반환
    .\Test-ToscaLicense.ps1 -ReturnAll -Confirm:$false
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [string]$LicenseServer,
    [int]$Port = 7070,
    [switch]$Connect,
    [switch]$ReturnAll
)

$ErrorActionPreference = 'Continue'

function Find-LicenseTool {
    $candidates = @()
    foreach ($scope in 'Machine', 'User', 'Process') {
        $v = [Environment]::GetEnvironmentVariable('TRICENTIS_LICENSING_HOME', $scope)
        if ($v) { $candidates += (Join-Path $v 'ToscaLicenseConfiguration.exe') }
    }
    foreach ($root in ${env:ProgramFiles(x86)}, $env:ProgramFiles) {
        if ($root -and (Test-Path (Join-Path $root 'TRICENTIS'))) {
            $found = Get-ChildItem -Path (Join-Path $root 'TRICENTIS') -Recurse -Filter 'ToscaLicenseConfiguration.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { $candidates += $found.FullName }
        }
    }
    return $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
}

$tool = Find-LicenseTool
if ($tool) { Write-Host "[PASS] 라이선스 도구: $tool" }
else { Write-Host '[WARN] ToscaLicenseConfiguration.exe 를 찾지 못했습니다 (Tosca 미설치 또는 TRICENTIS_LICENSING_HOME 미설정).' }

# 이 머신이 License Server인지
$licSvc = Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'License' -and ($_.DisplayName -match 'Tricentis|Flex') }
if ($licSvc) {
    foreach ($s in $licSvc) { Write-Host ("[{0}] 서비스 {1}: {2} ({3})" -f $(if ($s.State -eq 'Running') { 'PASS' } else { 'FAIL' }), $s.DisplayName, $s.State, $s.StartMode) }
    $listen = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue
    if ($listen) { Write-Host "[PASS] 포트 $Port 리슨 중" } else { Write-Host "[FAIL] 포트 $Port 리슨 없음 — 포트 변경 여부/서비스 상태 확인" }
}

if ($LicenseServer) {
    try {
        $ips = (Resolve-DnsName $LicenseServer -ErrorAction Stop | Where-Object { $_.IPAddress } | Select-Object -ExpandProperty IPAddress) -join ', '
        Write-Host "[PASS] DNS $LicenseServer → $ips"
    } catch {
        Write-Host "[FAIL] DNS 조회 실패: $LicenseServer"
    }
    $t = Test-NetConnection -ComputerName $LicenseServer -Port $Port -WarningAction SilentlyContinue
    if ($t.TcpTestSucceeded) {
        Write-Host "[PASS] TCP $($LicenseServer):$Port 연결됨"
    } else {
        Write-Host "[FAIL] TCP $($LicenseServer):$Port 연결 불가 — 방화벽(7070), License Server 서비스, 프록시 확인 (knowledge/14-troubleshooting.md LIC-02)"
    }
}

if ($Connect) {
    if (-not $LicenseServer) { throw '-Connect 에는 -LicenseServer 가 필요합니다.' }
    if (-not $tool) { throw 'ToscaLicenseConfiguration.exe 를 찾을 수 없습니다.' }
    if ($PSCmdlet.ShouldProcess("$($LicenseServer):$Port", 'connect-on-premise')) {
        & $tool connect-on-premise -a $LicenseServer -o $Port
        Write-Host "종료 코드: $LASTEXITCODE"
    }
}

if ($ReturnAll) {
    if (-not $tool) { throw 'ToscaLicenseConfiguration.exe 를 찾을 수 없습니다.' }
    Write-Warning '이 머신의 모든 라이선스를 반환합니다. 실행 중인 Tosca 작업이 있으면 중단될 수 있습니다. Support Hub 반영은 최대 3시간 걸릴 수 있습니다.'
    if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'return-all-licenses')) {
        & $tool return-all-licenses
        Write-Host "종료 코드: $LASTEXITCODE"
    }
}

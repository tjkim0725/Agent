<#
.SYNOPSIS
    Tosca Server를 무인 설치합니다 (HTTP 또는 HTTPS).

.DESCRIPTION
    공식 무인 설치 구문:
      HTTPS: "<Tosca Server>.exe" /s THUMBPRINT="<tp>" LANDINGPAGE_PORT=443 HOSTNAME="<fqdn>" STORENAME="<store>" /qn
      HTTP : "<Tosca Server>.exe" /s USE_HTTPS=0 LANDINGPAGE_PORT=80 /qn
    HTTPS 모드는 설치 전에 Test-ToscaServerCertificate.ps1 로 인증서를 검증합니다.
    인자 이름은 버전마다 달라질 수 있으므로 대상 버전의 "Install Tosca Server in unattended mode" 문서를 확인하세요.

.EXAMPLE
    .\Install-ToscaServer.ps1 -Installer '.\Tricentis Tosca Server 2025.1.0.exe' -Protocol Https -Thumbprint 1A2B... -HostName tosca.corp.local
.EXAMPLE
    .\Install-ToscaServer.ps1 -Installer '.\Tricentis Tosca Server 2025.1.0.exe' -Protocol Http -Port 80 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)]
    [string]$Installer,

    [ValidateSet('Https', 'Http')]
    [string]$Protocol = 'Https',

    [int]$Port,

    [string]$Thumbprint,

    [string]$HostName,

    [string]$StoreName = 'My',

    [string]$DataDir,

    [string]$InstallDir,

    [ValidateSet('0', '1')]
    [string]$Diagnostics,

    [string]$ExtraArguments,

    [switch]$SkipCertificateCheck
)

$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $Installer)) { throw "설치 파일을 찾을 수 없습니다: $Installer" }
if (-not $Port) { if ($Protocol -eq 'Https') { $Port = 443 } else { $Port = 80 } }
if (-not $HostName) {
    try { $HostName = [System.Net.Dns]::GetHostEntry($env:COMPUTERNAME).HostName } catch { $HostName = $env:COMPUTERNAME }
    Write-Host "HostName 미지정 → '$HostName' 사용 (인증서 SAN과 일치해야 합니다)"
}

$argList = New-Object System.Collections.Generic.List[string]
$argList.Add('/s')

if ($Protocol -eq 'Https') {
    if (-not $Thumbprint) { throw 'HTTPS 설치에는 -Thumbprint 가 필요합니다 (설치 중 입력 필수).' }
    $Thumbprint = ($Thumbprint -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    if (-not $SkipCertificateCheck) {
        $checker = Join-Path $PSScriptRoot 'Test-ToscaServerCertificate.ps1'
        if (Test-Path $checker) {
            & $checker -Thumbprint $Thumbprint -StoreName $StoreName -HostName $HostName
            if ($LASTEXITCODE -ne 0) { throw '인증서 검증 실패 — 문제를 해결하거나 -SkipCertificateCheck 로 건너뛰세요.' }
        }
    }
    $argList.Add("THUMBPRINT=`"$Thumbprint`"")
    $argList.Add("HOSTNAME=`"$HostName`"")
    $argList.Add("STORENAME=`"$StoreName`"")
} else {
    Write-Warning 'HTTP는 토큰이 평문으로 전송됩니다. PoC/격리망에만 사용하세요.'
    $argList.Add('USE_HTTPS=0')
}
$argList.Add("LANDINGPAGE_PORT=$Port")
if ($DataDir) { $argList.Add("DATADIR=`"$DataDir`"") }
if ($InstallDir) { $argList.Add("INSTALLDIR=`"$InstallDir`"") }
if ($Diagnostics) { $argList.Add("DIAGNOSTICS=$Diagnostics") }
if ($ExtraArguments) { $argList.Add($ExtraArguments) }
$argList.Add('/qn')
$argumentString = $argList -join ' '

# 포트 사전 확인
$busy = $null
if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
    $busy = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue
}
if ($busy) {
    $names = ($busy | ForEach-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } | Sort-Object -Unique) -join ', '
    Write-Warning "포트 $Port 를 이미 사용 중: $names — 충돌 시 Gateway가 시작되지 않습니다."
}

Write-Host "설치 명령: `"$Installer`" $argumentString"
if ($PSCmdlet.ShouldProcess($Installer, 'Tosca Server 무인 설치')) {
    $started = Get-Date
    $process = Start-Process -FilePath $Installer -ArgumentList $argumentString -Wait -PassThru
    $code = $process.ExitCode
    Write-Host ("종료 코드: {0}, 소요 {1:N0}초" -f $code, ((Get-Date) - $started).TotalSeconds)
    if ($code -notin 0, 3010, 1641) {
        Write-Warning '설치 실패 — %TEMP% 설치 로그와 knowledge/14-troubleshooting.md(INS-*)를 확인하세요.'
        exit $code
    }
    if ($code -ne 0) { Write-Warning '재부팅이 필요합니다.' }

    $scheme = $Protocol.ToLowerInvariant()
    $portSuffix = ''
    if (($scheme -eq 'https' -and $Port -ne 443) -or ($scheme -eq 'http' -and $Port -ne 80)) { $portSuffix = ":$Port" }
    $landing = "{0}://{1}{2}/" -f $scheme, $HostName, $portSuffix
    Write-Host ''
    Write-Host '다음 단계:'
    Write-Host "  1) Landing Page 접속: $landing"
    Write-Host '  2) 기본 Admin은 자기 비밀번호를 재설정할 수 없으므로 즉시 대체 관리자 계정 생성 (TUA)'
    Write-Host "  3) 상태 점검: .\Get-ToscaServerHealth.ps1 -GatewayUrl $landing"
    Write-Host '  4) 설정 백업: .\Backup-ToscaServer.ps1'
}

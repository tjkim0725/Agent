<#
.SYNOPSIS
    Tosca Commander(클라이언트)를 무인 설치하고 종료 코드를 해석합니다.

.DESCRIPTION
    공식 무인 설치 구문 `"<설치파일>.exe" /s <arguments> /qn` 을 PowerShell Start-Process로 실행합니다.
    - ADDLOCAL을 지정하지 않으면 모든 기능이 설치됩니다 (공식 동작).
    - 선택적으로 설치 후 On-premise License Server에 연결합니다.

.PARAMETER Installer
    설치 파일 경로 (예: ".\Tricentis Tosca 2026.1.0 LTS.exe")

.PARAMETER Features
    ADDLOCAL 기능 목록. 2026.1 기준 이름: ToscaCommander, DexAgent, TricentisTBox,
    ToscaBIDataTesting, Tosca_VisionAIEngine, ToscaCopilot. 생략하면 전체 설치.

.PARAMETER NoOptionalFeatures
    선택 기능을 하나도 설치하지 않음 (ADDLOCAL= 빈 값)

.PARAMETER InstallDir
    INSTALLDIR

.PARAMETER ProjectsDir
    TOSCA_PROJECTS

.PARAMETER Diagnostics
    DIAGNOSTICS 값 (0 또는 1). 생략 시 설치 프로그램 기본값.

.PARAMETER ExtraArguments
    추가 인자 (예: 'EXAMPLE_WORKSPACES=1 CHROME_INSTALL=1')

.PARAMETER LicenseServer
    지정하면 설치 후 ToscaLicenseConfiguration.exe connect-on-premise 실행

.PARAMETER LicensePort
    License Server 포트 (기본 7070)

.EXAMPLE
    .\Install-ToscaCommander.ps1 -Installer '.\Tricentis Tosca 2026.1.0 LTS.exe' -Features ToscaCommander,TricentisTBox -ProjectsDir 'D:\Tosca_Projects'
.EXAMPLE
    # 실행 전용 머신 + 라이선스 서버 연결
    .\Install-ToscaCommander.ps1 -Installer '.\Tricentis Tosca 2026.1.0 LTS.exe' -Features TricentisTBox,DexAgent -LicenseServer licsrv.corp.local
.EXAMPLE
    # 실행하지 않고 명령만 확인
    .\Install-ToscaCommander.ps1 -Installer '.\Tricentis Tosca 2026.1.0 LTS.exe' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)]
    [string]$Installer,

    [string[]]$Features,

    [switch]$NoOptionalFeatures,

    [string]$InstallDir,

    [string]$ProjectsDir,

    [ValidateSet('0', '1')]
    [string]$Diagnostics,

    [string]$ExtraArguments,

    [string]$LicenseServer,

    [int]$LicensePort = 7070
)

$ErrorActionPreference = 'Stop'

function Get-InstalledToscaProduct {
    # 설치 제품 목록(정보용). Get-ItemProperty ...\Uninstall\* 는 값이 깨진 항목이 하나만 있어도
    # Windows PowerShell 5.1에서 종료 오류를 낼 수 있으므로 키별로 읽고 읽지 못한 키는 건너뜁니다.
    $roots = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
             'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    foreach ($root in $roots) {
        $keys = @()
        try { if (Test-Path -LiteralPath $root) { $keys = @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue) } } catch { $keys = @() }
        foreach ($key in $keys) {
            try {
                $name = [string]$key.GetValue('DisplayName')
                if ($name -match 'Tosca|Tricentis') {
                    [pscustomobject]@{
                        DisplayName     = $name
                        DisplayVersion  = [string]$key.GetValue('DisplayVersion')
                        InstallDate     = [string]$key.GetValue('InstallDate')
                        InstallLocation = [string]$key.GetValue('InstallLocation')
                    }
                }
            } catch { Write-Verbose "레지스트리 키를 읽지 못했습니다: $($key.Name)" }
        }
    }
}

if (-not (Test-Path -LiteralPath $Installer)) {
    throw "설치 파일을 찾을 수 없습니다: $Installer"
}
$knownFeatures = 'ToscaCommander', 'DexAgent', 'TricentisTBox', 'ToscaBIDataTesting', 'Tosca_VisionAIEngine', 'ToscaCopilot'
foreach ($f in $Features) {
    if ($knownFeatures -notcontains $f) {
        Write-Warning "알 수 없는 기능 이름 '$f' — 2026.1 기준 이름: $($knownFeatures -join ', '). 다른 버전이면 해당 버전 문서를 확인하세요."
    }
}
if ($Features -and $NoOptionalFeatures) {
    throw '-Features 와 -NoOptionalFeatures 는 함께 사용할 수 없습니다.'
}

# ── 인자 구성 ─────────────────────────────────────────────────────────────────────────
$argList = New-Object System.Collections.Generic.List[string]
$argList.Add('/s')
if ($InstallDir) { $argList.Add("INSTALLDIR=`"$InstallDir`"") }
if ($ProjectsDir) { $argList.Add("TOSCA_PROJECTS=`"$ProjectsDir`"") }
if ($Diagnostics) { $argList.Add("DIAGNOSTICS=$Diagnostics") }
if ($Features) { $argList.Add('ADDLOCAL=' + ($Features -join ',')) }
elseif ($NoOptionalFeatures) { $argList.Add('ADDLOCAL=') }
if ($ExtraArguments) { $argList.Add($ExtraArguments) }
$argList.Add('/qn')
$argumentString = $argList -join ' '

Write-Host "설치 명령: `"$Installer`" $argumentString"

$exitMeaning = @{
    0    = '성공'
    1641 = '성공 — 설치 프로그램이 재부팅을 시작했습니다'
    3010 = '성공 — 재부팅이 필요합니다'
    1602 = '사용자가 취소했습니다'
    1603 = '치명적 오류 — %TEMP%의 설치 로그를 확인하세요 (권한, 보류 중인 재부팅, 디스크, 백신 차단)'
    1618 = '다른 설치가 진행 중입니다 — 완료 후 다시 실행하세요'
    1638 = '같은/다른 버전이 이미 설치되어 있습니다 — 업그레이드/제거 후 재시도'
}

if ($PSCmdlet.ShouldProcess($Installer, "무인 설치 실행 ($argumentString)")) {
    $started = Get-Date
    $process = Start-Process -FilePath $Installer -ArgumentList $argumentString -Wait -PassThru
    $code = $process.ExitCode
    $meaning = $exitMeaning[[int]$code]
    if (-not $meaning) { $meaning = '알 수 없는 코드 — 설치 로그 확인' }
    Write-Host ("종료 코드: {0} ({1}), 소요: {2:N0}초" -f $code, $meaning, ((Get-Date) - $started).TotalSeconds)

    if ($code -notin 0, 3010, 1641) {
        $recentLogs = Get-ChildItem -Path $env:TEMP -Filter '*.log' -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -gt $started } | Sort-Object LastWriteTime -Descending | Select-Object -First 5
        if ($recentLogs) {
            Write-Host '최근 생성된 설치 로그:'
            $recentLogs | ForEach-Object { Write-Host "  $($_.FullName)" }
        }
        exit $code
    }

    # ── 설치 확인 ──────────────────────────────────────────────────────────────────────
    $installed = Get-InstalledToscaProduct | Select-Object DisplayName, DisplayVersion, InstallLocation
    $installed | Format-Table -AutoSize | Out-String -Width 220 | Write-Host

    # ── 라이선스 연결 (선택) ─────────────────────────────────────────────────────────────
    if ($LicenseServer) {
        $licHome = [Environment]::GetEnvironmentVariable('TRICENTIS_LICENSING_HOME', 'Machine')
        if (-not $licHome) { $licHome = $env:TRICENTIS_LICENSING_HOME }
        $licExe = $null
        if ($licHome) { $licExe = Join-Path $licHome 'ToscaLicenseConfiguration.exe' }
        if ($licExe -and (Test-Path $licExe)) {
            if ($PSCmdlet.ShouldProcess($LicenseServer, "License Server 연결 (포트 $LicensePort)")) {
                & $licExe connect-on-premise -a $LicenseServer -o $LicensePort
                Write-Host "라이선스 연결 종료 코드: $LASTEXITCODE"
            }
        } else {
            Write-Warning 'ToscaLicenseConfiguration.exe 를 찾지 못했습니다 (TRICENTIS_LICENSING_HOME). 재부팅 후 다시 시도하거나 GUI(Tosca License Configuration)를 사용하세요.'
        }
    }

    if ($code -in 3010, 1641) {
        Write-Warning '재부팅 후 사용하세요.'
    }
    exit 0
}

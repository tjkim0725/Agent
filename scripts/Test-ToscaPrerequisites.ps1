<#
.SYNOPSIS
    Tosca 설치 전 사전 요구사항을 점검합니다 (Commander / Tosca Server / License Server / DEX Agent).

.DESCRIPTION
    OS, 관리자 권한, 메모리, 디스크, .NET Framework 4.8, 버전별 .NET(ASP.NET Core) 런타임,
    보류 중인 재부팅, (Server 역할) 포트 사용 여부를 확인하고 PASS / WARN / FAIL로 보고합니다.
    시스템을 변경하지 않는 읽기 전용 스크립트입니다.

.PARAMETER Role
    Commander | Server | LicenseServer | DexAgent

.PARAMETER TargetVersion
    설치할 Tosca 버전 (예: 2023.2, 2024.1, 2024.2, 2025.1, 2026.1)

.PARAMETER GatewayPort
    Server 역할에서 사용할 Gateway 포트 (기본 443)

.PARAMETER Json
    결과를 JSON으로 출력

.EXAMPLE
    .\Test-ToscaPrerequisites.ps1 -Role Server -TargetVersion 2025.1
.EXAMPLE
    .\Test-ToscaPrerequisites.ps1 -Role Commander -TargetVersion 2026.1 -Json
#>
[CmdletBinding()]
param(
    [ValidateSet('Commander', 'Server', 'LicenseServer', 'DexAgent')]
    [string]$Role = 'Commander',

    [ValidatePattern('^\d{2}(\d{2})?\.\d$')]
    [string]$TargetVersion = '2026.1',

    [int]$GatewayPort = 443,

    [switch]$Json
)

$ErrorActionPreference = 'Stop'
$results = New-Object System.Collections.Generic.List[object]

function Add-Result([string]$Check, [string]$Status, [string]$Detail) {
    $results.Add([pscustomobject]@{ Check = $Check; Status = $Status; Detail = $Detail })
}

# ── 버전별 요구 .NET 메이저 버전 (knowledge/02-versions.md 기준) ─────────────────────────
$versionKey = $TargetVersion
if ($versionKey -match '^\d{2}\.\d$') { $versionKey = '20' + $versionKey }   # 25.1 -> 2025.1
$dotnetMajorByVersion = @{
    '2023.1' = 6; '2023.2' = 6
    '2024.1' = 8; '2024.2' = 8
    '2025.1' = 8
    '2026.1' = 10
}
$requiredDotNet = $dotnetMajorByVersion[$versionKey]

# ── OS ────────────────────────────────────────────────────────────────────────────────
try {
    $os = Get-CimInstance Win32_OperatingSystem
    $isServerOs = $os.ProductType -ne 1
    Add-Result 'OS' 'INFO' ("{0} (build {1})" -f $os.Caption, $os.BuildNumber)
    if ($Role -eq 'Server' -and -not $isServerOs) {
        Add-Result 'OS 유형' 'WARN' 'Tosca Server는 Windows Server 사용을 권장합니다. 지원 OS는 버전별 시스템 요구사항을 확인하세요.'
    }
} catch {
    Add-Result 'OS' 'WARN' "OS 정보를 읽지 못했습니다: $($_.Exception.Message)"
}

# ── 관리자 권한 ──────────────────────────────────────────────────────────────────────────
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Add-Result '관리자 권한' 'PASS' '관리자 권한으로 실행 중'
} else {
    Add-Result '관리자 권한' 'FAIL' '설치에는 로컬 관리자 권한이 필요합니다. 관리자 PowerShell로 다시 실행하세요.'
}

# ── 메모리 ───────────────────────────────────────────────────────────────────────────────
try {
    $ramGb = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
    $minRam = 8; $recRam = 16
    if ($Role -eq 'Server') { $minRam = 16 }
    if ($ramGb -lt $minRam) {
        Add-Result 'RAM' 'FAIL' "$ramGb GB (최소 $minRam GB 필요)"
    } elseif ($ramGb -lt $recRam) {
        Add-Result 'RAM' 'WARN' "$ramGb GB (권장 $recRam GB)"
    } else {
        Add-Result 'RAM' 'PASS' "$ramGb GB"
    }
} catch {
    Add-Result 'RAM' 'WARN' "메모리 정보를 읽지 못했습니다: $($_.Exception.Message)"
}

# ── 디스크 ───────────────────────────────────────────────────────────────────────────────
try {
    $sysDrive = $env:SystemDrive.TrimEnd(':')
    $freeGb = [math]::Round((Get-PSDrive -Name $sysDrive).Free / 1GB, 1)
    if ($freeGb -lt 50) {
        Add-Result "디스크($($env:SystemDrive))" 'FAIL' "여유 $freeGb GB — 설치·로그·DB 추출용 공간 부족"
    } elseif ($freeGb -lt 200) {
        Add-Result "디스크($($env:SystemDrive))" 'WARN' "여유 $freeGb GB (문서 권장 200 GB, 데이터 드라이브 분리 시 해당 드라이브 확인)"
    } else {
        Add-Result "디스크($($env:SystemDrive))" 'PASS' "여유 $freeGb GB"
    }
} catch {
    Add-Result '디스크' 'WARN' "디스크 정보를 읽지 못했습니다: $($_.Exception.Message)"
}

# ── .NET Framework 4.8 ──────────────────────────────────────────────────────────────────
try {
    $ndp = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction Stop
    if ($ndp.Release -ge 528040) {
        Add-Result '.NET Framework 4.8' 'PASS' "Release $($ndp.Release)"
    } else {
        Add-Result '.NET Framework 4.8' 'WARN' "Release $($ndp.Release) — 4.8 미만. 설치 중 업그레이드/재부팅이 발생할 수 있습니다."
    }
} catch {
    Add-Result '.NET Framework 4.8' 'WARN' '.NET Framework 4.x 레지스트리를 찾지 못했습니다.'
}

# ── .NET (ASP.NET Core / Desktop) 런타임 ─────────────────────────────────────────────────
function Get-SharedFxVersions([string]$Framework) {
    $paths = @(
        "HKLM:\SOFTWARE\dotnet\Setup\InstalledVersions\x64\sharedfx\$Framework",
        "HKLM:\SOFTWARE\WOW6432Node\dotnet\Setup\InstalledVersions\x64\sharedfx\$Framework"
    )
    $versions = @()
    foreach ($p in $paths) {
        if (Test-Path $p) {
            $versions += (Get-Item $p).Property
        }
    }
    if (-not $versions -and (Get-Command dotnet -ErrorAction SilentlyContinue)) {
        $versions = & dotnet --list-runtimes 2>$null |
            Where-Object { $_ -like "$Framework *" } |
            ForEach-Object { ($_ -split ' ')[1] }
    }
    return @($versions | Sort-Object -Unique)
}

if ($requiredDotNet) {
    $aspnet = Get-SharedFxVersions 'Microsoft.AspNetCore.App'
    $desktop = Get-SharedFxVersions 'Microsoft.WindowsDesktop.App'
    $hasAsp = @($aspnet | Where-Object { $_ -like "$requiredDotNet.*" }).Count -gt 0
    $hasDesk = @($desktop | Where-Object { $_ -like "$requiredDotNet.*" }).Count -gt 0

    if ($Role -eq 'Server') {
        if ($hasAsp) {
            Add-Result ".NET $requiredDotNet Hosting Bundle" 'PASS' ("ASP.NET Core 런타임: " + ($aspnet -join ', '))
        } else {
            Add-Result ".NET $requiredDotNet Hosting Bundle" 'WARN' "Tosca $TargetVersion 서버에는 .NET $requiredDotNet Hosting Bundle이 필요합니다. 재부팅 통제를 위해 사전 설치를 권장합니다."
        }
    } else {
        if ($hasDesk) {
            Add-Result ".NET $requiredDotNet Desktop Runtime" 'PASS' ("Desktop 런타임: " + ($desktop -join ', '))
        } else {
            Add-Result ".NET $requiredDotNet Desktop Runtime" 'WARN' "설치 프로그램이 포함 패키지를 설치하지만, 폐쇄망이면 .NET $requiredDotNet 런타임을 미리 준비하세요."
        }
    }
} else {
    Add-Result '.NET 요구 버전' 'INFO' "버전 $TargetVersion 의 .NET 요구사항이 매핑되어 있지 않습니다. 해당 버전 시스템 요구사항 문서를 확인하세요."
}

# ── 보류 중인 재부팅 ──────────────────────────────────────────────────────────────────────
$pending = $false
$rebootKeys = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
)
foreach ($k in $rebootKeys) { if (Test-Path $k) { $pending = $true } }
try {
    $pfro = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction Stop).PendingFileRenameOperations
    if ($pfro) { $pending = $true }
} catch { }
if ($pending) {
    Add-Result '보류 중인 재부팅' 'WARN' '재부팅 대기 상태입니다. 설치 전에 재부팅하세요 (MSI 1603/1618 예방).'
} else {
    Add-Result '보류 중인 재부팅' 'PASS' '없음'
}

# ── 다른 설치 진행 여부 ───────────────────────────────────────────────────────────────────
if (Get-Process -Name msiexec -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -ne 0 -or $_.StartTime -gt (Get-Date).AddMinutes(-60) }) {
    Add-Result 'Windows Installer' 'WARN' 'msiexec가 실행 중입니다. 다른 설치가 진행 중이면 1618 오류가 납니다.'
}

# ── 포트 (Server / LicenseServer) ─────────────────────────────────────────────────────────
function Test-PortFree([int]$Port, [string]$Name, [string]$FailStatus) {
    $listen = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue
    if ($listen) {
        $procNames = ($listen | ForEach-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } | Sort-Object -Unique) -join ', '
        Add-Result "포트 $Port ($Name)" $FailStatus "이미 사용 중: $procNames — Tosca/Tricentis 프로세스가 아니면 충돌입니다."
    } else {
        Add-Result "포트 $Port ($Name)" 'PASS' '사용 가능'
    }
}

if ($Role -eq 'Server') {
    Test-PortFree $GatewayPort 'Gateway' 'FAIL'
    foreach ($p in 5000, 5003, 5009) { Test-PortFree $p 'Tosca Server 서비스(버전별 기본값)' 'WARN' }
    foreach ($p in 8300, 8301, 8302, 8500, 8600) { Test-PortFree $p 'Service Discovery/Consul 기본값' 'WARN' }
    try {
        $iis = Get-Service W3SVC -ErrorAction Stop
        if ($iis.Status -eq 'Running') {
            Add-Result 'IIS (W3SVC)' 'WARN' 'IIS가 실행 중입니다. Default Web Site의 80/443 바인딩이 Gateway 포트와 충돌하지 않는지 확인하세요.'
        }
    } catch { }
}
if ($Role -eq 'LicenseServer') {
    Test-PortFree 7070 'Tricentis License Server' 'FAIL'
}

# ── 출력 ──────────────────────────────────────────────────────────────────────────────
$overall = 'PASS'
if ($results.Status -contains 'WARN') { $overall = 'WARN' }
if ($results.Status -contains 'FAIL') { $overall = 'FAIL' }

if ($Json) {
    [pscustomobject]@{
        role          = $Role
        targetVersion = $TargetVersion
        overall       = $overall
        checks        = $results
    } | ConvertTo-Json -Depth 4
} else {
    $results | Format-Table -AutoSize -Wrap | Out-String -Width 220 | Write-Host
    Write-Host ("종합 결과: {0}  (역할: {1}, 대상 버전: {2})" -f $overall, $Role, $TargetVersion)
    if ($overall -ne 'PASS') {
        Write-Host '조치 가이드: knowledge/02-versions.md, knowledge/04-install-server.md, knowledge/06-ports-firewall.md'
    }
}
if ($overall -eq 'FAIL') { exit 1 } else { exit 0 }

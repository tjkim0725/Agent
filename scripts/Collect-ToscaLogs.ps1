<#
.SYNOPSIS
    Tosca 지원 티켓/장애 분석용 로그와 환경 정보를 ZIP으로 수집합니다. 설정 파일의 비밀값은 마스킹합니다.

.DESCRIPTION
    수집 항목:
      - %ProgramData%\TRICENTIS 아래 최근 N일 로그
      - %AppData%\TRICENTIS 아래 최근 N일 로그(현재 사용자, 클라이언트 머신)
      - (선택) Tosca Server 서비스 appsettings*.json — password/secret/token/key/connectionString 값 마스킹
      - 시스템 정보, 설치된 Tosca 제품/버전, Tosca 관련 서비스 상태, 리슨 포트
      - Application/System 이벤트 로그 중 Tosca/Tricentis/.NET/ASP.NET 관련 오류

.EXAMPLE
    .\Collect-ToscaLogs.ps1 -Days 3
.EXAMPLE
    .\Collect-ToscaLogs.ps1 -Days 1 -IncludeConfig -OutputDir D:\support
#>
[CmdletBinding()]
param(
    [int]$Days = 3,
    [string]$OutputDir = (Join-Path $env:USERPROFILE 'Desktop'),
    [switch]$IncludeConfig,
    [string]$ServerInstallDir = (Join-Path ${env:ProgramFiles(x86)} 'TRICENTIS\Tosca Server'),
    [long]$MaxFileMB = 100
)

$ErrorActionPreference = 'Continue'
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$work = Join-Path $env:TEMP "ToscaLogs_$($env:COMPUTERNAME)_$stamp"
New-Item -ItemType Directory -Path $work -Force | Out-Null
$since = (Get-Date).AddDays(-$Days)

function Copy-RecentFiles([string]$Root, [string]$DestName) {
    if (-not (Test-Path $Root)) { return 0 }
    $n = 0
    Get-ChildItem -Path $Root -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -ge $since -and $_.Extension -in '.log', '.txt', '.xml', '.json' -and $_.Length -lt ($MaxFileMB * 1MB) -and $_.Name -notmatch 'appsettings' } |
        ForEach-Object {
            $rel = $_.FullName.Substring($Root.Length).TrimStart('\')
            $dest = Join-Path (Join-Path $work $DestName) $rel
            New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
            Copy-Item -LiteralPath $_.FullName -Destination $dest -ErrorAction SilentlyContinue
            $n++
        }
    return $n
}

Write-Host "수집 기간: 최근 $Days 일 ($($since.ToString('yyyy-MM-dd HH:mm')) 이후)"
$c1 = Copy-RecentFiles (Join-Path $env:ProgramData 'TRICENTIS') 'ProgramData_TRICENTIS'
$c2 = Copy-RecentFiles (Join-Path $env:APPDATA 'TRICENTIS') 'AppData_TRICENTIS'
$c3 = Copy-RecentFiles (Join-Path $env:LOCALAPPDATA 'TRICENTIS') 'LocalAppData_TRICENTIS'
Write-Host "로그 파일: ProgramData $c1, AppData $c2, LocalAppData $c3"

# ── 설정 파일 (마스킹) ────────────────────────────────────────────────────────────────
if ($IncludeConfig -and (Test-Path $ServerInstallDir)) {
    $cfgDir = Join-Path $work 'config_masked'
    New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
    $secretPattern = '(?i)("[^"]*(password|pwd|secret|token|apikey|api_key|clientsecret|connectionstring|privatekey|key)[^"]*"\s*:\s*)"[^"]*"'
    Get-ChildItem -Path $ServerInstallDir -Recurse -Filter 'appsettings*.json' -ErrorAction SilentlyContinue | ForEach-Object {
        $rel = $_.FullName.Substring($ServerInstallDir.Length).TrimStart('\') -replace '\\', '__'
        $content = Get-Content -LiteralPath $_.FullName -Raw
        $masked = [regex]::Replace($content, $secretPattern, '$1"***MASKED***"')
        Set-Content -Path (Join-Path $cfgDir $rel) -Value $masked -Encoding UTF8
    }
    Write-Host '설정 파일을 마스킹하여 포함했습니다 (제출 전 내용을 한 번 더 검토하세요).'
}

# ── 환경 정보 ─────────────────────────────────────────────────────────────────────────
$info = Join-Path $work 'environment.txt'
& {
    "=== 수집 시각: $(Get-Date -Format s) / 컴퓨터: $env:COMPUTERNAME ==="
    "`n=== OS ==="
    Get-CimInstance Win32_OperatingSystem | Select-Object Caption, Version, BuildNumber, OSArchitecture, LastBootUpTime | Format-List | Out-String
    "=== 하드웨어 ==="
    Get-CimInstance Win32_ComputerSystem | Select-Object Manufacturer, Model, NumberOfLogicalProcessors, @{n = 'RAM_GB'; e = { [math]::Round($_.TotalPhysicalMemory / 1GB, 1) } } | Format-List | Out-String
    "=== 설치된 Tosca/Tricentis 제품 ==="
    Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match 'Tosca|Tricentis' } | Select-Object DisplayName, DisplayVersion, InstallDate, InstallLocation | Format-Table -AutoSize | Out-String -Width 300
    "=== .NET 런타임 ==="
    if (Get-Command dotnet -ErrorAction SilentlyContinue) { (& dotnet --list-runtimes 2>$null) -join "`n" } else { 'dotnet CLI 없음' }
    "`n=== Tosca/Tricentis 서비스 ==="
    Get-CimInstance Win32_Service | Where-Object { $_.DisplayName -match 'Tricentis|Tosca' } | Select-Object DisplayName, Name, State, StartMode, StartName | Format-Table -AutoSize | Out-String -Width 300
    "=== 리슨 포트 (Tosca 관련 프로세스) ==="
    Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | ForEach-Object {
        $p = Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue
        if ($p -and ($p.ProcessName -match 'Tricentis|Tosca|consul|Gateway|License|dotnet')) {
            '{0,-6} {1,-20} {2}' -f $_.LocalPort, $_.LocalAddress, $p.ProcessName
        }
    } | Sort-Object -Unique
    "`n=== 환경 변수 ==="
    'COMMANDER_HOME', 'TRICENTIS_PROJECTS', 'TRICENTIS_LICENSING_HOME' | ForEach-Object { "$_ = $([Environment]::GetEnvironmentVariable($_, 'Machine'))" }
    "`n=== 프록시 ==="
    (netsh winhttp show proxy) -join "`n"
} | Out-File -FilePath $info -Encoding UTF8 -Width 300

# ── 이벤트 로그 ───────────────────────────────────────────────────────────────────────
try {
    $events = Get-WinEvent -FilterHashtable @{ LogName = 'Application', 'System'; Level = 1, 2, 3; StartTime = $since } -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -match 'Tricentis|Tosca|\.NET Runtime|ASP\.NET|Application Error|MsiInstaller|Service Control Manager' -or $_.Message -match 'Tricentis|Tosca' } |
        Select-Object TimeCreated, LogName, ProviderName, Id, LevelDisplayName, @{n = 'Message'; e = { ($_.Message -split "`n")[0..5] -join ' ' } }
    $events | Export-Csv -Path (Join-Path $work 'eventlog.csv') -NoTypeInformation -Encoding UTF8
    Write-Host "이벤트 로그 항목: $(@($events).Count)"
} catch {
    Write-Warning "이벤트 로그 수집 실패: $($_.Exception.Message)"
}

# ── 압축 ──────────────────────────────────────────────────────────────────────────────
if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
$zip = Join-Path $OutputDir "ToscaLogs_$($env:COMPUTERNAME)_$stamp.zip"
Compress-Archive -Path (Join-Path $work '*') -DestinationPath $zip -Force
Remove-Item -Path $work -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "완료: $zip"
Write-Host '제출 전: 고객 데이터/개인정보 포함 여부를 확인하세요. 비밀값은 자동 마스킹되지만 로그 본문은 마스킹되지 않습니다.'

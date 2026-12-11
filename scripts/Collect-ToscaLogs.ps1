<#
.SYNOPSIS
    Tosca 지원 티켓/장애 분석용 로그와 환경 정보를 ZIP으로 수집합니다. 설정 파일의 비밀값은 마스킹합니다.

.DESCRIPTION
    수집 항목:
      - %ProgramData%\TRICENTIS 아래 최근 N일 로그
      - %AppData%\TRICENTIS 아래 최근 N일 로그(현재 사용자, 클라이언트 머신)
      - (선택) Tosca Server 서비스 appsettings*.json — JSON을 파싱해 마스킹:
          ConnectionStrings 아래의 모든 값, 이름에 password/pwd/secret/token/key/credential/connectionstring이 들어간 키의 값(하위 객체 전체),
          "Password=..."/"Pwd=..."가 들어간 문자열 값. 파싱할 수 없는 설정 파일은 포함하지 않고 _excluded.txt에 이름만 남깁니다.
      - 수집한 다른 .json 파일도 같은 방식으로 마스킹하고, 로그 본문의 "Password=..." 형태는 최선 노력으로 가립니다.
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
    [string]$OutputDir,
    [switch]$IncludeConfig,
    [string]$ServerInstallDir,
    [long]$MaxFileMB = 100
)

$ErrorActionPreference = 'Continue'
if (-not $OutputDir) { $OutputDir = Join-Path ([string]$env:USERPROFILE) 'Desktop' }
if (-not $ServerInstallDir) { $ServerInstallDir = Join-Path ([string]${env:ProgramFiles(x86)}) 'TRICENTIS\Tosca Server' }
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$work = Join-Path $env:TEMP "ToscaLogs_$($env:COMPUTERNAME)_$stamp"
New-Item -ItemType Directory -Path $work -Force | Out-Null
$since = (Get-Date).AddDays(-$Days)

$script:MaskText = '***MASKED***'
$script:SecretKeyPattern = '(?i)(password|passwd|pwd|secret|token|apikey|api_key|key|credential|connectionstring)'
$script:InlineSecretPattern = '(?i)(password|pwd)\s*='

# JSON 값 마스킹: 비밀 키 아래(하위 객체·배열 포함)는 전부, 그 밖에는 "Password=" 가 들어간 문자열만 가립니다.
function Protect-ConfigValue($Value, [bool]$MaskAll) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [string]) {
        if ($MaskAll -or $Value -match $script:InlineSecretPattern) { return $script:MaskText }
        return $Value
    }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        foreach ($p in @($Value.PSObject.Properties)) {
            $childMask = $MaskAll -or ($p.Name -match $script:SecretKeyPattern)
            $p.Value = Protect-ConfigValue $p.Value $childMask
        }
        return $Value
    }
    if ($Value -is [System.Collections.IList]) {
        $items = New-Object System.Collections.ArrayList
        foreach ($item in $Value) { [void]$items.Add((Protect-ConfigValue $item $MaskAll)) }
        return , $items.ToArray()
    }
    if ($MaskAll) { return $script:MaskText }
    return $Value
}

# 파싱에 성공하면 마스킹한 JSON 텍스트를, 실패하면 $null을 반환합니다.
function Get-MaskedJson([string]$Path) {
    try {
        $obj = [IO.File]::ReadAllText($Path) | ConvertFrom-Json
    } catch {
        return $null
    }
    $masked = Protect-ConfigValue $obj $false
    return (ConvertTo-Json -InputObject $masked -Depth 100)
}

# 로그 본문의 "Password=값" / "Pwd=값" 을 가립니다 (최선 노력).
function Protect-LogText([string]$Text) {
    return [regex]::Replace($Text, '(?i)((?:password|pwd)\s*=\s*)[^;"''\s]+', ('$1' + $script:MaskText))
}

function Copy-RecentFiles([string]$Root, [string]$DestName) {
    if (-not $Root -or -not (Test-Path $Root)) { return 0 }
    $n = 0
    Get-ChildItem -Path $Root -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -ge $since -and $_.Extension -in '.log', '.txt', '.xml', '.json' -and $_.Length -lt ($MaxFileMB * 1MB) -and $_.Name -notmatch 'appsettings' } |
        ForEach-Object {
            $rel = $_.FullName.Substring($Root.TrimEnd('\', '/').Length).TrimStart('\', '/')
            $dest = Join-Path (Join-Path $work $DestName) $rel
            New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
            try {
                $text = $null
                if ($_.Extension -eq '.json') { $text = Get-MaskedJson $_.FullName }
                if ($null -eq $text) { $text = Protect-LogText ([IO.File]::ReadAllText($_.FullName)) }
                [IO.File]::WriteAllText($dest, $text, (New-Object Text.UTF8Encoding($false)))
                $n++
            } catch {
                Write-Warning "복사 실패: $($_.Exception.Message)"
            }
        }
    return $n
}

Write-Host "수집 기간: 최근 $Days 일 ($($since.ToString('yyyy-MM-dd HH:mm')) 이후)"
$c1 = 0; $c2 = 0; $c3 = 0
if ($env:ProgramData) { $c1 = Copy-RecentFiles (Join-Path $env:ProgramData 'TRICENTIS') 'ProgramData_TRICENTIS' }
if ($env:APPDATA) { $c2 = Copy-RecentFiles (Join-Path $env:APPDATA 'TRICENTIS') 'AppData_TRICENTIS' }
if ($env:LOCALAPPDATA) { $c3 = Copy-RecentFiles (Join-Path $env:LOCALAPPDATA 'TRICENTIS') 'LocalAppData_TRICENTIS' }
Write-Host "로그 파일: ProgramData $c1, AppData $c2, LocalAppData $c3"

# ── 설정 파일 (마스킹) ────────────────────────────────────────────────────────────────
if ($IncludeConfig -and (Test-Path $ServerInstallDir)) {
    $cfgDir = Join-Path $work 'config_masked'
    New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
    $excluded = New-Object System.Collections.Generic.List[string]
    $included = 0
    Get-ChildItem -Path $ServerInstallDir -Recurse -Filter 'appsettings*.json' -ErrorAction SilentlyContinue | ForEach-Object {
        $rel = $_.FullName.Substring($ServerInstallDir.TrimEnd('\', '/').Length).TrimStart('\', '/')
        $masked = Get-MaskedJson $_.FullName
        if ($null -eq $masked) {
            # 파싱할 수 없으면 무엇이 들어 있는지 알 수 없으므로 포함하지 않습니다 (주석·후행 쉼표가 있는 파일 등).
            $excluded.Add($rel)
            return
        }
        $flat = $rel -replace '[\\/]', '__'
        [IO.File]::WriteAllText((Join-Path $cfgDir $flat), $masked, (New-Object Text.UTF8Encoding($false)))
        $included++
    }
    if ($excluded.Count -gt 0) {
        $note = @('JSON으로 파싱하지 못해 포함하지 않은 설정 파일 (비밀값 노출 방지):') + @($excluded)
        [IO.File]::WriteAllText((Join-Path $cfgDir '_excluded.txt'), ($note -join "`r`n"), (New-Object Text.UTF8Encoding($false)))
        Write-Warning "설정 파일 $($excluded.Count)개는 파싱할 수 없어 제외했습니다 (config_masked\_excluded.txt)."
    }
    Write-Host "설정 파일 $included 개를 마스킹하여 포함했습니다 (제출 전 내용을 한 번 더 검토하세요)."
}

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

# ── 환경 정보 ─────────────────────────────────────────────────────────────────────────
$info = Join-Path $work 'environment.txt'
& {
    "=== 수집 시각: $(Get-Date -Format s) / 컴퓨터: $env:COMPUTERNAME ==="
    "`n=== OS ==="
    Get-CimInstance Win32_OperatingSystem | Select-Object Caption, Version, BuildNumber, OSArchitecture, LastBootUpTime | Format-List | Out-String
    "=== 하드웨어 ==="
    Get-CimInstance Win32_ComputerSystem | Select-Object Manufacturer, Model, NumberOfLogicalProcessors, @{n = 'RAM_GB'; e = { [math]::Round($_.TotalPhysicalMemory / 1GB, 1) } } | Format-List | Out-String
    "=== 설치된 Tosca/Tricentis 제품 ==="
    Get-InstalledToscaProduct | Format-Table -AutoSize | Out-String -Width 300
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
Write-Host '제출 전: 고객 데이터/개인정보 포함 여부를 확인하세요. 설정과 JSON은 구조적으로 마스킹하지만, 로그 본문은 "Password=" 형태만 최선 노력으로 가립니다.'

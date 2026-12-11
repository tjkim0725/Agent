<#
.SYNOPSIS
    Tosca Server 설정·사용자 저장소·(선택) DATADIR·HTTPS 인증서를 백업합니다.

.DESCRIPTION
    - 모든 서비스의 appsettings*.json (업그레이드 전후 비교용) — 원본 그대로(비밀값 포함) 저장되므로 백업 위치 접근을 통제하세요.
    - Authentication 사용자 저장소: %ProgramData%\TRICENTIS\IdentityManagement\UserStore.db
    - (선택) DATADIR 전체: -IncludeDataDir (일관성을 위해 -StopServices 권장)
    - (선택) HTTPS 인증서 PFX: -CertificateThumbprint (-PfxPassword 또는 대화형 입력)
    - manifest.json(상태 + 파일 목록 + SHA256) 생성
    - 공용 저장소 DB는 DBA의 네이티브 백업을 사용 — 예시 SQL을 출력합니다.

    실패 처리:
    - -StopServices: 서비스를 하나씩 중지하며 성공한 서비스를 즉시 기록하고, 중간에 실패해도 finally에서
      중지했던 서비스를 모두 재시작한 뒤 Running 상태를 확인합니다.
    - 필수 항목(설정 파일, 요청한 DATADIR·인증서) 복사가 실패하면 백업 폴더 이름에 _FAILED를 붙이고
      manifest.json에 status=failed와 원인을 기록한 뒤 종료 코드 1로 끝냅니다.
    - 보존 기간(-KeepDays) 정리는 새 백업이 성공했을 때만 수행합니다. 백업 시각은 폴더 이름에서 읽습니다.

    종료 코드: 0 성공, 1 백업 실패 또는 서비스 재시작 실패 (작업 스케줄러에서 실패로 표시됨)

.EXAMPLE
    .\Backup-ToscaServer.ps1 -Destination D:\ToscaBackup
.EXAMPLE
    # 작업 스케줄러(비대화형): PFX 비밀번호를 미리 준비한 SecureString으로 전달
    $pfx = Import-Clixml D:\secure\pfx-password.xml     # Export-Clixml로 같은 계정에서 저장한 SecureString
    .\Backup-ToscaServer.ps1 -Destination D:\ToscaBackup -IncludeDataDir -StopServices -CertificateThumbprint 1A2B... -PfxPassword $pfx
.EXAMPLE
    # 업그레이드 후 설정 변경 비교
    .\Backup-ToscaServer.ps1 -CompareWith D:\ToscaBackup\ToscaServer_20261201_020000
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$Destination = 'D:\ToscaBackup',
    [string]$ServerInstallDir,
    [string]$DataDir,
    [switch]$IncludeDataDir,
    [switch]$StopServices,
    [string]$CertificateThumbprint,
    [securestring]$PfxPassword,
    [int]$KeepDays = 30,
    [int]$ServiceStartTimeoutSec = 120,
    [string]$CompareWith
)

$ErrorActionPreference = 'Stop'

if (-not $ServerInstallDir) { $ServerInstallDir = Join-Path ([string]${env:ProgramFiles(x86)}) 'TRICENTIS\Tosca Server' }
if (-not $DataDir) { $DataDir = Join-Path ([string]$env:ProgramData) 'TRICENTIS\ToscaServer' }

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

function Get-Sha256([string]$Path) {
    # Get-FileHash 대신 .NET 사용: PowerShell 7에서 시작된 프로세스가 powershell.exe(5.1)를 띄우면 PSModulePath가 섞여
    # Get-FileHash(Microsoft.PowerShell.Utility 모듈 함수)를 찾지 못하는 경우가 있습니다.
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = [System.IO.File]::OpenRead($Path)
    try { return ([System.BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '') }
    finally { $stream.Dispose(); $sha.Dispose() }
}

function Get-RelativePath([string]$Root, [string]$FullName) {
    return $FullName.Substring($Root.TrimEnd('\', '/').Length).TrimStart('\', '/')
}

# ── 비교 모드 ─────────────────────────────────────────────────────────────────────────
if ($CompareWith) {
    $old = Join-Path $CompareWith 'config'
    if (-not (Test-Path $old)) { throw "비교 대상에 config 폴더가 없습니다: $old" }
    $changes = 0
    Get-ChildItem -Path $ServerInstallDir -Recurse -Filter 'appsettings*.json' | ForEach-Object {
        $rel = Get-RelativePath $ServerInstallDir $_.FullName
        $oldFile = Join-Path $old $rel
        if (-not (Test-Path $oldFile)) { Write-Host "[신규] $rel"; $changes++; return }
        $diff = Compare-Object (Get-Content $oldFile) (Get-Content $_.FullName)
        if ($diff) {
            $changes++
            Write-Host "[변경] $rel"
            $diff | ForEach-Object { Write-Host ("   {0} {1}" -f $(if ($_.SideIndicator -eq '=>') { '+ 현재' } else { '- 이전' }), $_.InputObject.Trim()) }
        }
    }
    Write-Host "변경된 설정 파일: $changes 개 (비밀값이 화면에 보일 수 있으니 화면 공유에 주의)"
    return
}

if (-not (Test-Path $ServerInstallDir)) { throw "Tosca Server 설치 폴더를 찾을 수 없습니다: $ServerInstallDir (-ServerInstallDir 지정)" }

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$target = Join-Path $Destination "ToscaServer_$stamp"
if (-not $PSCmdlet.ShouldProcess($target, 'Tosca Server 백업')) { return }
New-Item -ItemType Directory -Path $target -Force | Out-Null

$problems = New-Object System.Collections.Generic.List[string]
$stopped = New-Object System.Collections.Generic.List[string]

function Test-Interactive {
    if (-not [Environment]::UserInteractive) { return $false }
    foreach ($a in [Environment]::GetCommandLineArgs()) { if ($a -match '^-noni') { return $false } }
    return $true
}

try {
    if ($StopServices) {
        $svcs = @(Get-Service | Where-Object { ($_.DisplayName -match 'Tricentis|Tosca') -and $_.Status -eq 'Running' })
        Write-Warning "서비스 $($svcs.Count)개를 중지합니다 (사용자 접속이 끊깁니다)."
        foreach ($svc in $svcs) {
            Stop-Service -Name $svc.Name -Force
            $stopped.Add($svc.Name)   # 중지에 성공한 서비스는 즉시 기록 → 이후 어느 단계에서 실패해도 재시작 대상
        }
    }

    # 1) 설정 파일 (필수)
    $cfgTarget = Join-Path $target 'config'
    $cfgCount = 0
    Get-ChildItem -Path $ServerInstallDir -Recurse -Filter 'appsettings*.json' | ForEach-Object {
        $dest = Join-Path $cfgTarget (Get-RelativePath $ServerInstallDir $_.FullName)
        New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
        Copy-Item -LiteralPath $_.FullName -Destination $dest
        $cfgCount++
    }
    if ($cfgCount -eq 0) { $problems.Add("appsettings*.json을 찾지 못했습니다: $ServerInstallDir") }
    else { Write-Host "설정 파일 백업 ($cfgCount 개): $cfgTarget" }

    # 2) 사용자 저장소
    $userStore = Join-Path ([string]$env:ProgramData) 'TRICENTIS\IdentityManagement\UserStore.db'
    if (Test-Path $userStore) {
        $idTarget = Join-Path $target 'IdentityManagement'
        New-Item -ItemType Directory -Path $idTarget -Force | Out-Null
        Copy-Item -LiteralPath $userStore -Destination $idTarget
        Get-ChildItem (Split-Path $userStore) -Filter 'UserStore.db-*' -ErrorAction SilentlyContinue | Copy-Item -Destination $idTarget
        if (-not $StopServices) { Write-Warning 'UserStore.db를 서비스 실행 중에 복사했습니다. 일관성이 필요하면 -StopServices 로 다시 실행하세요.' }
        Write-Host "사용자 저장소 백업: $idTarget"
    }

    # 3) DATADIR (요청 시 필수)
    if ($IncludeDataDir) {
        if (-not (Test-Path $DataDir)) {
            $problems.Add("DATADIR을 찾지 못했습니다: $DataDir")
        } else {
            $dataTarget = Join-Path $target 'DataDir'
            & robocopy.exe $DataDir $dataTarget /E /R:1 /W:1 /NFL /NDL /NP /XD Logs | Out-Null
            $rc = $LASTEXITCODE
            if ($rc -ge 8) { $problems.Add("DATADIR 복사 실패: robocopy 종료 코드 $rc (8 이상은 일부 파일 복사 실패)") }
            else { Write-Host "DATADIR 백업(Logs 제외): $dataTarget" }
        }
    }
} catch {
    $problems.Add("백업 중 오류: $($_.Exception.Message)")
} finally {
    if ($stopped.Count -gt 0) {
        Write-Host "중지했던 서비스 $($stopped.Count)개 재시작..."
        foreach ($name in $stopped) {
            try { Start-Service -Name $name } catch { Write-Warning "서비스 시작 오류 ${name}: $($_.Exception.Message)" }
        }
        $deadline = (Get-Date).AddSeconds($ServiceStartTimeoutSec)
        foreach ($name in $stopped) {
            $state = ''
            while ($true) {
                try { $state = [string](Get-Service -Name $name).Status } catch { $state = 'Unknown' }
                if ($state -eq 'Running' -or (Get-Date) -ge $deadline) { break }
                Start-Sleep -Seconds 2
            }
            if ($state -ne 'Running') { $problems.Add("서비스 재시작 실패: $name (상태 $state) — 즉시 수동 확인 필요") }
            else { Write-Host "  Running: $name" }
        }
    }
}

# 4) 인증서 (요청 시 필수)
if ($CertificateThumbprint) {
    try {
        $tp = ($CertificateThumbprint -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
        $cert = Get-Item "Cert:\LocalMachine\My\$tp" -ErrorAction SilentlyContinue
        if (-not $cert) {
            $problems.Add("인증서를 찾지 못했습니다: LocalMachine\My\$tp")
        } else {
            $pfxPwd = $PfxPassword
            if (-not $pfxPwd) {
                if (Test-Interactive) { $pfxPwd = Read-Host -AsSecureString 'PFX 보호 비밀번호' }
                else { $problems.Add('비대화형 실행이라 PFX 비밀번호를 입력받을 수 없습니다 — -PfxPassword 로 전달하세요.') }
            }
            if ($pfxPwd) {
                Export-PfxCertificate -Cert $cert -FilePath (Join-Path $target "gateway_$tp.pfx") -Password $pfxPwd | Out-Null
                Write-Host '인증서 PFX 백업 완료 (비밀번호는 별도 금고에 보관)'
            }
        }
    } catch {
        $problems.Add("인증서 백업 실패: $($_.Exception.Message)")
    }
}

# 5) 매니페스트 (실패한 백업도 원인을 남김)
$status = if ($problems.Count -eq 0) { 'completed' } else { 'failed' }
try {
    $files = @(Get-ChildItem -Path $target -Recurse -File | ForEach-Object {
            [pscustomobject]@{ path = (Get-RelativePath $target $_.FullName); size = $_.Length; sha256 = (Get-Sha256 $_.FullName) }
        })
    $products = @()
    try { $products = @(Get-InstalledToscaProduct | ForEach-Object { "$($_.DisplayName) $($_.DisplayVersion)".Trim() }) }
    catch { Write-Warning "설치 제품 목록을 읽지 못했습니다(백업에는 영향 없음): $($_.Exception.Message)" }
    [pscustomobject]@{
        status = $status; problems = @($problems)
        computer = $env:COMPUTERNAME; created = (Get-Date).ToString('s'); serverInstallDir = $ServerInstallDir
        toscaProducts = $products; files = $files
    } | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $target 'manifest.json') -Encoding UTF8
} catch {
    $problems.Add("manifest.json 생성 실패: $($_.Exception.Message)")
    $status = 'failed'
}

if ($status -ne 'completed') {
    $failedName = "ToscaServer_$($stamp)_FAILED"
    try { Rename-Item -LiteralPath $target -NewName $failedName; $target = Join-Path $Destination $failedName }
    catch { Write-Warning "실패 표시(폴더 이름 변경)를 못했습니다: $($_.Exception.Message)" }
    Write-Host ''
    Write-Host "백업 실패: $target"
    $problems | ForEach-Object { Write-Host "  - $_" }
    Write-Host '이전 백업은 삭제하지 않았습니다.'
    exit 1
}

# 6) 보존 기간 — 새 백업이 성공한 경우에만. 폴더 이름의 시각 기준(복사로 바뀌는 생성 시각은 사용하지 않음)
$cutoff = (Get-Date).AddDays(-$KeepDays)
Get-ChildItem -Path $Destination -Directory -Filter 'ToscaServer_*' | ForEach-Object {
    if ($_.FullName -eq $target) { return }
    if ($_.Name -notmatch '^ToscaServer_(\d{8}_\d{6})(_FAILED)?$') { return }
    $taken = [datetime]::ParseExact($Matches[1], 'yyyyMMdd_HHmmss', [Globalization.CultureInfo]::InvariantCulture)
    if ($taken -lt $cutoff) {
        Write-Host "보존 기간 초과 삭제: $($_.FullName)"
        Remove-Item -LiteralPath $_.FullName -Recurse -Force
    }
}

Write-Host ''
Write-Host "백업 완료: $target"
Write-Host '공용 저장소 DB 백업 예시 (DBA와 협의):'
Write-Host "  BACKUP DATABASE [ToscaRepository] TO DISK = N'E:\Backup\ToscaRepository_$stamp.bak' WITH COMPRESSION, CHECKSUM, INIT;"
exit 0

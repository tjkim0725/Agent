<#
.SYNOPSIS
    Tosca Server 설정·사용자 저장소·(선택) DATADIR·HTTPS 인증서를 백업합니다.

.DESCRIPTION
    - 모든 서비스의 appsettings*.json (업그레이드 전후 비교용) — 원본 그대로(비밀값 포함) 저장되므로 백업 위치 접근을 통제하세요.
    - Authentication 사용자 저장소: %ProgramData%\TRICENTIS\IdentityManagement\UserStore.db
    - (선택) DATADIR 전체: -IncludeDataDir (일관성을 위해 -StopServices 권장)
    - (선택) HTTPS 인증서 PFX: -CertificateThumbprint (비밀번호 입력)
    - manifest.json(파일 목록 + SHA256) 생성, 보존 기간 초과 백업 삭제(-KeepDays)
    - 공용 저장소 DB는 DBA의 네이티브 백업을 사용 — 예시 SQL을 출력합니다.

.EXAMPLE
    .\Backup-ToscaServer.ps1 -Destination D:\ToscaBackup
.EXAMPLE
    .\Backup-ToscaServer.ps1 -Destination D:\ToscaBackup -IncludeDataDir -StopServices -CertificateThumbprint 1A2B...
.EXAMPLE
    # 업그레이드 후 설정 변경 비교
    .\Backup-ToscaServer.ps1 -CompareWith D:\ToscaBackup\ToscaServer_20261201_020000
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$Destination = 'D:\ToscaBackup',
    [string]$ServerInstallDir = (Join-Path ${env:ProgramFiles(x86)} 'TRICENTIS\Tosca Server'),
    [string]$DataDir = (Join-Path $env:ProgramData 'TRICENTIS\ToscaServer'),
    [switch]$IncludeDataDir,
    [switch]$StopServices,
    [string]$CertificateThumbprint,
    [int]$KeepDays = 30,
    [string]$CompareWith
)

$ErrorActionPreference = 'Stop'

# ── 비교 모드 ─────────────────────────────────────────────────────────────────────────
if ($CompareWith) {
    $old = Join-Path $CompareWith 'config'
    if (-not (Test-Path $old)) { throw "비교 대상에 config 폴더가 없습니다: $old" }
    $changes = 0
    Get-ChildItem -Path $ServerInstallDir -Recurse -Filter 'appsettings*.json' | ForEach-Object {
        $rel = $_.FullName.Substring($ServerInstallDir.Length).TrimStart('\')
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

$stopped = @()
try {
    if ($StopServices) {
        $svcs = Get-Service | Where-Object { ($_.DisplayName -match 'Tricentis|Tosca') -and $_.Status -eq 'Running' }
        Write-Warning "서비스 $($svcs.Count)개를 중지합니다 (사용자 접속이 끊깁니다)."
        $svcs | Stop-Service -Force
        $stopped = $svcs
    }

    # 1) 설정 파일
    $cfgTarget = Join-Path $target 'config'
    Get-ChildItem -Path $ServerInstallDir -Recurse -Filter 'appsettings*.json' | ForEach-Object {
        $rel = $_.FullName.Substring($ServerInstallDir.Length).TrimStart('\')
        $dest = Join-Path $cfgTarget $rel
        New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
        Copy-Item -LiteralPath $_.FullName -Destination $dest
    }
    Write-Host "설정 파일 백업: $cfgTarget"

    # 2) 사용자 저장소
    $userStore = Join-Path $env:ProgramData 'TRICENTIS\IdentityManagement\UserStore.db'
    if (Test-Path $userStore) {
        $idTarget = Join-Path $target 'IdentityManagement'
        New-Item -ItemType Directory -Path $idTarget -Force | Out-Null
        Copy-Item -LiteralPath $userStore -Destination $idTarget
        Get-ChildItem (Split-Path $userStore) -Filter 'UserStore.db-*' -ErrorAction SilentlyContinue | Copy-Item -Destination $idTarget
        if (-not $StopServices) { Write-Warning 'UserStore.db를 서비스 실행 중에 복사했습니다. 일관성이 필요하면 -StopServices 로 다시 실행하세요.' }
        Write-Host "사용자 저장소 백업: $idTarget"
    }

    # 3) DATADIR
    if ($IncludeDataDir -and (Test-Path $DataDir)) {
        $dataTarget = Join-Path $target 'DataDir'
        & robocopy.exe $DataDir $dataTarget /E /R:1 /W:1 /NFL /NDL /NP /XD Logs | Out-Null
        if ($LASTEXITCODE -ge 8) { Write-Warning "robocopy 오류 코드 $LASTEXITCODE" } else { Write-Host "DATADIR 백업(Logs 제외): $dataTarget" }
    }
} finally {
    if ($stopped) {
        Write-Host '서비스 재시작...'
        $stopped | Start-Service -ErrorAction Continue
    }
}

# 4) 인증서
if ($CertificateThumbprint) {
    $tp = ($CertificateThumbprint -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    $cert = Get-Item "Cert:\LocalMachine\My\$tp" -ErrorAction SilentlyContinue
    if ($cert) {
        $pwd = Read-Host -AsSecureString 'PFX 보호 비밀번호'
        Export-PfxCertificate -Cert $cert -FilePath (Join-Path $target "gateway_$tp.pfx") -Password $pwd | Out-Null
        Write-Host '인증서 PFX 백업 완료 (비밀번호는 별도 금고에 보관)'
    } else {
        Write-Warning "인증서를 찾지 못했습니다: $tp"
    }
}

# 5) 매니페스트
$manifest = Get-ChildItem -Path $target -Recurse -File | ForEach-Object {
    [pscustomobject]@{ path = $_.FullName.Substring($target.Length).TrimStart('\'); size = $_.Length; sha256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash }
}
[pscustomobject]@{
    computer = $env:COMPUTERNAME; created = (Get-Date).ToString('s'); serverInstallDir = $ServerInstallDir
    toscaProducts = @(Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match 'Tosca|Tricentis' } | ForEach-Object { "$($_.DisplayName) $($_.DisplayVersion)" })
    files = $manifest
} | ConvertTo-Json -Depth 4 | Set-Content -Path (Join-Path $target 'manifest.json') -Encoding UTF8

# 6) 보존 기간
Get-ChildItem -Path $Destination -Directory -Filter 'ToscaServer_*' |
    Where-Object { $_.CreationTime -lt (Get-Date).AddDays(-$KeepDays) } |
    ForEach-Object { Write-Host "보존 기간 초과 삭제: $($_.FullName)"; Remove-Item $_.FullName -Recurse -Force }

Write-Host ''
Write-Host "백업 완료: $target"
Write-Host '공용 저장소 DB 백업 예시 (DBA와 협의):'
Write-Host "  BACKUP DATABASE [ToscaRepository] TO DISK = N'E:\Backup\ToscaRepository_$stamp.bak' WITH COMPRESSION, CHECKSUM, INIT;"

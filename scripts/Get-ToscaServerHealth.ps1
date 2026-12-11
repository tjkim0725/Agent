<#
.SYNOPSIS
    Tosca Server 상태를 점검합니다 (서비스, Gateway 응답, 인증서 만료, 디스크, 로그 오류, License Server).

.DESCRIPTION
    읽기 전용 점검 스크립트입니다. 일일 점검, 모니터링 시스템 연동(-Json), 장애 1차 진단에 사용합니다.
    서비스 이름은 버전마다 다르므로 DisplayName/Name에 'Tricentis' 또는 'Tosca'가 포함된 서비스를 대상으로 합니다.

.PARAMETER GatewayUrl
    예: https://tosca.corp.local/  (생략 시 Gateway HTTP/TLS 점검 생략)

.PARAMETER LicenseServer
    License Server 호스트 (생략 시 점검 생략)

.PARAMETER LogDays
    최근 N일 로그에서 ERROR/FATAL을 집계 (기본 1)

.PARAMETER Json
    JSON 출력 (모니터링 연동)

.PARAMETER Report
    점검 결과를 Markdown 파일로 저장할 경로

.EXAMPLE
    .\Get-ToscaServerHealth.ps1 -GatewayUrl https://tosca.corp.local/ -LicenseServer licsrv.corp.local
.EXAMPLE
    .\Get-ToscaServerHealth.ps1 -GatewayUrl https://tosca.corp.local/ -Json | Out-File health.json
#>
[CmdletBinding()]
param(
    [uri]$GatewayUrl,
    [string]$LicenseServer,
    [int]$LicensePort = 7070,
    [int]$CertWarnDays = 30,
    [int]$DiskWarnPercent = 20,
    [int]$LogDays = 1,
    [string]$DataDir,
    [switch]$Json,
    [string]$Report
)

$ErrorActionPreference = 'Continue'
if (-not $env:ProgramData) { $env:ProgramData = 'C:\ProgramData' }
if (-not $DataDir) { $DataDir = Join-Path $env:ProgramData 'TRICENTIS\ToscaServer' }
$results = New-Object System.Collections.Generic.List[object]
function Add-Result([string]$Area, [string]$Check, [string]$Status, [string]$Detail) {
    $results.Add([pscustomobject]@{ Area = $Area; Check = $Check; Status = $Status; Detail = $Detail })
}

# ── 1. 서비스 ────────────────────────────────────────────────────────────────────────────
$services = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -match 'Tricentis|Tosca' -or $_.Name -match 'Tricentis|Tosca' })
if (-not $services) {
    Add-Result '서비스' 'Tosca/Tricentis 서비스' 'WARN' '이 머신에서 Tosca/Tricentis 서비스를 찾지 못했습니다 (Tosca Server가 아닌 머신일 수 있음).'
} else {
    foreach ($s in $services | Sort-Object DisplayName) {
        if ($s.State -eq 'Running') {
            Add-Result '서비스' $s.DisplayName 'PASS' "Running ($($s.StartMode))"
        } elseif ($s.StartMode -eq 'Auto') {
            Add-Result '서비스' $s.DisplayName 'FAIL' "$($s.State) — 자동 시작 서비스가 중지됨. Start-Service '$($s.Name)' 후 로그 확인"
        } else {
            Add-Result '서비스' $s.DisplayName 'INFO' "$($s.State) ($($s.StartMode))"
        }
    }
}

# ── 2. Gateway HTTP 응답 + TLS 인증서 ───────────────────────────────────────────────────
if ($GatewayUrl) {
    $port = $GatewayUrl.Port
    $tcpOk = $false
    try {
        $client = New-Object Net.Sockets.TcpClient
        $iar = $client.BeginConnect($GatewayUrl.Host, $port, $null, $null)
        $tcpOk = $iar.AsyncWaitHandle.WaitOne(5000) -and $client.Connected
        $client.Close()
    } catch { $tcpOk = $false }
    if ($tcpOk) { Add-Result 'Gateway' "TCP $($GatewayUrl.Host):$port" 'PASS' '연결됨' }
    else { Add-Result 'Gateway' "TCP $($GatewayUrl.Host):$port" 'FAIL' '연결 불가 — Gateway 서비스/방화벽/DNS 확인 (14-troubleshooting SRV-01)' }

    if ($tcpOk) {
        try {
            $resp = Invoke-WebRequest -Uri $GatewayUrl -UseBasicParsing -TimeoutSec 20 -MaximumRedirection 5
            Add-Result 'Gateway' 'Landing Page' 'PASS' "HTTP $($resp.StatusCode)"
        } catch {
            $statusCode = $null
            try { $statusCode = [int]$_.Exception.Response.StatusCode } catch { }
            if ($statusCode -in 401, 403) {
                Add-Result 'Gateway' 'Landing Page' 'PASS' "HTTP $statusCode (인증 요구 — 서비스는 응답 중)"
            } else {
                Add-Result 'Gateway' 'Landing Page' 'FAIL' "요청 실패: $($_.Exception.Message) (SSL 오류면 클라이언트 신뢰 체인 확인: Test-ToscaServerCertificate.ps1 -Url)"
            }
        }

        if ($GatewayUrl.Scheme -eq 'https') {
            try {
                $tcp = New-Object Net.Sockets.TcpClient($GatewayUrl.Host, $port)
                $cb = [Net.Security.RemoteCertificateValidationCallback] { param($a, $b, $c, $d) return $true }
                $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, $cb)
                $ssl.AuthenticateAsClient($GatewayUrl.Host)
                $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
                $ssl.Dispose(); $tcp.Dispose()
                $days = [math]::Floor(($cert.NotAfter - (Get-Date)).TotalDays)
                $detail = "만료 $($cert.NotAfter.ToString('yyyy-MM-dd')) (D-$days), Thumbprint $($cert.Thumbprint)"
                if ($days -lt 0) { Add-Result 'Gateway' 'TLS 인증서' 'FAIL' "만료됨 — $detail" }
                elseif ($days -lt $CertWarnDays) { Add-Result 'Gateway' 'TLS 인증서' 'WARN' "곧 만료 — $detail. 갱신 후 Service Configuration에 새 Thumbprint 지정" }
                else { Add-Result 'Gateway' 'TLS 인증서' 'PASS' $detail }
            } catch {
                Add-Result 'Gateway' 'TLS 인증서' 'WARN' "인증서를 읽지 못했습니다: $($_.Exception.Message)"
            }
        }
    }
}

# ── 3. 디스크 ────────────────────────────────────────────────────────────────────────────
$drives = @($env:SystemDrive.TrimEnd(':'))
if (Test-Path $DataDir) { $drives += (Split-Path -Qualifier $DataDir).TrimEnd(':') }
foreach ($d in ($drives | Sort-Object -Unique)) {
    $psd = Get-PSDrive -Name $d -ErrorAction SilentlyContinue
    if ($psd -and ($psd.Used + $psd.Free) -gt 0) {
        $pct = [math]::Round($psd.Free / ($psd.Used + $psd.Free) * 100, 1)
        $msg = "{0}: 여유 {1:N1} GB ({2}%)" -f $d, ($psd.Free / 1GB), $pct
        if ($pct -lt ($DiskWarnPercent / 2)) { Add-Result '디스크' "$($d):" 'FAIL' $msg }
        elseif ($pct -lt $DiskWarnPercent) { Add-Result '디스크' "$($d):" 'WARN' $msg }
        else { Add-Result '디스크' "$($d):" 'PASS' $msg }
    }
}

# ── 4. 로그 오류 집계 ─────────────────────────────────────────────────────────────────────
$logRoots = @(
    (Join-Path $env:ProgramData 'TRICENTIS\ToscaServer\Logs'),
    (Join-Path $env:ProgramData 'TRICENTIS\Logs'),
    $DataDir
) | Where-Object { Test-Path $_ } | Sort-Object -Unique
$since = (Get-Date).AddDays(-$LogDays)
if (-not $logRoots) {
    Add-Result '로그' '로그 폴더' 'INFO' 'ProgramData\TRICENTIS 아래 로그 폴더를 찾지 못했습니다 (설치 드라이브의 \ProgramData\Tricentis 확인).'
} else {
    $logFiles = Get-ChildItem -Path $logRoots -Recurse -File -Include *.log, *.txt, *.json -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -ge $since -and $_.Length -lt 200MB }
    $byFolder = @{}
    foreach ($f in $logFiles) {
        $count = (Select-String -Path $f.FullName -Pattern '\b(ERROR|FATAL|ERR|Critical|Exception)\b' -ErrorAction SilentlyContinue | Measure-Object).Count
        if ($count -gt 0) {
            $key = $f.Directory.Name
            if (-not $byFolder.ContainsKey($key)) { $byFolder[$key] = 0 }
            $byFolder[$key] += $count
        }
    }
    if ($byFolder.Count -eq 0) {
        Add-Result '로그' "최근 $LogDays 일 오류" 'PASS' '오류 패턴 없음'
    } else {
        foreach ($k in $byFolder.Keys | Sort-Object) {
            $st = 'INFO'
            if ($byFolder[$k] -ge 100) { $st = 'WARN' }
            Add-Result '로그' $k $st "최근 $LogDays 일 오류 패턴 $($byFolder[$k])건 — 상세: Collect-ToscaLogs.ps1"
        }
    }
}

# ── 5. License Server ──────────────────────────────────────────────────────────────────
if ($LicenseServer) {
    $ok = $false
    try {
        $c = New-Object Net.Sockets.TcpClient
        $iar = $c.BeginConnect($LicenseServer, $LicensePort, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne(5000) -and $c.Connected
        $c.Close()
    } catch { }
    if ($ok) { Add-Result '라이선스' "$($LicenseServer):$LicensePort" 'PASS' '연결됨' }
    else { Add-Result '라이선스' "$($LicenseServer):$LicensePort" 'FAIL' '연결 불가 — License Server 서비스/방화벽 확인 (LIC-02)' }
}

# ── 6. 보류 중인 재부팅 ────────────────────────────────────────────────────────────────
if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
    Add-Result '시스템' '보류 중인 재부팅' 'WARN' 'Windows 업데이트 등으로 재부팅 대기 중'
}

# ── 출력 ──────────────────────────────────────────────────────────────────────────────
$overall = 'PASS'
if ($results.Status -contains 'WARN') { $overall = 'WARN' }
if ($results.Status -contains 'FAIL') { $overall = 'FAIL' }

$summary = [pscustomobject]@{
    computer  = $env:COMPUTERNAME
    timestamp = (Get-Date).ToString('s')
    overall   = $overall
    checks    = $results
}

if ($Report) {
    $md = New-Object System.Text.StringBuilder
    [void]$md.AppendLine("# Tosca Server 상태 점검 — $($env:COMPUTERNAME)")
    [void]$md.AppendLine('')
    [void]$md.AppendLine("- 일시: $($summary.timestamp)")
    [void]$md.AppendLine("- 종합: **$overall**")
    [void]$md.AppendLine('')
    [void]$md.AppendLine('| 영역 | 항목 | 상태 | 내용 |')
    [void]$md.AppendLine('|---|---|---|---|')
    foreach ($r in $results) { [void]$md.AppendLine("| $($r.Area) | $($r.Check) | $($r.Status) | $(($r.Detail -replace '\|', '/')) |") }
    Set-Content -Path $Report -Value $md.ToString() -Encoding UTF8
    Write-Host "보고서 저장: $Report"
}

if ($Json) {
    $summary | ConvertTo-Json -Depth 4
} else {
    $results | Format-Table Area, Check, Status, Detail -AutoSize -Wrap | Out-String -Width 220 | Write-Host
    Write-Host "종합 결과: $overall"
}
if ($overall -eq 'FAIL') { exit 2 } elseif ($overall -eq 'WARN') { exit 1 } else { exit 0 }

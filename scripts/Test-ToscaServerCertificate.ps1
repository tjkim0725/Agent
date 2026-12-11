<#
.SYNOPSIS
    Tosca Server(Gateway) HTTPS 인증서가 공식 요구사항을 만족하는지 검증합니다.

.DESCRIPTION
    공식 요구사항 (knowledge/05-server-http-https.md):
      1) 유효 기간 내 / 신뢰 체인 완성
      2) SAN(Subject Alternative Name)에 호스트 이름 포함
      3) EKU에 Server Authentication (1.3.6.1.5.5.7.3.1)
      4) 개인 키 보유
      5) Local Machine 저장소, 개인 키 내보내기 가능(16.0 문서)
    -Url 을 주면 원격 서버가 실제로 제시하는 인증서를 가져와 검사합니다(클라이언트 관점 점검).

.EXAMPLE
    .\Test-ToscaServerCertificate.ps1 -Thumbprint 1A2B... -HostName tosca.corp.local
.EXAMPLE
    .\Test-ToscaServerCertificate.ps1 -Url https://tosca.corp.local -HostName tosca.corp.local
#>
[CmdletBinding(DefaultParameterSetName = 'Store')]
param(
    [Parameter(ParameterSetName = 'Store', Mandatory = $true)]
    [string]$Thumbprint,

    [Parameter(ParameterSetName = 'Store')]
    [string]$StoreName = 'My',

    [Parameter(ParameterSetName = 'Remote', Mandatory = $true)]
    [uri]$Url,

    [Parameter(Mandatory = $true)]
    [string[]]$HostName,

    [int]$WarnDays = 30,

    [switch]$Json
)

$ErrorActionPreference = 'Stop'
# -File 실행 시 'a,b'가 문자열 하나로 넘어오는 경우 분리
$HostName = @($HostName | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$results = New-Object System.Collections.Generic.List[object]
function Add-Result([string]$Check, [string]$Status, [string]$Detail) {
    $results.Add([pscustomobject]@{ Check = $Check; Status = $Status; Detail = $Detail })
}

# ── 인증서 확보 ─────────────────────────────────────────────────────────────────────────
$cert = $null
if ($PSCmdlet.ParameterSetName -eq 'Store') {
    $clean = ($Thumbprint -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    if ($clean.Length -ne 40) {
        Add-Result 'Thumbprint 형식' 'FAIL' "정리 후 길이 $($clean.Length) (SHA-1 지문은 40자). 복사 시 공백/숨은 문자가 섞였는지 확인하세요."
    } elseif ($clean -ne $Thumbprint) {
        Add-Result 'Thumbprint 형식' 'WARN' "공백/숨은 문자를 제거했습니다 → 설치·Service Configuration에는 '$clean' 을 사용하세요."
    }
    $path = "Cert:\LocalMachine\$StoreName\$clean"
    if (Test-Path $path) {
        $cert = Get-Item $path
        Add-Result '저장소 위치' 'PASS' "LocalMachine\$StoreName"
    } else {
        $other = Get-ChildItem Cert:\LocalMachine -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Thumbprint -eq $clean } | Select-Object -First 1
        if ($other) {
            $cert = $other
            Add-Result '저장소 위치' 'WARN' "LocalMachine\$StoreName 이 아닌 $($other.PSParentPath -replace '.*::','') 에 있습니다. 설치 시 STORENAME을 실제 위치와 일치시키세요."
        } else {
            $inUser = Get-ChildItem Cert:\CurrentUser -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Thumbprint -eq $clean } | Select-Object -First 1
            if ($inUser) {
                Add-Result '저장소 위치' 'FAIL' '인증서가 CurrentUser 저장소에 있습니다. Local Machine 저장소로 가져와야 합니다.'
            } else {
                Add-Result '저장소 위치' 'FAIL' "Thumbprint $clean 인증서를 찾을 수 없습니다."
            }
        }
    }
} else {
    try {
        $port = $Url.Port
        if ($port -le 0) { $port = 443 }
        $tcp = New-Object Net.Sockets.TcpClient($Url.Host, $port)
        $callback = [Net.Security.RemoteCertificateValidationCallback] { param($s, $c, $ch, $e) return $true }
        $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, $callback)
        $ssl.AuthenticateAsClient($Url.Host)
        $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
        Add-Result 'TLS 연결' 'PASS' ("{0}:{1} 프로토콜 {2}" -f $Url.Host, $port, $ssl.SslProtocol)
        $ssl.Dispose(); $tcp.Dispose()
    } catch {
        Add-Result 'TLS 연결' 'FAIL' "연결 실패: $($_.Exception.Message)"
    }
}

if ($cert) {
    Add-Result '인증서' 'INFO' ("Subject={0}; Issuer={1}; Thumbprint={2}" -f $cert.Subject, $cert.Issuer, $cert.Thumbprint)

    # 유효 기간
    $now = Get-Date
    if ($cert.NotBefore -gt $now) {
        Add-Result '유효 기간' 'FAIL' "아직 유효하지 않음 (NotBefore $($cert.NotBefore))"
    } elseif ($cert.NotAfter -lt $now) {
        Add-Result '유효 기간' 'FAIL' "만료됨 (NotAfter $($cert.NotAfter))"
    } elseif ($cert.NotAfter -lt $now.AddDays($WarnDays)) {
        Add-Result '유효 기간' 'WARN' ("{0:N0}일 후 만료 ({1}) — 갱신 후 Service Configuration에 새 Thumbprint 지정 필요" -f ($cert.NotAfter - $now).TotalDays, $cert.NotAfter)
    } else {
        Add-Result '유효 기간' 'PASS' ("만료 {0} ({1:N0}일 남음)" -f $cert.NotAfter, ($cert.NotAfter - $now).TotalDays)
    }

    # SAN
    $sanNames = @()
    $sanExt = $cert.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' }
    if ($sanExt) {
        $sanText = $sanExt.Format($false)
        $sanNames = [regex]::Matches($sanText, '(?i)(?:DNS Name|DNS)\s*[=:]\s*([^,\s]+)') | ForEach-Object { $_.Groups[1].Value }
        $sanIps = [regex]::Matches($sanText, '(?i)IP Address\s*[=:]\s*([^,\s]+)') | ForEach-Object { $_.Groups[1].Value }
        $sanNames += $sanIps
    }
    if (-not $sanNames) {
        Add-Result 'SAN' 'FAIL' 'SAN 확장이 없습니다. 호스트 이름을 SAN에 포함해 재발급하세요.'
    } else {
        foreach ($h in $HostName) {
            $match = $false
            foreach ($n in $sanNames) {
                if ($n -ieq $h) { $match = $true }
                elseif ($n.StartsWith('*.') -and $h -like $n -and ($h.Split('.').Count -eq $n.Split('.').Count)) { $match = $true }
            }
            if ($match) { Add-Result "SAN: $h" 'PASS' ('SAN=' + ($sanNames -join ', ')) }
            else { Add-Result "SAN: $h" 'FAIL' ('SAN에 없음. 현재 SAN=' + ($sanNames -join ', ')) }
        }
    }

    # EKU
    $ekuExt = $cert.Extensions | Where-Object { $_ -is [Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension] }
    if (-not $ekuExt) {
        Add-Result 'EKU Server Authentication' 'WARN' 'EKU 확장이 없습니다(모든 용도 허용으로 해석될 수 있으나 공식 요구는 Server Authentication 명시).'
    } elseif ($ekuExt.EnhancedKeyUsages | Where-Object { $_.Value -eq '1.3.6.1.5.5.7.3.1' }) {
        Add-Result 'EKU Server Authentication' 'PASS' '1.3.6.1.5.5.7.3.1 포함'
    } else {
        Add-Result 'EKU Server Authentication' 'FAIL' ('Server Authentication 없음: ' + (($ekuExt.EnhancedKeyUsages | ForEach-Object { $_.FriendlyName }) -join ', '))
    }

    # 개인 키 (저장소 검사일 때만 의미 있음)
    if ($PSCmdlet.ParameterSetName -eq 'Store') {
        if ($cert.HasPrivateKey) {
            Add-Result '개인 키' 'PASS' '보유'
            $exportable = $null
            try {
                $rsa = [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert)
                if ($rsa -is [Security.Cryptography.RSACng]) {
                    $policy = $rsa.Key.ExportPolicy
                    $exportable = (($policy -band [Security.Cryptography.CngExportPolicies]::AllowExport) -ne 0) -or
                                  (($policy -band [Security.Cryptography.CngExportPolicies]::AllowPlaintextExport) -ne 0)
                } elseif ($rsa -is [Security.Cryptography.RSACryptoServiceProvider]) {
                    $exportable = $rsa.CspKeyContainerInfo.Exportable
                }
            } catch { }
            if ($exportable -eq $true) { Add-Result '개인 키 내보내기 가능' 'PASS' 'Exportable' }
            elseif ($exportable -eq $false) { Add-Result '개인 키 내보내기 가능' 'WARN' '내보내기 불가로 표시됨 — 16.0 문서는 exportable을 요구합니다. PFX를 -Exportable로 다시 가져오세요.' }
            else { Add-Result '개인 키 내보내기 가능' 'INFO' '확인 불가(키 공급자 유형). certutil -store My <thumbprint> 로 확인하세요.' }
        } else {
            Add-Result '개인 키' 'FAIL' '개인 키가 없습니다. 개인 키가 포함된 PFX로 가져오거나 CSR을 만든 서버에서 certreq -accept 하세요.'
        }
    }

    # 체인
    $chain = New-Object Security.Cryptography.X509Certificates.X509Chain
    $chain.ChainPolicy.RevocationMode = [Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
    if ($chain.Build($cert)) {
        Add-Result '신뢰 체인' 'PASS' ('체인: ' + (($chain.ChainElements | ForEach-Object { $_.Certificate.Subject }) -join ' <- '))
    } else {
        $why = ($chain.ChainStatus | ForEach-Object { $_.StatusInformation.Trim() }) -join '; '
        Add-Result '신뢰 체인' 'FAIL' "이 머신에서 신뢰되지 않음: $why (자체 서명이면 루트 저장소 배포, 사내 CA면 중간/루트 CA 설치)"
    }

    # 키 길이
    try {
        $keySize = $cert.PublicKey.Key.KeySize
        if ($keySize -and $keySize -lt 2048) { Add-Result '키 길이' 'WARN' "$keySize bit — 2048 bit 이상 권장" }
    } catch { }
}

$overall = 'PASS'
if ($results.Status -contains 'WARN') { $overall = 'WARN' }
if ($results.Status -contains 'FAIL') { $overall = 'FAIL' }

if ($Json) {
    [pscustomobject]@{ overall = $overall; thumbprint = $(if ($cert) { $cert.Thumbprint } else { $null }); checks = $results } | ConvertTo-Json -Depth 4
} else {
    $results | Format-Table -AutoSize -Wrap | Out-String -Width 220 | Write-Host
    Write-Host "종합 결과: $overall"
    if ($cert -and $overall -ne 'FAIL') {
        Write-Host "설치/Service Configuration에 사용할 Thumbprint: $($cert.Thumbprint)"
    }
}
if ($overall -eq 'FAIL') { exit 1 } else { exit 0 }

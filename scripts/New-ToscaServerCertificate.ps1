<#
.SYNOPSIS
    Tosca Server HTTPS용 인증서를 준비합니다: (1) 사내 CA 제출용 CSR 생성 또는 (2) 테스트용 자체 서명 인증서 생성.

.DESCRIPTION
    두 방식 모두 공식 요구사항을 만족하도록 SAN, EKU(Server Authentication), 내보내기 가능한 개인 키,
    Local Machine 저장소를 사용합니다.

    -Mode Csr        : INF + CSR 파일 생성 → CA에 제출 → 발급된 .cer를 -AcceptCertificate 로 설치
    -Mode SelfSigned : 테스트 전용. 운영 환경에서는 사용하지 마십시오.

.EXAMPLE
    # 사내 CA용 CSR
    .\New-ToscaServerCertificate.ps1 -Mode Csr -DnsName tosca.corp.local,tosca -OutputPath C:\certs

.EXAMPLE
    # CA가 발급한 인증서 설치 (CSR을 만든 같은 서버에서)
    .\New-ToscaServerCertificate.ps1 -AcceptCertificate C:\certs\tosca.cer

.EXAMPLE
    # 테스트용 자체 서명 + 이 서버에서 신뢰 + PFX 내보내기
    .\New-ToscaServerCertificate.ps1 -Mode SelfSigned -DnsName tosca.lab.local -OutputPath C:\certs -TrustOnThisMachine -ExportPfx
#>
[CmdletBinding(SupportsShouldProcess = $true, DefaultParameterSetName = 'Create')]
param(
    [Parameter(ParameterSetName = 'Create')]
    [ValidateSet('Csr', 'SelfSigned')]
    [string]$Mode = 'Csr',

    [Parameter(ParameterSetName = 'Create', Mandatory = $true)]
    [string[]]$DnsName,

    [Parameter(ParameterSetName = 'Create')]
    [string]$OutputPath = (Join-Path $env:SystemDrive 'certs'),

    [Parameter(ParameterSetName = 'Create')]
    [ValidateSet(2048, 3072, 4096)]
    [int]$KeyLength = 2048,

    [Parameter(ParameterSetName = 'Create')]
    [int]$ValidYears = 2,

    [Parameter(ParameterSetName = 'Create')]
    [switch]$TrustOnThisMachine,

    [Parameter(ParameterSetName = 'Create')]
    [switch]$ExportPfx,

    [Parameter(ParameterSetName = 'Accept', Mandatory = $true)]
    [string]$AcceptCertificate
)

$ErrorActionPreference = 'Stop'

if ($PSCmdlet.ParameterSetName -eq 'Accept') {
    if (-not (Test-Path $AcceptCertificate)) { throw "파일 없음: $AcceptCertificate" }
    if ($PSCmdlet.ShouldProcess($AcceptCertificate, 'certreq -accept (개인 키와 결합하여 LocalMachine\My 설치)')) {
        & certreq.exe -accept -machine $AcceptCertificate
        if ($LASTEXITCODE -ne 0) { throw "certreq -accept 실패 (코드 $LASTEXITCODE). CSR을 만든 서버에서 실행했는지 확인하세요." }
        $installed = New-Object Security.Cryptography.X509Certificates.X509Certificate2($AcceptCertificate)
        Write-Host "설치 완료. Thumbprint: $($installed.Thumbprint)"
        Write-Host "검증: .\Test-ToscaServerCertificate.ps1 -Thumbprint $($installed.Thumbprint) -HostName <FQDN>"
    }
    return
}

if (-not (Test-Path $OutputPath)) { New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null }
$primary = $DnsName[0]
$safeName = $primary -replace '[^A-Za-z0-9\.-]', '_'

if ($Mode -eq 'Csr') {
    $infPath = Join-Path $OutputPath "$safeName.inf"
    $csrPath = Join-Path $OutputPath "$safeName.csr"
    $sanLines = ($DnsName | ForEach-Object { "_continue_ = `"dns=$_&`"" }) -join "`r`n"
    $inf = @"
[Version]
Signature="`$Windows NT`$"

[NewRequest]
Subject = "CN=$primary"
KeyLength = $KeyLength
KeyAlgorithm = RSA
Exportable = TRUE
MachineKeySet = TRUE
HashAlgorithm = sha256
RequestType = PKCS10
KeyUsage = 0xa0

[Extensions]
2.5.29.17 = "{text}"
$sanLines

[EnhancedKeyUsageExtension]
OID=1.3.6.1.5.5.7.3.1
"@
    if ($PSCmdlet.ShouldProcess($csrPath, 'INF/CSR 생성')) {
        Set-Content -Path $infPath -Value $inf -Encoding ASCII
        & certreq.exe -new -machine $infPath $csrPath
        if ($LASTEXITCODE -ne 0) { throw "certreq -new 실패 (코드 $LASTEXITCODE)" }
        Write-Host "CSR 생성: $csrPath"
        Write-Host '다음 단계:'
        Write-Host '  1) CSR을 사내 CA(웹 서버 템플릿)에 제출'
        Write-Host "  2) 발급된 .cer 를 이 서버에서 설치: .\New-ToscaServerCertificate.ps1 -AcceptCertificate <발급.cer>"
        Write-Host '  3) Thumbprint를 Tosca Server 설치 또는 Service Configuration에 입력'
    }
    return
}

# ── SelfSigned (테스트 전용) ─────────────────────────────────────────────────────────────
Write-Warning '자체 서명 인증서는 테스트 전용입니다. 모든 클라이언트/CI 에이전트의 신뢰할 수 있는 루트에 배포해야 합니다.'
if ($PSCmdlet.ShouldProcess($primary, '자체 서명 인증서 생성 (LocalMachine\My)')) {
    $cert = New-SelfSignedCertificate -DnsName $DnsName -CertStoreLocation 'Cert:\LocalMachine\My' `
        -KeyAlgorithm RSA -KeyLength $KeyLength -HashAlgorithm SHA256 -KeyExportPolicy Exportable `
        -KeyUsage DigitalSignature, KeyEncipherment `
        -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.1') `
        -NotAfter (Get-Date).AddYears($ValidYears) -FriendlyName "Tosca Server ($primary)"

    $cerPath = Join-Path $OutputPath "$safeName.cer"
    Export-Certificate -Cert $cert -FilePath $cerPath -Type CERT | Out-Null
    Write-Host "공개 인증서(클라이언트 배포용): $cerPath"

    if ($ExportPfx) {
        $pfxPath = Join-Path $OutputPath "$safeName.pfx"
        $pfxPwd = Read-Host -AsSecureString 'PFX 비밀번호'
        Export-PfxCertificate -Cert $cert -FilePath $pfxPath -Password $pfxPwd | Out-Null
        Write-Host "PFX(백업/이관용, 안전하게 보관): $pfxPath"
    }

    if ($TrustOnThisMachine) {
        Import-Certificate -FilePath $cerPath -CertStoreLocation 'Cert:\LocalMachine\Root' | Out-Null
        Write-Host '이 머신의 신뢰할 수 있는 루트에 추가했습니다.'
    }

    Write-Host ''
    Write-Host "Thumbprint: $($cert.Thumbprint)"
    Write-Host "무인 설치 예: `"Tricentis Tosca Server <버전>.exe`" /s THUMBPRINT=`"$($cert.Thumbprint)`" LANDINGPAGE_PORT=443 HOSTNAME=`"$primary`" STORENAME=`"My`" /qn"
    Write-Host 'Linux CI용 PEM 변환: certutil -encode <cer> <pem>  (Execution Client --caCertificate)'
}

# 05. Tosca Server HTTP / HTTPS 구축

## HTTP와 HTTPS 선택 기준
| 항목 | HTTP | HTTPS (권장) |
|------|------|--------------|
| 용도 | PoC, 격리된 테스트망 | 운영, 사내망 전체, CI 연동, 외부 접근 |
| 인증 토큰 보호 | 평문 전송 | 암호화 |
| Execution Client | ✅ HTTP면 Client ID/Secret이 필수 아님 | ✅ HTTPS면 Client ID/Secret 필수 + 서버 인증서 신뢰 필요 |
| 설치 인자 | `USE_HTTPS=0 LANDINGPAGE_PORT=80` | `THUMBPRINT=... LANDINGPAGE_PORT=443 HOSTNAME=...` |

## 인증서 요구사항 (✅ 공식)
Gateway Service용 인증서는 다음을 모두 만족해야 합니다.
1. 유효한 SSL 인증서 (만료 전, 신뢰 체인 완성)
2. **SAN(Subject Alternative Name)에 호스트 이름 포함** — 클라이언트가 접속하는 FQDN(필요 시 짧은 이름, IP도)
3. **확장 키 사용(EKU)에 Server Authentication(OID 1.3.6.1.5.5.7.3.1)** 포함
4. **개인 키 보유**
5. **로컬 컴퓨터(Local Machine) 인증서 저장소**에 있음, 16.0 문서 기준 **개인 키 내보내기 가능(exportable)** 표시

검증 스크립트: `scripts/Test-ToscaServerCertificate.ps1 -Thumbprint <tp> -HostName <fqdn>`

## 인증서 준비 — 3가지 방법

### A. 사내 CA(ADCS) 발급 (운영 권장)
```powershell
# 1) 요청 파일(INF) 작성 — SAN과 EKU 포함, 개인 키 내보내기 허용
@"
[Version]
Signature="`$Windows NT`$"
[NewRequest]
Subject = "CN=tosca.corp.local"
KeyLength = 2048
KeyAlgorithm = RSA
Exportable = TRUE
MachineKeySet = TRUE
HashAlgorithm = sha256
RequestType = PKCS10
[Extensions]
2.5.29.17 = "{text}"
_continue_ = "dns=tosca.corp.local&"
_continue_ = "dns=tosca&"
[EnhancedKeyUsageExtension]
OID=1.3.6.1.5.5.7.3.1
"@ | Set-Content -Encoding ASCII C:\certs\tosca.inf

# 2) CSR 생성 → CA 담당자에게 제출 (웹서버 템플릿)
certreq -new C:\certs\tosca.inf C:\certs\tosca.csr

# 3) 발급된 인증서(.cer) 설치 → 개인 키와 결합되어 LocalMachine\My 에 저장됨
certreq -accept C:\certs\tosca.cer

# 4) Thumbprint 확인
Get-ChildItem Cert:\LocalMachine\My | Where-Object Subject -like '*tosca.corp.local*' |
  Select-Object Thumbprint, NotAfter, DnsNameList
```

### B. 기존 PFX 가져오기 (공인 CA/타 서버에서 발급)
```powershell
$pfxPwd = Read-Host -AsSecureString "PFX password"   # $pwd는 자동 변수(현재 위치)이므로 쓰지 않음
Import-PfxCertificate -FilePath C:\certs\tosca.pfx -CertStoreLocation Cert:\LocalMachine\My -Password $pfxPwd -Exportable
```
- 중간 CA 인증서가 체인에 포함되어 있는지 확인 (없으면 `Cert:\LocalMachine\CA`에 별도 설치)

### C. 자체 서명 (테스트 전용)
```powershell
scripts\New-ToscaServerCertificate.ps1 -Mode SelfSigned -DnsName tosca.corp.local,tosca -OutputPath C:\certs -TrustOnThisMachine
```
- 자체 서명은 **모든 클라이언트·CI 에이전트의 신뢰할 수 있는 루트 저장소에 배포**해야 합니다 (GPO 권장).
- 운영 환경에는 사용하지 않습니다.

## 신규 설치 시 HTTPS 적용 (14.2 이상)
1. 인증서를 `LocalMachine\My`에 설치하고 Thumbprint 확보 (공백 제거, 대문자 16진수)
2. 설치 마법사에서 HTTPS 선택 → Thumbprint 입력 (✅ 입력해야 진행 가능)
   또는 무인 설치: `/s THUMBPRINT="<tp>" LANDINGPAGE_PORT=443 HOSTNAME="<fqdn>" STORENAME="<store>" /qn`
3. 설치 후 `https://<fqdn>/` Landing Page 접속, 브라우저 자물쇠 정상 확인

## 운영 중 HTTP → HTTPS 전환 / 인증서 교체
1. **사전 백업**: 모든 서비스의 `appsettings.json`, DATADIR — `scripts/Backup-ToscaServer.ps1`
2. 새 인증서를 `LocalMachine\My`에 설치, 요구사항 검증(`Test-ToscaServerCertificate.ps1`)
3. **Service Configuration** 실행 → Gateway(및 HTTPS가 필요한 서비스)의 프로토콜을 HTTPS로, 인증서 Thumbprint와 Gateway 포트 지정 ✅
4. 서비스 재시작 → Landing Page 접속 확인
5. 클라이언트 측 변경
   - Commander: Tosca Server URL을 `https://`로 변경 (Settings / 프로젝트 연결 정보) ⚠️
   - DEX Agent 설정의 서버 URL 변경 ⚠️
   - Execution Client/CI: URL 변경 + 서버 인증서를 실행 머신의 **신뢰할 수 있는 루트**에 추가(✅ Windows), Linux는 `--caCertificate`(PEM) 지정 ✅
   - 방화벽: 443 허용, 80 차단 또는 리다이렉트 정책 결정
6. 이전 인증서는 만료 전까지 보관 후 제거 (롤백 대비)

### 롤백
- Service Configuration에서 이전 Thumbprint/HTTP로 되돌리거나, 백업한 `appsettings.json` 복원 후 서비스 재시작

## 인증서 갱신 운영 (만료 사고 방지)
- 만료 30일 전 알림: `scripts/Get-ToscaServerHealth.ps1`가 Gateway 인증서 만료일을 확인하고 경고
- 갱신 시 **Thumbprint가 바뀌므로** Service Configuration에서 새 Thumbprint를 반드시 재지정 ⚠️ (가장 흔한 장애 원인)
- 갱신 절차는 위 "인증서 교체"와 동일

## 역방향 프록시 / 로드밸런서 뒤에 둘 때 ⚠️
- TLS 종료를 프록시에서 할 경우에도, Tosca Server가 인식하는 외부 URL(HOSTNAME)과 프록시 FQDN이 일치해야 리다이렉트·토큰 발급(issuer)이 정상 동작합니다.
- WebSocket/긴 요청 타임아웃(실행 결과 업로드, 대용량 파일)을 넉넉히 설정
- 가능하면 프록시 없이 Gateway에서 직접 TLS를 종료하는 공식 구성을 우선합니다.

## 클라이언트에서 HTTPS 확인 명령
```powershell
# TLS 핸드셰이크와 인증서 정보 (PowerShell 7+)
$u = 'https://tosca.corp.local/'
try { Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 15 | Select-Object StatusCode } catch { $_.Exception.Message }

# 포트 연결 확인
Test-NetConnection tosca.corp.local -Port 443

# 서버 인증서 체인 확인 (클라이언트 신뢰 여부)
$tcp = [Net.Sockets.TcpClient]::new('tosca.corp.local', 443)
$ssl = [Net.Security.SslStream]::new($tcp.GetStream(), $false, { $true })
$ssl.AuthenticateAsClient('tosca.corp.local')
$cert = [Security.Cryptography.X509Certificates.X509Certificate2]::new($ssl.RemoteCertificate)
$cert | Select-Object Subject, Issuer, NotAfter, Thumbprint
$chain = [Security.Cryptography.X509Certificates.X509Chain]::new(); $chain.Build($cert)   # True = 신뢰됨
$ssl.Dispose(); $tcp.Dispose()
```

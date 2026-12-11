# 04. Tosca Server 설치

## 사전 요구사항 체크리스트
- [ ] ✅ Tosca Server 버전 = Tosca(Commander) 버전
- [ ] ✅ 로컬 관리자 권한
- [ ] ✅ 필요한 포트가 비어 있음 (Gateway 443/80, 서비스 포트, Consul 포트 → `06-ports-firewall.md`)
- [ ] ✅ .NET: 2023.x → .NET Framework 4.8 + .NET 6.0, 2024.1 → .NET Framework 4.8 + .NET 8, 2025.1 → .NET 8.0 Hosting Bundle, 2026.1 → .NET 10 Hosting Bundle.
      설치 중 OS 재부팅이 여러 번 일어날 수 있으므로, 재부팅을 통제하려면 **미리 수동 설치**
- [ ] ✅ Administration Console 또는 REST API를 쓰려면 **같은 서버에 Tosca(Commander)를 먼저 설치**. Tosca Server 이후에 설치했다면 재부팅
- [ ] ✅ 하드웨어 (2026.1 문서): RAM 16 GB, 디스크 200 GB
- [ ] DB: 공용 저장소용 MS SQL Server(2014~2022, Azure SQL Database ✅) 또는 Oracle. 운영은 Express/Developer 비권장 ✅
- [ ] HTTPS로 구축할 경우: 인증서 준비 완료(`05-server-http-https.md`) + Thumbprint 확보
- [ ] 서버 FQDN 결정 (예: `tosca.corp.local`) 및 DNS 등록 — 인증서 SAN과 일치해야 함
- [ ] 사전 점검 스크립트: `scripts/Test-ToscaPrerequisites.ps1 -Role Server -TargetVersion 2025.1`

## GUI 설치 절차 (14.2 이상 Gateway 기반 공통 흐름)
1. Support Hub에서 `Tricentis Tosca Server <버전>.exe` 다운로드 (Commander와 같은 버전)
2. 관리자 권한으로 실행 → 라이선스 동의
3. **설치 폴더(INSTALLDIR)** 와 **데이터/로그 폴더(DATADIR, 기본 `C:\ProgramData\TRICENTIS\ToscaServer`)** 지정
4. **프로토콜 선택**
   - HTTP: Gateway(Landing Page) 포트 지정(기본 80)
   - HTTPS: Gateway 포트(기본 443) + **인증서 Thumbprint** 입력 — ✅ HTTPS를 선택하면 설치 중 Thumbprint를 반드시 입력해야 다음 단계로 진행
5. 호스트 이름(HOSTNAME): 클라이언트가 접속할 FQDN (인증서 SAN에 포함)
6. 설치 완료 → 재부팅 요구 시 재부팅
7. 브라우저로 Landing Page 접속: `https://<FQDN>:<port>/` → 로그인
8. ✅ 기본 Admin 계정은 이메일이 없어 **자기 비밀번호를 재설정할 수 없음** → 즉시 별도 관리자 계정을 생성하고 Admin 비밀번호를 안전하게 보관
9. Service Configuration에서 서비스 상태 확인 → 필요한 서비스(AOS, DEX Server 등) 구성
10. 상태 점검: `scripts/Get-ToscaServerHealth.ps1 -GatewayUrl https://<FQDN>`

## 무인(silent) 설치
- ✅ 구문 (2025.1 문서):
```bat
"Tricentis Tosca Server 2025.1.0.exe" /s THUMBPRINT="<인증서 Thumbprint>" LANDINGPAGE_PORT=443 HOSTNAME="<FQDN>" STORENAME="<저장소 이름>" /qn
```
- ✅ HTTP로 설치 (2024.1 문서):
```bat
"Tricentis Tosca Server 2024.1.0.exe" /s USE_HTTPS=0 LANDINGPAGE_PORT=80 /qn
```
- ✅ 인자

| 인자 | 의미 |
|------|------|
| `LANDINGPAGE_PORT` | **필수**. 모든 Tosca Server 서비스에 접근하는 Gateway 포트 |
| `THUMBPRINT` | HTTPS 인증서 지문 (공백 없는 16진수) |
| `HOSTNAME` | 클라이언트가 사용할 호스트 이름 |
| `STORENAME` | 인증서가 있는 저장소 이름 (문서 예시는 `Root`; 일반적으로 개인 저장소는 `My` ⚠️ 실제 인증서 위치와 일치시킬 것) |
| `USE_HTTPS=0` | 인증서 없이 HTTP로 설치 |
| `DATADIR` | 데이터·로그 폴더 |
| `INSTALLDIR` | 설치 폴더 |
| `DIAGNOSTICS` | Tosca Diagnostics 사용 여부 |

- 래퍼 스크립트: `scripts/Install-ToscaServer.ps1 -Installer <exe> -Protocol Https -Thumbprint <tp> -HostName <fqdn>`
- ⚠️ 인자 이름은 버전마다 바뀔 수 있습니다. 대상 버전의 "Install Tosca Server in unattended mode" 문서를 최종 확인하세요.

## 설치 후 기본 구성
1. **사용자/권한**: TUA(Tricentis User Administration, `https://<FQDN>/tua`)에서 사용자·그룹 생성, 필요 시 AD/SSO 연동 ⚠️
2. **API Access Token**: CI·Execution Client용 Client ID/Secret 발급(TUA) → `10-dex-ci-cd.md`
3. **프로젝트 연결**: Administration Console에서 공용 저장소(프로젝트) 등록/마이그레이션
4. **메일(알림)**: 2026.1부터 SMTP OAuth 2.0 지원 — Microsoft 365는 기본 인증 폐기(2026년 3월~)에 맞춰 OAuth로 구성 ✅
5. **백업 정책** 등록: `08-operations.md`

## 서비스 구성 변경 — Service Configuration
- ✅ GUI 도구 **Service Configuration**에서 서비스별 포트·HTTPS·인증서 Thumbprint·Gateway 포트를 변경
- ✅ 실제 값은 각 서비스 폴더의 `appsettings.json`에 저장 (기본 `C:\Program Files (x86)\TRICENTIS\Tosca Server\<서비스>\appsettings.json`)
- ✅ 각 서비스는 `appsettings.json`에서 같은 ClientSecret을 사용 — 수동 편집 시 서비스 간 불일치 주의
- ⚠️ 수동 편집 전 반드시 백업, 편집 후 해당 서비스 재시작

## 서비스 시작/중지 (PowerShell)
```powershell
# Tosca/Tricentis 관련 서비스 목록 (이름은 버전마다 다르므로 패턴으로 조회)
Get-Service | Where-Object { $_.DisplayName -match 'Tricentis|Tosca' } |
  Sort-Object DisplayName | Format-Table Status, StartType, Name, DisplayName -AutoSize

# 전체 재시작 (점검 시간에만)
Get-Service | Where-Object { $_.DisplayName -match 'Tricentis|Tosca' -and $_.Status -eq 'Running' } | Restart-Service -Force
```
- ⚠️ 재시작 순서: 문제가 생기면 Gateway(Service Discovery 포함)를 먼저 올리고, 나머지 서비스를 시작한 뒤 Landing Page에서 상태 확인

## 14.1 이하 (IIS 기반 Tosca Server) 참고
- ✅ 모든 Tosca Server 기능은 HTTPS를 구성하기 전까지 기본 HTTP 바인딩을 사용
- ✅ HTTPS는 IIS 관리자에서 Tosca Server 웹사이트에 인증서를 바인딩한 뒤 서비스별 HTTPS 설정을 변경
- ⚠️ 이 세대는 지원 종료 가능성이 높으므로 신규 서버에 최신 LTS를 병렬 구축하고 이관하는 것을 권장

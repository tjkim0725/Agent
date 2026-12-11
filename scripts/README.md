# 운영 자동화 스크립트 (PowerShell)

모든 스크립트는 **Windows PowerShell 5.1 / PowerShell 7** 에서 동작하도록 작성되었고, 관리자 PowerShell에서 실행합니다.
변경을 일으키는 스크립트는 `-WhatIf`(미리보기)와 `-Confirm`을 지원합니다.

```powershell
# 실행 정책이 막혀 있으면 (현재 세션만)
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
```

| 스크립트 | 용도 | 변경 여부 |
|----------|------|-----------|
| `Test-ToscaPrerequisites.ps1` | 설치 전 점검: OS·권한·RAM·디스크·.NET(버전별)·재부팅 대기·포트 | 읽기 전용 |
| `Install-ToscaCommander.ps1` | Commander 무인 설치(`/s ... /qn`), 종료 코드 해석, 라이선스 서버 연결 | 설치 |
| `Install-ToscaServer.ps1` | Tosca Server 무인 설치(HTTP/HTTPS), 설치 전 인증서 검증 | 설치 |
| `New-ToscaServerCertificate.ps1` | 사내 CA용 CSR 생성 / 발급 인증서 설치 / 테스트용 자체 서명 | 인증서 저장소 |
| `Test-ToscaServerCertificate.ps1` | 인증서 요구사항 검증(SAN·EKU·개인 키·만료·체인), 원격 서버 인증서 검사(`-Url`) | 읽기 전용 |
| `Get-ToscaServerHealth.ps1` | 일일 점검: 서비스·Gateway·TLS 만료·디스크·로그 오류·License Server (`-Json`, `-Report`) | 읽기 전용 |
| `Test-ToscaLicense.ps1` | License Server 연결 점검, `-Connect`(connect-on-premise), `-ReturnAll`(return-all-licenses) | 선택적 |
| `Collect-ToscaLogs.ps1` | 지원 티켓용 로그·환경 정보 ZIP (설정 비밀값 마스킹) | 읽기 전용 |
| `Backup-ToscaServer.ps1` | 설정·UserStore·DATADIR·인증서 백업, `-CompareWith`로 업그레이드 전후 설정 비교 | 백업 파일 생성 |
| `Invoke-ToscaExecution.ps1` | Execution API로 TestEvent 실행 → 결과 XML 저장 → 실패 시 종료 코드 1 | 실행 트리거 |
| `Set-ToscaMcpClientConfig.ps1` | VS Code·Claude Desktop·Claude Code·Cursor·Codex에 Tosca MCP 구성 추가 | 설정 파일(백업 후) |

## 빠른 사용 예

```powershell
# 1) 서버 설치 전 점검
.\Test-ToscaPrerequisites.ps1 -Role Server -TargetVersion 2025.1

# 2) 사내 CA 인증서 요청 → 발급 → 설치 → 검증
.\New-ToscaServerCertificate.ps1 -Mode Csr -DnsName tosca.corp.local,tosca -OutputPath C:\certs
.\New-ToscaServerCertificate.ps1 -AcceptCertificate C:\certs\tosca.cer
.\Test-ToscaServerCertificate.ps1 -Thumbprint <TP> -HostName tosca.corp.local

# 3) HTTPS로 서버 설치
.\Install-ToscaServer.ps1 -Installer '.\Tricentis Tosca Server 2025.1.0.exe' -Protocol Https -Thumbprint <TP> -HostName tosca.corp.local

# 4) 일일 점검 (작업 스케줄러에 등록 가능)
.\Get-ToscaServerHealth.ps1 -GatewayUrl https://tosca.corp.local/ -LicenseServer licsrv.corp.local -Report D:\health\today.md

# 5) CI에서 TestEvent 실행
$env:TOSCA_CLIENT_ID = '<id>'; $env:TOSCA_CLIENT_SECRET = '<secret>'   # CI 비밀 변수로 주입
.\Invoke-ToscaExecution.ps1 -ToscaServerUrl https://tosca.corp.local -ProjectName MyProject -Events Nightly_Regression

# 6) VS Code에 Commander MCP 연결
.\Set-ToscaMcpClientConfig.ps1 -Client VSCode -Target Commander -ProjectPath C:\src\tosca-tests
```

## 일일 점검을 작업 스케줄러에 등록

```powershell
$action  = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -File D:\ops\Get-ToscaServerHealth.ps1 -GatewayUrl https://tosca.corp.local/ -Report D:\health\latest.md'
$trigger = New-ScheduledTaskTrigger -Daily -At 7:30am
Register-ScheduledTask -TaskName 'Tosca Daily Health' -Action $action -Trigger $trigger -User 'SYSTEM' -RunLevel Highest
```

종료 코드: `Get-ToscaServerHealth.ps1` 0=PASS, 1=WARN, 2=FAIL / 나머지 점검 스크립트 0=통과, 1=실패

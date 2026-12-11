# 운영 자동화 스크립트 (PowerShell)

모든 스크립트는 **Windows PowerShell 5.1 / PowerShell 7** 에서 동작하도록 작성되었고, 관리자 PowerShell에서 실행합니다.
변경을 일으키는 스크립트는 `-WhatIf`(미리보기)와 `-Confirm`을 지원합니다.

> **파일 인코딩 — UTF-8 BOM 유지**: 스크립트에 한국어가 있으므로 모든 `.ps1`은 **UTF-8(BOM 포함)** 으로 저장되어 있습니다.
> Windows PowerShell 5.1은 BOM이 없는 파일을 시스템 코드 페이지(한국어 Windows는 949)로 읽어 **구문 오류로 실행 전에 실패**합니다.
> 스크립트를 편집·복사할 때 BOM을 지우지 마십시오(VS Code: 오른쪽 아래 인코딩 → "Save with Encoding" → *UTF-8 with BOM*, 메모장: *UTF-8(BOM)*).
> 확인: `Get-Content .\Backup-ToscaServer.ps1 -Encoding Byte -TotalCount 3` 결과가 `239 187 191` 이면 정상.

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
| `Collect-ToscaLogs.ps1` | 지원 티켓용 로그·환경 정보 ZIP (`-IncludeConfig` 시 JSON을 파싱해 비밀값 마스킹) | 읽기 전용 |
| `Backup-ToscaServer.ps1` | 설정·UserStore·DATADIR·인증서 백업(실패 시 `_FAILED` 표시·종료 코드 1), `-CompareWith`로 업그레이드 전후 설정 비교 | 백업 파일 생성 (`-StopServices` 시 서비스 일시 중지) |
| `Invoke-ToscaExecution.ps1` | Execution API로 TestEvent 실행 → 결과 수신·JUnit 검증 → 종료 코드 0~5 (아래 표) | 실행 트리거 |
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

# (사내 CA가 없을 때 테스트용 자체 서명)
.\New-ToscaServerCertificate.ps1 -Mode SelfSigned -DnsName tosca.corp.local,tosca -OutputPath C:\certs -TrustOnThisMachine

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

## 종료 코드

| 스크립트 | 종료 코드 |
|----------|-----------|
| `Get-ToscaServerHealth.ps1` | 0=PASS, 1=WARN, 2=FAIL |
| `Invoke-ToscaExecution.ps1` | 0=전체 결과 검증·실패 없음, 1=테스트 실패, 2=실행 Error/Cancelled, 3=폴링 시간 초과, 4=결과 수집 실패(206 부분 결과·깨진 XML·testcase 없음), 5=요청·설정 오류 |
| `Backup-ToscaServer.ps1` | 0=백업 완료(이후 보존 기간 지난 백업 정리), 1=백업 실패(`<폴더>_FAILED`, 이전 백업 유지) |
| 그 밖의 점검 스크립트 | 0=통과, 1=실패 |

## Invoke-ToscaExecution — 성공 판정과 결과 파일

- 종료 코드 0은 **전체 결과(HTTP 200)를 받고, JUnit XML로 검증되고(testcase 1개 이상), 실패 testcase가 없을 때만** 반환합니다.
  결과가 아직 준비되지 않으면 `-ResultWaitSec`(기본 300초) 동안 `-ResultRetryIntervalSec`(15초) 간격으로 다시 조회합니다.
- 결과 파일 (`-ResultsFolder` 기준)

| 파일 | 의미 |
|------|------|
| `<id>_results.xml` | 검증된 전체 결과 — CI에서 JUnit으로 게시할 파일은 이것뿐 |
| `incomplete\<id>_results.partial.xml` | 부분 결과(HTTP 206, 시간 초과·Error 시 `?partial=true`) — 진단용 |
| `incomplete\<id>_results.invalid.xml` | HTTP 200이지만 JUnit으로 검증되지 않은 응답 — 진단용 |

- CI 게시 패턴은 `results/*_results.xml`로 두고 "결과 없음"을 실패로 설정합니다(Jenkins `allowEmptyResults: false`, Azure DevOps `failTaskOnMissingResultsFile: true`).
  공식 `tosca_execution_client.ps1`은 실행이 Completed이면 부분 결과·결과 없음에도 0으로 끝나므로, 그대로 쓸 때는 별도 검증이 필요합니다 → `knowledge/10-dex-ci-cd.md`.
- 이미 끝난 실행의 결과만 다시 받기: `.\Invoke-ToscaExecution.ps1 -ToscaServerUrl <url> -FetchResultsOnly -ExecutionId <id> -ResultWaitSec 600`

## Backup-ToscaServer — 서비스 중지와 실패 처리

- `-StopServices`: Tosca 서비스를 하나씩 중지하며 **중지에 성공한 서비스를 즉시 기록**하고, 중간에 실패해도 `finally`에서 기록된 서비스를 모두 다시 시작한 뒤
  `-ServiceStartTimeoutSec`(기본 120초) 안에 Running이 되는지 확인합니다. 재시작되지 않은 서비스는 실패 사유에 기록됩니다.
- 다음 중 하나라도 있으면 백업은 **실패**: 서비스 중지/재시작 실패, 설정 파일 0개, robocopy 종료 코드 8 이상, `-IncludeDataDir`인데 DATADIR 없음, 인증서 미발견·PFX 내보내기 실패.
  실패 시 폴더 이름을 `ToscaServer_<시각>_FAILED`로 바꾸고 `manifest.json`의 `status`=`failed`, `problems`에 사유를 남기며 **이전 백업은 지우지 않습니다**(종료 코드 1).
- 보존 기간(`-KeepDays`) 정리는 새 백업이 성공했을 때만, 폴더 이름의 시각 기준으로 수행합니다.
- 인증서 PFX: 작업 스케줄러 등 비대화형 실행에서는 `-PfxPassword`(SecureString)를 넘겨야 합니다. 비밀번호를 스크립트에 평문으로 두지 말고
  자격 증명 관리자·비밀 금고에서 읽어 전달하십시오. 비대화형인데 `-PfxPassword`가 없으면 입력을 기다리지 않고 실패로 끝납니다.

## Collect-ToscaLogs — 비밀값 마스킹

- `-IncludeConfig`: 설치 폴더 아래 `appsettings*.json`을 **파싱해서** 키 이름에 `password/pwd/secret/token/apikey/key/credential/connectionstring`이 들어간 항목의
  값을 하위 항목까지 모두 `***MASKED***`로 바꿉니다. 따라서 `ConnectionStrings` 아래의 `DefaultConnection` 같은 중첩 값도 마스킹됩니다.
  키 이름과 관계없이 `Password=`/`Pwd=`가 들어간 문자열 값도 마스킹합니다.
- JSON으로 파싱되지 않는 설정 파일은 ZIP에 **넣지 않고** `config_masked\_excluded.txt`에 이름만 남깁니다.
- 수집 기간 안에 바뀐 ProgramData/AppData의 파일 중 JSON은 같은 방식으로 마스킹하고, 그 밖의 파일(.log/.txt 등)은 `Password=…`/`Pwd=…` 패턴만 마스킹합니다. ⚠️ 로그에 다른 형태의 비밀값이 남을 수 있으므로 ZIP을 외부로 보내기 전 한 번 검토하십시오.

## PowerShell 7 환경에서 Windows PowerShell 5.1을 띄울 때

⚠️ PowerShell 7 세션이나 PowerShell 7에서 시작된 도구(CI 에이전트, 스케줄러 래퍼 등)를 거쳐 `powershell.exe`를 실행하면,
PowerShell 7의 모듈 경로가 `PSModulePath`에 섞여 5.1이 `Get-FileHash` 같은 모듈 명령을 찾지 못할 수 있습니다(이 저장소 CI에서 확인).
`Backup-ToscaServer.ps1`은 해시를 .NET으로 계산해 영향을 받지 않지만, 다른 스크립트에서 "명령을 찾을 수 없음" 오류가 나면
시작 메뉴의 Windows PowerShell에서 실행하거나 `cmd /c "set PSModulePath=&& powershell -NoProfile -File .\<스크립트>.ps1 ..."`처럼
`PSModulePath`를 비운 상태로 실행하십시오.

## 인증서 스크립트 실행 환경

`New-ToscaServerCertificate.ps1`과 `Backup-ToscaServer.ps1 -CertificateThumbprint`는 Windows PKI 모듈 cmdlet
(`New-SelfSignedCertificate`, `Export-Certificate`, `Export-PfxCertificate`, `Import-Certificate`)을 사용합니다.
⚠️ PowerShell 7에서는 OS 버전에 따라 PKI 모듈이 Windows PowerShell 호환 계층으로 로드되거나 일부 매개변수가 다르게 동작할 수 있으므로,
이 두 작업은 **Windows PowerShell 5.1(관리자)** 에서 실행하는 것을 권장합니다.

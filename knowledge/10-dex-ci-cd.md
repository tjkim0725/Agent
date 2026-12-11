# 10. 분산 실행(DEX)과 CI/CD

## DEX 구성요소
| 구성요소 | 역할 |
|----------|------|
| DEX Server (Distribution Server) | ✅ 실행 요청(TestEvent)을 받아 Agent에 분배, 결과 수집 |
| DEX Agent | ✅ 실행 머신에서 TBox로 테스트를 수행 (Commander 설치 시 `DexAgent` 기능) |
| AOS (Automation Object Service) | ✅ 실행에 필요한 테스트 데이터를 공용 저장소에서 제공. **Execution Client / Execution API는 AOS 기반 DEX에서만 동작** |
| DEX Monitor | 실행 현황 UI (Execution Client의 `creator` 값이 표시됨 ✅) |

- ✅ 실행 흐름: 요청 → Distribution Server의 ManagerService → AOS에서 테스트 데이터 조회 → DEX Agent에 실행 작업 분배
- ⚠️ 2026.1 LTS는 설치 후 DEX가 기본 비활성일 수 있음 → Service Configuration/Administration에서 DEX Server 활성화 여부 확인
- ✅ 2026.1 Patch 1: 업그레이드 후 사용자 지정 DEX Agent 설정을 수동 이관해야 하던 문제 수정(TOSCA-48665) → 2026.1로 올릴 때 Patch 1 이상 사용

## DEX 구축 절차 (AOS 사용, 표준)
1. Tosca Server에서 AOS와 DEX Server 서비스 활성화·정상 동작 확인 (Service Configuration)
2. Administration Console에서 프로젝트(공용 저장소)가 AOS에 연결되어 있는지 확인
3. 실행 머신에 Tosca 설치: `ADDLOCAL=TricentisTBox,DexAgent` (✅ 기능 이름) + 라이선스 연결
4. DEX Agent 설정: Tosca Server(Gateway) URL, Agent 특성(Characteristics: OS, 브라우저, 언어 등) ⚠️ 설정 화면/파일은 버전별 상이
5. 실행 머신 조건: 화면 잠금/화면보호기 해제, 해상도 고정, 자동 로그온된 대화형 세션(UI 테스트는 데스크톱 세션 필요) ⚠️
6. Commander에서 TestEvent 생성 → ExecutionList 연결 → 실행 → DEX Monitor에서 Agent 수신 확인

### 실행 머신 표준 설정 (UI 자동화 안정성) ⚠️
```powershell
# 화면보호기/잠금 해제 (그룹 정책이 우선)
reg add "HKCU\Control Panel\Desktop" /v ScreenSaveActive /t REG_SZ /d 0 /f
powercfg /change monitor-timeout-ac 0
powercfg /change standby-timeout-ac 0
# RDP 연결을 끊어도 세션이 잠기지 않게 하려면 tscon으로 콘솔 세션 전환 (관리자, RDP 세션 내에서)
# for /f "skip=1 tokens=3" %s in ('query user %USERNAME%') do tscon.exe %s /dest:console
```

## Tosca Execution Client (CI 트리거) ✅
- 공식 저장소: `github.com/Tricentis/ToscaExecutionClient` — Windows용 `tosca_execution_client.ps1`, Linux용 `tosca_execution_client.sh`
- 요구사항: **Tosca Server 15.2 LTS 이상**, Windows PowerShell 3.1+ / Linux curl 7.43+
- DEX 실행은 전체 기능 지원, Elastic Execution Grid는 `enqueueOnly`로 큐 등록만 지원
- HTTPS 사용 시: TUA에서 발급한 **Client ID/Secret 필수**, Windows는 Tosca Server 인증서를 **신뢰할 수 있는 루트**에 추가, Linux는 `--caCertificate <PEM>`

### 필수 파라미터
| 이름 | 설명 |
|------|------|
| `toscaServerUrl` | 예: `https://tosca.corp.local` |
| `projectName` | 이벤트가 있는 프로젝트 루트 이름 |
| `events` | 이벤트 이름 또는 uniqueId의 JSON 배열 문자열 (예: `'["Nightly_Regression"]'`) |
| `eventsConfigFilePath` | TCP·Agent 특성을 덮어쓰는 이벤트 구성 JSON 파일 (`events` 대신) — 형식은 Tosca 도움말 "Tosca Execution Clients" 참고 |

### 주요 옵션 (기본값)
`clientId`, `clientSecret`, `caCertificate`, `clientTimeout`(36000초), `pollingInterval`(60초), `requestTimeout`(180초),
`executionEnvironment`(`Dex`|`ElasticExecutionGrid`), `enqueueOnly`, `fetchResultsOnly` + `executionId`, `fetchPartialResults`,
`importResults`(true/false), `creator`(ToscaExecutionClient), `resultsFolderPath`(results), `resultsFileName`(`<executionId>_results.xml`), `logFolderPath`(logs), `debug`, `silent`

### 실행 예시 (Windows)
```powershell
.\tosca_execution_client.ps1 -toscaServerUrl "https://tosca.corp.local" -projectName "MyProject" `
  -events '["Nightly_Regression"]' -clientId $env:TOSCA_CLIENT_ID -clientSecret $env:TOSCA_CLIENT_SECRET `
  -importResults "true" -creator "Jenkins#$env:BUILD_NUMBER" -resultsFolderPath ".\tosca-results"
```

## Execution API (직접 호출) ✅
Execution Client가 사용하는 REST 호출 (공식 스크립트에서 확인):

| 단계 | 요청 |
|------|------|
| 1. 토큰 | `POST {url}/tua/connect/token` (form: `grant_type=client_credentials`, `client_id`, `client_secret`) → `access_token`, `expires_in` |
| 2. 큐 등록 | `POST {url}/automationobjectservice/api/execution/enqueue` (JSON: `ProjectName`, `ExecutionEnvironment`, `Events`, `ImportResult`, `Creator`) → `ExecutionId` |
| 3. 상태 | `GET {url}/automationobjectservice/api/execution/{executionId}/status` → `status` |
| 4. 결과 | `GET {url}/automationobjectservice/api/execution/{executionId}/results` (부분 결과: `?partial=true`) |

- 헤더: `X-Tricentis: OK`(공식 클라이언트가 모든 요청에 포함) + `Authorization: Bearer <access_token>`(HTTPS/인증 사용 시)
- 상태 값: `...Completed...`(완료), `Error`, `Cancelled` 이면 폴링 종료 (공식 클라이언트 동작)
- 이 저장소의 `scripts/Invoke-ToscaExecution.ps1`, MCP 도구 `execution_enqueue` / `execution_status` / `execution_results`가 이 흐름을 구현합니다.

## CI/CD 파이프라인 예시
> 공통 원칙: Client Secret은 CI 비밀 변수에 저장, 결과 XML을 테스트 리포트로 게시(⚠️ JUnit 형식으로 게시 가능한지 첫 실행 때 확인), 파이프라인 종료 시 필요하면 라이선스 반환

### Jenkins (Windows 에이전트, Declarative)
```groovy
pipeline {
  agent { label 'windows' }
  environment { TOSCA_URL = 'https://tosca.corp.local' }
  stages {
    stage('Tosca Regression') {
      steps {
        withCredentials([usernamePassword(credentialsId: 'tosca-api-token',
                         usernameVariable: 'TOSCA_CLIENT_ID', passwordVariable: 'TOSCA_CLIENT_SECRET')]) {
          powershell '''
            .\\tosca_execution_client.ps1 -toscaServerUrl $env:TOSCA_URL -projectName "MyProject" `
              -events '["Nightly_Regression"]' -clientId $env:TOSCA_CLIENT_ID -clientSecret $env:TOSCA_CLIENT_SECRET `
              -creator "Jenkins#$env:BUILD_NUMBER" -resultsFolderPath "tosca-results"
            exit $LASTEXITCODE
          '''
        }
      }
    }
  }
  post { always { junit allowEmptyResults: true, testResults: 'tosca-results/*.xml' } }
}
```

### Azure DevOps
```yaml
trigger: none
schedules:
  - cron: "0 18 * * 1-5"
    displayName: Nightly Tosca
    branches: { include: [ main ] }
pool: { name: 'Tosca-Windows' }
steps:
  - powershell: |
      .\tosca_execution_client.ps1 -toscaServerUrl "$(TOSCA_URL)" -projectName "MyProject" `
        -events '["Nightly_Regression"]' -clientId "$(TOSCA_CLIENT_ID)" -clientSecret "$(TOSCA_CLIENT_SECRET)" `
        -creator "ADO#$(Build.BuildId)" -resultsFolderPath "$(Build.ArtifactStagingDirectory)\tosca"
      exit $LASTEXITCODE
    displayName: Run Tosca TestEvent
  - task: PublishTestResults@2
    condition: always()
    inputs:
      testResultsFormat: JUnit
      testResultsFiles: '$(Build.ArtifactStagingDirectory)/tosca/*.xml'
```

### GitLab CI (Linux 러너 + 셸 클라이언트)
```yaml
tosca_regression:
  image: alpine:3.20
  before_script: [ "apk add --no-cache bash curl" ]
  script:
    - chmod u+x ./tosca_execution_client.sh
    - ./tosca_execution_client.sh --toscaServerUrl "$TOSCA_URL" --projectName "MyProject"
        --events '["Nightly_Regression"]' --clientId "$TOSCA_CLIENT_ID" --clientSecret "$TOSCA_CLIENT_SECRET"
        --caCertificate "$TOSCA_CA_PEM" --resultsFolderPath results
  artifacts:
    when: always
    reports: { junit: results/*.xml }
```

## 레거시: Tosca CI Client (ToscaCIClient) ⚠️
- 구버전 CI 방식. Commander의 `ToscaCI\Client` 폴더의 `ToscaCIClient.exe`가 DEX Server에 TestEvent를 큐잉하고 JUnit 결과를 기다림
- 신규 구축은 Execution Client/Execution API(15.2+) 사용 권장

## 실행 실패 1차 분류
| 상태 | 원인 후보 | 조치 |
|------|-----------|------|
| 큐에 머묾 | 조건에 맞는 Agent 없음(특성 불일치), Agent 오프라인, 라이선스 부족 | DEX Monitor에서 Agent 상태/특성, 라이선스 풀 확인 |
| enqueue 401/403 | 토큰 오류, Client Secret 만료, 권한 | TUA에서 토큰 재발급·권한 확인 |
| enqueue 404/500 | URL 오타, AOS 비활성, 프로젝트 이름 불일치 | `toscaServerUrl`/`projectName`, AOS 서비스 상태 |
| SSL 오류 | 실행 머신이 서버 인증서를 신뢰하지 않음 | 루트 인증서 배포 / `--caCertificate` |
| 결과 미수신(timeout) | 실행 장시간, `clientTimeout` 부족 | `clientTimeout`·`pollingInterval` 조정, `fetchResultsOnly`로 재조회 |
| UI 테스트만 실패 | 잠긴 세션, 해상도, 브라우저 버전 | 실행 머신 표준 설정, 브라우저 지원 범위(패치 노트) 확인 |

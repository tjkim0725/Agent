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
- 결과 응답 코드: **200 = 전체 결과**, **206 = 일부 결과만**(취소된 이벤트, 구성 오류 등 — 공식 클라이언트는 경고만 남김)
- 이 저장소의 `scripts/Invoke-ToscaExecution.ps1`, MCP 도구 `execution_enqueue` / `execution_status` / `execution_results`가 이 흐름을 구현합니다.

### CI 성공 판정 주의 — 공식 클라이언트의 종료 코드 ✅
공식 `tosca_execution_client.ps1/.sh`(GitHub `Tricentis/ToscaExecutionClient`, 2025-12 커밋 소스에서 확인)의 종료 코드는 **실행 상태만** 반영합니다.

| 상황 | 공식 클라이언트 | `scripts/Invoke-ToscaExecution.ps1` |
|------|-----------------|--------------------------------------|
| Completed + 결과 200 + 실패 테스트 없음 | 0 | **0** → `<id>_results.xml` |
| Completed + 결과 200 + 실패/오류 테스트 있음 | 0 (결과 파일로만 알 수 있음) | **1** → `<id>_results.xml` |
| 실행 상태 Error / Cancelled | 1 | **2** (부분 결과 보존) |
| 상태 폴링 시간 초과 | 1 | **3** (부분 결과 보존) |
| Completed + 결과 **206(부분)** | **0**, 부분 결과를 `<id>_results.xml`로 저장 | **4** → `incomplete\<id>_results.partial.xml` |
| Completed + 결과 없음 / 깨진 XML / testcase 0개 | **0** (파일 없음 또는 받은 내용 그대로 저장) | **4** → `incomplete\<id>_results.invalid.xml` |
| 토큰·큐 등록·요청 오류 | 1 | **5** |

- 공식 클라이언트만 쓰면 **결과를 다 받지 못해도 파이프라인이 성공**할 수 있습니다. 게시 단계에서 "결과 없음"을 허용하면(Jenkins `allowEmptyResults: true` 등) 그대로 녹색이 됩니다.
- 권장: Windows 에이전트는 `Invoke-ToscaExecution.ps1`의 종료 코드로 게이트를 걸고, 게시 대상은 검증된 `*_results.xml`만 둡니다.
  부분·무효 결과는 `incomplete\` 하위 폴더에 보존되어 게시 패턴(`results/*.xml`)에 섞이지 않습니다.
- 결과 준비가 늦는 환경은 `-ResultWaitSec`(기본 300초)·`-ResultRetryIntervalSec`(15초)를 늘립니다. 공식 클라이언트를 계속 쓸 경우 아래 GitLab 예시처럼 **결과 검증 단계**를 따로 둡니다.

## CI/CD 파이프라인 예시
> 공통 원칙
> - Client Secret은 CI 비밀 변수에 저장 (명령줄 인수보다 환경 변수 `TOSCA_CLIENT_ID`/`TOSCA_CLIENT_SECRET` 권장)
> - **결과를 다 받지 못하면 실패**로 처리: 실행 단계의 종료 코드 + 결과 게시 단계에서 "결과 파일 없음"을 실패로 설정
> - ⚠️ 첫 실행 때 결과 XML이 CI의 JUnit 파서로 정상 게시되는지 확인. 파이프라인 종료 시 필요하면 라이선스 반환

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
            # 0=성공, 1=테스트 실패, 2=Error/Cancelled, 3=시간 초과, 4=결과 수집 실패, 5=요청 오류
            .\\scripts\\Invoke-ToscaExecution.ps1 -ToscaServerUrl $env:TOSCA_URL -ProjectName "MyProject" `
              -Events Nightly_Regression -Creator "Jenkins#$env:BUILD_NUMBER" -ResultsFolder "tosca-results"
            exit $LASTEXITCODE
          '''
        }
      }
    }
  }
  post {
    always {
      // 검증된 전체 결과만 게시. 결과 파일이 없으면 게시 단계도 실패
      junit allowEmptyResults: false, testResults: 'tosca-results/*_results.xml'
      archiveArtifacts allowEmptyArchive: true, artifacts: 'tosca-results/incomplete/*.xml'
    }
  }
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
      .\scripts\Invoke-ToscaExecution.ps1 -ToscaServerUrl "$(TOSCA_URL)" -ProjectName "MyProject" `
        -Events Nightly_Regression -Creator "ADO#$(Build.BuildId)" -ResultsFolder "$(Build.ArtifactStagingDirectory)\tosca"
      exit $LASTEXITCODE
    displayName: Run Tosca TestEvent
    env:
      TOSCA_CLIENT_ID: $(TOSCA_CLIENT_ID)
      TOSCA_CLIENT_SECRET: $(TOSCA_CLIENT_SECRET)   # 비밀 변수는 env로 명시해야 스크립트에 전달됨
  - task: PublishTestResults@2
    condition: always()
    inputs:
      testResultsFormat: JUnit
      testResultsFiles: '$(Build.ArtifactStagingDirectory)/tosca/*_results.xml'
      failTaskOnMissingResultsFile: true
      failTaskOnFailedTests: true
```

### GitLab CI (Linux 러너 + 공식 셸 클라이언트 + 결과 검증)
```yaml
tosca_regression:
  image: alpine:3.20
  before_script: [ "apk add --no-cache bash curl" ]
  script:
    - chmod u+x ./tosca_execution_client.sh
    - ./tosca_execution_client.sh --toscaServerUrl "$TOSCA_URL" --projectName "MyProject"
        --events '["Nightly_Regression"]' --clientId "$TOSCA_CLIENT_ID" --clientSecret "$TOSCA_CLIENT_SECRET"
        --caCertificate "$TOSCA_CA_PEM" --resultsFolderPath results --logFolderPath logs
    # 공식 클라이언트는 Completed이면 부분 결과(206)·결과 없음에도 0으로 끝나므로 직접 검증
    - ls results/*_results.xml >/dev/null 2>&1 || { echo "결과 파일 없음"; exit 4; }
    - grep -q "<testcase" results/*_results.xml || { echo "testcase 없음"; exit 4; }
    - if grep -q "Not all execution results" logs/*_ToscaExecutionClient.txt; then echo "부분 결과(206)"; exit 4; fi
  artifacts:
    when: always
    paths: [ logs/ ]
    reports: { junit: results/*_results.xml }
```
- 셸 클라이언트 로그 파일 이름은 `<yyyyMMdd>_ToscaExecutionClient.txt`, 206 응답 시 `Not all execution results have been returned` 경고를 남깁니다(공식 소스 기준).
- GitLab의 JUnit 리포트는 실패 테스트가 있어도 잡을 실패시키지 않으므로, 필요하면 `grep -Eq "<(failure|error)[ >/]" results/*_results.xml && exit 1` 같은 검사를 추가합니다.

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
| 결과 206(부분) / 종료 코드 4 | 일부 이벤트 취소, Agent 구성 오류, 결과 업로드 지연 | AOS·DEX Server·Agent 로그 확인, `-ResultWaitSec`을 늘려 `-FetchResultsOnly -ExecutionId <id>`로 재조회 |
| UI 테스트만 실패 | 잠긴 세션, 해상도, 브라우저 버전 | 실행 머신 표준 설정, 브라우저 지원 범위(패치 노트) 확인 |

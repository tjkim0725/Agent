# 14. 증상별 장애 해결

> 형식: `### [ID] 제목` + 키워드/증상/원인/확인/조치/근거. `diagnose` MCP 도구가 이 형식을 파싱합니다.
> 공통 1차 조치: `scripts/Get-ToscaServerHealth.ps1` 실행 → 결과와 함께 아래 항목을 대조. 지원 티켓이 필요하면 `scripts/Collect-ToscaLogs.ps1`.

## 설치 (INS)

### [INS-01] 무인 설치가 아무 메시지 없이 끝났는데 설치되지 않음
- **키워드**: silent, 무인 설치, /qn, exit code, 1603, 설치 실패, unattended
- **증상**: `/s ... /qn` 실행 후 프로그램 목록에 Tosca가 없음
- **원인**: 관리자 권한 없음, 종료 코드 미확인(1603 치명적 오류, 1618 다른 설치 진행 중), 재부팅 대기 상태, 인자 오타
- **확인**: `Start-Process ... -Wait -PassThru`의 `ExitCode`, `%TEMP%`의 MSI 로그, 보류 중인 재부팅(`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending`)
- **조치**: 관리자 PowerShell로 재실행, 재부팅 후 재시도, 인자를 공식 문서와 대조, `scripts/Install-ToscaCommander.ps1`로 종료 코드 해석
- **근거**: ✅ Start-Process/ExitCode 방식은 공식 문서, 종료 코드 의미는 ⚠️ Windows Installer 표준

### [INS-02] 설치 중 여러 번 재부팅되거나 .NET 설치에서 멈춤
- **키워드**: .NET, Hosting Bundle, 재부팅, reboot, prerequisite, 사전 요구사항
- **증상**: 설치 프로그램이 .NET 단계에서 멈추거나 반복 재부팅
- **원인**: .NET Framework 4.8 / .NET 6·8·10 Hosting Bundle 설치가 재부팅을 요구, 폐쇄망에서 재배포 패키지 다운로드 불가
- **확인**: `Test-ToscaPrerequisites.ps1`로 설치된 .NET 런타임 확인
- **조치**: 버전에 맞는 .NET을 **미리 수동 설치**(2023.x: 4.8+6.0, 2024.1: 4.8+8, 2025.1: 8.0 Hosting Bundle, 2026.1: 10 Hosting Bundle) 후 재부팅하고 Tosca 설치
- **근거**: ✅ 공식 문서(수동 사전 설치로 재부팅 통제 가능)

### [INS-03] Administration Console/REST API가 동작하지 않음 (Tosca Server 설치 후)
- **키워드**: Administration Console, REST API, 설치 순서, Commander 미설치
- **증상**: Administration Console 또는 REST API 서비스 오류
- **원인**: 같은 서버에 Tosca(Commander)를 먼저 설치하지 않았거나, 나중에 설치하고 재부팅하지 않음
- **확인**: 서버에 Tosca Commander 설치 여부, 설치 순서
- **조치**: 같은 버전의 Tosca를 서버에 설치하고 재부팅
- **근거**: ✅ 공식 문서

## Tosca Server (SRV)

### [SRV-01] Landing Page 접속 불가 (연결 거부/시간 초과)
- **키워드**: landing page, gateway, 접속 불가, connection refused, timeout, 443, 80
- **증상**: 브라우저에서 `https://<server>/` 접속 실패
- **원인**: Gateway 서비스 중지, 포트 충돌(IIS 등), 방화벽 차단, DNS 오류
- **확인**: `Get-Service *Tricentis*,*Tosca*`, `Test-NetConnection <server> -Port 443`, `netsh http show sslcert`, 포트 점유 프로세스(`06-ports-firewall.md`)
- **조치**: Gateway 서비스 시작, 충돌 서비스 바인딩 제거 또는 Gateway 포트 변경(Service Configuration), 방화벽 443 허용, DNS 등록
- **근거**: ✅ Gateway가 단일 진입점 / ⚠️ 원인 목록은 현장 경험

### [SRV-02] 서비스는 Running인데 기능이 안 됨 (Service Discovery 문제)
- **키워드**: service discovery, consul, 8500, 서비스 등록, unhealthy, 일부 기능 오류
- **증상**: 특정 기능(프로젝트 목록, 실행 등)만 오류, 로그에 서비스를 찾지 못한다는 메시지
- **원인**: Consul(Service Discovery) 포트 충돌·차단, 서비스 시작 순서 문제
- **확인**: Consul 포트(8500/8300/8301/8302/8600) 점유 여부, Gateway 로그
- **조치**: 포트 충돌 제거 → Gateway 재시작 → 나머지 서비스 재시작
- **근거**: ✅ Gateway가 Consul 기반 Service Discovery 포함 / ⚠️ 포트 번호는 Consul 기본값

### [SRV-03] 기본 Admin 비밀번호를 잊어버림 / 재설정 불가
- **키워드**: admin, 비밀번호, password reset, 로그인 불가, TUA
- **증상**: Admin 비밀번호 재설정 메일을 받을 수 없음
- **원인**: 기본 Admin 계정에 유효한 이메일이 없어 자기 비밀번호를 재설정할 수 없음
- **확인**: 다른 관리자 계정 존재 여부
- **조치**: 다른 관리자 계정으로 Admin 비밀번호 재설정. 관리자 계정이 없다면 Tricentis 지원 요청. 예방: 설치 직후 대체 관리자 계정 생성
- **근거**: ✅ 공식 문서

### [SRV-04] 로그인 시 "Invalid Credentials" (NoMatchingPrincipalException)
- **키워드**: invalid credentials, NoMatchingPrincipalException, 로그인 실패, authentication service
- **증상**: 올바른 계정인데 Tosca Server 로그인 실패
- **원인**: 사용자 저장소(UserStore.db)·외부 IdP 연동 불일치, 사용자 비활성화
- **확인**: `C:\ProgramData\TRICENTIS\Logs\AuthenticationService\` 로그, TUA에서 사용자 상태
- **조치**: TUA에서 사용자 확인·재활성화, IdP 매핑 확인, 필요 시 지원 티켓(로그 첨부)
- **근거**: ⚠️ (SAP KB 3642026에 동일 증상 사례)

### [SRV-05] 업그레이드 후 사용자 정의 설정이 사라짐
- **키워드**: 업그레이드, appsettings.json, 설정 초기화, 포트 변경됨
- **증상**: 업그레이드 후 포트·타임아웃 등 수동 변경값이 기본값으로 돌아감
- **원인**: 설치 프로그램이 서비스 `appsettings.json`을 갱신
- **확인**: `Backup-ToscaServer.ps1`가 만든 이전 사본과 비교
- **조치**: Service Configuration으로 재적용(직접 편집보다 우선), 업그레이드 런북에 "설정 백업·비교" 단계 포함
- **근거**: ⚠️

### [SRV-06] 메일 알림이 발송되지 않음 (Microsoft 365)
- **키워드**: 메일, SMTP, 알림, notification, OAuth, basic auth
- **증상**: 비밀번호 재설정·알림 메일 미발송
- **원인**: Microsoft의 SMTP 기본 인증 폐기(2026년 3월~)
- **확인**: Notification 서비스 로그
- **조치**: 2026.1 이상에서 메일 설정을 OAuth 2.0으로 구성, 구버전은 사내 SMTP 릴레이 사용 검토
- **근거**: ✅ 2026.1 Key Features

## HTTPS / 인증서 (TLS)

### [TLS-01] HTTPS 설치 단계에서 진행이 안 됨
- **키워드**: thumbprint, HTTPS 설치, 인증서 선택, 다음 버튼
- **증상**: 설치 마법사에서 HTTPS 선택 후 다음 단계로 못 감
- **원인**: Thumbprint 미입력/오타(공백·숨은 문자), 인증서가 LocalMachine 저장소에 없음
- **확인**: `Get-ChildItem Cert:\LocalMachine\My | Select Thumbprint, Subject, HasPrivateKey`
- **조치**: Thumbprint를 PowerShell에서 복사(공백 제거, 숨은 유니코드 문자 주의), 인증서를 LocalMachine\My에 설치
- **근거**: ✅ HTTPS 시 Thumbprint 입력 필수

### [TLS-02] 브라우저/클라이언트 인증서 오류 (이름 불일치·신뢰 안 됨)
- **키워드**: 인증서 오류, NET::ERR_CERT, SAN, 이름 불일치, untrusted, SSL, trust
- **증상**: 브라우저 경고, Commander/Execution Client SSL 오류
- **원인**: SAN에 접속 호스트 이름 없음, 중간 CA 누락, 자체 서명 인증서가 클라이언트 루트에 없음
- **확인**: `scripts/Test-ToscaServerCertificate.ps1 -Thumbprint <tp> -HostName <fqdn>`, 클라이언트에서 체인 확인(`05-server-http-https.md`)
- **조치**: SAN에 FQDN 포함하여 재발급, 체인 설치, 루트 인증서 GPO 배포, Linux CI는 `--caCertificate`
- **근거**: ✅ 인증서 요구사항(SAN, EKU, 개인 키)

### [TLS-03] 인증서 갱신 후 Tosca Server 전체 장애
- **키워드**: 인증서 갱신, 만료, renew, thumbprint 변경, expired
- **증상**: 갱신 직후 또는 만료일에 Gateway 접속 불가
- **원인**: 새 인증서의 Thumbprint를 Service Configuration에 재지정하지 않음 / 만료
- **확인**: 서비스 설정의 Thumbprint vs 저장소의 새 인증서 Thumbprint
- **조치**: Service Configuration에서 새 Thumbprint 지정 → 서비스 재시작. 만료 30일 전 모니터링(`Get-ToscaServerHealth.ps1`)
- **근거**: ✅ Thumbprint 기반 구성 / ⚠️ 장애 패턴

### [TLS-04] 개인 키 관련 오류로 HTTPS 바인딩 실패
- **키워드**: private key, 개인 키, exportable, keyset, 권한
- **증상**: 서비스 시작 실패, 로그에 키/키셋 접근 오류
- **원인**: 개인 키 없음, 내보내기 불가로 가져옴, 서비스 계정의 키 읽기 권한 부족
- **확인**: `HasPrivateKey`, 인증서 MMC → 개인 키 관리
- **조치**: 개인 키 포함 PFX를 `-Exportable`로 다시 가져오기, 서비스 계정에 개인 키 읽기 권한 부여
- **근거**: ✅ 개인 키 보유·exportable 요구(16.0 문서) / ⚠️ 권한 부분

### [TLS-05] Execution Client가 HTTPS에서 401/인증 오류
- **키워드**: execution client, https, client id, client secret, 401, token
- **증상**: HTTP에선 되던 CI 실행이 HTTPS 전환 후 실패
- **원인**: HTTPS에서는 Client ID/Secret 필수
- **확인**: `/tua/connect/token` 호출 응답
- **조치**: TUA에서 API Access Token 발급 → `-clientId` `-clientSecret` 지정, 서버 인증서 신뢰 설정
- **근거**: ✅ ToscaExecutionClient README

## 라이선스 (LIC)

### [LIC-01] "No valid license" / 라이선스를 찾을 수 없음
- **키워드**: no valid license, 라이선스 없음, license not found, 라이선스 오류
- **증상**: Commander 시작 또는 실행 시 라이선스 오류
- **원인**: 잘못된 라이선스 대상(Cloud/On-prem), 풀 소진, 서버 접근 불가, 계정 권한
- **확인**: Tosca License Configuration의 연결 정보, Tosca License Administration 사용 현황, `Test-ToscaLicense.ps1`
- **조치**: 올바른 서버로 재연결(`ToscaLicenseConfiguration.exe connect-on-premise -a <host> -o 7070`), 유휴 라이선스 반환
- **근거**: ✅ 도구·명령 / ⚠️ 원인 목록

### [LIC-02] On-premise License Server에 연결되지 않음
- **키워드**: license server, 7070, 연결 실패, on-premise, 방화벽
- **증상**: 서버 주소 입력 후 연결 실패
- **원인**: 7070 차단, License Server 서비스 중지, 포트 변경, 프록시
- **확인**: `Test-NetConnection <licsrv> -Port 7070`, 서버의 서비스 상태
- **조치**: 방화벽 7070 허용, 서비스 시작, 실제 포트 확인 후 재연결
- **근거**: ✅ 기본 포트 7070

### [LIC-03] 반환한 라이선스가 다른 머신에서 바로 안 잡힘
- **키워드**: 반환, deactivate, return, support hub, 지연
- **증상**: 비활성화 후에도 다른 머신에서 활성화 실패
- **원인**: Support Hub 반영 지연(최대 3시간)
- **확인**: 경과 시간
- **조치**: 최대 3시간 대기 후 재시도
- **근거**: ✅ 공식 문서

### [LIC-04] 실행 머신이 라이선스를 오래 점유
- **키워드**: 점유, 1일, 라이선스 부족, return-all-licenses, CI
- **증상**: 실행이 끝났는데도 라이선스가 반환되지 않아 다른 사용자가 못 씀
- **원인**: Cloud/On-prem 라이선스는 기본 1일 단위 발급
- **확인**: License Administration 사용 현황
- **조치**: 테스트 사이클 종료 시 `ToscaLicenseConfiguration.exe return-all-licenses` 자동 실행(CI 후처리)
- **근거**: ✅ 공식 문서

### [LIC-05] 폐쇄망에서 라이선스 활성화
- **키워드**: 오프라인, offline, 폐쇄망, request file, response file, node-locked
- **증상**: 인터넷이 없는 환경에서 활성화 불가
- **원인**: 온라인 활성화 불가
- **확인**: 라이선스 유형(On-prem 서버 vs Node-locked)
- **조치**: License Server는 Offline 모드로 설치 → 요청 파일 생성 → 인터넷 PC에서 Support Hub 업로드 → 응답 파일로 활성화. Node-locked도 같은 방식
- **근거**: ✅ 공식 문서

## 워크스페이스·저장소 (WS)

### [WS-01] TCShell/TCAPI가 "workspace locked"로 실패
- **키워드**: workspace locked, 잠금, tws.txt, tcshell, tcapi
- **증상**: 배치 실행이 잠금 오류로 실패
- **원인**: Commander GUI가 워크스페이스를 열고 있음(`{workspace}.tws.txt` 배타 잠금), 비정상 종료 후 잠금 잔존
- **확인**: `Get-Process *Tosca*`, 잠금 파일 존재
- **조치**: Commander 종료 후 실행, GUI를 유지해야 하면 Remote Control/Commander MCP 사용, 잔존 잠금은 프로세스 종료 확인 후 파일명 변경
- **근거**: ✅ 잠금 파일·우회 경로

### [WS-02] 스키마 마이그레이션 실패
- **키워드**: schema migration, 마이그레이션, 권한, ALTER, 업그레이드, repository
- **증상**: Multi-user 저장소 업그레이드 중 오류
- **원인**: 연결 계정에 ALTER/CREATE/DELETE 권한 없음
- **확인**: DB 권한, 마이그레이션 로그
- **조치**: 권한 부여 후 **테스트 DB에서 재시도** → 운영 적용. 마이그레이션은 롤백 불가이므로 반드시 사전 백업
- **근거**: ✅ 공식 문서

### [WS-03] Check-in 안 된 변경이 다른 사용자에게 안 보임
- **키워드**: check-in, update all, 동기화, save, 반영 안 됨
- **증상**: 저장했는데 동료 화면에 반영 안 됨
- **원인**: Save는 로컬까지만, Check-in 필요. 받는 쪽은 Update All 필요
- **확인**: 객체 체크아웃 상태
- **조치**: 작성자 Check-in → 수신자 Update All
- **근거**: ✅ (`save_workspace` 동작 설명)

### [WS-04] 퇴사자가 Check-out한 객체 때문에 수정 불가
- **키워드**: check-out, 잠금, 퇴사자, revert checkout, 다른 사용자
- **증상**: 객체가 다른 사용자에게 체크아웃되어 편집 불가
- **원인**: 장기 미체크인
- **확인**: 객체의 체크아웃 사용자
- **조치**: 가능하면 해당 PC에서 Check-in, 불가하면 관리자 권한으로 Revert CheckOut(미체크인 변경 손실 고지)
- **근거**: ⚠️

## 실행·CI (DEX)

### [DEX-01] TestEvent가 큐에 머물고 실행되지 않음
- **키워드**: queue, 대기, agent, dex, 실행 안 됨, characteristics
- **증상**: DEX Monitor에서 대기 상태 지속
- **원인**: 조건에 맞는 Agent 없음(특성 불일치), Agent 오프라인, 라이선스 부족, DEX 비활성(2026.1)
- **확인**: DEX Monitor Agent 목록·특성, Agent 머신 서비스/프로세스, 라이선스
- **조치**: Agent 특성/TestEvent 조건 정렬, Agent 재시작, 라이선스 반환/확보, DEX Server 활성화 확인
- **근거**: ⚠️ (2026.1 DEX 기본 비활성 가능성 포함)

### [DEX-02] Execution Client enqueue 실패 (404/500)
- **키워드**: enqueue, 404, 500, aos, automationobjectservice, projectName
- **증상**: `failed to enqueue the execution`
- **원인**: URL/프로젝트 이름 오류, AOS 비활성, 이벤트 이름 오류
- **확인**: `-debug` 옵션으로 요청/응답 확인, AOS 서비스 상태
- **조치**: `toscaServerUrl`(경로 없이 루트), `projectName`(프로젝트 루트 이름) 수정, AOS 활성화
- **근거**: ✅ API 경로(`/automationobjectservice/api/execution/enqueue`)

### [DEX-03] UI 테스트가 DEX에서만 실패 (로컬은 성공)
- **키워드**: 잠금 화면, 해상도, RDP, 세션, 화면보호기, UI 실패
- **증상**: 로컬 실행 성공, Agent 실행 시 컨트롤 미식별
- **원인**: 잠긴 세션/최소화된 RDP, 해상도·배율 차이, 브라우저 버전 차이
- **확인**: Agent 머신 세션 상태, 해상도
- **조치**: 자동 로그온 + 화면보호기/잠금 해제, RDP 종료 시 `tscon`으로 콘솔 전환, 해상도 고정, 브라우저 버전 고정
- **근거**: ⚠️

### [DEX-04] 2026.1 업그레이드 후 DEX Agent 사용자 설정이 사라짐
- **키워드**: dex agent 설정, 업그레이드, 2026.1, TOSCA-48665, patch 1
- **증상**: 업그레이드 후 Agent 사용자 지정 설정 누락
- **원인**: 2026.1 초기 버전의 설정 이관 문제
- **확인**: 패치 수준
- **조치**: 2026.1 Patch 1 이상 적용
- **근거**: ✅ 2026.1 패치 노트(TOSCA-48665)

## MCP / AI 연동 (MCP)

### [MCP-01] Commander MCP에 연결 안 됨 (ECONNREFUSED 46248)
- **키워드**: mcp, 46248, econnrefused, connection refused, commander mcp, 연결 안 됨
- **증상**: IDE에서 tosca-commander 서버 오류
- **원인**: Commander 미실행·워크스페이스 미오픈, 2026.1 Patch 1 미만, MCP 애드인 비활성(Patch 1), 포트 변경
- **확인**: `Test-NetConnection 127.0.0.1 -Port 46248`, Commander 버전/패치
- **조치**: Commander+워크스페이스 열기, Patch 2 이상 적용(기본 활성화), Commander MCP 설정의 포트를 클라이언트 URL에 반영
- **근거**: ✅ (Patch 1 필수, Patch 2 기본 활성, 기본 포트 46248)

### [MCP-02] WSL/Dev Container의 AI 도구에서 Commander MCP 접근 불가
- **키워드**: wsl, container, localhost, 127.0.0.1, mirrored
- **증상**: Windows에서는 되는데 WSL의 Claude Code/Codex에서 연결 실패
- **원인**: WSL2 기본 NAT 네트워킹에서 127.0.0.1은 WSL 내부
- **확인**: WSL에서 `curl -s http://127.0.0.1:46248/mcp`
- **조치**: `%USERPROFILE%\.wslconfig`에 `[wsl2]` `networkingMode=mirrored` 후 `wsl --shutdown`, 또는 Windows 네이티브 클라이언트 사용
- **근거**: ⚠️

### [MCP-03] Tosca Cloud MCP 401 / 인증 반복
- **키워드**: tosca cloud, 401, unauthorized, okta, oauth, 재인증
- **증상**: 도구 호출 시 401
- **원인**: 토큰 만료, 로그인 미완료, SSO 정책
- **확인**: IDE MCP 서버 상태(needs-auth)
- **조치**: MCP 설정에서 서버 끄고 켜기 또는 재추가 → 브라우저 로그인, Copilot CLI는 `/mcp auth tosca-cloud`
- **근거**: ✅ 공식 Skills(tosca-cloud-connect)

### [MCP-04] mcp-remote가 실행되지 않음 (Claude Desktop/Codex)
- **키워드**: mcp-remote, npx, node, 56874, claude desktop, spawn
- **증상**: Claude Desktop에서 서버 시작 실패, `npx` 찾을 수 없음
- **원인**: Node.js 미설치/구버전, nvm으로 PATH 불일치, 56874 포트 사용 중, 사내 SSL 검사
- **확인**: `node -v`, `Get-NetTCPConnection -LocalPort 56874`
- **조치**: Node 18+ 설치, `command`에 node/npx 절대 경로, 포트 점유 프로세스 종료, `NODE_EXTRA_CA_CERTS`에 사내 루트 CA 지정
- **근거**: ✅ 56874·Node.js 필요 / ⚠️ 나머지

### [MCP-05] MCP 도구를 연속 호출하면 Commander가 멈춤
- **키워드**: freeze, 멈춤, 응답 없음, hang, 연속 호출
- **증상**: AI가 여러 도구를 빠르게 호출할 때 Commander 응답 없음
- **원인**: 2026.1 Patch 2 이전의 알려진 문제
- **확인**: 패치 수준
- **조치**: Patch 2 이상 적용
- **근거**: ✅ 2026.1 패치 노트

### [MCP-06] execute_test_suite 결과를 못 받음
- **키워드**: execute_test_suite, status, jobFound false, polling, 실행 결과
- **증상**: 상태 조회 시 `jobFound=false`
- **원인**: 잘못된 jobId 또는 완료 후 오래 지나 폐기됨
- **확인**: jobId
- **조치**: `jobFound=false`는 테스트 실패가 아님 → 실행 결과는 ExecutionList 로그에서 확인, 폴링은 `nextPollInSeconds`마다 끊김 없이 계속
- **근거**: ✅ 공식 tools-catalog

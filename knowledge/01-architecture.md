# 01. Tosca 구성요소와 아키텍처

## 전체 구성 한눈에 보기

```
                 ┌──────────────────────── 사용자 PC / 실행 머신 ───────────────────────┐
                 │  Tosca Commander (Windows 클라이언트)                                  │
                 │   ├─ TBox / XEngines (Web, SAP, API, Mobile, Vision AI …)            │
                 │   ├─ TCShell / TCAPI / Remote Control (자동화 인터페이스)              │
                 │   ├─ Commander MCP 서버 (2026.1 P1+, http://127.0.0.1:46248/mcp)      │
                 │   └─ DEX Agent (분산 실행 에이전트, 선택 기능)                          │
                 └──────────────┬───────────────────────────────────┬─────────────────┘
                                │ HTTP/HTTPS (Gateway 단일 진입점)    │ TCP 7070
                 ┌──────────────▼─────────────────────┐   ┌──────────▼──────────────┐
                 │ Tosca Server (Windows Server)       │   │ Tricentis License Server │
                 │  Gateway(+Service Discovery/Consul)│   │ (On-premise 라이선스)     │
                 │  Authentication Service / TUA      │   └──────────────────────────┘
                 │  Administration Console            │
                 │  Project / File / Notification /   │   ┌──────────────────────────┐
                 │  REST API / Migration 등 서비스     │──▶│ 공용 저장소 DB             │
                 │  DEX Server(Distribution Server)    │   │ MS SQL Server / Oracle    │
                 │  AOS(Automation Object Service)     │   │ (또는 SQLite 공용 파일)    │
                 └────────────────────────────────────┘   └──────────────────────────┘
                                │ HTTPS (Execution API)
                 ┌──────────────▼──────────────────┐
                 │ CI/CD (Jenkins, Azure DevOps,     │
                 │ GitLab) + Tosca Execution Client  │
                 └──────────────────────────────────┘
```

## Tosca Commander (클라이언트)
- ✅ Windows 데스크톱 애플리케이션. 테스트 케이스 설계(TestCase, TestSheet), 모듈 스캔(XScan), 실행(ExecutionList), 결과 확인을 담당합니다.
- ✅ 설치 시 선택 가능한 기능(ADDLOCAL, 2026.1 기준): `ToscaCommander`, `DexAgent`, `TricentisTBox`, `ToscaBIDataTesting`, `Tosca_VisionAIEngine`, `ToscaCopilot`
- ✅ 자동화 인터페이스: **TCShell**(명령줄, `.tcs` 스크립트), **TCAPI**(.NET API, `TCAPI.dll`), **Remote Control**(GUI가 열린 상태에서 IPC 제어)
- ✅ 2026.1 LTS Patch 1 이상: Commander 프로세스 내장 **MCP 서버** — 워크스페이스가 열린 상태에서 AI 도구가 `http://127.0.0.1:46248/mcp`로 접속
- ⚠️ 환경 변수: `COMMANDER_HOME`(Commander 설치 폴더), `TRICENTIS_PROJECTS`(프로젝트/워크스페이스 기본 폴더), `TRICENTIS_LICENSING_HOME`(라이선스 도구 폴더 ✅)

## Tosca Server
- ✅ 여러 마이크로서비스의 묶음이며, 클라이언트는 **Tosca Gateway**를 통해서만 서비스에 접근합니다 (서비스 포트에 외부에서 직접 접근 불가).
- ✅ Gateway는 **Tricentis Service Discovery**를 포함하며, 이는 서드파티 도구 **Consul**에 기반합니다 → Consul 포트도 비어 있어야 합니다.
- ✅ **Landing Page**는 Gateway에 통합되어 Gateway와 같은 포트로 동작합니다 (기본 443 또는 80).
- ✅ **Tricentis Authentication Service**: 사용자·토큰 관리(Tricentis User Administration, TUA). 기본 사용자 저장소는 SQLite `%PROGRAMDATA%\TRICENTIS\IdentityManagement\UserStore.db`.
- ✅ **Administration Console**: 프로젝트(저장소) 관리, 마이그레이션 자동화(2025.1) 등. 설정 파일 `C:\Program Files (x86)\TRICENTIS\Tosca Server\ToscaAdministrationConsole\appsettings.json`
- ✅ 각 서비스 설정은 서비스별 폴더의 `appsettings.json` (기본 `C:\Program Files (x86)\TRICENTIS\Tosca Server\<서비스>`), GUI 도구는 **Service Configuration**
- ✅ 데이터·로그 기본 경로(DATADIR): `C:\ProgramData\TRICENTIS\ToscaServer`
- ⚠️ 대표 서비스: Gateway, Authentication Service, Administration Console, Project Service, File Service, Notification Service, REST API, Migration Service, Test Data Service, AOS(Automation Object Service), DEX Server(Distribution Server), Interactive Testing Server 등 — 버전별로 구성이 다르므로 서버의 Service Configuration 목록을 기준으로 합니다.

## Tricentis License Server (On-premise)
- ✅ 사내 라이선스 서버. 기본 포트 **7070(TCP, HTTP)**, 설치 시 Online/Offline 모드 선택.
- ✅ 클라이언트는 **Tosca License Configuration**(GUI) 또는 `ToscaLicenseConfiguration.exe`(CLI)로 연결합니다.
- 상세: `07-license.md`

## 분산 실행 (DEX)
- ✅ **DEX Server(Distribution Server)** 가 실행 요청(TestEvent)을 받아 **DEX Agent**에 분배합니다.
- ✅ **AOS(Automation Object Service)** 와 함께 쓰면 Execution Client / Execution API로 CI에서 실행을 트리거할 수 있습니다 (Execution Client는 AOS 기반 DEX 필요).
- 상세: `10-dex-ci-cd.md`

## Tosca Cloud (SaaS)
- ✅ 테넌트 URL 형식: `https://{tenant}.my.tricentis.com`
- ✅ 호스팅 MCP: `https://{tenant}.my.tricentis.com/{spaceId}/_mcp/api/mcp` (OAuth/Okta 로그인)
- ✅ 명령줄 도구: `toscactl`, TN CLI(`tn`) — 상세는 `11-mcp-ai-integration.md`

## 데이터·파일 형식 용어
| 용어 | 설명 |
|------|------|
| Workspace (`.tws`) | 로컬 작업 공간. Multi-user일 때 공용 저장소와 동기화 (Check-out / Check-in / Update) |
| `{workspace}.tws.txt` | ✅ 워크스페이스 배타적 잠금 파일 — GUI가 열고 있으면 TCShell/TCAPI가 "workspace locked" |
| Subset (`.tsu`) | 프로젝트 일부 내보내기/가져오기 파일 |
| Backup (`.tcb`) | ✅ TCShell `Backup Project` / `Restore Project` 작업에서 사용 |
| TCShell 스크립트 (`.tcs`) | ✅ TCShell 배치 스크립트 |

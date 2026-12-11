# 02. 버전 체계, 요구사항, 업그레이드

## 버전 체계
- ✅ 13.x → 14.x → 15.x(15.2 LTS) → **16.0 LTS** 이후 **연도 체계**로 전환: 2023.1 LTS, 2023.2 LTS, 2024.1 LTS, 2024.2 LTS, 2025.1 LTS, 2026.1 LTS
- ✅ 공식 문서 사이트(docs.tricentis.com)는 버전별로 매뉴얼을 분리 제공합니다 (예: `tosca-2025.1`, `tosca-2026.1`). 구 문서 사이트의 경로 코드는 `1600`(16.0), `2410`(2024.1), `2510`(2025.1) 형식입니다.
- ✅ Tricentis 공식 GitHub(Tricentis/mcp-skills)에서는 Commander 버전을 `24.1`, `24.2`, `25.1`, `26.1`로 표기합니다 (= 2024.1, 2024.2, 2025.1, 2026.1).
- ✅ 릴리스는 LTS(Long-Term Support)와 STS(Short-Term Support)로 구분됩니다. 지원 종료일은 Tricentis Support Hub의 제품 수명주기(Product Lifecycle) 문서를 확인합니다.
- ⚠️ SAP가 OEM으로 제공하는 *SAP Enterprise Continuous Testing by Tricentis*, *Test Automation for SAP* 도 Tosca와 같은 구조(Commander/Server/License)이며 문서 경로만 다릅니다(`documentation.tricentis.com/sap/...`).

## 버전 선택 가이드
| 상황 | 권장 |
|------|------|
| 신규 구축 | **최신 LTS(2026.1 LTS)** + 최신 패치. AI/MCP 연동을 쓰려면 2026.1 **Patch 1 이상** 필수, Patch 2 이상 권장 |
| 운영 중 16.0/2023.x | 같은 메이저의 최신 패치로 먼저 정리 → 테스트 환경에서 최신 LTS 리허설 후 전환 |
| 14.1 이하 (IIS 기반 Server) | 지원 종료 가능성 높음 → 신규 서버에 최신 LTS를 병렬 구축 후 저장소 이관 |
| 폐쇄망 | On-premise License Server(오프라인 활성화) + 설치 파일·.NET 재배포 패키지 사전 반입 |

## 버전별 핵심 요구사항 매트릭스

| 항목 | 2023.x | 2024.1 | 2024.2 | 2025.1 LTS | 2026.1 LTS |
|------|--------|--------|--------|------------|------------|
| .NET (Server 사전설치) | ✅ .NET Framework 4.8 + .NET 6.0 (Hosting Bundle) | ✅ .NET Framework 4.8 + .NET 8 | ⚠️ .NET 8 | ✅ .NET 8.0 Hosting Bundle | ✅ .NET 10 Hosting Bundle |
| TCAPI 대상 프레임워크 | — | ✅ net48 + net8 | ✅ net8 | ✅ net8 | ✅ net10 |
| MS SQL Server (저장소) | ⚠️ | ⚠️ | ⚠️ | ✅ 2014 ~ 2022, Azure SQL Database | ✅ 2014 ~ 2022, Azure SQL Database |
| MCP (AI 연동) | — | — | — | — | ✅ Patch 1+ (Patch 2+ 기본 활성화) |

- ✅ Commander 최소 하드웨어(2025.1 LTS): i5 듀얼코어 2.4 GHz, RAM 8 GB(권장 16 GB), 디스크 200 GB(DB 추출·로그용), DI 마법사는 1600x900 이상 해상도 권장
- ✅ Tosca Server 하드웨어(2026.1 LTS 문서): RAM 16 GB, 디스크 200 GB
- ✅ 2026.1 LTS 문서는 Chromium 122 ~ 147 지원을 명시합니다 (브라우저 엔진 지원 범위는 패치마다 갱신되므로 패치 노트 확인)
- ✅ Tosca Server 2025.1: Administration Console은 호환성 이유로 Firefox 또는 Chrome 권장
- ✅ 운영 DB로 SQL Server Developer/Express 에디션은 권장하지 않으며 Express는 제한적 지원 (2026.1 문서)
- ✅ Tosca Server와 Tosca(Commander) **버전은 반드시 일치**해야 합니다.

## 버전별 주요 변경 (운영 관점)

### 14.1 이하 → 14.2 이상
- ⚠️ Tosca Server가 IIS 웹사이트 기반에서 자체 Gateway 기반으로 전환. HTTPS 구성 방식이 달라짐 (IIS 바인딩 → 인증서 Thumbprint 지정). 상세: `05-server-http-https.md`

### 15.2 LTS
- ✅ Tosca Execution Client(Execution API 기반 CI 트리거) 지원 시작 — Tosca Server 15.2 LTS 이상 필요

### 2023.x
- ✅ Tosca Server 사전요구: .NET Framework 4.8, .NET 6.0. 설치 중 OS 재부팅이 여러 번 발생할 수 있으므로 재부팅을 통제하려면 미리 수동 설치

### 2024.x
- ✅ .NET 8 기반으로 전환 (2024.1 TCAPI는 net48과 net8 모두 제공, 2024.2부터 net8만)

### 2025.1 LTS
- ✅ .NET 8.0 Hosting Bundle
- ✅ Administration Console에 자동 마이그레이션 기능 제공 (업그레이드 단순화)
- ✅ Tosca Execution Client 최신 지원 버전 표기: 2025.1 LTS

### 2026.1 LTS
- ✅ .NET 10 Hosting Bundle, TCAPI net10
- ✅ Subset 가져오기/내보내기 권한 제거 가능, 권한 없는 자산이 포함된 내보내기 차단
- ✅ Tosca Server 메일 설정에 OAuth 2.0 지원 (Microsoft의 SMTP 기본 인증 폐기 대응, 2026년 3월~)
- ✅ XScan 설정 추가(가시성 최소 컨트롤 크기, 컨트롤 식별 방식)
- ✅ Commander에서 Tosca Cloud로 폴더 업로드
- ✅ **Patch 1**: MCP 사용 가능(필수 패치), 업그레이드 후 사용자 지정 DEX Agent 설정을 수동 이관해야 하던 문제 수정(TOSCA-48665)
- ✅ **Patch 2**: Tosca MCP Server 애드인 **기본 활성화**, MCP 도구 연속 호출 시 Tosca가 멈추던 문제 수정, 설치 프로그램의 .NET 재배포 패키지 최신화
- ⚠️ 2026.1에서는 설치 후 Distributed Execution(DEX)이 기본 비활성 상태일 수 있습니다 → 설치 후 DEX Server 활성화 여부를 확인 (`10-dex-ci-cd.md`)

## 업그레이드 절차 (표준 런북)

### 사전 점검
1. 현재 버전·패치, 서버 구성(서비스 목록·포트·HTTPS 인증서 Thumbprint) 기록 — `scripts/Get-ToscaServerHealth.ps1 -Report`
2. 대상 버전의 시스템 요구사항 충족 확인(.NET Hosting Bundle, OS, DB 버전) — `scripts/Test-ToscaPrerequisites.ps1 -TargetVersion 2026.1`
3. 백업: 공용 저장소 DB 전체 백업, Tosca Server `appsettings.json` 전체, DATADIR(`C:\ProgramData\TRICENTIS\ToscaServer`), 사용자 저장소(`UserStore.db`), 인증서(PFX) — `scripts/Backup-ToscaServer.ps1`
4. 모든 사용자에게 **Check-in 완료** 요청 → 미체크인 변경은 업그레이드 후 손실 위험 ⚠️
5. 라이선스: 신규 버전이 기존 License Server 버전과 호환되는지 확인 (`07-license.md`)

### 실행 순서 (권장)
1. 테스트 환경에서 리허설 (DB 사본으로 스키마/워크스페이스 마이그레이션까지)
2. 운영: 서비스 중지 공지 → Tosca Server 업그레이드 → 서비스 상태·HTTPS·로그인 확인
3. Commander(클라이언트)·DEX Agent 업그레이드 (무인 설치 배포: `03-install-commander.md`)
4. Multi-user: 필요 시 스키마 마이그레이션 → 프로젝트 루트 Check-out 후 워크스페이스 최초 오픈 시 자동 마이그레이션
5. 스모크 테스트: 로그인, Update All, 대표 ExecutionList 실행, DEX 실행, CI 파이프라인 1회

### 마이그레이션 핵심 사실
- ✅ 스키마 마이그레이션은 **Multi-user 환경만** 필요. Single-user 워크스페이스는 처음 열 때 자동 마이그레이션
- ✅ 저장소 스키마 버전은 **Tosca 12.3 이후 변경되지 않음** → 12.3 이상에서 2024.1로 올릴 때는 스키마 마이그레이션 생략 가능
- ✅ 마이그레이션에는 ALTER, CREATE, DELETE 권한이 있는 연결 문자열이 필요
- ✅ 마이그레이션은 **되돌릴 수 없음** → 반드시 테스트 DB에서 먼저 수행
- ✅ Multi-user 워크스페이스 마이그레이션 전에 프로젝트 루트 요소를 Check-out
- ⚠️ 업그레이드 설치가 서비스 `appsettings.json` 사용자 수정값을 덮어쓸 수 있음 → 업그레이드 전후 비교(`Backup-ToscaServer.ps1`가 만든 사본과 diff)

# 13. 테스트 설계·자동화 모범사례

> 이 문서의 내용은 Tosca 모델 기반 자동화의 일반 원칙입니다. 세부 메뉴·옵션은 버전별로 다를 수 있습니다(⚠️).

## 프로젝트 표준 폴더 구조 (권장) ⚠️
```
/Requirements        요구사항·리스크 가중치
/TestCaseDesign      TestSheet(조합 설계), Class, Instance
/Modules             XModule (애플리케이션별 → 화면별)
/TestCases           TestCase (기능 영역별), Templates, ReusableTestStepBlocks
/Execution           ExecutionList (Smoke / Regression / Nightly), TestEvent
/Configurations      TestConfigurationParameter(환경), API 연결
```
- 명명 규칙 예: `[앱]_[화면]_[요소]` (모듈), `[기능]_[시나리오]_[기대결과]` (TestCase)
- 앱·환경 차이는 **TestConfigurationParameter(TCP)** 로 분리 (`{CP[Url]}`, `{CP[Browser]}`)

## 모듈(XModule)과 XScan
1. 대상 화면을 열고 XScan 실행 → 필요한 컨트롤만 선택(전체 스캔 지양)
2. **식별자 우선순위**: 고유 속성(id, name, automation id) → 앵커(Anchor) → 이미지/Vision AI → 인덱스(최후)
3. 동적 값(세션 ID, 날짜)이 들어간 속성은 와일드카드/정규식 처리
4. ✅ 2026.1 XScan: 가시성 최소 컨트롤 크기, 컨트롤 식별 방식 설정 추가
5. 같은 화면 모듈을 중복 생성하지 말 것 — 재사용 전에 `/Modules` 검색(MCP: `list_assets`/`tosca_module` Search)

## TestCase 작성 원칙
- 1 TestCase = 1 비즈니스 시나리오, 독립 실행 가능(선행 TestCase 결과에 의존 금지)
- 공통 절차(로그인, 메뉴 이동)는 **Reusable TestStep Block** 또는 Library로 분리
- 값 하드코딩 금지 → TestSheet/TCP/버퍼 사용
- 대기: 고정 Sleep 대신 **WaitOn**/동기화 설정
- Recovery Scenario(오류 팝업 처리)와 Cleanup Scenario(데이터·세션 원복)를 ExecutionList/TestCase 수준에 설정

## ActionMode와 동적 표현식 ⚠️
| ActionMode | 용도 |
|------------|------|
| Input | 값 입력·클릭(`{Click}`) |
| Verify | 값/상태 검증 |
| Buffer | 값을 버퍼에 저장 |
| WaitOn | 조건 충족까지 대기 |
| Select | 테이블 행/요소 선택 |
| Constraint | 테이블 행 조건 지정 |
| DoNothing | 아무 동작 없음(구조 유지용) |

| 표현식 | 의미 |
|--------|------|
| `{CP[Name]}` | TestConfigurationParameter 값 |
| `{B[Name]}` | 버퍼 값 읽기 |
| `{RND[n]}` | n자리 난수 |
| `{DATE[...]}` / `{MATH[...]}` | 날짜 계산 / 수식 |

## TestCaseDesign (조합 테스트)
- TestSheet에 속성(Attribute)과 인스턴스(Instance) 정의 → Template TestCase에 연결 → **Instantiate**로 TestCase 대량 생성
- 리스크 기반: 요구사항 가중치 → 커버리지 우선순위
- 변경 시 `Reinstantiate Instance`(✅ TCShell 작업)로 재생성

## 엔진별 사전 설정
| 엔진 | 사전 설정 |
|------|-----------|
| Web | 지원 브라우저·버전 확인(✅ 2026.1: Chromium 122~147), Tosca 브라우저 확장 설치(무인: `FIREFOX_INSTALL=1 CHROME_INSTALL=1` ✅ 16.0 문서), 확대/축소 100% |
| SAP GUI | 서버: 트랜잭션 RZ11에서 `sapgui/user_scripting = TRUE`, 클라이언트: SAP GUI 옵션 → 접근성 및 스크립팅 → 스크립팅 사용, 스크립트 연결 알림 해제 ⚠️ |
| API | API Scan 또는 Commander MCP `create_api_module`(실제 응답 캡처 ✅), 인증 정보는 API Connection에 저장(✅ `list_api_connections`는 민감정보 제외 반환) |
| Mobile | 모바일 테스트 구성요소(무인: `MOBILE_TESTING=1` ✅ 16.0), 디바이스/에뮬레이터 연결 |
| Vision AI | `Tosca_VisionAIEngine` 기능 설치(✅ ADDLOCAL 이름), 원격 데스크톱·Citrix 등 객체 인식 불가 환경 |
| BI/Data (DI) | `ToscaBIDataTesting` 기능(✅), DI 연결은 MCP `di_connection` |

## 실행 설계
- ExecutionList: Smoke(10분 이내) / Regression(야간) / Full(주간)으로 계층화
- DEX 사용 시 Agent 특성(OS·브라우저)과 TestEvent 조건을 맞춤
- 실행 결과는 TestCase → 요구사항 커버리지로 연결해 리포팅

## AI(MCP)와 함께 설계할 때의 규칙
1. 먼저 재사용 탐색(`list_assets`, `tosca_asset` Search) → 없을 때만 새로 생성
2. 생성은 한 번에 하나씩, 생성 계획을 사람에게 보여주고 승인 후 실행
3. 생성 후 `get_attributes`로 결과 검증, 실행(`execute_test_suite`)으로 동작 증명
4. Multi-user는 사람이 검토한 뒤 Check-in

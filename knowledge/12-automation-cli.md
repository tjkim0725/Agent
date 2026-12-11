# 12. TCShell · TCAPI · Remote Control

## 어떤 인터페이스를 쓸까
| 상황 | 선택 | 근거 |
|------|------|------|
| Commander가 열려 있고 AI 도구로 작업 | Commander MCP (`11-mcp-ai-integration.md`) | ✅ |
| Commander 닫힘, 배치/CI/스케줄 작업 | **Headless TCShell** (`.tcs` 스크립트, cmd만으로 실행) | ✅ 기본 권장 |
| 타입 안정적인 .NET 코드, 복잡한 검색·일괄 수정 | **TCAPI** (`TCAPI.dll`을 PowerShell/dotnet script에서 로드) | ✅ |
| 워크스페이스가 GUI에서 잠겨 있고 화면과 연동 필요 | **Remote Control** (최후 수단) | ✅ |

- ✅ `{workspace}.tws.txt`가 배타 잠금 → GUI가 열려 있으면 Headless TCShell·TCAPI는 "workspace locked"
- ✅ Data Integrity 작업은 TCShell/TCAPI/Remote Control로 불가 → Commander MCP 사용

## TCShell 명령줄 옵션 (✅)
| 옵션 | 설명 |
|------|------|
| `-workspace <path.tws>` | **필수**. 워크스페이스 파일 |
| `-login <user> <password>` | 로그인 정보 (없으면 필요 시 대화형으로 요청) |
| `-auth "<token>"` | 토큰 인증 (Tricentis 공식 Skills의 예시) |
| `{ <script.tcs> }` | 실행할 스크립트(여러 개 가능). 없으면 대화형 모드 |
| `-record <script.tcs>` | 대화형 입력을 스크립트로 기록 |
| `-codepage <번호>` | 콘솔 코드 페이지 (예: 850) |
| `-waitforcompacting` | 백그라운드 워크스페이스 압축 완료까지 대기 |
| `-newworkspace ...` | 새 워크스페이스 생성 (`09-repository-workspace.md`) |
| `-help` | 도움말 |

```bat
"%COMMANDER_HOME%\TCShell\TCShell.exe" -workspace "D:\Tosca_Workspaces\Prod\Prod.tws" -login <user> <password> "D:\scripts\nightly.tcs"
```

## TCShell 문법 (✅)
- 명령은 대소문자 구분 없음 (`JumpTo` = `jumpto`)
- 공백 포함 토큰은 큰따옴표, 이스케이프는 백슬래시: `Search "->Items:TestCase[Name==\"TF1\"]" 1`
- 주석: `//`
- 배치 `.tcs`는 비대화형 → **`exit` 전에 반드시 `save`** (안 하면 변경 손실)

## 주요 명령과 작업(task) 이름 (✅)
| 분류 | 명령/작업 |
|------|-----------|
| 이동·조회 | `JumpToNode "/TestCases/Login"`, `print Name`, `Search "<TQL>"` |
| 속성 | `set Name "새 이름"` |
| 생성 | `task "Create Folder"`, `task "Create TestCase"`, `task "Create Manual XTestStep"`, `task "Create ExecutionList"`, `task "Create XModule"`, `task "Create TemplateInstance"` → 생성 직후 `set Name "..."` |
| 수명주기 | `task "Delete"`, `Copy`, `Paste`, `Rename`, `Disable`, `Enable`, `Compare`, `Reinstantiate Instance` |
| 팀 작업 | `Checkout`, `Checkin`, `Checkout Tree`, `Checkin Tree`, `Checkin all`(=`checkInAll`), `Revert CheckOut`, `Update`, `Update all` |
| 실행 | `task "Run"`(ExecutionList/Entry), `task "Create Execution Report"` |
| 백업 | `task "Backup Project"` → 다음 줄에 출력 폴더, `task "Restore Project"` → `.tcb` 경로, `Export Subset` / `Import Subset`(`.tce`) |
| 수동 테스트 | `Import Manual TestCases`(파일 목록 후 `<EOL>`), `Import Manual CheckList Result`, `Export Manual CheckList` |
| 저장·종료 | `save`, `exit` |

- ✅ 작업 이름은 대소문자·공백 무시 (`"Check Out"` = `"Checkout"`)
- ✅ 대화형 모드에서 객체로 이동 후 인자 없이 `task` → 가능한 작업 목록 표시

### 예시: 야간 회귀 실행 (Multi-user)
```text
// nightly.tcs — 노드 경로는 Commander에서 실제 경로 확인
update all
JumpToNode "/Execution/Regression/Nightly"
task "Run"
save
checkinall
exit
```

### 예시: 폴더 + TestCase 생성
```text
JumpToNode "/TestCases"
task "Create Folder"
set Name "Login"
task "Create TestCase"
set Name "Login_Valid_User"
save
exit
```

## TCAPI (✅)
- .NET 라이브러리(`%COMMANDER_HOME%\TCAPI.dll`, `TCAPIObjects.dll`) — 실행 파일이 아님
- 버전별 대상: 24.1 net48+net8(Windows PowerShell 5.1 대체 가능), 24.2/25.1 net8(pwsh), 26.1 net10(pwsh 또는 dotnet script + .NET 10 Desktop Runtime)
- 핵심 API: `TCAPI.CreateInstance()`, `OpenWorkspace(tws, user, password)`, `GetProject()`, `Search(TQL)`, `Save()`, `CloseWorkspace()`

```csharp
// search-testcases.csx  (dotnet script)
#r "C:\Program Files\...\TCAPIObjects.dll"
#r "C:\Program Files\...\TCAPI.dll"
using Tricentis.TCAPI;
using Tricentis.TCAPIObjects.Objects;

var user = Environment.GetEnvironmentVariable("TOSCA_USER") ?? "Admin";
var password = Environment.GetEnvironmentVariable("TOSCA_PASSWORD") ?? "";
using var api = TCAPI.CreateInstance();
var workspace = api.OpenWorkspace(Args[0], user, password);
var project = workspace.GetProject();
foreach (var tc in project.Search("=>SUBPARTS:TestCase"))
    Console.WriteLine($"{tc.Name}  {tc.NodePath}");
workspace.Save();
api.CloseWorkspace();
```

## TQL(Tosca Query Language) 예시 ⚠️
| 목적 | TQL |
|------|-----|
| 모든 TestCase | `=>SUBPARTS:TestCase` |
| 이름 조건 | `=>SUBPARTS:TestCase[Name=~"Login"]` (정규식 일치) |
| 정확히 일치 | `->Items:TestCase[Name=="TF1"]` |
| 특정 폴더 아래 | 해당 폴더로 `JumpToNode` 후 `=>SUBPARTS:TestCase` |

## Remote Control (✅, 최후 수단)
1. Commander에서 워크스페이스 열기 → **프로젝트 루트** 우클릭 → **Start Remote Control** (하위 폴더에서 시작하면 멈출 수 있음)
2. 외부 클라이언트가 Named Pipe `\\.\pipe\TOSCARemoteChannel\TOSCARemoteControl`로 연결 (`Tricentis.Automation.Remoting.dll`, `RemoteControlObjects.dll`)
3. 명령 언어는 TCShell과 동일. GUI가 화면 이동하므로 사용자 작업과 충돌 가능
```powershell
[System.IO.Directory]::GetFiles('\\.\pipe\') -contains '\\.\pipe\TOSCARemoteChannel\TOSCARemoteControl'   # 활성 여부
```

## 공식 Skills로 AI에게 맡기기
- `Tricentis/mcp-skills`의 `Tosca/Commander/CLI` (`cli-api-commander`) — 경로 탐지 스크립트(`Get-CommanderAutomationPaths.ps1`/`.py`)가 버전·런타임·잠금 상태를 보고 Headless/TCAPI/RC 중 적절한 방식을 선택
- 설치: `Install-CliApiCommanderPack.ps1` (Cursor, Claude, VS Code, Windsurf)

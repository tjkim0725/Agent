# 11. Tosca MCP — VS Code · Claude · GPT 연동

## Tosca와 관련된 MCP 서버 3종
| MCP 서버 | 제공 | 엔드포인트 | 전송 방식 | 인증 | 용도 |
|----------|------|-----------|-----------|------|------|
| **Commander MCP** (`tosca-commander`) | ✅ Tricentis, Tosca Commander **2026.1 LTS Patch 1+** 내장 | `http://127.0.0.1:46248/mcp` (포트는 Commander MCP 설정에서 변경 가능, DEBUG 빌드는 8080) | Streamable HTTP (localhost 전용) | 없음(로컬) | 열려 있는 워크스페이스 조회·편집·실행, API 모듈, Data Integrity |
| **Tosca Cloud MCP** (`ToscaCloudMcpServer`) | ✅ Tricentis 호스팅 | `https://{tenant}.my.tricentis.com/{spaceId}/_mcp/api/mcp` | HTTP (IDE 직접 연결 또는 `mcp-remote` 브리지) | OAuth(Okta/SSO) | Tosca Cloud 인벤토리·플레이리스트·실행·Builder·DI |
| **tosca-expert** (이 저장소) | 이 저장소 `mcp-server/` | stdio 또는 `http://<host>:8765/mcp` | stdio / Streamable HTTP | 없음(지식) / 환경변수(Execution API) | 설치·HTTPS·라이선스·운영 지식 검색, 장애 진단, 구성/명령 생성, Execution API 실행 (`--read-only`면 지식·생성 도구만) |

> ✅ Commander MCP는 **Commander가 실행 중이고 워크스페이스가 열려 있어야** 동작합니다.
> Commander가 닫혀 있거나 CI처럼 헤드리스로 돌려야 하면 **TCShell/TCAPI**(`12-automation-cli.md`)를 사용합니다.
> ✅ Tricentis는 MCP 서버와 함께 **공식 Skills**(github.com/Tricentis/mcp-skills, Apache-2.0) 사용을 권장합니다.

## 사전 준비

### Commander MCP
1. ✅ Tosca **2026.1 LTS Patch 1 이상** 설치 (Patch 2부터 MCP 애드인이 기본 활성화 — Patch 1은 Commander에서 MCP 애드인을 수동 활성화 ⚠️ 메뉴 위치는 패치 노트/Settings 확인)
2. Commander 실행 → 워크스페이스 열기
3. 포트 확인: 기본 46248 (Commander MCP 설정에서 변경했으면 그 값)
4. 연결 확인(PowerShell): `Test-NetConnection 127.0.0.1 -Port 46248`
5. (권장) 공식 Skills 설치 — 아래 "공식 Skills 설치" 참고

### Tosca Cloud MCP
1. ✅ Tosca Cloud 테넌트 접근 권한, `spaceId` 확인(보통 `default`)
2. ✅ `mcp-remote` 브리지 방식을 쓸 경우 **Node.js 설치**(v18 이상 ⚠️), OAuth 콜백 포트 **56874** 사용 가능해야 함(변경 시 연결 오류)
3. 회사 SSO 정책상 브라우저 로그인 팝업이 허용되어야 함

## 클라이언트별 연결 방법

### 1) VS Code + GitHub Copilot (Agent 모드) — Claude/GPT 모델 모두 사용 가능
**Commander MCP** — 프로젝트 루트에 `.vscode/mcp.json`
```json
{
  "servers": {
    "tosca-commander": { "type": "http", "url": "http://127.0.0.1:46248/mcp" }
  }
}
```
**Tosca Cloud MCP** — 명령 팔레트 → `MCP: Add Server` → HTTP → URL 입력, 또는:
```json
{
  "servers": {
    "tosca-cloud": { "type": "http", "url": "https://<tenant>.my.tricentis.com/<spaceId>/_mcp/api/mcp" }
  }
}
```
- 사용자 전역 설정은 `MCP: Open User Configuration`, 명령줄은 `code --add-mcp "{\"name\":\"tosca-commander\",\"type\":\"http\",\"url\":\"http://127.0.0.1:46248/mcp\"}"`
- 처음 연결 시 Okta 로그인 창이 뜨면 로그인 (Cloud)
- Copilot Chat → **Agent** 모드 → 도구(🔧) 목록에 서버 도구가 보이면 성공. 모델 선택기에서 Claude 또는 GPT 계열 선택
- ⚠️ 조직 관리형 VS Code는 관리자가 MCP 사용 정책을 허용해야 할 수 있음
- 공식 Skills(VS Code는 **프로젝트 범위만**): `.github/instructions/commander-mcp.instructions.md`, `.github/copilot-instructions.md` 조각

### 2) Claude Code (CLI / IDE 확장)
```bash
# Commander MCP (사용자 전역)
claude mcp add --transport http tosca-commander http://127.0.0.1:46248/mcp --scope user

# Tosca Cloud MCP — HTTP 직접 연결 후 Claude Code에서 /mcp 로 인증
claude mcp add --transport http tosca-cloud "https://<tenant>.my.tricentis.com/<spaceId>/_mcp/api/mcp" --scope user

# 확인
claude mcp list
```
- ✅ Tricentis 문서 방식(Tosca Cloud): Tosca Cloud에서 복사한 구성의 `command`·`args`로 `claude mcp add-json ToscaCloudMcpServer '<json>'`
- 프로젝트 공유용 `.mcp.json`(저장소 루트):
```json
{ "mcpServers": { "tosca-commander": { "type": "http", "url": "http://127.0.0.1:46248/mcp" } } }
```
- ⚠️ Windows 네이티브에서 `npx`로 띄우는 stdio 서버는 `"command": "cmd", "args": ["/c", "npx", ...]` 형태가 필요할 수 있음
- ⚠️ **WSL에서 Claude Code를 실행**하면 `127.0.0.1`은 WSL 내부를 가리킵니다 → Windows의 Commander MCP에 닿지 않음. WSL `mirrored` 네트워킹(`%USERPROFILE%\.wslconfig`의 `[wsl2] networkingMode=mirrored`)을 쓰거나 Windows 네이티브 Claude Code 사용
- 공식 Skills: `Install-CommanderMcpPack.ps1 -Ide Claude` → `/commander-mcp`

### 3) Claude Desktop
설정 파일: Windows `%APPDATA%\Claude\claude_desktop_config.json`, macOS `~/Library/Application Support/Claude/claude_desktop_config.json`
(메뉴: Settings → Developer → Edit Config). 이 파일은 **stdio 서버** 정의용이므로 HTTP 서버는 `mcp-remote` 브리지로 연결합니다.
```json
{
  "mcpServers": {
    "tosca-commander": {
      "command": "npx",
      "args": ["-y", "mcp-remote@latest", "http://127.0.0.1:46248/mcp", "--allow-http"]
    },
    "ToscaCloudMcpServer": {
      "command": "npx",
      "args": [
        "-y", "mcp-remote@latest",
        "https://<tenant>.my.tricentis.com/<spaceId>/_mcp/api/mcp",
        "56874", "--host", "127.0.0.1",
        "--static-oauth-client-info", "{\"client_id\":\"MCPServer\"}",
        "--static-oauth-client-metadata", "{\"scope\":\"tta\"}"
      ]
    }
  }
}
```
- ✅ Tosca Cloud 항목은 Tosca Cloud 화면에서 **복사한 JSON을 그대로 붙여 넣는 것이 정답**입니다 (위는 그 형태의 예시. `56874`는 공식 문서의 MCP 통신 포트이며 바꾸면 연결 오류).
- Claude Desktop을 **트레이에서 완전히 종료 후 재시작** → 채팅 입력창의 도구 아이콘에서 서버 확인
- ⚠️ Claude Desktop의 "Connectors(사용자 지정 커넥터)"는 Anthropic 클라우드에서 원격 URL로 접속하므로 `127.0.0.1` Commander MCP에는 사용할 수 없습니다 → 위의 로컬 브리지 방식 사용
- ⚠️ Node 버전 문제(nvm 등)로 `npx`를 못 찾으면 `command`에 Node 절대 경로 지정

### 4) GPT 계열 (OpenAI)
| 방법 | Commander MCP | Tosca Cloud MCP | 비고 |
|------|:---:|:---:|------|
| **VS Code Copilot + GPT 모델** | ✅ | ✅ | 가장 간단. 위 1) 구성 후 모델만 GPT로 선택 |
| **OpenAI Codex CLI / Codex IDE 확장** | ✅ | ✅(mcp-remote) | `~/.codex/config.toml` |
| **ChatGPT 웹/데스크톱 (Developer mode 커넥터)** | ❌ | ⚠️ 미검증 | 공개 HTTPS URL만 등록 가능 → 로컬 Commander MCP 불가 |

**Codex `~/.codex/config.toml`**
```toml
[mcp_servers.tosca-commander]
url = "http://127.0.0.1:46248/mcp"

[mcp_servers.tosca-cloud]
command = "npx"
args = ["-y", "mcp-remote@latest", "https://<tenant>.my.tricentis.com/<spaceId>/_mcp/api/mcp", "56874",
        "--host", "127.0.0.1",
        "--static-oauth-client-info", "{\"client_id\":\"MCPServer\"}",
        "--static-oauth-client-metadata", "{\"scope\":\"tta\"}"]
```
- ⚠️ Codex 버전에 따라 HTTP(`url`) 서버에 기능 플래그가 필요할 수 있음 → `codex mcp --help`, `codex mcp list`로 확인. WSL에서 실행 시 위 2)의 WSL 주의사항 동일
- ⚠️ ChatGPT 커넥터 용도로 Commander MCP를 터널(ngrok 등)로 외부에 노출하지 마십시오. 인증이 없는 로컬 엔드포인트라 **워크스페이스 원격 조작 위험**이 있습니다.
- ChatGPT에서 Tosca **지식·운영 가이드**를 쓰려면 두 가지 방법이 있습니다 (자세한 절차: `platforms/chatgpt/README.md`).
  1. **Custom GPT**: `platforms/chatgpt/custom-gpt-instructions.md`를 Instructions에, `knowledge/*.md`를 Knowledge에 업로드 (서버 불필요, 가장 간단)
  2. **커넥터**: `tosca-expert-mcp --transport streamable-http --read-only`로 띄워 **인터넷에서 도달 가능한** HTTPS 주소로 게시 → Developer mode에서 등록.
     ChatGPT는 OpenAI 클라우드에서 접속하므로 사내망 전용 주소는 등록할 수 없습니다. 이 서버는 자체 인증이 없으므로 `--read-only` + 프록시 접근 제한 필수

### 5) Cursor / Windsurf / GitHub Copilot CLI
- ✅ Cursor: Settings → MCP → Add server → 이름 `tosca-commander`, URL `http://127.0.0.1:46248/mcp` (또는 `~/.cursor/mcp.json`의 `mcpServers`)
- ✅ Windsurf: 공식 Skills는 `%USERPROFILE%\.codeium\windsurf\skills\`, 규칙은 `...\windsurf\rules\`. MCP는 Windsurf 설정의 MCP 구성에서 추가 ⚠️
- ✅ GitHub Copilot CLI (Tosca Cloud): `copilot mcp add --transport http tosca-cloud "<url>"` → `copilot` 실행 후 `needs-auth`면 `/mcp auth tosca-cloud`. 설정 파일은 `~/.copilot/mcp-config.json`(`.vscode/mcp.json`은 읽지 않음)

### 자동 구성 도구
- PowerShell: `scripts/Set-ToscaMcpClientConfig.ps1 -Client VSCode|ClaudeDesktop|ClaudeCode|Cursor|Codex -Target Commander|Cloud|Expert`
- MCP 도구: `build_mcp_client_config(client, target, ...)` → 붙여 넣을 JSON/TOML 생성

## 공식 Skills 설치 (Tricentis/mcp-skills) ✅
| 상황 | Skill 세트 | 설치 스크립트 |
|------|-----------|---------------|
| Commander 열림 + MCP | `commander-mcp` | `Tosca/Commander/MCP/Install-CommanderMcpPack.ps1 -Ide Cursor\|Claude\|VSCode\|Windsurf` |
| Commander 닫힘/CI/TCShell/TCAPI | `cli-api-commander` | `Tosca/Commander/CLI/Install-CliApiCommanderPack.ps1` |
| Tosca Cloud + MCP | `tosca-cloud-mcp` + 여정 Skills | `Tosca/Cloud/MCP/Install-ToscaCloudMcpPack.ps1 -Ide Cursor\|Claude\|Copilot` (`-Tenant`, `-Space`) |
| Tosca Cloud + TN CLI | `tn-cloud` | `Tosca/Cloud/CLI/Install-TnCloudPack.ps1` |

```powershell
git clone https://github.com/Tricentis/mcp-skills.git
cd mcp-skills\Tosca\Commander\MCP
.\Install-CommanderMcpPack.ps1 -Ide Claude                    # 사용자 범위
.\Install-CommanderMcpPack.ps1 -Ide VSCode -Scope Project -ProjectPath "C:\src\my-tosca-project"
```
- ✅ 관리자 권한 불필요, 설치 스크립트는 로컬 파일만 복사(네트워크 다운로드 없음), `SHA256SUMS`로 무결성 확인, `-VerifyManifest` 옵션
- ✅ 같은 프로필에 마켓플레이스 플러그인과 zip/git 설치를 **중복하지 말 것**
- ✅ 이 Skills는 오픈소스 제공물로 Tricentis 제품 지원 계약(SLA) 범위 밖

## 연결 확인
| 서버 | 확인 도구 | 성공 기준 |
|------|-----------|-----------|
| Commander MCP | `get_workspace_info` | id, path, name, mode(single/multi), projectRootId 반환 |
| Tosca Cloud MCP | `tosca_module` (operation: Search) | 모듈 검색 결과 반환 |
| tosca-expert | `list_topics` | 지식베이스 목록 반환 |

## Commander MCP 도구 목록 (✅ 공식 Skills의 tools-index 기준, 32개)
| 분류 | 도구 |
|------|------|
| 워크스페이스 조회 | `get_workspace_info`, `get_current_selection`, `get_object_info`, `list_assets`, `get_automation_object`, `get_attributes`, `list_test_configuration_parameters`, `list_available_tasks` |
| 워크스페이스 변경 | `set_object_selection`, `set_attribute`, `create_test_configuration_parameters`(전체 교체), `execute_task`, `execute_drop_task`, `create_test_cases`(upsert), `import_automation_objects`, `delete_objects`(**undo 없음**) |
| 저장·동기화 | `save_workspace`(Multi-user는 로컬까지만), `check_in_all`, `update_all` |
| 실행 | `execute_test_suite`(jobId 반환) → `execute_test_suite_status`(nextPollInSeconds 간격으로 계속 폴링) |
| API 테스트 | `list_api_connections`, `create_api_connection`, `create_api_module`(실제 엔드포인트 호출해 응답 캡처), `update_api_module` |
| Data Integrity | `di_connection`, `get_di_connection_schema`, `run_di_sql_statement`, `create_di_db_expert_module`, `create_di_row_by_row_comparison`, `create_di_load_caching_db_from_customization`, `parse_di_lineage_mapping` |

## Tosca Cloud MCP 도구 체계 (✅ 공식 Skills 기준)
- 읽기 `tosca_<entity>` / 변경 `tosca_<entity>_edit` (operation 열거형 사용)
- 엔터티: `module`(Get, Search / Upsert, Delete, Scan, Rescan), `testcase`, `teststep`, `rtsb`(재사용 스텝 블록), `testsheet`, `playlist`(SetTestCases, SetSchedule …), `playlistrun`(Create, Cancel), `testrun`, `requirement`, `asset`(Search, AdvancedSearch), `asset_folder`, `apimessage`, `apiconnection`, `diconnection`, `mobileconnection`, `simulator` 등
- 일부 도구는 라이선스(entitlement) 제한 — 도구가 안 보이면 권한 확인

## 활용 시나리오 (프롬프트 예시)
| 목적 | 프롬프트 예 |
|------|-------------|
| 현황 파악 | "현재 워크스페이스 정보와 TestCases 폴더 구조를 요약해줘" |
| 테스트 케이스 생성 | "로그인 시나리오(정상/비밀번호 오류/잠긴 계정) 3개를 /TestCases/Login 폴더에 수동 TestCase로 만들어줘. 만들기 전에 계획을 보여줘" |
| API 테스트 | "https://api.example.com/v1/orders GET/POST로 API 모듈을 만들고 응답을 캡처해줘 (연결은 기존 'OrderAPI' 사용)" |
| 실행·분석 | "Smoke ExecutionList를 실행하고 끝나면 실패 스텝과 원인을 표로 정리해줘" |
| 결과 기반 수정 | "어제 실패한 TestCase의 실패 원인을 분석하고 수정안을 제안해줘. 적용은 내가 승인한 뒤에" |
| DI | "SQL Server 원천과 대상 테이블을 키 기준 Row-by-Row 비교하는 DI 테스트를 만들어줘" |
| Cloud | "Regression 플레이리스트를 내 개인 에이전트에서 실행하고 결과를 요약해줘" |

## 거버넌스·보안 체크리스트
- [ ] Commander MCP는 `127.0.0.1` 전용 유지, 외부 노출 금지
- [ ] Multi-user 워크스페이스에서 AI가 변경할 때는 **체크아웃 → 저장 → 사람이 검토 후 Check-in**
- [ ] `delete_objects`, `check_in_all`, `*_edit(Delete)` 등 변경 도구는 클라이언트에서 "매번 승인" 정책 유지
- [ ] Tosca Cloud 토큰/JWT를 채팅에 붙여 넣지 않음 (토큰은 IDE MCP 클라이언트가 보관)
- [ ] 사내 AI 사용 정책: 테스트 데이터·스크린샷에 개인정보가 포함되는지 확인
- [ ] 공식 Skills 사용 시 버전 고정(릴리스 zip + SHA256) 및 정기 업데이트

## MCP 연결 장애 빠른 진단
| 증상 | 원인 | 조치 |
|------|------|------|
| `ECONNREFUSED 127.0.0.1:46248` | Commander 미실행/워크스페이스 미오픈, 2026.1 Patch 1 미만, MCP 애드인 비활성(Patch 1), 포트 변경 | Commander+워크스페이스 열기, 패치 확인, MCP 설정의 포트 확인 |
| 도구 호출 중 Commander 멈춤 | 2026.1 Patch 2 이전의 연속 호출 문제 ✅ | Patch 2 이상 적용 |
| WSL/컨테이너에서 연결 불가 | 루프백이 Windows 호스트가 아님 | WSL mirrored 네트워킹 또는 Windows 네이티브 클라이언트 |
| Cloud 401 | 토큰 만료/로그인 미완료 | MCP 설정에서 서버 끄고 켜기 또는 재추가 → 재로그인 |
| Cloud 연결 거부 | 테넌트·spaceId 오타, VPN/프록시 | URL 패턴 재확인, 네트워크 |
| `mcp-remote` 실행 실패 | Node 미설치/구버전, 56874 포트 사용 중 | Node 18+ 설치, 포트 점유 프로세스 종료 |
| 사내 프록시의 SSL 검사로 실패 | Node가 사내 루트 CA를 모름 | 환경 변수 `NODE_EXTRA_CA_CERTS=<사내CA.pem>` ⚠️ |
| 도구가 일부만 보임 | 라이선스/권한 제한 | 제품 entitlement 확인 |

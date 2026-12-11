# Claude에서 Tosca Expert 사용하기

| 방법 | Tosca 지식(이 에이전트) | Commander MCP | Tosca Cloud MCP |
|------|:---:|:---:|:---:|
| A. **Claude Code** (CLI / VS Code·JetBrains 확장) | ✅ CLAUDE.md + `.mcp.json` 자동 | ✅ | ✅ |
| B. **Claude Desktop** | ✅ `tosca-expert` 로컬 MCP | ✅ (`mcp-remote` 브리지) | ✅ (`mcp-remote`) |
| C. **Claude Projects** (claude.ai 웹) | ✅ 지침·지식 업로드 | ❌ | ⚠️ (원격 커넥터, 미검증) |

---

## A. Claude Code

### 이 저장소에서 바로 사용
```powershell
git clone <이 저장소 URL> tosca-agent; cd tosca-agent
claude
```
- `CLAUDE.md`가 `AGENT.md`를 불러와 Claude가 Tosca Expert로 동작합니다.
- `.mcp.json`의 `tosca-expert` 서버(`uvx --from ./mcp-server tosca-expert-mcp`)를 처음 실행 시 승인하십시오. [uv](https://docs.astral.sh/uv/) 필요.
  uv가 없으면 `pip install ./mcp-server` 후 `.mcp.json`의 `command`를 `tosca-expert-mcp`, `args`를 `[]`로 바꾸십시오.

### 다른 프로젝트(예: Tosca 워크스페이스 작업 폴더)에서도 사용
```powershell
# 1) 서브에이전트를 사용자 전역에 복사
Copy-Item .claude\agents\tosca-expert.md $HOME\.claude\agents\
# 2) MCP 서버를 사용자 범위로 등록
pip install .\mcp-server
claude mcp add --scope user tosca-expert -- tosca-expert-mcp
claude mcp add --transport http --scope user tosca-commander http://127.0.0.1:46248/mcp     # Commander 2026.1 Patch 1+
# Tosca Cloud MCP: HTTP 직접 연결 후 Claude Code에서 /mcp 로 OAuth 인증
claude mcp add --transport http --scope user tosca-cloud https://<tenant>.my.tricentis.com/<spaceId>/_mcp/api/mcp
```
- ✅ Tosca Cloud의 Tricentis 문서 방식: Tosca Cloud 화면에서 복사한 구성을 `claude mcp add-json ToscaCloudMcpServer '<json>'`으로 등록
- ⚠️ WSL에서 Claude Code를 실행하면 `127.0.0.1`이 WSL 내부를 가리켜 Windows의 Commander MCP에 닿지 않습니다 → Windows 네이티브 실행 또는 WSL mirrored 네트워킹

확인: Claude Code에서 `/mcp` → 서버 상태가 connected, `/agents` → `tosca-expert`.

공식 Skills(Tricentis/mcp-skills)는 `knowledge/11-mcp-ai-integration.md`의 "공식 Skills 설치"를 참고하십시오
(`Install-CommanderMcpPack.ps1 -Ide Claude`).

---

## B. Claude Desktop

1. `pip install .\mcp-server` (또는 `uv tool install .\mcp-server`)
2. Claude Desktop → **Settings → Developer → Edit Config** 로 `claude_desktop_config.json` 열기
   (Windows: `%APPDATA%\Claude\claude_desktop_config.json`)
3. [`claude_desktop_config.example.json`](claude_desktop_config.example.json)에서 필요한 서버만 병합하거나 자동 병합:
   ```powershell
   .\scripts\Set-ToscaMcpClientConfig.ps1 -Client ClaudeDesktop -Target Expert
   .\scripts\Set-ToscaMcpClientConfig.ps1 -Client ClaudeDesktop -Target Commander
   .\scripts\Set-ToscaMcpClientConfig.ps1 -Client ClaudeDesktop -Target Cloud -Tenant <tenant> -Space <spaceId>
   ```
4. Claude Desktop을 **완전히 종료(트레이 아이콘 Quit) 후 재시작**
5. 새 대화에서 프롬프트 메뉴의 **`tosca_expert`** 프롬프트를 선택하면 에이전트 지침(AGENT.md)이 대화에 들어갑니다.
   (또는 Project를 만들어 아래 C의 지침을 넣고 대화)

- Commander/Cloud MCP는 Node.js(`npx`)가 필요합니다(`mcp-remote` 브리지).
- 문제 시 로그: `%APPDATA%\Claude\logs\mcp*.log`. 자주 나는 오류는 `knowledge/14-troubleshooting.md`의 MCP-01~06.

---

## C. Claude Projects (claude.ai 웹/앱)

1. **Projects → Create project** → 이름 `Tosca Expert`
2. **Set project instructions**: 저장소의 [`AGENT.md`](../../AGENT.md) 전체를 붙여 넣기
   - Projects에는 `tosca-expert` MCP 도구가 없으므로, AGENT.md 2.2의 "도구가 없으면 라우팅 표의 문서를 근거로 답합니다" 규칙에 따라 업로드한 지식을 사용합니다.
3. **Add content**: `knowledge/*.md` 15개 파일 업로드 (+ 사내 표준 문서)
4. 팀 플랜이면 프로젝트를 팀에 공유해 Tosca 담당자 전원이 같은 지침으로 사용할 수 있습니다.

# tosca-expert MCP 서버

Tosca Expert Agent의 **지식·진단·구성 생성·실행 도구**를 MCP(Model Context Protocol)로 제공하는 서버입니다.
VS Code(GitHub Copilot), Claude Desktop, Claude Code, Cursor, OpenAI Codex, ChatGPT(커넥터)에서 사용할 수 있습니다.

> Tricentis가 제공하는 **Commander MCP**(Tosca 2026.1 Patch 1+, `http://127.0.0.1:46248/mcp`)와 **Tosca Cloud MCP**는
> Tosca 객체(TestCase, Module, 실행)를 직접 다루고, 이 서버는 **설치·서버 구축·라이선스·운영 전문 지식과 운영 도구**를 담당합니다.
> 둘을 함께 연결하면 "Tosca 엔지니어 + Tosca 조작 권한"을 모두 갖춘 에이전트가 됩니다.

## 도구

| 도구 | 설명 | 부작용 |
|------|------|--------|
| `search(query, top_k)` | 지식베이스 검색 (한/영). ChatGPT 커넥터 규격 `{results:[{id,title,url}]}` | 없음 |
| `fetch(id)` | 섹션(`07-license:3`) 또는 문서(`07-license`) 본문 | 없음 |
| `list_topics()` | 목차 | 없음 |
| `diagnose(symptom)` | 증상 → 장애 항목(원인·확인·조치·근거) | 없음 |
| `port_reference(query)` | 포트 표 | 없음 |
| `build_install_command(product, version, ...)` | Commander/Server 무인 설치 명령 생성 | 없음 |
| `build_mcp_client_config(client, target, ...)` | Tosca MCP 연결 구성(JSON/TOML/명령) 생성 | 없음 |
| `check_tosca_server(url)` | Gateway TCP·HTTP·TLS(만료·SAN·신뢰) 점검, `host:7070` TCP 점검 | 네트워크 조회 |
| `execution_enqueue(project_name, events, ...)` | Execution API로 TestEvent 실행 등록 | **테스트 실행 시작** |
| `execution_status(execution_id)` / `execution_results(execution_id)` | 상태·결과 조회 | 네트워크 조회 |

`execution_results`의 판정 필드: `complete`(HTTP 200 전체 결과인지 — 206은 false), `valid`(JUnit XML로 검증됐고 testcase 1개 이상),
`passed`(**complete·valid이고 실패/오류 testcase가 없을 때만 true**), `verdict`(한국어 요약). `complete=false` 또는 `valid=false`는 성공으로 보고하지 않습니다.

프롬프트 `tosca_expert`, 리소스 `tosca://agent`(시스템 프롬프트 AGENT.md), `tosca://knowledge/index`(목차)도 제공합니다.

## 설치

```powershell
# Python 3.10+ 필요
cd mcp-server
python -m venv .venv
.\.venv\Scripts\Activate.ps1          # macOS/Linux: source .venv/bin/activate
pip install .                           # knowledge/와 AGENT.md가 패키지에 포함됩니다
tosca-expert-mcp --version
```

`uv` 사용 시: `uv tool install ./mcp-server` → 어디서든 `tosca-expert-mcp` 실행.

## 실행 방식

```powershell
# stdio (VS Code, Claude Desktop/Code, Cursor, Codex — 기본)
tosca-expert-mcp

# Streamable HTTP (팀 공용 서버) — 엔드포인트: http://<host>:8765/mcp
tosca-expert-mcp --transport streamable-http --host 0.0.0.0 --port 8765

# 외부 공개(ChatGPT 커넥터 등): 지식·생성 도구만 노출하고 HTTPS 리버스 프록시 뒤에 게시
tosca-expert-mcp --transport streamable-http --read-only --host 127.0.0.1 --port 8765

# 저장소 체크아웃에서 설치 없이 실행 (uv 필요)
uvx --from ./mcp-server tosca-expert-mcp
```

`--read-only`(또는 `TOSCA_MCP_READ_ONLY=1`)는 `check_tosca_server`, `execution_*`를 등록하지 않습니다.
이 서버에는 자체 인증이 없으므로 HTTP 모드를 외부에 게시할 때는 항상 `--read-only` + 프록시의 접근 제한(IP 허용 목록, SSO 등)을 함께 쓰십시오.

환경 변수:

| 변수 | 용도 |
|------|------|
| `TOSCA_KB_DIR` | 지식베이스 폴더 직접 지정 (사내 지식 추가본 사용 시) |
| `TOSCA_KB_BASE_URL` | 검색 결과 url 기준 주소 (예: 사내 Git 웹 URL) |
| `TOSCA_SERVER_URL` | Execution API용 Tosca Server URL (예: `https://tosca.corp.local`) |
| `TOSCA_CLIENT_ID` / `TOSCA_CLIENT_SECRET` | TUA API Access Token (HTTPS 필수) — **채팅에 입력하지 말고 MCP 구성의 env로 주입** |
| `TOSCA_CA_BUNDLE` | 사내 CA PEM 경로 (자체 서명/사내 CA) |
| `TOSCA_MCP_READ_ONLY` | `1`이면 `--read-only`와 동일 |
| `TOSCA_MCP_TRANSPORT` / `TOSCA_MCP_HOST` / `TOSCA_MCP_PORT` | `--transport` / `--host` / `--port` 기본값 |

## 클라이언트 연결 예

**VS Code** `.vscode/mcp.json`
```json
{
  "servers": {
    "tosca-expert": { "type": "stdio", "command": "tosca-expert-mcp", "args": [] },
    "tosca-commander": { "type": "http", "url": "http://127.0.0.1:46248/mcp" }
  }
}
```

**Claude Desktop** `claude_desktop_config.json`
```json
{
  "mcpServers": {
    "tosca-expert": {
      "command": "C:\\tools\\tosca-expert\\.venv\\Scripts\\tosca-expert-mcp.exe",
      "env": { "TOSCA_SERVER_URL": "https://tosca.corp.local" }
    }
  }
}
```

**Claude Code**
```bash
claude mcp add --scope user tosca-expert -- tosca-expert-mcp
```

**Codex** `~/.codex/config.toml`
```toml
[mcp_servers.tosca-expert]
command = "tosca-expert-mcp"
args = []
```

**ChatGPT (Developer mode 커넥터)**: `--read-only` HTTP 모드로 실행한 서버를 **인터넷에서 도달 가능한** HTTPS 주소로 게시
(ChatGPT는 OpenAI 클라우드에서 접속) → ChatGPT 설정 → Apps & Connectors → Advanced → Developer mode → Create → `https://<host>/mcp`.
`search`/`fetch`가 ChatGPT 커넥터 규격을 따릅니다. 자세한 절차: [`platforms/chatgpt/README.md`](../platforms/chatgpt/README.md).

## 테스트

```bash
pip install -e ".[test]"
pytest -q                      # MCP 서버 단위 테스트

# 저장소 루트에서: PowerShell 스크립트 동작 테스트까지 (pwsh 또는 powershell 필요, 없으면 해당 테스트는 건너뜀)
cd .. && python -m pytest -q mcp-server/tests tests
```

## 지식 추가
`knowledge/*.md`에 섹션(`##`, `###`)을 추가하면 다음 실행 시 자동 색인됩니다. 장애 항목은 `14-troubleshooting.md`의
`### [ID] 제목` + `- **키워드**: ...` 형식을 따르면 `diagnose`가 인식합니다.

# GPT(OpenAI)에서 Tosca Expert 사용하기

| 방법 | Tosca 지식(이 에이전트) | Commander MCP (로컬 워크스페이스 조작) | Tosca Cloud MCP | 난이도 |
|------|:---:|:---:|:---:|:---:|
| A. **Custom GPT** (ChatGPT 웹/앱) | ✅ 업로드 | ❌ | ❌ | 쉬움 |
| B. **ChatGPT 커넥터** (Developer mode) | ✅ `tosca-expert` HTTP 게시 | ❌ (로컬 전용, 노출 금지) | ⚠️ 미검증 | 중간 |
| C. **OpenAI Codex CLI / IDE 확장** | ✅ | ✅ | ✅ (mcp-remote) | 중간 |
| D. **VS Code + GitHub Copilot**에서 GPT 모델 선택 | ✅ | ✅ | ✅ | 쉬움 |

> Commander MCP까지 쓰려면 **C 또는 D**를 사용하십시오. ChatGPT(웹/앱)는 OpenAI 클라우드에서 MCP 서버에 접속하므로
> 사용자 PC의 `127.0.0.1:46248`에 연결할 수 없습니다.

---

## A. Custom GPT 만들기 (서버 불필요)

1. ChatGPT → **GPTs → Create → Configure**
2. **Name**: `Tosca Expert` / **Description**: `Tricentis Tosca 설치·서버·라이선스·운영·MCP 연동 전문 엔지니어`
3. **Instructions**: [`custom-gpt-instructions.md`](custom-gpt-instructions.md) 내용을 그대로 붙여 넣기 (약 2,900자, 한도 8,000자)
4. **Knowledge**: 저장소의 `knowledge/01-*.md` ~ `knowledge/15-*.md` (15개 파일) 업로드
   - 사내 표준(서버 이름, 인증서 발급 절차, 승인 프로세스)을 `16-company.md`처럼 추가하면 함께 참조합니다.
5. **Capabilities**: Web Search ✅(공식 문서 확인용), Code Interpreter ✅(로그 파일 분석용), Image Generation 불필요
6. **Conversation starters** 예:
   - `Tosca Server 2025.1을 HTTPS로 새로 구축하려고 합니다. 절차를 알려주세요.`
   - `"No valid license found" 오류가 납니다.`
   - `VS Code에서 Tosca Commander MCP를 연결하는 방법`
   - `2024.1에서 2026.1 LTS로 업그레이드 계획을 세워주세요.`
7. 공유 범위를 **조직 내부(Only people in workspace)**로 제한하는 것을 권장합니다.

지식이 바뀌면 Knowledge 파일을 다시 업로드하십시오.

---

## B. ChatGPT 커넥터로 `tosca-expert` MCP 연결

ChatGPT 웹/앱이 `search`/`fetch`(ChatGPT 커넥터 규격) 등 도구를 직접 호출하게 하는 방법입니다.

1. 인터넷에서 접근 가능한 서버(또는 DMZ)에서 **읽기 전용 모드**로 실행:
   ```powershell
   pip install ./mcp-server
   tosca-expert-mcp --transport streamable-http --read-only --host 127.0.0.1 --port 8765
   ```
   - `--read-only`: 지식·진단·구성 생성 도구만 노출 (`check_tosca_server`, `execution_*` 제외)
   - Execution API 환경 변수(`TOSCA_CLIENT_SECRET` 등)는 **설정하지 마십시오**
2. HTTPS 리버스 프록시(IIS ARR, nginx 등)로 `https://<공개 호스트>/mcp` → `http://127.0.0.1:8765/mcp` 게시
   - 이 서버에는 자체 인증이 없습니다. 프록시에서 **IP 허용 목록(OpenAI 송신 IP)·SSO** 등 접근 제한을 거십시오.
   - Streamable HTTP는 응답 스트리밍을 쓰므로 프록시 버퍼링을 끄십시오(nginx: `proxy_buffering off;`).
3. ChatGPT → **Settings → Apps & Connectors → Advanced settings → Developer mode** 켜기 → **Create**
   - MCP Server URL: `https://<공개 호스트>/mcp`, Authentication: `No authentication`(프록시에서 제한하는 경우)
4. 새 대화에서 **+ → Developer mode → Tosca Expert** 선택 후 질문
5. 확인: `list_topics 도구로 지식 목차를 보여줘` → 15개 문서가 보이면 성공

> ⚠️ ChatGPT의 메뉴 이름·요금제별 지원 범위는 자주 바뀝니다. 화면이 다르면 OpenAI 도움말의 "Developer mode / MCP connectors" 항목을 확인하십시오.
> ⚠️ Commander MCP를 터널(ngrok 등)로 외부에 노출해 ChatGPT에 연결하지 마십시오. 인증이 없어 워크스페이스를 원격 조작당할 수 있습니다.

---

## C. OpenAI Codex CLI / Codex IDE 확장

[`codex-config.toml`](codex-config.toml)의 필요한 블록을 `~/.codex/config.toml`에 추가하거나, 자동 병합:

```powershell
.\scripts\Set-ToscaMcpClientConfig.ps1 -Client Codex -Target Commander
.\scripts\Set-ToscaMcpClientConfig.ps1 -Client Codex -Target Expert
.\scripts\Set-ToscaMcpClientConfig.ps1 -Client Codex -Target Cloud -Tenant <tenant> -Space <spaceId>
```

확인: `codex mcp list` → 서버가 보이는지, Codex에서 `get_workspace_info를 호출해줘`.
Codex는 저장소 루트의 [`AGENTS.md`](../../AGENTS.md)를 자동으로 읽으므로, 이 저장소에서 Codex를 실행하면 Tosca Expert 지침이 적용됩니다.

---

## D. VS Code + GitHub Copilot (GPT 모델)

저장소 루트의 [README](../../README.md) "VS Code" 절차대로 구성한 뒤 Copilot Chat의 모델 선택에서 GPT 계열 모델을 고르면 됩니다.

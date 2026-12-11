# Tosca Expert Agent — Tricentis Tosca 전문 에이전트

Tricentis Tosca 엔지니어 업무를 **처음부터 끝까지** 수행하도록 설계한 AI 에이전트입니다.
같은 지침·지식·도구를 **Claude(Code/Desktop/Projects), GPT(Custom GPT/ChatGPT 커넥터/Codex), VS Code(GitHub Copilot)** 에서 그대로 사용합니다.

| 영역 | 에이전트가 하는 일 | 함께 제공되는 도구 |
|------|------------------|--------------------|
| 버전별 설치 | 13.x ~ 2026.1 LTS 요구사항(.NET 등), Commander/Server 무인 설치 명령, 업그레이드 경로 | `Test-ToscaPrerequisites`, `Install-ToscaCommander`, `Install-ToscaServer`, MCP `build_install_command` |
| HTTP/HTTPS 서버 구축 | Gateway·포트·방화벽, 인증서(SAN·EKU·개인 키) 발급·검증·교체, 14.1 이하(IIS) vs 14.2+ 차이 | `New-/Test-ToscaServerCertificate`, MCP `check_tosca_server`, `port_reference` |
| 라이선스 | Cloud / On-prem License Server(7070, 온라인·오프라인) / Node-locked 적용·반환·장애 | `Test-ToscaLicense` |
| 운영관리 | 일일 점검, 로그, 백업/복구, 사용자·권한, 인증서 갱신, 패치, 스키마 마이그레이션 | `Get-ToscaServerHealth`, `Backup-ToscaServer`, `Collect-ToscaLogs` |
| 실행·CI/CD | DEX, Execution API, Jenkins/Azure DevOps/GitLab | `Invoke-ToscaExecution`, MCP `execution_*` |
| AI·MCP 연동 | Commander MCP / Tosca Cloud MCP를 VS Code·Claude·GPT·Cursor에 연결, 공식 Skills | `Set-ToscaMcpClientConfig`, MCP `build_mcp_client_config` |
| 장애 해결 | 증상 → 원인 → 확인 → 조치 (설치·서버·TLS·라이선스·워크스페이스·DEX·MCP, 30여 항목) | MCP `diagnose` |

> **근거 등급**: 모든 지식에 ✅(Tricentis 공식 문서·공식 GitHub로 확인) / ⚠️(버전·환경에 따라 현장 확인 필요)를 표시했습니다.
> 에이전트는 확인되지 않은 포트·파라미터를 만들어내지 않고 확인 방법을 제시하도록 지시되어 있습니다.

---

## 구성

```
AGENT.md                      ← 에이전트 시스템 프롬프트(플랫폼 공통, 핵심)
knowledge/                    ← 지식베이스 15개 문서 (한국어)
  01-architecture … 15-sources
scripts/                      ← 고객 환경에서 실행하는 PowerShell 운영 도구 11종
mcp-server/                   ← tosca-expert MCP 서버 (지식 검색·진단·구성 생성·Execution API)
CLAUDE.md, .claude/agents/    ← Claude Code용 (CLAUDE.md가 AGENT.md를 불러옴, 서브에이전트)
.mcp.json                     ← Claude Code 프로젝트 MCP 구성 (tosca-expert)
AGENTS.md                     ← OpenAI Codex 등 AGENTS.md 지원 에이전트용
.github/copilot-instructions.md, .github/agents/   ← VS Code GitHub Copilot 지침·사용자 지정 에이전트
.vscode/mcp.json              ← VS Code MCP 구성 (tosca-expert + tosca-commander)
platforms/claude/             ← Claude Desktop / Claude Projects 설정 안내
platforms/chatgpt/            ← Custom GPT 지침, ChatGPT 커넥터, Codex 구성
```

### MCP 서버 3종의 역할

| MCP 서버 | 제공 | 하는 일 |
|----------|------|--------|
| **tosca-expert** | 이 저장소 | Tosca **엔지니어의 지식과 운영 도구** (설치·서버·라이선스·운영·장애 진단·구성 생성) |
| **Commander MCP** (`tosca-commander`) | Tricentis, Tosca **2026.1 LTS Patch 1+** 내장, `http://127.0.0.1:46248/mcp` | 열려 있는 **워크스페이스 조작** (TestCase·Module 조회/생성, 실행, 체크인) |
| **Tosca Cloud MCP** | Tricentis 호스팅, `https://{tenant}.my.tricentis.com/{spaceId}/_mcp/api/mcp` | Tosca Cloud 객체·실행 조작 (OAuth) |

**tosca-expert + Commander MCP(또는 Cloud MCP)** 를 함께 연결하면 "Tosca 엔지니어의 판단 + Tosca 조작 권한"을 모두 갖춘 에이전트가 됩니다.

---

## 빠른 시작

공통 준비 (MCP 서버를 쓰는 경우): Python 3.10+
```powershell
git clone <이 저장소 URL> tosca-agent
cd tosca-agent
pip install .\mcp-server          # 또는 uv tool install .\mcp-server
tosca-expert-mcp --version
```

### VS Code (GitHub Copilot — Claude·GPT 모델 모두)
1. 이 폴더를 VS Code로 열기 → `.vscode/mcp.json`의 **tosca-expert**를 시작(Start) (uv 필요. 없으면 `command`를 `tosca-expert-mcp`, `args`를 `[]`로)
2. Tosca 2026.1 Patch 1+ Commander를 실행하고 워크스페이스를 열면 **tosca-commander**도 시작 가능
3. Copilot Chat → **Agent 모드** → 에이전트 목록에서 **Tosca Expert** 선택 → 모델(Claude/GPT) 선택
4. 다른 프로젝트에서 쓰려면: `.\scripts\Set-ToscaMcpClientConfig.ps1 -Client VSCode -Target Commander -ProjectPath <폴더>`

### Claude
- **Claude Code**: 이 폴더에서 `claude` 실행 → 자동으로 Tosca Expert로 동작 (`CLAUDE.md` + `.mcp.json`)
- **Claude Desktop**: `.\scripts\Set-ToscaMcpClientConfig.ps1 -Client ClaudeDesktop -Target Expert` (+ `-Target Commander`) → 재시작 → `tosca_expert` 프롬프트 선택
- **Claude Projects(웹)**: 지침에 `AGENT.md`, 지식에 `knowledge/*.md` 업로드
- 자세히: [`platforms/claude/README.md`](platforms/claude/README.md)

### GPT (OpenAI)
- **Custom GPT**: Instructions에 [`platforms/chatgpt/custom-gpt-instructions.md`](platforms/chatgpt/custom-gpt-instructions.md), Knowledge에 `knowledge/*.md`
- **Codex CLI/IDE**: [`platforms/chatgpt/codex-config.toml`](platforms/chatgpt/codex-config.toml) → `~/.codex/config.toml` (Commander MCP 사용 가능)
- **ChatGPT 커넥터**: `tosca-expert-mcp --transport streamable-http --read-only`를 공개 HTTPS로 게시 후 Developer mode에서 등록
- 자세히: [`platforms/chatgpt/README.md`](platforms/chatgpt/README.md)

> ChatGPT 웹/앱은 사용자 PC의 Commander MCP(`127.0.0.1`)에 연결할 수 없습니다. GPT 모델로 Commander MCP를 쓰려면 **VS Code Copilot** 또는 **Codex**를 사용하십시오.
> Commander MCP를 터널로 외부에 노출하지 마십시오(인증 없음).

---

## 이렇게 물어보세요

```
Tosca Server 2025.1을 Windows Server 2022에 HTTPS로 구축하려고 합니다. 사내 CA를 씁니다.
2024.1 → 2026.1 LTS 업그레이드 계획과 체크리스트를 만들어 주세요. Multi-user, SQL Server 저장소입니다.
폐쇄망에서 License Server를 오프라인 모드로 활성화하는 방법
"No valid license found" 오류가 갑자기 납니다.
인증서가 다음 주에 만료됩니다. 무중단에 가깝게 교체하는 절차는?
VS Code에서 Tosca Commander MCP를 연결하고, 로그인 TestCase를 만들어 주세요.
Jenkins에서 Tosca TestEvent를 실행하고 결과를 JUnit으로 받고 싶어요.
```

에이전트는 버전·환경 중 **답을 바꾸는 항목만** 묻고, `결론 → 가정 → 사전 조건·백업 → 명령 → 검증 → 롤백 → 주의` 순서로 답합니다.

---

## 운영 스크립트 (고객 서버에서 실행)

Windows PowerShell 5.1/7, 관리자 권한. 변경 스크립트는 `-WhatIf`/`-Confirm` 지원. 상세: [`scripts/README.md`](scripts/README.md)

```powershell
.\scripts\Test-ToscaPrerequisites.ps1 -Role Server -TargetVersion 2025.1
.\scripts\Install-ToscaServer.ps1 -Installer '.\Tricentis Tosca Server 2025.1.0.exe' -Protocol Https -Thumbprint <TP> -HostName tosca.corp.local
.\scripts\Get-ToscaServerHealth.ps1 -GatewayUrl https://tosca.corp.local/ -LicenseServer licsrv.corp.local -Report D:\health\today.md
.\scripts\Backup-ToscaServer.ps1 -Destination D:\ToscaBackup
.\scripts\Collect-ToscaLogs.ps1          # 지원 티켓용 로그 ZIP (비밀값 마스킹)
```

---

## 지식 확장·유지보수

- 사내 표준(서버 목록, 인증서 발급 절차, 변경 승인)을 `knowledge/16-company.md` 같은 문서로 추가하면 MCP 검색·Custom GPT·Projects 모두에서 함께 참조합니다.
- 작성 규칙: [`knowledge/README.md`](knowledge/README.md) (근거 등급, 장애 항목 `### [ID] 제목` 형식)
- 새 Tosca 버전이 나오면 `02-versions.md`, `03/04` 설치 문서, `14-troubleshooting.md`를 갱신하십시오.
- 테스트: `pip install -e "./mcp-server[test]" && python -m pytest -q mcp-server/tests tests`
  (MCP 서버 단위 테스트 + 모의 Execution API·서비스·robocopy를 쓰는 PowerShell 스크립트 동작 테스트)
- CI: `.github/workflows/ci.yml` — Windows PowerShell 5.1과 PowerShell 7 양쪽에서 코드 페이지(949/932/936/1252) 구문 검사와 스크립트 테스트, PSScriptAnalyzer 호환성 검사
- PowerShell 파일은 **UTF-8 BOM**으로 저장합니다. 편집기가 BOM을 지우면 한국어 Windows PowerShell 5.1에서 실행 전에 구문 오류가 납니다.

## 한계와 주의

- 이 에이전트는 Tricentis 공식 제품이 아니며, 지식은 공식 문서·공식 GitHub(Tricentis/mcp-skills, Tricentis/ToscaExecutionClient)·릴리스 노트를 바탕으로 정리했습니다(출처: [`knowledge/15-sources.md`](knowledge/15-sources.md)).
  ⚠️ 표시 항목은 설치 버전·패치에서 반드시 확인하십시오.
- 라이선스 발급·이전, 제품 결함, 보안 취약점은 Tricentis Support Hub 지원이 필요합니다. 에이전트는 이를 안내하고 첨부할 로그 수집을 돕습니다.
- PowerShell 스크립트는 실제 Tosca 설치본 없이 검증했습니다(구문·호환성 검사, 모의 Execution API·서비스·robocopy 대상 동작 테스트).
  실제 Tosca Server·DEX·License Server와의 연동은 미검증이므로 운영 적용 전 테스트 서버에서 `-WhatIf`로 먼저 실행하십시오.
- CI 게이트에는 `Invoke-ToscaExecution.ps1`의 종료 코드(0 성공, 1 테스트 실패, 2~5 실행·수집 실패)를 쓰고, 공식 Execution Client를 쓸 때는 결과 검증 단계를 추가하십시오
  (공식 클라이언트는 결과가 일부만 와도 0으로 끝날 수 있음 — [`knowledge/10-dex-ci-cd.md`](knowledge/10-dex-ci-cd.md)).

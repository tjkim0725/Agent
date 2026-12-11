"""Tosca Expert MCP server.

Tools
-----
search / fetch                 knowledge-base retrieval (ChatGPT connector compatible shapes)
list_topics                    knowledge-base table of contents
diagnose                       symptom → troubleshooting entries
port_reference                 Tosca port table
build_install_command          unattended install command lines (Commander / Server)
build_mcp_client_config        Tosca MCP config for VS Code, Claude, Cursor, Codex, Copilot CLI, ChatGPT
check_tosca_server             TCP/HTTP/TLS check of a Tosca Server gateway URL
execution_enqueue/status/results   Tosca Server Execution API (needs TOSCA_SERVER_URL etc. in env)

``--read-only`` (or TOSCA_MCP_READ_ONLY=1) leaves out check_tosca_server and execution_*.

Prompt ``tosca_expert`` and resource ``tosca://agent`` expose the agent system prompt (AGENT.md).
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
from typing import Any

from . import __version__
from .builders import build_install_command as _build_install_command
from .builders import build_mcp_client_config as _build_mcp_client_config
from .builders import port_reference as _port_reference
from .diagnose import diagnose as _diagnose
from .execution import ExecutionApiClient, ExecutionApiConfig, ExecutionApiError, check_server
from .kb import KnowledgeBase, snippet

try:  # mcp >= 2.0
    from mcp.server.mcpserver import MCPServer as _Server

    _MCP_V2 = True
except ImportError:  # mcp 1.x
    from mcp.server.fastmcp import FastMCP as _Server  # type: ignore[no-redef]

    _MCP_V2 = False

from mcp.types import ToolAnnotations

INSTRUCTIONS = """\
당신은 Tricentis Tosca 전문 엔지니어 에이전트의 도구 서버입니다.
- 설치·HTTPS·라이선스·운영·DEX/CI·MCP 연동 질문은 먼저 `search`로 근거 문서를 찾고 `fetch`로 본문을 읽은 뒤 답하세요.
- 장애 문의는 `diagnose`를 먼저 호출하세요. 무인 설치 명령은 `build_install_command`, AI 클라이언트 연결 구성은 `build_mcp_client_config`.
- 근거 등급: ✅ 공식 확인 / ⚠️ 현장 확인 필요. ⚠️ 정보는 확인 방법과 함께 제시하세요.
- 되돌릴 수 없는 작업(스키마 마이그레이션, 라이선스 반환, 삭제, 인증서 교체)은 백업과 사용자 확인을 먼저 안내하세요.
- execution_enqueue는 실제 테스트 실행을 시작하므로 사용자 확인 후 호출하세요. 비밀값을 채팅으로 요구하지 마세요.
전체 에이전트 지침은 프롬프트 `tosca_expert` 또는 리소스 `tosca://agent`에 있습니다.
"""

READ_ONLY = ToolAnnotations(readOnlyHint=True, destructiveHint=False, idempotentHint=True, openWorldHint=False)
NETWORK_READ = ToolAnnotations(readOnlyHint=True, destructiveHint=False, idempotentHint=True, openWorldHint=True)
TRIGGERS_RUN = ToolAnnotations(readOnlyHint=False, destructiveHint=False, idempotentHint=False, openWorldHint=True)


def _find_agent_md(kb_dir: Path) -> Path | None:
    env = os.environ.get("TOSCA_AGENT_MD")
    candidates = [Path(env)] if env else []
    candidates += [kb_dir / "AGENT.md", kb_dir.parent / "AGENT.md"]
    return next((p for p in candidates if p.is_file()), None)


def create_server(kb: KnowledgeBase | None = None, read_only: bool = False) -> Any:
    """Build the server. ``read_only=True`` registers only the knowledge/builder tools (no network, no execution)."""
    kb = kb or KnowledgeBase()
    server = _Server(name="tosca-expert", instructions=INSTRUCTIONS)
    agent_md = _find_agent_md(kb.kb_dir)
    exec_client: dict[str, ExecutionApiClient] = {}

    def client() -> ExecutionApiClient:
        if "c" not in exec_client:
            exec_client["c"] = ExecutionApiClient(ExecutionApiConfig.from_env())
        return exec_client["c"]

    # ── knowledge ────────────────────────────────────────────────────────────────────────
    @server.tool(
        name="search",
        description=(
            "Tosca 지식베이스(설치, Tosca Server HTTP/HTTPS, 인증서, 포트, 라이선스, 운영, 저장소, DEX/CI, MCP 연동, "
            "TCShell/TCAPI, 장애 해결)를 검색합니다. 한국어/영어 모두 가능. 결과의 id를 fetch에 전달해 본문을 읽으세요."
        ),
        annotations=READ_ONLY,
    )
    def search(query: str, top_k: int = 8) -> dict:
        hits = kb.search(query, top_k=max(1, min(top_k, 20)))
        return {
            "results": [
                {
                    "id": sec.id,
                    "title": f"{kb.documents[sec.doc].title} — {sec.title}",
                    "url": kb.url_for(sec.id),
                    "snippet": snippet(sec.text, query),
                    "score": round(score, 3),
                }
                for sec, score in hits
            ]
        }

    @server.tool(
        name="fetch",
        description="search 결과의 id(예: '05-server-http-https:3') 또는 문서 id(예: '07-license')로 전체 본문을 가져옵니다.",
        annotations=READ_ONLY,
    )
    def fetch(id: str) -> dict:  # noqa: A002 - name required by ChatGPT connector spec
        item = kb.get(id)
        if item is None:
            return {"id": id, "title": "not found", "text": f"'{id}' 를 찾을 수 없습니다. list_topics 또는 search를 사용하세요.",
                    "url": "", "metadata": {}}
        return item

    @server.tool(name="list_topics", description="지식베이스 문서와 섹션 목록(목차)을 반환합니다.", annotations=READ_ONLY)
    def list_topics() -> dict:
        return {"kb_dir": str(kb.kb_dir), "documents": kb.topics()}

    @server.tool(
        name="diagnose",
        description=(
            "증상(오류 메시지, 현상)을 설명하면 Tosca 장애 해결 항목(원인·확인 명령·조치·근거)을 우선순위대로 반환합니다. "
            "예: 'Landing page 접속 안 됨 443', 'No valid license', 'ECONNREFUSED 46248', 'workspace locked'"
        ),
        annotations=READ_ONLY,
    )
    def diagnose(symptom: str, top_k: int = 3) -> dict:
        return _diagnose(kb, symptom, top_k=max(1, min(top_k, 10)))

    @server.tool(
        name="port_reference",
        description="Tosca 포트 표(Gateway 443/80, License Server 7070, Commander MCP 46248, Consul 등). query로 구성요소/포트 필터.",
        annotations=READ_ONLY,
    )
    def port_reference(query: str | None = None) -> dict:
        return _port_reference(kb, query)

    # ── generators ──────────────────────────────────────────────────────────────────────
    @server.tool(
        name="build_install_command",
        description=(
            "Tosca Commander 또는 Tosca Server 무인 설치 명령을 생성합니다. product: 'commander' | 'server'. "
            "Commander features(ADDLOCAL): ToscaCommander, DexAgent, TricentisTBox, ToscaBIDataTesting, Tosca_VisionAIEngine, ToscaCopilot. "
            "Server: protocol 'https'(thumbprint, host_name 필요) 또는 'http'."
        ),
        annotations=READ_ONLY,
    )
    def build_install_command(
        product: str,
        version: str = "2026.1",
        features: list[str] | None = None,
        install_dir: str | None = None,
        projects_dir: str | None = None,
        diagnostics: bool | None = None,
        protocol: str = "https",
        port: int | None = None,
        thumbprint: str | None = None,
        host_name: str | None = None,
        store_name: str = "My",
        data_dir: str | None = None,
    ) -> dict:
        return _build_install_command(
            product, version, features, install_dir, projects_dir, diagnostics,
            protocol, port, thumbprint, host_name, store_name, data_dir,
        )

    @server.tool(
        name="build_mcp_client_config",
        description=(
            "Tosca MCP 서버 연결 구성을 생성합니다. client: vscode | claude-desktop | claude-code | cursor | codex | "
            "copilot-cli | chatgpt. target: commander(Commander 2026.1 P1+ 내장, 127.0.0.1:46248) | "
            "cloud(Tosca Cloud, tenant 필요) | expert(이 서버)."
        ),
        annotations=READ_ONLY,
    )
    def build_mcp_client_config(
        client: str,
        target: str = "commander",
        tenant: str | None = None,
        space: str = "default",
        port: int = 46248,
        expert_command: str = "tosca-expert-mcp",
        expert_url: str | None = None,
    ) -> dict:
        return _build_mcp_client_config(client, target, tenant, space, port, expert_command, None, expert_url)

    # ── network checks / execution ─────────────────────────────────────────────────────
    # Not registered in read-only mode (e.g. a public HTTPS deployment for a ChatGPT connector):
    # these tools reach other hosts from the server machine or start real test runs.
    if not read_only:
        @server.tool(
            name="check_tosca_server",
            description=(
                "이 MCP 서버가 실행 중인 머신에서 Tosca Server Gateway URL(예: https://tosca.corp.local)의 TCP·HTTP·TLS 인증서"
                "(만료, SAN, 신뢰 체인)를 점검합니다. 'host:7070' 형식으로 License Server TCP 연결도 확인할 수 있습니다."
            ),
            annotations=NETWORK_READ,
        )
        def check_tosca_server(url: str) -> dict:
            if "://" not in url and url.rsplit(":", 1)[-1].isdigit():
                url = "tcp://" + url
            if url.startswith("tcp://"):
                import socket
                import urllib.parse

                p = urllib.parse.urlparse(url)
                try:
                    with socket.create_connection((p.hostname, p.port), timeout=10):
                        return {"url": url, "overall": "PASS", "checks": [{"check": "TCP", "status": "PASS", "detail": "연결됨"}]}
                except OSError as e:
                    return {"url": url, "overall": "FAIL", "checks": [{"check": "TCP", "status": "FAIL", "detail": str(e)}]}
            return check_server(url)

        @server.tool(
            name="execution_enqueue",
            description=(
                "Tosca Server Execution API로 TestEvent 실행을 큐에 등록합니다(실제 테스트 실행이 시작됨 — 사용자 확인 후 호출). "
                "events: 이벤트 이름 또는 uniqueId 목록. 환경 변수 TOSCA_SERVER_URL(+HTTPS면 TOSCA_CLIENT_ID/TOSCA_CLIENT_SECRET) 필요. "
                "요구사항: Tosca Server 15.2+, AOS 기반 DEX."
            ),
            annotations=TRIGGERS_RUN,
        )
        def execution_enqueue(
            project_name: str,
            events: list[str],
            execution_environment: str = "Dex",
            import_results: bool = True,
            creator: str = "tosca-expert-mcp",
        ) -> dict:
            try:
                return client().enqueue(project_name, events, execution_environment, import_results, creator)
            except ExecutionApiError as e:
                return {"error": str(e), "hint": "diagnose('Execution Client enqueue 실패') 참고"}

        @server.tool(
            name="execution_status",
            description="execution_enqueue가 반환한 execution_id의 상태를 조회합니다 (Completed/Error/Cancelled면 finished=true).",
            annotations=NETWORK_READ,
        )
        def execution_status(execution_id: str) -> dict:
            try:
                return client().status(execution_id)
            except ExecutionApiError as e:
                return {"error": str(e)}

        @server.tool(
            name="execution_results",
            description=(
                "실행 결과(XML)와 판정을 가져옵니다. passed=true(전체 결과 HTTP 200 + JUnit 검증 + 실패 0)일 때만 성공입니다. "
                "complete=false(HTTP 206 부분 결과)나 valid=false(XML 검증 실패·testcase 없음)는 성공으로 보고하지 마세요. "
                "partial=true면 진행 중 부분 결과를 요청합니다."
            ),
            annotations=NETWORK_READ,
        )
        def execution_results(execution_id: str, partial: bool = False, include_content: bool = False) -> dict:
            try:
                res = client().results(execution_id, partial)
            except ExecutionApiError as e:
                return {"error": str(e)}
            if not include_content:
                content = res.pop("content", "")
                res["content_preview"] = content[:2000]
            return res

    # ── prompt / resources ──────────────────────────────────────────────────────────────
    @server.prompt(name="tosca_expert", description="Tosca Expert Agent 시스템 프롬프트(AGENT.md)를 불러옵니다.")
    def tosca_expert_prompt() -> str:
        if agent_md:
            return agent_md.read_text(encoding="utf-8")
        return INSTRUCTIONS

    @server.resource("tosca://agent", name="agent", description="Tosca Expert Agent 시스템 프롬프트", mime_type="text/markdown")
    def agent_resource() -> str:
        return agent_md.read_text(encoding="utf-8") if agent_md else INSTRUCTIONS

    @server.resource("tosca://knowledge/index", name="knowledge-index", description="지식베이스 목차(JSON)", mime_type="application/json")
    def kb_index() -> str:
        return json.dumps(kb.topics(), ensure_ascii=False, indent=2)

    return server


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(prog="tosca-expert-mcp", description="Tosca Expert MCP server")
    parser.add_argument("--transport", choices=["stdio", "streamable-http", "sse"], default=os.environ.get("TOSCA_MCP_TRANSPORT", "stdio"))
    parser.add_argument("--host", default=os.environ.get("TOSCA_MCP_HOST", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=int(os.environ.get("TOSCA_MCP_PORT", "8765")))
    parser.add_argument("--kb-dir", default=None, help="knowledge 폴더 경로 (기본: TOSCA_KB_DIR 또는 자동 탐색)")
    parser.add_argument(
        "--read-only",
        action="store_true",
        default=os.environ.get("TOSCA_MCP_READ_ONLY", "").lower() in ("1", "true", "yes"),
        help="지식/생성 도구만 노출 (check_tosca_server, execution_* 제외). 외부 공개 배포 시 사용",
    )
    parser.add_argument("--version", action="version", version=f"tosca-expert-mcp {__version__}")
    args = parser.parse_args(argv)

    kb = KnowledgeBase(Path(args.kb_dir)) if args.kb_dir else KnowledgeBase()
    server = create_server(kb, read_only=args.read_only)
    if args.transport == "stdio":
        server.run("stdio")
    elif _MCP_V2:
        server.run(args.transport, host=args.host, port=args.port)
    else:  # mcp 1.x keeps host/port on settings
        server.settings.host = args.host
        server.settings.port = args.port
        server.run(args.transport)


if __name__ == "__main__":
    main()

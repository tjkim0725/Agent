"""Generators for install commands, MCP client configs and the port reference."""

from __future__ import annotations

import json
import re

from .kb import KnowledgeBase

COMMANDER_FEATURES = [
    "ToscaCommander",
    "DexAgent",
    "TricentisTBox",
    "ToscaBIDataTesting",
    "Tosca_VisionAIEngine",
    "ToscaCopilot",
]

DOTNET_BY_VERSION = {
    "2023.1": ".NET Framework 4.8 + .NET 6.0 (Hosting Bundle)",
    "2023.2": ".NET Framework 4.8 + .NET 6.0 (Hosting Bundle)",
    "2024.1": ".NET Framework 4.8 + .NET 8",
    "2024.2": ".NET 8",
    "2025.1": ".NET 8.0 Hosting Bundle",
    "2026.1": ".NET 10 Hosting Bundle",
}

COMMANDER_MCP_DEFAULT_PORT = 46248
CLOUD_MCP_CALLBACK_PORT = 56874


# Installer file names confirmed in official documentation. Other versions get a placeholder
# instead of a guessed name (non-LTS releases, for example, do not carry "LTS" in the name).
KNOWN_INSTALLERS = {
    ("commander", "2026.1"): "Tricentis Tosca 2026.1.0 LTS.exe",
    ("server", "2025.1"): "Tricentis Tosca Server 2025.1.0.exe",
    ("server", "2024.1"): "Tricentis Tosca Server 2024.1.0.exe",
}


def normalize_version(version: str) -> str:
    """'25.1' -> '2025.1' (GitHub/short labels), '2026.1 LTS' -> '2026.1', '16.0' -> '16.0' (classic versions stay)."""
    v = version.strip().lower().replace("lts", "").strip()
    m = re.match(r"^(\d{4})\.(\d+)", v)
    if m:
        return f"{m.group(1)}.{m.group(2)}"
    m = re.match(r"^(\d{1,2})\.(\d+)", v)
    if m:
        major = int(m.group(1))
        if major >= 23:  # year-based releases written as 23.x .. 2x.x
            return f"20{major}.{m.group(2)}"
        return f"{major}.{m.group(2)}"  # classic 13.x .. 16.x
    return version.strip()


def _is_classic(ver: str) -> bool:
    return bool(re.match(r"^\d{1,2}\.\d+$", ver))


def _version_tuple(ver: str) -> tuple[int, int]:
    m = re.match(r"^(\d+)\.(\d+)", ver)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)


def _q(value: str) -> str:
    return f'"{value}"'


def _psq(value: object) -> str:
    """Single-quoted PowerShell literal (safe for <, >, spaces and quotes)."""
    return "'" + str(value).replace("'", "''") + "'"


# ── install commands ───────────────────────────────────────────────────────────────────────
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
    installer_file: str | None = None,
) -> dict:
    """Unattended install command for Commander or Tosca Server.

    `cmd` (direct installer call) and `wrapper_script` (scripts/Install-Tosca*.ps1) always describe the same
    installation: every option that changes the installer arguments is passed to both.
    """
    product = product.strip().lower()
    ver = normalize_version(version)
    warnings: list[str] = []
    notes: list[str] = [
        "공식 구문: \"<설치 파일>.exe\" /s <arguments> /qn  (/s = silent, /qn = Windows Installer UI 숨김)",
        "인자 이름은 버전마다 달라질 수 있으므로 대상 버전의 무인 설치 문서를 최종 확인하세요.",
    ]
    if ver in DOTNET_BY_VERSION:
        notes.append(f"{ver} 사전 요구 .NET: {DOTNET_BY_VERSION[ver]} — 재부팅 통제가 필요하면 미리 설치")
    args: list[str] = ["/s"]
    wrapper_args: list[str] = []

    if product in {"commander", "client", "tosca"}:
        kind = "commander"
        if install_dir:
            args.append(f"INSTALLDIR={_q(install_dir)}")
            wrapper_args.append(f"-InstallDir {_psq(install_dir)}")
        if projects_dir:
            args.append(f"TOSCA_PROJECTS={_q(projects_dir)}")
            wrapper_args.append(f"-ProjectsDir {_psq(projects_dir)}")
        if diagnostics is not None:
            args.append(f"DIAGNOSTICS={1 if diagnostics else 0}")
            wrapper_args.append(f"-Diagnostics {1 if diagnostics else 0}")
        if features is not None:
            unknown = [f for f in features if f not in COMMANDER_FEATURES]
            if unknown:
                warnings.append(
                    f"알 수 없는 기능 이름 {unknown} — 2026.1 기준 이름: {', '.join(COMMANDER_FEATURES)}"
                )
            args.append("ADDLOCAL=" + ",".join(features))
            if features:
                wrapper_args.append("-Features " + ",".join(_psq(f) for f in features))
            else:
                wrapper_args.append("-NoOptionalFeatures")
                notes.append("ADDLOCAL= 뒤가 비어 있으면 선택 기능을 하나도 설치하지 않습니다 (래퍼: -NoOptionalFeatures).")
        else:
            notes.append("ADDLOCAL을 생략했으므로 모든 기능이 설치됩니다.")
        if ver == "2026.1":
            notes.append("MCP(AI 연동)를 쓰려면 2026.1 Patch 1 이상, Patch 2 이상 권장(애드인 기본 활성화).")
        script = "Install-ToscaCommander.ps1"
    elif product in {"server", "toscaserver", "tosca server"}:
        kind = "server"
        if _is_classic(ver) and _version_tuple(ver) < (14, 2):
            warnings.append(
                f"Tosca Server {ver}은 IIS 기반입니다(14.1 이하). THUMBPRINT/LANDINGPAGE_PORT 같은 Gateway 인자가 없고 "
                "HTTPS는 IIS 바인딩으로 구성합니다 — knowledge/05-server-http-https.md 참고."
            )
        protocol = protocol.lower()
        if protocol == "https":
            port = port or 443
            if thumbprint:
                clean = re.sub(r"[^0-9A-Fa-f]", "", thumbprint).upper()
                if clean != thumbprint:
                    warnings.append(f"Thumbprint의 공백/숨은 문자를 제거했습니다: {clean}")
            else:
                warnings.append("HTTPS 설치에는 인증서 Thumbprint가 필수입니다 (설치 중 입력해야 진행 가능).")
                clean = "<THUMBPRINT>"
            host = host_name or "<FQDN>"
            args += [f"THUMBPRINT={_q(clean)}", f"HOSTNAME={_q(host)}", f"STORENAME={_q(store_name)}"]
            wrapper_args += [f"-Thumbprint {_psq(clean)}", f"-HostName {_psq(host)}", f"-StoreName {_psq(store_name)}"]
            notes.append("인증서 요구사항: SAN에 호스트 이름, EKU Server Authentication, 개인 키, Local Machine 저장소(16.0: exportable).")
            notes.append("설치 전 검증: scripts/Test-ToscaServerCertificate.ps1 -Thumbprint <TP> -HostName <FQDN> (래퍼가 자동 실행)")
        else:
            protocol = "http"
            port = port or 80
            args.append("USE_HTTPS=0")
            warnings.append("HTTP는 토큰이 평문으로 전송됩니다. PoC/격리망에만 사용하세요.")
        args.append(f"LANDINGPAGE_PORT={port}")
        wrapper_args[:0] = [f"-Protocol {protocol.capitalize()}", f"-Port {port}"]
        if data_dir:
            args.append(f"DATADIR={_q(data_dir)}")
            wrapper_args.append(f"-DataDir {_psq(data_dir)}")
        if install_dir:
            args.append(f"INSTALLDIR={_q(install_dir)}")
            wrapper_args.append(f"-InstallDir {_psq(install_dir)}")
        if diagnostics is not None:
            args.append(f"DIAGNOSTICS={1 if diagnostics else 0}")
            wrapper_args.append(f"-Diagnostics {1 if diagnostics else 0}")
        notes.append("Tosca Server 버전은 Commander 버전과 같아야 합니다. Administration Console/REST API를 쓰려면 같은 서버에 Tosca를 먼저 설치.")
        script = "Install-ToscaServer.ps1"
    else:
        raise ValueError("product 는 'commander' 또는 'server' 입니다.")

    if installer_file:
        installer = installer_file
    elif (kind, ver) in KNOWN_INSTALLERS:
        installer = KNOWN_INSTALLERS[(kind, ver)]
    else:
        label = "Tosca Server" if kind == "server" else "Tosca"
        installer = f"<{label} {ver} 설치 파일>.exe"
        warnings.append(
            f"{ver} 설치 파일 이름은 확인된 값이 없어 자리표시자를 넣었습니다. 다운로드한 실제 파일 이름으로 바꾸거나 "
            "installer_file 인자로 지정하세요 (LTS 여부·패치 번호에 따라 이름이 다릅니다)."
        )

    args.append("/qn")
    arg_str = " ".join(args)
    cmd = f"{_q(installer)} {arg_str}"
    ps = (
        f"$p = Start-Process -FilePath {_psq('.\\' + installer)} -ArgumentList {_psq(arg_str)} -Wait -PassThru\n"
        "$p.ExitCode   # 0 성공, 3010 재부팅 필요, 1603 치명적 오류(로그 확인), 1618 다른 설치 진행 중"
    )
    wrapper = " ".join([f".\\scripts\\{script} -Installer {_psq('.\\' + installer)}", *wrapper_args])
    return {
        "product": product,
        "version": ver,
        "installer_file": installer,
        "cmd": cmd,
        "powershell": ps,
        "wrapper_script": wrapper,
        "warnings": warnings,
        "notes": notes,
    }


# ── MCP client configs ─────────────────────────────────────────────────────────────────────
def _target_url(target: str, tenant: str | None, space: str, port: int) -> str | None:
    if target == "commander":
        return f"http://127.0.0.1:{port}/mcp"
    if target == "cloud":
        return f"https://{tenant or '<tenant>'}.my.tricentis.com/{space}/_mcp/api/mcp"
    return None


def _cloud_remote_args(url: str) -> list[str]:
    return [
        "-y", "mcp-remote@latest", url, str(CLOUD_MCP_CALLBACK_PORT), "--host", "127.0.0.1",
        "--static-oauth-client-info", '{"client_id":"MCPServer"}',
        "--static-oauth-client-metadata", '{"scope":"tta"}',
    ]


def _toml_str(s: str) -> str:
    return json.dumps(s, ensure_ascii=False)


def build_mcp_client_config(
    client: str,
    target: str = "commander",
    tenant: str | None = None,
    space: str = "default",
    port: int = COMMANDER_MCP_DEFAULT_PORT,
    expert_command: str = "tosca-expert-mcp",
    expert_args: list[str] | None = None,
    expert_url: str | None = None,
) -> dict:
    client = client.strip().lower().replace(" ", "-").replace("_", "-")
    target = target.strip().lower()
    if target not in {"commander", "cloud", "expert"}:
        raise ValueError("target 은 commander | cloud | expert 입니다.")
    expert_args = expert_args or []
    url = _target_url(target, tenant, space, port)
    name = {"commander": "tosca-commander", "cloud": "ToscaCloudMcpServer", "expert": "tosca-expert"}[target]
    steps: list[str] = []
    warnings: list[str] = []
    if target == "commander":
        steps.append("Tosca Commander 2026.1 Patch 1+ 실행 → 워크스페이스 열기 (Patch 2+는 MCP 애드인 기본 활성화)")
    if target == "cloud":
        if not tenant:
            warnings.append("tenant 를 지정하세요 (https://<tenant>.my.tricentis.com).")
        steps.append("Tosca Cloud 화면에서 복사한 구성이 있으면 그것을 우선 사용하세요 (공식 권장).")

    def stdio_expert() -> dict:
        return {"command": expert_command, "args": expert_args}

    if client in {"vscode", "vs-code", "copilot", "github-copilot"}:
        if target == "expert":
            server = {"type": "http", "url": expert_url} if expert_url else {"type": "stdio", **stdio_expert()}
        else:
            server = {"type": "http", "url": url}
        content = json.dumps({"servers": {name: server}}, indent=2, ensure_ascii=False)
        file = ".vscode/mcp.json (프로젝트) 또는 명령 팔레트 'MCP: Open User Configuration' (사용자)"
        steps += ["파일 저장 → Copilot Chat을 Agent 모드로 전환 → 도구(🔧) 목록에서 서버 확인", "모델 선택기에서 Claude 또는 GPT 모델 선택"]
        fmt = "json"
    elif client in {"claude-desktop", "claudedesktop"}:
        if target == "commander":
            server = {"command": "npx", "args": ["-y", "mcp-remote@latest", url, "--allow-http"]}
        elif target == "cloud":
            server = {"command": "npx", "args": _cloud_remote_args(url)}
        else:
            server = stdio_expert()
        content = json.dumps({"mcpServers": {name: server}}, indent=2, ensure_ascii=False)
        file = "Windows: %APPDATA%\\Claude\\claude_desktop_config.json / macOS: ~/Library/Application Support/Claude/claude_desktop_config.json"
        steps += ["Settings → Developer → Edit Config 에서 mcpServers에 병합", "Claude Desktop을 트레이에서 완전히 종료 후 재시작"]
        if target != "expert":
            steps.append("Node.js 18+ 필요 (npx). nvm 사용 시 command에 npx 절대 경로 지정")
            warnings.append("Claude Desktop의 Connectors(원격 커넥터)는 클라우드에서 접속하므로 127.0.0.1 Commander MCP에는 쓸 수 없습니다.")
        fmt = "json"
    elif client in {"claude-code", "claudecode", "claude"}:
        if target == "expert":
            content = "claude mcp add --scope user tosca-expert -- " + " ".join([expert_command, *expert_args])
            if expert_url:
                content = f"claude mcp add --transport http --scope user tosca-expert {expert_url}"
        else:
            content = f"claude mcp add --transport http --scope user {name} {url}"
        project_json = json.dumps(
            {"mcpServers": {name: ({"type": "http", "url": url} if url else {"type": "stdio", **stdio_expert()})}},
            indent=2,
        )
        file = "사용자 범위: 위 명령 실행 / 프로젝트 공유: 저장소 루트 .mcp.json"
        steps += ["claude mcp list 로 확인", f"프로젝트 .mcp.json 예:\n{project_json}"]
        if target == "cloud":
            steps.append("Claude Code에서 /mcp 실행 → Tosca Cloud 로그인(OAuth) 완료")
        warnings.append("WSL에서 실행하면 127.0.0.1이 Windows 호스트가 아닙니다 → mirrored 네트워킹 또는 Windows 네이티브 사용.")
        fmt = "shell"
    elif client == "cursor":
        if target == "expert":
            server = {"url": expert_url} if expert_url else stdio_expert()
        else:
            server = {"url": url}
        content = json.dumps({"mcpServers": {name: server}}, indent=2, ensure_ascii=False)
        file = "~/.cursor/mcp.json (사용자) 또는 .cursor/mcp.json (프로젝트), 또는 Settings → MCP → Add server"
        fmt = "json"
    elif client in {"codex", "openai-codex", "gpt"}:
        lines = [f"[mcp_servers.{name}]"]
        if target == "commander":
            lines.append(f"url = {_toml_str(url)}")
        elif target == "cloud":
            lines.append('command = "npx"')
            lines.append("args = [" + ", ".join(_toml_str(a) for a in _cloud_remote_args(url)) + "]")
        elif expert_url:
            lines.append(f"url = {_toml_str(expert_url)}")
        else:
            lines.append(f"command = {_toml_str(expert_command)}")
            lines.append("args = [" + ", ".join(_toml_str(a) for a in expert_args) + "]")
        content = "\n".join(lines)
        file = "~/.codex/config.toml (Windows: %USERPROFILE%\\.codex\\config.toml)"
        steps += ["codex mcp list 로 확인", "Codex 버전에 따라 HTTP(url) 서버에 기능 플래그가 필요할 수 있음 → codex mcp --help"]
        fmt = "toml"
    elif client in {"copilot-cli", "gh-copilot-cli"}:
        if target == "expert":
            content = "copilot mcp add tosca-expert -- " + " ".join([expert_command, *expert_args])
        else:
            content = f'copilot mcp add --transport http {name} "{url}"'
        file = "~/.copilot/mcp-config.json (.vscode/mcp.json은 읽지 않음)"
        steps += ["copilot 실행 → 서버가 needs-auth 이면 /mcp auth " + name]
        fmt = "shell"
    elif client in {"chatgpt", "chatgpt-web", "openai"}:
        fmt = "text"
        file = "ChatGPT → Settings → Apps & Connectors → Advanced → Developer mode → Create"
        if target == "commander":
            content = "지원하지 않음: ChatGPT 커넥터는 공개 HTTPS URL만 등록할 수 있어 127.0.0.1 Commander MCP에 연결할 수 없습니다."
            warnings.append("Commander MCP를 터널로 외부에 노출하지 마십시오 (인증 없는 로컬 엔드포인트).")
            steps.append("대안: VS Code Copilot에서 GPT 모델 선택, 또는 Codex CLI/IDE 확장 사용")
        elif target == "cloud":
            content = f"MCP Server URL: {url}  (인증: OAuth) — ⚠️ Tricentis 공식 지원 클라이언트 목록에 없으므로 미검증"
            steps.append("동작하지 않으면 VS Code Copilot(GPT 모델) 또는 Codex 사용")
        else:
            content = (
                f"MCP Server URL: {expert_url or 'https://<공개 호스트>/mcp'}  — tosca-expert를 "
                "`tosca-expert-mcp --transport streamable-http --read-only --host 127.0.0.1 --port 8765` 로 띄우고 "
                "인터넷에서 접근 가능한 HTTPS 리버스 프록시 뒤에 게시"
            )
            warnings.append(
                "ChatGPT는 OpenAI 클라우드에서 접속하므로 URL이 인터넷에서 도달 가능해야 합니다. "
                "반드시 --read-only(지식·생성 도구만)로 띄우고, 프록시에서 접근 제한(IP 허용 목록 등)을 거십시오."
            )
            steps.append("search / fetch 도구가 ChatGPT 커넥터(딥 리서치 포함) 규격으로 제공됩니다.")
    else:
        raise ValueError(
            "client 는 vscode | claude-desktop | claude-code | cursor | codex | copilot-cli | chatgpt 중 하나입니다."
        )

    verify = {
        "commander": "get_workspace_info 호출 → workspace id/mode/projectRootId 반환되면 성공",
        "cloud": "tosca_module (operation: Search) 호출 → 결과 반환되면 성공, 401이면 재로그인",
        "expert": "list_topics 호출 → 지식베이스 목록 반환되면 성공",
    }[target]
    return {
        "client": client,
        "target": target,
        "server_name": name,
        "url": url,
        "file": file,
        "format": fmt,
        "content": content,
        "steps": steps,
        "verify": verify,
        "warnings": warnings,
    }


# ── port reference ─────────────────────────────────────────────────────────────────────────
def port_reference(kb: KnowledgeBase, query: str | None = None) -> dict:
    doc = kb.documents.get("06-ports-firewall")
    rows: list[dict] = []
    if doc:
        header: list[str] | None = None
        for line in doc.text.splitlines():
            line = line.strip()
            if not (line.startswith("|") and line.endswith("|")):
                header = None if not line else header
                continue
            cells = [c.strip() for c in line.strip("|").split("|")]
            if all(re.fullmatch(r":?-{3,}:?", c) for c in cells):
                continue
            if header is None:
                header = cells
                continue
            if header and header[0] == "구성요소" and len(cells) == len(header):
                rows.append(dict(zip(header, cells)))
    if query:
        q = query.lower()
        rows = [r for r in rows if any(q in v.lower() for v in r.values())]
    return {
        "ports": rows,
        "note": "클라이언트↔서버 방화벽은 Gateway 포트(443 또는 80)만 열면 됩니다. 서비스 포트·Consul 포트는 서버 내부에서 비어 있어야 합니다.",
        "source": "knowledge/06-ports-firewall.md",
    }

"""End-to-end: launch the server over stdio and speak raw JSON-RPC (independent of the SDK client API)."""

import json
import os
import subprocess
import sys

import pytest

EXPECTED_TOOLS = {
    "search", "fetch", "list_topics", "diagnose", "port_reference", "build_install_command",
    "build_mcp_client_config", "check_tosca_server", "execution_enqueue", "execution_status", "execution_results",
}


class StdioClient:
    def __init__(self, *extra_args):
        self.proc = subprocess.Popen(
            [sys.executable, "-m", "tosca_expert_mcp", "--transport", "stdio", *extra_args],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8",
            env={k: v for k, v in os.environ.items() if not k.startswith("TOSCA_")},
        )
        self._id = 0

    def send(self, method, params=None, notify=False):
        msg = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            msg["params"] = params
        if not notify:
            self._id += 1
            msg["id"] = self._id
        self.proc.stdin.write(json.dumps(msg) + "\n")
        self.proc.stdin.flush()
        if notify:
            return None
        while True:
            line = self.proc.stdout.readline()
            if not line:
                raise RuntimeError("server closed stdout: " + self.proc.stderr.read())
            resp = json.loads(line)
            if resp.get("id") == self._id:
                return resp

    def call(self, name, arguments):
        resp = self.send("tools/call", {"name": name, "arguments": arguments})
        result = resp["result"]
        assert not result.get("isError"), result
        if result.get("structuredContent") is not None:
            return result["structuredContent"]
        return json.loads(result["content"][0]["text"])

    def close(self):
        self.proc.stdin.close()
        try:
            self.proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.proc.kill()


def _start(*extra_args):
    c = StdioClient(*extra_args)
    init = c.send("initialize", {
        "protocolVersion": "2025-06-18",
        "capabilities": {},
        "clientInfo": {"name": "pytest", "version": "0"},
    })
    assert init["result"]["serverInfo"]["name"] == "tosca-expert"
    assert "Tosca" in init["result"].get("instructions", "")
    c.send("notifications/initialized", notify=True)
    return c


@pytest.fixture(scope="module")
def client():
    c = _start()
    yield c
    c.close()


def test_read_only_mode_hides_network_and_execution_tools():
    c = _start("--read-only")
    try:
        names = {t["name"] for t in c.send("tools/list")["result"]["tools"]}
    finally:
        c.close()
    assert {"search", "fetch", "diagnose", "build_install_command"} <= names
    assert not names & {"check_tosca_server", "execution_enqueue", "execution_status", "execution_results"}


def test_tools_listed_with_annotations(client):
    tools = {t["name"]: t for t in client.send("tools/list")["result"]["tools"]}
    assert EXPECTED_TOOLS <= set(tools)
    assert tools["search"]["annotations"]["readOnlyHint"] is True
    assert tools["execution_enqueue"]["annotations"]["readOnlyHint"] is False


def test_search_then_fetch(client):
    out = client.call("search", {"query": "Tosca Server HTTPS 인증서 교체"})
    results = out["results"] if isinstance(out, dict) and "results" in out else out
    assert results and results[0]["id"]
    doc = client.call("fetch", {"id": results[0]["id"]})
    assert doc["text"] and doc["url"]


def test_diagnose_tool(client):
    out = client.call("diagnose", {"symptom": "No valid license found"})
    assert out["matches"][0]["id"] == "LIC-01"


def test_builder_tools(client):
    out = client.call("build_install_command", {"product": "server", "version": "2025.1", "protocol": "http"})
    assert "USE_HTTPS=0" in out["cmd"]
    cfg = client.call("build_mcp_client_config", {"client": "vscode", "target": "commander"})
    assert "46248" in cfg["content"]


def test_execution_without_config_returns_guidance(client):
    out = client.call("execution_status", {"execution_id": "x"})
    assert "error" in out and "TOSCA_SERVER_URL" in out["error"]


def test_prompt_and_resources(client):
    prompts = client.send("prompts/list")["result"]["prompts"]
    assert any(p["name"] == "tosca_expert" for p in prompts)
    res = client.send("resources/list")["result"]["resources"]
    uris = {r["uri"] for r in res}
    assert {"tosca://agent", "tosca://knowledge/index"} <= uris
    agent = client.send("resources/read", {"uri": "tosca://agent"})["result"]["contents"][0]["text"]
    assert "Tosca" in agent

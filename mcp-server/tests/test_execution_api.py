"""Execution API client against an in-process mock of the Tosca Server endpoints."""

import json
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

import pytest

from tosca_expert_mcp.execution import (
    ExecutionApiClient,
    ExecutionApiConfig,
    ExecutionApiError,
    check_server,
    summarize_junit,
)

RESULT_XML = (
    '<?xml version="1.0"?><testsuites><testsuite name="S" tests="3" failures="1" errors="0">'
    '<testcase name="ok1"/><testcase name="bad"><failure message="x"/></testcase><testcase name="ok2"/>'
    "</testsuite></testsuites>"
)


class _Handler(BaseHTTPRequestHandler):
    calls: list = []
    polls = 0
    result = (200, RESULT_XML)

    def log_message(self, *args):
        pass

    def _send(self, code, body, ctype="application/json"):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
        _Handler.calls.append(("POST", self.path, dict(self.headers), body))
        if self.path == "/tua/connect/token":
            return self._send(200, json.dumps({"access_token": "T0K", "expires_in": 3600}))
        if self.path == "/automationobjectservice/api/execution/enqueue":
            if self.headers.get("Authorization") != "Bearer T0K":
                return self._send(401, "{}")
            return self._send(200, json.dumps({"ExecutionId": "e-1"}))
        self._send(404, "{}")

    def do_GET(self):
        _Handler.calls.append(("GET", self.path, dict(self.headers), ""))
        if self.path.endswith("/status"):
            _Handler.polls += 1
            return self._send(200, json.dumps({"status": "Completed" if _Handler.polls > 1 else "InProgress"}))
        if "/results" in self.path:
            code, body = _Handler.result
            return self._send(code, body, "application/xml")
        self._send(404, "{}")


@pytest.fixture()
def mock_server():
    _Handler.calls = []
    _Handler.polls = 0
    _Handler.result = (200, RESULT_XML)
    httpd = HTTPServer(("127.0.0.1", 0), _Handler)
    t = threading.Thread(target=httpd.serve_forever, daemon=True)
    t.start()
    yield f"http://127.0.0.1:{httpd.server_address[1]}"
    httpd.shutdown()


def test_full_flow(mock_server):
    c = ExecutionApiClient(ExecutionApiConfig(mock_server, "cid", "secret"))
    enq = c.enqueue("MyProject", ["Nightly"], creator="pytest")
    assert enq["execution_id"] == "e-1"

    token_call = _Handler.calls[0]
    assert token_call[1] == "/tua/connect/token" and "grant_type=client_credentials" in token_call[3]
    enqueue_call = _Handler.calls[1]
    payload = json.loads(enqueue_call[3])
    assert payload == {"ProjectName": "MyProject", "ExecutionEnvironment": "Dex", "Events": ["Nightly"],
                       "ImportResult": True, "Creator": "pytest"}
    assert enqueue_call[2].get("X-Tricentis") == "OK"

    assert c.status("e-1")["finished"] is False
    assert c.status("e-1")["finished"] is True
    res = c.results("e-1")
    assert res["summary"]["tests"] == 3 and res["summary"]["failed_cases"] == ["bad"]
    assert res["complete"] and res["valid"] and not res["passed"]
    # token reused, not re-fetched
    assert sum(1 for call in _Handler.calls if call[1] == "/tua/connect/token") == 1


@pytest.mark.parametrize(
    "result,complete,valid",
    [
        ((206, '<testsuites><testsuite tests="1"><testcase name="a"/></testsuite></testsuites>'), False, True),
        ((200, "<testsuites><testsuite"), True, False),
        ((200, "<testsuites/>"), True, False),
        ((200, "<html><body>login</body></html>"), True, False),
    ],
)
def test_partial_or_invalid_results_never_pass(mock_server, result, complete, valid):
    _Handler.result = result
    res = ExecutionApiClient(ExecutionApiConfig(mock_server)).results("e-1")
    assert (res["complete"], res["valid"], res["passed"]) == (complete, valid, False)
    assert not res["verdict"].startswith("성공")


def test_complete_passing_result_passes(mock_server):
    _Handler.result = (200, '<testsuite tests="2"><testcase name="a"/><testcase name="b"/></testsuite>')
    res = ExecutionApiClient(ExecutionApiConfig(mock_server)).results("e-1")
    assert res["passed"] and res["summary"]["tests"] == 2 and res["verdict"].startswith("성공")


def test_auth_error_is_reported(mock_server):
    c = ExecutionApiClient(ExecutionApiConfig(mock_server))  # no credentials
    with pytest.raises(ExecutionApiError, match="HTTP 401"):
        c.enqueue("P", ["E"])


def test_from_env_requires_url(monkeypatch):
    monkeypatch.delenv("TOSCA_SERVER_URL", raising=False)
    with pytest.raises(ExecutionApiError):
        ExecutionApiConfig.from_env()


def test_summarize_junit_handles_garbage():
    assert summarize_junit("not xml") is None


def test_check_server_http(mock_server):
    r = check_server(mock_server + "/")
    names = {c["check"]: c["status"] for c in r["checks"]}
    assert names["TCP"] == "PASS"
    assert "HTTP" in names


def test_check_server_unreachable():
    r = check_server("http://127.0.0.1:1/")
    assert r["overall"] == "FAIL"

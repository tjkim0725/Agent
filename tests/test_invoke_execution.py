"""Invoke-ToscaExecution.ps1 against an in-process mock of the Tosca Server Execution API.

Exit codes under test (see the script's help):
  0 complete, valid JUnit result and no failed test cases
  1 complete, valid result with failed test cases
  2 execution ended with Error or Cancelled
  3 polling timed out
  4 result collection failed (partial, invalid, empty or unavailable result)
  5 request or setup error (enqueue, authentication, parameters)
"""

from __future__ import annotations

import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest

from conftest import SCRIPTS, needs_powershell, ps_quote

pytestmark = needs_powershell

PASSED_XML = (
    '<?xml version="1.0" encoding="utf-8"?><testsuites><testsuite name="S" tests="2" failures="0" errors="0">'
    '<testcase name="Login"/><testcase name="Logout"/></testsuite></testsuites>'
)
FAILED_XML = (
    '<?xml version="1.0" encoding="utf-8"?><testsuites><testsuite name="S" tests="2" failures="1" errors="0">'
    '<testcase name="Login"/><testcase name="Order"><failure message="x"/></testcase></testsuite></testsuites>'
)
PARTIAL_XML = (
    '<?xml version="1.0" encoding="utf-8"?><testsuites><testsuite name="S" tests="1">'
    '<testcase name="Login"/></testsuite></testsuites>'
)


class MockApi:
    """Scripted responses. `results` and `statuses` are consumed in order; the last one repeats."""

    def __init__(self, statuses=("Completed",), results=((200, PASSED_XML),), enqueue=(200, {"ExecutionId": "e1"})):
        self.statuses = list(statuses)
        self.results = list(results)
        self.enqueue = enqueue
        self.calls: list[str] = []

    def next(self, seq):
        return seq.pop(0) if len(seq) > 1 else seq[0]


@pytest.fixture()
def api():
    state = {"api": MockApi()}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _send(self, code, body, ctype="application/json"):
            data = body.encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self):
            m = state["api"]
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            m.calls.append("POST " + self.path)
            if self.path == "/tua/connect/token":
                return self._send(200, json.dumps({"access_token": "T", "expires_in": 3600}))
            code, body = m.enqueue
            self._send(code, json.dumps(body))

        def do_GET(self):
            m = state["api"]
            m.calls.append("GET " + self.path)
            if self.path.endswith("/status"):
                return self._send(200, json.dumps({"status": m.next(m.statuses)}))
            if "/results" in self.path:
                code, body = m.next(m.results)
                return self._send(code, body, "application/xml")
            self._send(404, "{}")

    httpd = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    state["url"] = f"http://127.0.0.1:{httpd.server_address[1]}"
    yield state
    httpd.shutdown()


def run_exec(ps, api, extra: str):
    script = SCRIPTS / "Invoke-ToscaExecution.ps1"
    return ps(
        f"& {ps_quote(script)} -ToscaServerUrl {ps_quote(api['url'])} -PollingIntervalSec 1 "
        f"-ResultRetryIntervalSec 1 -ResultsFolder results {extra}\n"
        "exit $LASTEXITCODE\n"
    )


def files(tmp_path):
    """Files a CI glob like results/*.xml would publish."""
    folder = tmp_path / "results"
    return sorted(p.name for p in folder.glob("*.xml"))


def incomplete(tmp_path):
    folder = tmp_path / "results" / "incomplete"
    return sorted(p.name for p in folder.glob("*.xml"))


def test_complete_passing_result_exits_0(ps, api, tmp_path):
    r = run_exec(ps, api, "-ProjectName P -Events Nightly")
    assert r.code == 0, str(r)
    assert files(tmp_path) == ["e1_results.xml"]


def test_failed_test_cases_exit_1(ps, api, tmp_path):
    api["api"] = MockApi(results=((200, FAILED_XML),))
    r = run_exec(ps, api, "-ProjectName P -Events Nightly")
    assert r.code == 1, str(r)
    assert files(tmp_path) == ["e1_results.xml"]


def test_fetch_results_only_with_partial_response_is_not_success(ps, api, tmp_path):
    """Reported: -FetchResultsOnly + HTTP 206 left no result file and still exited 0."""
    api["api"] = MockApi(statuses=("Running",), results=((206, PARTIAL_XML),))
    r = run_exec(ps, api, "-FetchResultsOnly -ExecutionId e1 -ResultWaitSec 0")
    assert r.code == 4, str(r)
    assert files(tmp_path) == []  # nothing a CI glob would publish as a test report
    assert incomplete(tmp_path) == ["e1_results.partial.xml"]  # but the partial result is kept


def test_broken_xml_with_http_200_is_not_success(ps, api, tmp_path):
    """Reported: HTTP 200 with malformed XML exited 0."""
    api["api"] = MockApi(results=((200, "<testsuites><testsuite"),))
    r = run_exec(ps, api, "-ProjectName P -Events Nightly -ResultWaitSec 0")
    assert r.code == 4, str(r)
    assert files(tmp_path) == []
    assert incomplete(tmp_path) == ["e1_results.invalid.xml"]


@pytest.mark.parametrize("body", ["<testsuites/>", "<html><body>Login</body></html>"])
def test_result_without_test_cases_is_not_success(ps, api, tmp_path, body):
    api["api"] = MockApi(results=((200, body),))
    r = run_exec(ps, api, "-ProjectName P -Events Nightly -ResultWaitSec 0")
    assert r.code == 4, str(r)
    assert files(tmp_path) == []


def test_partial_result_is_retried_until_complete(ps, api, tmp_path):
    api["api"] = MockApi(results=((206, PARTIAL_XML), (206, PARTIAL_XML), (200, PASSED_XML)))
    r = run_exec(ps, api, "-ProjectName P -Events Nightly -ResultWaitSec 30")
    assert r.code == 0, str(r)
    assert files(tmp_path) == ["e1_results.xml"]


def test_execution_error_status_exits_2(ps, api, tmp_path):
    api["api"] = MockApi(statuses=("Error",), results=((206, PARTIAL_XML),))
    r = run_exec(ps, api, "-ProjectName P -Events Nightly -ResultWaitSec 0")
    assert r.code == 2, str(r)
    assert files(tmp_path) == [] and incomplete(tmp_path) == ["e1_results.partial.xml"]


def test_enqueue_failure_is_not_reported_as_test_failure(ps, api, tmp_path):
    api["api"] = MockApi(enqueue=(500, {"error": "boom"}))
    r = run_exec(ps, api, "-ProjectName P -Events Nightly")
    assert r.code == 5, str(r)


def test_timeout_exits_3_and_keeps_partial_result(ps, api, tmp_path):
    api["api"] = MockApi(statuses=("Running",), results=((206, PARTIAL_XML),))
    r = run_exec(ps, api, "-ProjectName P -Events Nightly -TimeoutSec 2")
    assert r.code == 3, str(r)
    assert files(tmp_path) == [] and incomplete(tmp_path) == ["e1_results.partial.xml"]

"""Tosca Server Execution API client and a reachability/TLS checker (stdlib only).

The Execution API flow mirrors the official Tosca Execution Client
(github.com/Tricentis/ToscaExecutionClient):

    POST {url}/tua/connect/token                                    client_credentials
    POST {url}/automationobjectservice/api/execution/enqueue        -> ExecutionId
    GET  {url}/automationobjectservice/api/execution/{id}/status    -> status
    GET  {url}/automationobjectservice/api/execution/{id}/results   (?partial=true)

Configuration comes from environment variables so secrets never pass through the chat:
    TOSCA_SERVER_URL, TOSCA_CLIENT_ID, TOSCA_CLIENT_SECRET,
    TOSCA_CA_BUNDLE (optional PEM path), TOSCA_TLS_VERIFY (default "true")
"""

from __future__ import annotations

import json
import os
import socket
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import datetime, timezone


class ExecutionApiError(RuntimeError):
    pass


@dataclass
class ExecutionApiConfig:
    server_url: str
    client_id: str | None = None
    client_secret: str | None = None
    ca_bundle: str | None = None
    verify_tls: bool = True
    timeout: float = 180.0

    @classmethod
    def from_env(cls) -> "ExecutionApiConfig":
        url = os.environ.get("TOSCA_SERVER_URL", "").strip()
        if not url:
            raise ExecutionApiError(
                "TOSCA_SERVER_URL 환경 변수가 없습니다. MCP 서버 구성의 env에 TOSCA_SERVER_URL(및 HTTPS면 "
                "TOSCA_CLIENT_ID / TOSCA_CLIENT_SECRET)을 설정하세요. 비밀값을 채팅에 붙여 넣지 마세요."
            )
        return cls(
            server_url=url.rstrip("/"),
            client_id=os.environ.get("TOSCA_CLIENT_ID") or None,
            client_secret=os.environ.get("TOSCA_CLIENT_SECRET") or None,
            ca_bundle=os.environ.get("TOSCA_CA_BUNDLE") or None,
            verify_tls=os.environ.get("TOSCA_TLS_VERIFY", "true").lower() not in {"0", "false", "no"},
        )


class ExecutionApiClient:
    def __init__(self, config: ExecutionApiConfig):
        self.cfg = config
        self._token: str | None = None
        self._token_expiry = 0.0

    # ── HTTP plumbing ──────────────────────────────────────────────────────────────────
    def _ssl_context(self) -> ssl.SSLContext | None:
        if not self.cfg.server_url.startswith("https"):
            return None
        if not self.cfg.verify_tls:
            ctx = ssl.create_default_context()
            ctx.check_hostname = False
            ctx.verify_mode = ssl.CERT_NONE
            return ctx
        return ssl.create_default_context(cafile=self.cfg.ca_bundle) if self.cfg.ca_bundle else ssl.create_default_context()

    def _request(self, method: str, path: str, body: bytes | None = None, content_type: str | None = None,
                 auth: bool = True) -> tuple[int, str]:
        headers = {"X-Tricentis": "OK"}
        if content_type:
            headers["Content-Type"] = content_type
        if auth:
            token = self._get_token()
            if token:
                headers["Authorization"] = f"Bearer {token}"
        req = urllib.request.Request(self.cfg.server_url + path, data=body, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=self.cfg.timeout, context=self._ssl_context()) as resp:
                return resp.status, resp.read().decode("utf-8", errors="replace")
        except urllib.error.HTTPError as e:
            detail = e.read().decode("utf-8", errors="replace")[:500]
            raise ExecutionApiError(f"HTTP {e.code} {method} {path}: {detail}") from None
        except urllib.error.URLError as e:
            raise ExecutionApiError(
                f"{method} {path} 연결 실패: {e.reason} (URL·방화벽·인증서 신뢰를 확인하세요)"
            ) from None

    def _get_token(self) -> str | None:
        if not (self.cfg.client_id and self.cfg.client_secret):
            return None
        if self._token and time.time() < self._token_expiry:
            return self._token
        form = urllib.parse.urlencode(
            {"grant_type": "client_credentials", "client_id": self.cfg.client_id, "client_secret": self.cfg.client_secret}
        ).encode()
        _, text = self._request("POST", "/tua/connect/token", form, "application/x-www-form-urlencoded", auth=False)
        data = json.loads(text)
        self._token = data["access_token"]
        self._token_expiry = time.time() + float(data.get("expires_in", 300)) * 0.8
        return self._token

    # ── API ────────────────────────────────────────────────────────────────────────────
    def enqueue(self, project_name: str, events: list, execution_environment: str = "Dex",
                import_results: bool = True, creator: str = "tosca-expert-mcp") -> dict:
        payload = {
            "ProjectName": project_name,
            "ExecutionEnvironment": execution_environment,
            "Events": events,
            "ImportResult": import_results,
            "Creator": creator,
        }
        _, text = self._request("POST", "/automationobjectservice/api/execution/enqueue",
                                json.dumps(payload).encode(), "application/json")
        data = json.loads(text) if text else {}
        if not data.get("ExecutionId"):
            raise ExecutionApiError(f"응답에 ExecutionId가 없습니다: {text[:300]}")
        return {"execution_id": data["ExecutionId"], "response": data}

    def status(self, execution_id: str) -> dict:
        _, text = self._request("GET", f"/automationobjectservice/api/execution/{urllib.parse.quote(execution_id)}/status")
        data = json.loads(text) if text else {}
        st = str(data.get("status", ""))
        finished = "completed" in st.lower() or st in {"Error", "Cancelled"}
        return {"execution_id": execution_id, "status": st, "finished": finished, "response": data}

    def results(self, execution_id: str, partial: bool = False) -> dict:
        """Fetch results and judge them the same way as scripts/Invoke-ToscaExecution.ps1.

        complete: HTTP 200 (206 means the result is still partial)
        valid:    parses as JUnit XML with at least one testcase
        passed:   complete and valid and no failed testcase — the only state that counts as success
        """
        q = "?partial=true" if partial else ""
        code, text = self._request("GET", f"/automationobjectservice/api/execution/{urllib.parse.quote(execution_id)}/results{q}")
        summary = summarize_junit(text)
        complete = code == 200
        valid = summary is not None
        passed = complete and valid and summary["failed"] == 0
        if not complete:
            verdict = f"미완료: HTTP {code} 부분 결과입니다. 성공으로 판정하지 말고 나중에 다시 조회하세요."
        elif not valid:
            verdict = "결과 수집 실패: JUnit XML로 검증되지 않았거나 testcase가 없습니다."
        elif passed:
            verdict = f"성공: testcase {summary['tests']}개 모두 통과"
        else:
            verdict = f"실패: testcase {summary['tests']}개 중 {summary['failed']}개 실패/오류"
        return {
            "execution_id": execution_id,
            "http_status": code,
            "complete": complete,
            "valid": valid,
            "passed": passed,
            "verdict": verdict,
            "summary": summary,
            "content": text,
        }


def summarize_junit(xml_text: str) -> dict | None:
    """Pass/fail summary for JUnit XML; None unless it is JUnit with at least one testcase."""
    try:
        import xml.etree.ElementTree as ET

        root = ET.fromstring(xml_text)
    except Exception:
        return None
    if root.tag not in ("testsuites", "testsuite"):
        return None
    cases = list(root.iter("testcase"))
    if not cases:
        return None
    suites = [root] if root.tag == "testsuite" else list(root.iter("testsuite"))

    def attr(name: str) -> int:
        total = 0
        for s in suites:
            try:
                total += int(s.get(name, 0) or 0)
            except ValueError:
                pass
        return total

    failed_cases = [c.get("name", "?") for c in cases if c.find("failure") is not None or c.find("error") is not None]
    failed = max(len(failed_cases), attr("failures") + attr("errors"))
    return {
        "tests": len(cases),
        "failed": failed,
        "failures": attr("failures"),
        "errors": attr("errors"),
        "skipped": attr("skipped"),
        "failed_cases": failed_cases[:50],
    }


# ── reachability / TLS check ───────────────────────────────────────────────────────────────
def check_server(url: str, timeout: float = 10.0) -> dict:
    """TCP + HTTP + TLS certificate check of a Tosca Server Gateway (or License Server host:port)."""
    if "://" not in url:
        url = "https://" + url
    parsed = urllib.parse.urlparse(url)
    host = parsed.hostname or ""
    port = parsed.port or (443 if parsed.scheme == "https" else 80)
    out: dict = {"url": url, "host": host, "port": port, "checks": []}

    def add(name: str, status: str, detail: str) -> None:
        out["checks"].append({"check": name, "status": status, "detail": detail})

    try:
        with socket.create_connection((host, port), timeout=timeout):
            add("TCP", "PASS", f"{host}:{port} 연결됨")
    except OSError as e:
        add("TCP", "FAIL", f"{host}:{port} 연결 실패: {e} — 서비스/방화벽/DNS 확인")
        out["overall"] = "FAIL"
        return out

    if parsed.scheme == "https":
        trusted = True
        reason = ""
        cert: dict | None = None
        try:
            ctx = ssl.create_default_context()
            with socket.create_connection((host, port), timeout=timeout) as sock:
                with ctx.wrap_socket(sock, server_hostname=host) as tls:
                    cert = tls.getpeercert()
                    out["tls_version"] = tls.version()
        except ssl.SSLCertVerificationError as e:
            trusted, reason = False, e.verify_message or str(e)
        except ssl.SSLError as e:
            trusted, reason = False, str(e)
        if cert is None:
            # Fetch details without verification to report what the server presents.
            try:
                import tempfile

                pem = ssl.get_server_certificate((host, port), timeout=timeout)
                with tempfile.NamedTemporaryFile("w", suffix=".pem", delete=False) as f:
                    f.write(pem)
                    tmp = f.name
                try:
                    cert = ssl._ssl._test_decode_cert(tmp)  # type: ignore[attr-defined]
                finally:
                    os.unlink(tmp)
            except Exception as e:  # pragma: no cover - best effort
                add("TLS 인증서", "WARN", f"인증서를 읽지 못했습니다: {e}")
        if cert:
            sans = [v for k, v in cert.get("subjectAltName", ()) if k in ("DNS", "IP Address")]
            not_after = datetime.strptime(cert["notAfter"], "%b %d %H:%M:%S %Y %Z").replace(tzinfo=timezone.utc)
            days = (not_after - datetime.now(timezone.utc)).days
            out["certificate"] = {
                "subject": dict(x[0] for x in cert.get("subject", ())),
                "issuer": dict(x[0] for x in cert.get("issuer", ())),
                "san": sans,
                "not_after": not_after.isoformat(),
                "days_left": days,
            }
            if days < 0:
                add("인증서 만료", "FAIL", f"만료됨 ({not_after:%Y-%m-%d})")
            elif days < 30:
                add("인증서 만료", "WARN", f"{days}일 후 만료 — 갱신 후 Service Configuration에 새 Thumbprint 지정")
            else:
                add("인증서 만료", "PASS", f"{days}일 남음 ({not_after:%Y-%m-%d})")
            host_ok = any(s.lower() == host.lower() or (s.startswith("*.") and host.lower().endswith(s[1:].lower())) for s in sans)
            add("SAN 호스트 이름", "PASS" if host_ok else "FAIL",
                f"SAN={', '.join(sans) or '(없음)'}" + ("" if host_ok else f" — '{host}' 미포함, 재발급 필요"))
        add("신뢰 체인", "PASS" if trusted else "FAIL",
            "이 머신에서 신뢰됨" if trusted else f"신뢰되지 않음: {reason} — 루트/중간 CA 배포 또는 CA 번들 지정")

    try:
        ctx = None
        if parsed.scheme == "https":
            ctx = ssl.create_default_context()
            ctx.check_hostname = False
            ctx.verify_mode = ssl.CERT_NONE
        req = urllib.request.Request(url, method="GET", headers={"User-Agent": "tosca-expert-mcp"})
        with urllib.request.urlopen(req, timeout=timeout, context=ctx) as resp:
            add("HTTP", "PASS", f"HTTP {resp.status}")
    except urllib.error.HTTPError as e:
        status = "PASS" if e.code in (401, 403) else "WARN"
        add("HTTP", status, f"HTTP {e.code}" + (" (인증 요구 — 서비스 응답 중)" if status == "PASS" else ""))
    except Exception as e:
        add("HTTP", "FAIL", f"요청 실패: {e}")

    statuses = {c["status"] for c in out["checks"]}
    out["overall"] = "FAIL" if "FAIL" in statuses else "WARN" if "WARN" in statuses else "PASS"
    return out

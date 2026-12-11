import pytest

from tosca_expert_mcp.diagnose import diagnose, parse_entries
from tosca_expert_mcp.kb import KnowledgeBase, snippet, tokenize


@pytest.fixture(scope="module")
def kb():
    return KnowledgeBase()


def test_tokenize_handles_korean_and_identifiers():
    toks = tokenize("Tosca Server 인증서 appsettings.json 2026.1 포트 46248")
    assert "appsettings.json" in toks and "appsettings" in toks and "json" in toks
    assert "2026.1" in toks and "46248" in toks
    assert "인증서" in toks and "인증" in toks  # whole word + bigram


def test_all_documents_loaded(kb):
    expected = {
        "01-architecture", "02-versions", "03-install-commander", "04-install-server", "05-server-http-https",
        "06-ports-firewall", "07-license", "08-operations", "09-repository-workspace", "10-dex-ci-cd",
        "11-mcp-ai-integration", "12-automation-cli", "13-test-design-automation", "14-troubleshooting", "15-sources",
    }
    assert expected <= set(kb.documents)
    assert "AGENT" not in kb.documents and "README" not in kb.documents
    assert all(sec.text for sec in kb.sections.values())


@pytest.mark.parametrize(
    "query,expected_doc",
    [
        ("HTTPS 인증서 교체 thumbprint", "05-server-http-https"),
        ("ToscaLicenseConfiguration connect-on-premise", "07-license"),
        ("VS Code mcp.json tosca-commander", "11-mcp-ai-integration"),
        ("무인 설치 ADDLOCAL DexAgent", "03-install-commander"),
        ("LANDINGPAGE_PORT USE_HTTPS", "04-install-server"),
        ("Execution API enqueue automationobjectservice", "10-dex-ci-cd"),
        ("TCShell -newworkspace", "09-repository-workspace"),
    ],
)
def test_search_finds_expected_document(kb, query, expected_doc):
    hits = kb.search(query, top_k=3)
    assert hits, query
    assert expected_doc in {sec.doc for sec, _ in hits}, [s.id for s, _ in hits]


def test_get_section_and_document(kb):
    sec_id = next(iter(kb.documents["07-license"].sections)).id
    item = kb.get(sec_id)
    assert item and item["id"] == sec_id and item["text"]
    doc = kb.get("07-license.md")
    assert doc and "7070" in doc["text"]
    assert kb.get("does-not-exist") is None


def test_snippet_centers_on_query():
    text = "a " * 300 + "Commander MCP 46248 포트" + " b" * 300
    s = snippet(text, "46248")
    assert "46248" in s and len(s) < 320


def test_troubleshooting_entries_have_required_fields(kb):
    entries = parse_entries(kb)
    assert len(entries) >= 25
    for e in entries.values():
        for f in ("keywords", "symptom", "cause", "check", "fix", "evidence"):
            assert e.fields.get(f), f"{e.id} missing {f}"


@pytest.mark.parametrize(
    "symptom,expected",
    [
        ("Landing page 접속 안됨 connection refused 443", "SRV-01"),
        ("No valid license 라이선스 오류", "LIC-01"),
        ("ECONNREFUSED 127.0.0.1:46248", "MCP-01"),
        ("인증서 갱신 후 서버 전체 장애", "TLS-03"),
        ("TCShell workspace locked", "WS-01"),
        ("LIC-03", "LIC-03"),
    ],
)
def test_diagnose_ranks_expected_entry_first(kb, symptom, expected):
    result = diagnose(kb, symptom)
    assert result["matches"][0]["id"] == expected, result["matches"]
    assert result["first_response"]

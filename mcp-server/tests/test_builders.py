import json
import tomllib

import pytest

from tosca_expert_mcp.builders import (
    build_install_command,
    build_mcp_client_config,
    normalize_version,
    port_reference,
)
from tosca_expert_mcp.kb import KnowledgeBase


@pytest.mark.parametrize(
    "given,expected",
    [("25.1", "2025.1"), ("26.1", "2026.1"), ("2026.1 LTS", "2026.1"), ("2024.2", "2024.2"),
     ("16.0", "16.0"), ("16.0 LTS", "16.0"), ("15.2", "15.2"), ("14.1", "14.1")],
)
def test_normalize_version(given, expected):
    assert normalize_version(given) == expected


def test_classic_version_is_not_turned_into_a_year():
    r = build_install_command("commander", "16.0")
    assert "2016" not in r["cmd"] and "2016" not in r["wrapper_script"]


@pytest.mark.parametrize("product,version", [("commander", "16.0"), ("commander", "2024.2"), ("server", "15.2")])
def test_unverified_installer_name_is_a_placeholder(product, version):
    r = build_install_command(product, version, thumbprint="AB", host_name="h")
    assert r["installer_file"].startswith("<") and "LTS" not in r["installer_file"]
    assert any("자리표시자" in w for w in r["warnings"])


def test_known_installer_names_and_override():
    assert build_install_command("commander", "26.1")["installer_file"] == "Tricentis Tosca 2026.1.0 LTS.exe"
    assert build_install_command("server", "2025.1", thumbprint="AB")["installer_file"] == "Tricentis Tosca Server 2025.1.0.exe"
    assert build_install_command("commander", "16.0", installer_file="setup.exe")["installer_file"] == "setup.exe"


def test_empty_feature_list_is_passed_to_wrapper():
    r = build_install_command("commander", "2026.1", features=[])
    assert "ADDLOCAL= " in r["cmd"] and "-NoOptionalFeatures" in r["wrapper_script"]


def test_wrapper_quotes_placeholders_and_cleans_thumbprint():
    r = build_install_command("server", "2025.1", thumbprint="1a 2b")
    assert "-Thumbprint '<THUMBPRINT>'" not in r["wrapper_script"]
    assert "-Thumbprint '1A2B'" in r["wrapper_script"] and "-HostName '<FQDN>'" in r["wrapper_script"]


def test_old_server_warns_about_iis():
    r = build_install_command("server", "14.1", protocol="http")
    assert any("IIS" in w for w in r["warnings"])


def test_commander_command_with_features():
    r = build_install_command("commander", "2026.1", features=["ToscaCommander", "TricentisTBox"], projects_dir=r"D:\Tosca_Projects")
    assert r["cmd"] == '"Tricentis Tosca 2026.1.0 LTS.exe" /s TOSCA_PROJECTS="D:\\Tosca_Projects" ADDLOCAL=ToscaCommander,TricentisTBox /qn'
    assert not r["warnings"]


def test_commander_all_features_when_addlocal_omitted():
    r = build_install_command("commander", "25.1")
    assert "ADDLOCAL" not in r["cmd"]
    assert any("모든 기능" in n for n in r["notes"])


def test_commander_unknown_feature_warns():
    r = build_install_command("commander", features=["Foo"])
    assert r["warnings"]


def test_server_https_requires_thumbprint_and_cleans_it():
    r = build_install_command("server", "2025.1", thumbprint="1a 2b 3c", host_name="tosca.corp.local")
    assert 'THUMBPRINT="1A2B3C"' in r["cmd"] and "LANDINGPAGE_PORT=443" in r["cmd"]
    assert 'HOSTNAME="tosca.corp.local"' in r["cmd"] and r["cmd"].endswith("/qn")
    missing = build_install_command("server", "2025.1")
    assert any("Thumbprint" in w for w in missing["warnings"])


def test_server_http():
    r = build_install_command("server", "2024.1", protocol="http")
    assert "USE_HTTPS=0" in r["cmd"] and "LANDINGPAGE_PORT=80" in r["cmd"]


def test_invalid_product():
    with pytest.raises(ValueError):
        build_install_command("nope")


@pytest.mark.parametrize("client", ["vscode", "claude-desktop", "cursor"])
@pytest.mark.parametrize("target", ["commander", "cloud", "expert"])
def test_json_configs_are_valid(client, target):
    r = build_mcp_client_config(client, target, tenant="acme")
    data = json.loads(r["content"])
    root = data.get("servers") or data.get("mcpServers")
    assert r["server_name"] in root


def test_vscode_commander_shape():
    r = build_mcp_client_config("vscode", "commander")
    assert json.loads(r["content"]) == {"servers": {"tosca-commander": {"type": "http", "url": "http://127.0.0.1:46248/mcp"}}}


def test_claude_desktop_cloud_uses_mcp_remote_with_callback_port():
    r = build_mcp_client_config("claude-desktop", "cloud", tenant="acme", space="default")
    args = json.loads(r["content"])["mcpServers"]["ToscaCloudMcpServer"]["args"]
    assert "mcp-remote@latest" in args and "56874" in args
    assert "https://acme.my.tricentis.com/default/_mcp/api/mcp" in args


@pytest.mark.parametrize("target", ["commander", "cloud", "expert"])
def test_codex_toml_is_valid(target):
    r = build_mcp_client_config("codex", target, tenant="acme")
    data = tomllib.loads(r["content"])
    assert r["server_name"] in data["mcp_servers"]


def test_claude_code_command():
    r = build_mcp_client_config("claude-code", "commander", port=50000)
    assert r["content"] == "claude mcp add --transport http --scope user tosca-commander http://127.0.0.1:50000/mcp"


def test_chatgpt_commander_is_rejected_with_guidance():
    r = build_mcp_client_config("chatgpt", "commander")
    assert "지원하지 않음" in r["content"] and r["warnings"]


def test_port_reference_parses_table():
    kb = KnowledgeBase()
    rows = port_reference(kb)["ports"]
    assert len(rows) >= 8
    lic = port_reference(kb, "7070")["ports"]
    assert lic and "License" in lic[0]["구성요소"]

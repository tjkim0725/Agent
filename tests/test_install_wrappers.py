"""The MCP builder's direct installer command and its wrapper-script command must install the same thing.

Each case runs the generated wrapper command (scripts/Install-Tosca*.ps1) with -WhatIf against a dummy
installer file and compares the installer arguments the script would use with the builder's `cmd`.
"""

from __future__ import annotations

import re

import pytest

from conftest import REPO, needs_powershell, ps_quote

builders = pytest.importorskip("tosca_expert_mcp.builders")

pytestmark = needs_powershell

CASES = [
    dict(product="commander", version="2026.1"),
    dict(product="commander", version="2026.1", features=[]),
    dict(product="commander", version="2026.1", features=["ToscaCommander", "DexAgent"]),
    dict(product="commander", version="16.0", features=["ToscaCommander"], diagnostics=False,
         install_dir=r"D:\Tricentis\Tosca", projects_dir=r"D:\Tosca Projects"),
    dict(product="server", version="2025.1", thumbprint="1a 2b 3c", host_name="tosca.corp.local"),
    dict(product="server", version="2025.1", thumbprint="ABCD", host_name="tosca.corp.local", port=8443,
         store_name="WebHosting", data_dir=r"E:\ToscaData", install_dir=r"E:\Tosca Server", diagnostics=True),
    dict(product="server", version="2024.1", protocol="http", port=8080),
]


def installer_args(text: str) -> str:
    """Arguments after the quoted installer name, e.g. '/s ADDLOCAL= /qn'."""
    m = re.search(r'"[^"]*\.exe" (/s.*/qn)', text)
    assert m, text
    return m.group(1)


@pytest.mark.parametrize("case", CASES, ids=lambda c: "-".join(f"{k}={v}" for k, v in c.items())[:80])
def test_wrapper_matches_direct_command(ps, tmp_path, case):
    built = builders.build_install_command(**case)
    dummy = tmp_path / "installer.exe"
    dummy.write_bytes(b"MZ")
    # Replacement via a function: a Windows path such as C:\Users would be read as a regex escape (\U).
    installer = f"-Installer {ps_quote(dummy)}"
    command = re.sub(r"-Installer '(?:[^']|'')*'", lambda _m: installer, built["wrapper_script"])
    command = command.replace(".\\scripts\\", str(REPO / "scripts") + "/")
    command = "& '" + command.replace(" -Installer", "' -Installer", 1)
    if case["product"] == "server":
        command += " -SkipCertificateCheck"
    r = ps(f"{command} -WhatIf\nexit $LASTEXITCODE\n")
    assert r.code == 0, str(r)
    printed = next(l for l in r.out.splitlines() if "/qn" in l and ".exe" in l)
    assert installer_args(printed) == installer_args(built["cmd"]), (built["wrapper_script"], r.out)

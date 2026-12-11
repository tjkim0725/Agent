"""Windows PowerShell 5.1 reads a .ps1 without BOM in the system ANSI code page (949 on Korean Windows).

UTF-8 Korean text decoded that way breaks string quotes, so the scripts fail with syntax errors before
they run. Every .ps1 in the repository must therefore be saved as UTF-8 with BOM.
"""

from __future__ import annotations

import pytest

from conftest import REPO, needs_powershell, run_ps, ps_quote

PS1_FILES = sorted(p for d in ("scripts", "tests") for p in (REPO / d).rglob("*.ps1"))


@pytest.mark.parametrize("path", PS1_FILES, ids=lambda p: str(p.relative_to(REPO)))
def test_ps1_is_utf8_with_bom(path):
    data = path.read_bytes()
    assert data.startswith(b"\xef\xbb\xbf"), f"{path.name}: UTF-8 BOM이 없습니다 (Windows PowerShell 5.1에서 깨짐)"
    data[3:].decode("utf-8")  # must be valid UTF-8


@needs_powershell
def test_scripts_parse_as_windows_powershell_51_reads_them(tmp_path):
    checker = REPO / "tests" / "ps" / "Test-AnsiCodePageParse.ps1"
    r = run_ps(
        f"& {ps_quote(checker)} -Path {ps_quote(REPO / 'scripts')},{ps_quote(REPO / 'tests' / 'ps')} -CodePage 949,932,936,1252\n"
        "exit $LASTEXITCODE\n",
        tmp_path,
    )
    assert r.code == 0, str(r)

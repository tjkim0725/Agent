"""Shared helpers for the PowerShell script tests.

The scripts are driven from pytest so that the same tests run under Windows PowerShell 5.1
and PowerShell 7 (CI runs them under both). Pick the PowerShell with TOSCA_TEST_PWSH
(`powershell`, `pwsh` or a full path); by default `pwsh`, then `powershell`, is used.
"""

from __future__ import annotations

import os
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[1]
SCRIPTS = REPO / "scripts"


def find_powershell() -> str | None:
    wanted = os.environ.get("TOSCA_TEST_PWSH")
    if wanted:
        return shutil.which(wanted) or (wanted if Path(wanted).exists() else None)
    return shutil.which("pwsh") or shutil.which("powershell")


POWERSHELL = find_powershell()
needs_powershell = pytest.mark.skipif(POWERSHELL is None, reason="PowerShell not found (set TOSCA_TEST_PWSH)")


@dataclass
class PsResult:
    code: int
    out: str

    def __str__(self) -> str:  # shown by pytest on assertion failure
        return f"exit={self.code}\n{self.out}"


def is_windows_powershell(exe: str | None) -> bool:
    return bool(exe) and Path(exe).stem.lower() == "powershell"


def child_env() -> dict[str, str]:
    """Environment for the PowerShell under test.

    Windows PowerShell 5.1 started from a PowerShell 7 process tree (CI steps run in pwsh, then python
    starts powershell.exe) inherits PowerShell 7's PSModulePath and then cannot load its own module
    commands such as Get-FileHash. Drop PSModulePath so 5.1 builds its default, as on a normal launch.
    """
    env = os.environ.copy()
    if is_windows_powershell(POWERSHELL):
        for key in [k for k in env if k.upper() == "PSMODULEPATH"]:
            del env[key]
    return env


def ps_quote(value: str | os.PathLike) -> str:
    """Single-quoted PowerShell literal."""
    return "'" + str(value).replace("'", "''") + "'"


def run_ps(body: str, tmp_path: Path, timeout: int = 180) -> PsResult:
    """Run a PowerShell harness script; its last statement should be `exit <code>`.

    The harness is saved as UTF-8 with BOM so Windows PowerShell 5.1 reads it correctly,
    and console output is switched to UTF-8 so Korean messages survive the pipe.
    """
    harness = tmp_path / "harness.ps1"
    prolog = (
        "$ErrorActionPreference = 'Stop'\n"
        "try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }\n"
    )
    harness.write_text(prolog + body, encoding="utf-8-sig")
    proc = subprocess.run(
        [POWERSHELL, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", str(harness)],
        cwd=tmp_path,
        env=child_env(),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=timeout,
    )
    return PsResult(proc.returncode, proc.stdout.decode("utf-8", errors="replace"))


@pytest.fixture()
def ps(tmp_path):
    def _run(body: str, timeout: int = 180) -> PsResult:
        return run_ps(body, tmp_path, timeout)

    return _run

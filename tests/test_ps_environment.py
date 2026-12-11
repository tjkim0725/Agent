"""The PowerShell under test must resolve the module commands the scripts rely on.

Guards the harness itself: Windows PowerShell 5.1 started with PowerShell 7's PSModulePath cannot
find module functions such as Get-FileHash (seen in CI), which would make script tests fail for
reasons a customer's normal Windows PowerShell session never has.
"""

from __future__ import annotations

import sys

from conftest import needs_powershell

pytestmark = needs_powershell

COMMANDS = ["Get-FileHash", "Compress-Archive", "ConvertTo-Json", "Invoke-WebRequest"]
if sys.platform == "win32":
    COMMANDS += ["Get-CimInstance", "Get-Service"]


def test_module_commands_resolve(ps):
    names = ",".join(f"'{c}'" for c in COMMANDS)
    r = ps(
        f"$missing = @(foreach ($c in @({names})) {{ if (-not (Get-Command $c -ErrorAction SilentlyContinue)) {{ $c }} }})\n"
        "Write-Host ('PSVersion=' + $PSVersionTable.PSVersion + ' Missing=' + ($missing -join ','))\n"
        "exit $missing.Count\n"
    )
    assert r.code == 0, str(r)

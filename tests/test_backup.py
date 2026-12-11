"""Backup-ToscaServer.ps1 failure handling, with services and robocopy replaced by shims.

Functions take precedence over cmdlets and executables in PowerShell command lookup,
so the shims below intercept Get-/Stop-/Start-Service and robocopy.exe without touching the host.
"""

from __future__ import annotations

import hashlib
import json
from datetime import datetime, timedelta

import pytest

from conftest import SCRIPTS, needs_powershell, ps_quote

pytestmark = needs_powershell

SHIMS = r"""
$global:SvcState = [ordered]@{ 'ToscaA' = 'Running'; 'ToscaB' = 'Running'; 'Spooler' = 'Running' }
$global:Calls = New-Object System.Collections.Generic.List[string]
function global:Get-Service {
    param([string[]]$Name)
    $names = if ($Name) { $Name } else { @($global:SvcState.Keys) }
    foreach ($n in $names) {
        $display = if ($n -like 'Tosca*') { "Tricentis $n" } else { $n }
        [pscustomobject]@{ Name = $n; DisplayName = $display; Status = $global:SvcState[$n] }
    }
}
function global:Stop-Service {
    [CmdletBinding()]
    param([Parameter(ValueFromPipelineByPropertyName = $true)][string[]]$Name, [switch]$Force)
    process {
        foreach ($n in $Name) {
            $global:Calls.Add("stop:$n")
            if ($global:FailStop -contains $n) { throw "mock: cannot stop $n" }
            $global:SvcState[$n] = 'Stopped'
        }
    }
}
function global:Start-Service {
    [CmdletBinding()]
    param([Parameter(ValueFromPipelineByPropertyName = $true)][string[]]$Name)
    process { foreach ($n in $Name) { $global:Calls.Add("start:$n"); $global:SvcState[$n] = 'Running' } }
}
function global:robocopy.exe {
    $global:Calls.Add('robocopy')
    New-Item -ItemType Directory -Path $args[1] -Force | Out-Null
    Set-Content -Path (Join-Path $args[1] 'data.bin') -Value 'x'
    $global:LASTEXITCODE = $global:RobocopyExit
}
"""


@pytest.fixture()
def env(tmp_path):
    inst = tmp_path / "ToscaServer"
    (inst / "Gateway").mkdir(parents=True)
    (inst / "Gateway" / "appsettings.json").write_text('{"Port": 443}', encoding="utf-8")
    data = tmp_path / "DataDir"
    data.mkdir()
    (data / "store.db").write_text("x", encoding="utf-8")
    dest = tmp_path / "Backup"
    dest.mkdir()
    now = datetime.now()
    old = dest / f"ToscaServer_{(now - timedelta(days=40)):%Y%m%d_%H%M%S}"
    recent = dest / f"ToscaServer_{(now - timedelta(days=5)):%Y%m%d_%H%M%S}"
    for d in (old, recent):
        d.mkdir()
        (d / "manifest.json").write_text("{}", encoding="utf-8")
    return {"tmp": tmp_path, "inst": inst, "data": data, "dest": dest, "old": old, "recent": recent}


def run_backup(ps, env, fail_stop=(), robocopy_exit=1, extra=""):
    fail = ",".join(f"'{n}'" for n in fail_stop) or ""
    body = (
        f"$env:ProgramData = {ps_quote(env['tmp'] / 'ProgramData')}\n"
        f"${{env:ProgramFiles(x86)}} = {ps_quote(env['tmp'])}\n"
        + SHIMS
        + f"$global:FailStop = @({fail})\n"
        f"$global:RobocopyExit = {robocopy_exit}\n"
        "$code = 0\n"
        f"try {{ & {ps_quote(SCRIPTS / 'Backup-ToscaServer.ps1')} -Destination {ps_quote(env['dest'])} "
        f"-ServerInstallDir {ps_quote(env['inst'])} -DataDir {ps_quote(env['data'])} -IncludeDataDir -StopServices "
        f"-KeepDays 30 -ServiceStartTimeoutSec 2 {extra}; $code = $LASTEXITCODE }}\n"
        "catch { Write-Host \"THROWN: $($_.Exception.Message)\"; $code = 99 }\n"
        "Write-Host ('CALLS=' + ($global:Calls -join ','))\n"
        "Write-Host ('STATE=' + (($global:SvcState.GetEnumerator() | ForEach-Object { \"$($_.Key)=$($_.Value)\" }) -join ','))\n"
        "exit $code\n"
    )
    return ps(body)


def new_backups(env):
    return sorted(p for p in env["dest"].iterdir() if p not in (env["old"], env["recent"]))


def line(r, prefix):
    return next(l for l in r.out.splitlines() if l.startswith(prefix))[len(prefix):]


def test_successful_backup_restarts_services_and_prunes_old(ps, env):
    r = run_backup(ps, env)
    assert r.code == 0, str(r)
    assert "ToscaA=Running" in line(r, "STATE=") and "ToscaB=Running" in line(r, "STATE=")
    [created] = new_backups(env)
    assert not created.name.endswith("_FAILED")
    manifest = json.loads(created.joinpath("manifest.json").read_text(encoding="utf-8-sig"))
    assert manifest["status"] == "completed" and manifest["problems"] == []
    assert not env["old"].exists() and env["recent"].exists()  # pruned only past KeepDays
    hashes = {f["path"].replace("\\", "/"): f["sha256"] for f in manifest["files"]}
    cfg = created / "config" / "Gateway" / "appsettings.json"
    assert hashes["config/Gateway/appsettings.json"] == hashlib.sha256(cfg.read_bytes()).hexdigest().upper()


def test_stop_failure_restarts_services_already_stopped(ps, env):
    """Reported: stopping ToscaB failed and ToscaA, already stopped, was never restarted."""
    r = run_backup(ps, env, fail_stop=["ToscaB"])
    calls = line(r, "CALLS=").split(",")
    assert "stop:ToscaA" in calls and "start:ToscaA" in calls, str(r)
    assert "ToscaA=Running" in line(r, "STATE="), str(r)
    assert r.code == 1, str(r)
    [created] = new_backups(env)
    assert created.name.endswith("_FAILED")
    assert env["old"].exists(), "old backups must survive a failed backup"


def test_robocopy_failure_marks_backup_failed_and_keeps_old_backups(ps, env):
    """Reported: robocopy exit 8 still printed 'backup complete', wrote manifest.json and pruned old backups."""
    r = run_backup(ps, env, robocopy_exit=8)
    assert r.code == 1, str(r)
    [created] = new_backups(env)
    assert created.name.endswith("_FAILED")
    assert created.joinpath("manifest.json").exists(), str(r)
    manifest = json.loads(created.joinpath("manifest.json").read_text(encoding="utf-8-sig"))
    assert manifest["status"] == "failed"
    assert any("robocopy" in p for p in manifest["problems"])
    assert env["old"].exists() and env["recent"].exists()
    assert "ToscaA=Running" in line(r, "STATE=") and "ToscaB=Running" in line(r, "STATE=")


def test_certificate_backup_does_not_block_when_non_interactive(ps, env):
    """-CertificateThumbprint without -PfxPassword must not wait on Read-Host in a scheduled task."""
    r = run_backup(ps, env, extra="-CertificateThumbprint 'AB CD EF'")
    assert r.code == 1, r  # requested item could not be backed up -> failed backup, but no hang
    [created] = new_backups(env)
    assert created.name.endswith("_FAILED")
    assert env["old"].exists()

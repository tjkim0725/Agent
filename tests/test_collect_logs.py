"""Collect-ToscaLogs.ps1 -IncludeConfig must not leak secrets from nested configuration."""

from __future__ import annotations

import json
import zipfile

import pytest

from conftest import SCRIPTS, needs_powershell, ps_quote

pytestmark = needs_powershell

SECRETS = ["DbSecret1", "NestedSecret2", "ClientSecret3", "SmtpSecret4", "InlineSecret5", "BrokenSecret6", "LogConfigSecret7"]

APPSETTINGS = {
    "ConnectionStrings": {
        "DefaultConnection": "Server=db01;Database=Tosca;User Id=tosca;Password=DbSecret1;",
        "Reporting": {"Primary": "Data Source=db02;Initial Catalog=R;Pwd=NestedSecret2"},
    },
    "Authentication": {"Clients": [{"ClientId": "keep-client-id", "ClientSecret": "ClientSecret3"}]},
    "Smtp": {"Settings": {"Password": "SmtpSecret4", "Port": 25, "Host": "smtp.keep.local"}},
    "Misc": {"Endpoint": "Server=x;Password=InlineSecret5"},
    "Logging": {"LogLevel": {"Default": "Information"}},
}


@pytest.fixture()
def collected(ps, tmp_path):
    inst = tmp_path / "ToscaServer"
    (inst / "Gateway").mkdir(parents=True)
    (inst / "Gateway" / "appsettings.json").write_text(json.dumps(APPSETTINGS, indent=2), encoding="utf-8")
    (inst / "AuthService").mkdir()
    (inst / "AuthService" / "appsettings.Production.json").write_text(
        '{ "Password": "BrokenSecret6", ', encoding="utf-8"  # not valid JSON -> must be left out entirely
    )
    progdata = tmp_path / "ProgramData"
    (progdata / "TRICENTIS" / "ToscaServer").mkdir(parents=True)
    (progdata / "TRICENTIS" / "ToscaServer" / "service.json").write_text(
        json.dumps({"Db": {"ConnectionStrings": {"Main": "Server=a;Password=LogConfigSecret7"}}}), encoding="utf-8"
    )
    (progdata / "TRICENTIS" / "ToscaServer" / "gateway.log").write_text("started ok\n", encoding="utf-8")
    out = tmp_path / "out"
    body = (
        "".join(
            f"$env:{k} = {ps_quote(v)}\n"
            for k, v in {
                "TEMP": tmp_path / "temp",
                "ProgramData": progdata,
                "APPDATA": tmp_path / "AppData",
                "LOCALAPPDATA": tmp_path / "LocalAppData",
                "COMPUTERNAME": "TESTHOST",
            }.items()
        )
        + f"New-Item -ItemType Directory -Path {ps_quote(tmp_path / 'temp')} -Force | Out-Null\n"
        + "$ErrorActionPreference = 'Continue'\n"
        + f"& {ps_quote(SCRIPTS / 'Collect-ToscaLogs.ps1')} -Days 1 -IncludeConfig -OutputDir {ps_quote(out)} "
        f"-ServerInstallDir {ps_quote(inst)} 2>&1 | Out-Null\n"
        "exit 0\n"
    )
    r = ps(body, timeout=300)
    zips = list(out.glob("ToscaLogs_*.zip"))
    assert zips, str(r)
    with zipfile.ZipFile(zips[0]) as z:
        return {n.replace("\\", "/"): z.read(n).decode("utf-8-sig", errors="replace") for n in z.namelist()}


def test_no_secret_survives_in_the_zip(collected):
    everything = "\n".join(collected.values())
    leaked = [s for s in SECRETS if s in everything]
    assert not leaked, f"leaked: {leaked}"


def test_masked_config_keeps_structure_and_non_secret_values(collected):
    [name] = [n for n in collected if n.startswith("config_masked/") and "Gateway" in n]
    cfg = json.loads(collected[name])
    assert cfg["ConnectionStrings"]["DefaultConnection"] == "***MASKED***"
    assert cfg["ConnectionStrings"]["Reporting"]["Primary"] == "***MASKED***"
    assert cfg["Authentication"]["Clients"][0]["ClientId"] == "keep-client-id"
    assert cfg["Smtp"]["Settings"]["Host"] == "smtp.keep.local" and cfg["Smtp"]["Settings"]["Port"] == 25
    assert cfg["Logging"]["LogLevel"]["Default"] == "Information"


def test_unparseable_config_is_excluded_and_listed(collected):
    assert not any("AuthService" in n and n.endswith(".json") for n in collected)
    notes = collected.get("config_masked/_excluded.txt", "")
    assert "appsettings.Production.json" in notes


def test_plain_logs_are_still_collected(collected):
    assert any(n.endswith("gateway.log") for n in collected)

<#
.SYNOPSIS
    VS Code / Claude Desktop / Claude Code / Cursor / Codex 에 Tosca MCP 서버 구성을 추가합니다.

.DESCRIPTION
    대상(Target):
      Commander : Tosca Commander 내장 MCP (2026.1 Patch 1+), http://127.0.0.1:<Port>/mcp
      Cloud     : Tosca Cloud 호스팅 MCP, https://<Tenant>.my.tricentis.com/<Space>/_mcp/api/mcp
      Expert    : 이 저장소의 tosca-expert MCP 서버 (지식 검색·진단·구성 생성)
    기존 설정 파일은 .bak-<시각> 으로 백업한 뒤 병합합니다. -PrintOnly 면 파일을 바꾸지 않고 내용만 출력합니다.
    Tosca Cloud는 Tosca Cloud 화면에서 복사한 구성을 우선하세요 (공식 권장).

.EXAMPLE
    .\Set-ToscaMcpClientConfig.ps1 -Client VSCode -Target Commander -ProjectPath C:\src\tosca-tests
.EXAMPLE
    .\Set-ToscaMcpClientConfig.ps1 -Client ClaudeDesktop -Target Cloud -Tenant acme -Space default
.EXAMPLE
    .\Set-ToscaMcpClientConfig.ps1 -Client Codex -Target Commander -PrintOnly
.EXAMPLE
    .\Set-ToscaMcpClientConfig.ps1 -Client ClaudeCode -Target Expert -ExpertCommand 'C:\tools\tosca-expert\.venv\Scripts\tosca-expert-mcp.exe'
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('VSCode', 'ClaudeDesktop', 'ClaudeCode', 'Cursor', 'Codex')]
    [string]$Client,

    [Parameter(Mandatory = $true)]
    [ValidateSet('Commander', 'Cloud', 'Expert')]
    [string]$Target,

    [int]$Port = 46248,

    [string]$Tenant,

    [string]$Space = 'default',

    [ValidateSet('User', 'Project')]
    [string]$Scope = 'User',

    [string]$ProjectPath = (Get-Location).Path,

    [string]$ExpertCommand = 'tosca-expert-mcp',

    [string[]]$ExpertArgs = @(),

    [string]$ServerName,

    [switch]$PrintOnly
)

$ErrorActionPreference = 'Stop'

# ── 서버 정의 ─────────────────────────────────────────────────────────────────────────
switch ($Target) {
    'Commander' {
        $url = "http://127.0.0.1:$Port/mcp"
        if (-not $ServerName) { $ServerName = 'tosca-commander' }
    }
    'Cloud' {
        if (-not $Tenant) { throw '-Target Cloud 에는 -Tenant 가 필요합니다 (예: acme → https://acme.my.tricentis.com).' }
        $url = "https://$Tenant.my.tricentis.com/$Space/_mcp/api/mcp"
        if (-not $ServerName) { $ServerName = 'ToscaCloudMcpServer' }
    }
    'Expert' {
        $url = $null
        if (-not $ServerName) { $ServerName = 'tosca-expert' }
    }
}

$cloudRemoteArgs = @('-y', 'mcp-remote@latest', $url, '56874', '--host', '127.0.0.1',
    '--static-oauth-client-info', '{"client_id":"MCPServer"}',
    '--static-oauth-client-metadata', '{"scope":"tta"}')

function New-Definition([string]$Flavor) {
    # Flavor: vscode | claude-desktop | claude-code | cursor
    if ($Target -eq 'Expert') {
        $d = [ordered]@{}
        if ($Flavor -in 'vscode', 'claude-code') { $d['type'] = 'stdio' }
        $d['command'] = $ExpertCommand
        $d['args'] = @($ExpertArgs)
        return $d
    }
    if ($Flavor -eq 'claude-desktop') {
        if ($Target -eq 'Commander') {
            return [ordered]@{ command = 'npx'; args = @('-y', 'mcp-remote@latest', $url, '--allow-http') }
        }
        return [ordered]@{ command = 'npx'; args = $cloudRemoteArgs }
    }
    if ($Flavor -eq 'cursor') { return [ordered]@{ url = $url } }
    return [ordered]@{ type = 'http'; url = $url }
}

function ConvertTo-TomlString([string]$Value) {
    return '"' + ($Value -replace '\\', '\\' -replace '"', '\"') + '"'
}

function Merge-JsonConfig([string]$Path, [string]$RootKey, [System.Collections.IDictionary]$Definition) {
    $obj = [pscustomobject]@{}
    if (Test-Path $Path) {
        $raw = Get-Content -LiteralPath $Path -Raw
        if ($raw.Trim()) {
            try { $obj = $raw | ConvertFrom-Json }
            catch { throw "기존 파일을 JSON으로 읽지 못했습니다(주석 포함 가능): $Path — 아래 내용을 수동으로 병합하세요.`n$((@{ $RootKey = @{ $ServerName = $Definition } }) | ConvertTo-Json -Depth 10)" }
        }
    }
    if (-not ($obj.PSObject.Properties.Name -contains $RootKey)) {
        $obj | Add-Member -NotePropertyName $RootKey -NotePropertyValue ([pscustomobject]@{})
    }
    $obj.$RootKey | Add-Member -NotePropertyName $ServerName -NotePropertyValue ([pscustomobject]$Definition) -Force
    $json = $obj | ConvertTo-Json -Depth 10

    if ($PrintOnly -or -not $PSCmdlet.ShouldProcess($Path, "MCP 서버 '$ServerName' 추가")) {
        Write-Host "--- $Path ---"
        Write-Output $json
        return
    }
    $dir = Split-Path $Path
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if (Test-Path $Path) { Copy-Item $Path "$Path.bak-$(Get-Date -Format yyyyMMddHHmmss)" }
    [IO.File]::WriteAllText($Path, $json, (New-Object Text.UTF8Encoding($false)))
    Write-Host "저장: $Path"
}

switch ($Client) {
    'VSCode' {
        if ($Scope -eq 'User') {
            Write-Host 'VS Code 사용자 범위는 명령 팔레트 "MCP: Open User Configuration" 파일을 사용합니다. 프로젝트 범위(.vscode/mcp.json)로 작성합니다.'
        }
        Merge-JsonConfig (Join-Path $ProjectPath '.vscode\mcp.json') 'servers' (New-Definition 'vscode')
        Write-Host '확인: Copilot Chat → Agent 모드 → 도구 목록에서 서버 시작/로그인'
    }
    'ClaudeDesktop' {
        $path = Join-Path $env:APPDATA 'Claude\claude_desktop_config.json'
        Merge-JsonConfig $path 'mcpServers' (New-Definition 'claude-desktop')
        if ($Target -ne 'Expert' -and -not (Get-Command npx -ErrorAction SilentlyContinue)) {
            Write-Warning 'npx(Node.js)를 찾지 못했습니다. mcp-remote 브리지에는 Node.js 18+ 가 필요합니다.'
        }
        Write-Host '확인: Claude Desktop을 트레이에서 완전히 종료 후 재시작'
    }
    'ClaudeCode' {
        if ($Scope -eq 'Project') {
            Merge-JsonConfig (Join-Path $ProjectPath '.mcp.json') 'mcpServers' (New-Definition 'claude-code')
        } else {
            if ($Target -eq 'Expert') {
                $cmd = @('mcp', 'add', '--scope', 'user', $ServerName, '--', $ExpertCommand) + $ExpertArgs
            } else {
                $cmd = @('mcp', 'add', '--transport', 'http', '--scope', 'user', $ServerName, $url)
            }
            $display = 'claude ' + (($cmd | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' ')
            if ($PrintOnly -or -not (Get-Command claude -ErrorAction SilentlyContinue)) {
                Write-Host "실행할 명령: $display"
            } elseif ($PSCmdlet.ShouldProcess('Claude Code (user scope)', $display)) {
                & claude @cmd
                & claude mcp list
            }
            if ($Target -eq 'Cloud') { Write-Host 'Claude Code에서 /mcp 를 실행해 Tosca Cloud 로그인(OAuth)을 완료하세요.' }
        }
    }
    'Cursor' {
        if ($Scope -eq 'Project') { $path = Join-Path $ProjectPath '.cursor\mcp.json' }
        else { $path = Join-Path $env:USERPROFILE '.cursor\mcp.json' }
        Merge-JsonConfig $path 'mcpServers' (New-Definition 'cursor')
    }
    'Codex' {
        $path = Join-Path $env:USERPROFILE '.codex\config.toml'
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add("[mcp_servers.$ServerName]")
        if ($Target -eq 'Commander') {
            $lines.Add("url = $(ConvertTo-TomlString $url)")
        } elseif ($Target -eq 'Cloud') {
            $lines.Add('command = "npx"')
            $lines.Add('args = [' + (($cloudRemoteArgs | ForEach-Object { ConvertTo-TomlString $_ }) -join ', ') + ']')
        } else {
            $lines.Add("command = $(ConvertTo-TomlString $ExpertCommand)")
            $lines.Add('args = [' + (($ExpertArgs | ForEach-Object { ConvertTo-TomlString $_ }) -join ', ') + ']')
        }
        $block = ($lines -join "`n")
        $existing = ''
        if (Test-Path $path) { $existing = Get-Content -LiteralPath $path -Raw }
        if ($existing -match [regex]::Escape("[mcp_servers.$ServerName]")) {
            Write-Warning "$path 에 [mcp_servers.$ServerName] 가 이미 있습니다. 아래 내용으로 수동 교체하세요."
            Write-Output $block
        } elseif ($PrintOnly -or -not $PSCmdlet.ShouldProcess($path, "Codex MCP 서버 '$ServerName' 추가")) {
            Write-Output $block
        } else {
            $dir = Split-Path $path
            if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            if (Test-Path $path) { Copy-Item $path "$path.bak-$(Get-Date -Format yyyyMMddHHmmss)" }
            Add-Content -Path $path -Value ("`n" + $block + "`n") -Encoding UTF8
            Write-Host "저장: $path  (확인: codex mcp list)"
        }
    }
}

if ($Target -eq 'Commander') {
    $ok = $false
    try { $ok = (Test-NetConnection 127.0.0.1 -Port $Port -WarningAction SilentlyContinue).TcpTestSucceeded } catch { }
    if ($ok) { Write-Host "Commander MCP 포트 $Port 응답 확인. 클라이언트에서 get_workspace_info 를 호출해 보세요." }
    else { Write-Warning "127.0.0.1:$Port 응답 없음 — Commander(2026.1 Patch 1+)를 열고 워크스페이스를 로드했는지, MCP 포트 설정을 확인하세요." }
}

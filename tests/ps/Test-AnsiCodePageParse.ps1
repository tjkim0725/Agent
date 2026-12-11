<#
.SYNOPSIS
    Windows PowerShell 5.1이 BOM 없는 스크립트를 ANSI 코드 페이지로 읽을 때 구문 오류가 나는지 검사합니다.

.DESCRIPTION
    Windows PowerShell 5.1은 BOM이 없는 .ps1을 시스템 ANSI 코드 페이지(한국어 Windows는 949)로 읽습니다.
    UTF-8 한글이 그 코드 페이지로 디코딩되면 따옴표가 깨져 실행 전에 구문 오류가 날 수 있습니다.
    이 스크립트는 각 파일을 PowerShell 5.1과 같은 방식으로 디코딩한 뒤 구문을 검사합니다.
      - BOM 있음: UTF-8로 디코딩
      - BOM 없음: 지정한 코드 페이지로 디코딩
    PowerShell 7(.NET)과 Windows PowerShell 5.1(.NET Framework) 양쪽에서 동작합니다.

    종료 코드: 0 모두 통과, 1 하나 이상 실패

.EXAMPLE
    .\tests\ps\Test-AnsiCodePageParse.ps1 -Path .\scripts -CodePage 949,932,936,1252
#>
[CmdletBinding()]
param(
    [string[]]$Path = @((Join-Path $PSScriptRoot '..\..\scripts')),
    [string[]]$CodePage = @('949')
)

$ErrorActionPreference = 'Stop'
try { [System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance) } catch { }

# -File 로 호출하면 "949,932" 가 문자열 하나로 들어오므로 쉼표로 나눕니다.
$Path = @($Path | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$codePages = @($CodePage | ForEach-Object { $_ -split ',' } | Where-Object { $_ } | ForEach-Object { [int]$_ })
$files = @(foreach ($p in $Path) { Get-ChildItem -Path $p -Recurse -Filter '*.ps1' -File })
if ($files.Count -eq 0) { Write-Host "검사할 .ps1 파일이 없습니다: $($Path -join ', ')"; exit 1 }

$failed = 0
foreach ($cp in $codePages) {
    $encoding = [System.Text.Encoding]::GetEncoding($cp)
    foreach ($f in $files) {
        $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
        $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
        if ($hasBom) { $text = [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3) }
        else { $text = $encoding.GetString($bytes) }
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
        if ($errors) {
            $failed++
            Write-Host ("FAIL cp{0} {1}: 구문 오류 {2}개 (BOM={3}), 첫 오류 {4}행: {5}" -f $cp, $f.Name, $errors.Count, $hasBom,
                $errors[0].Extent.StartLineNumber, $errors[0].Message)
        } elseif (-not $hasBom -and ($bytes | Where-Object { $_ -ge 0x80 } | Select-Object -First 1)) {
            Write-Host ("WARN cp{0} {1}: 구문은 통과하지만 BOM이 없어 비ASCII 문자가 깨집니다" -f $cp, $f.Name)
        }
    }
}
Write-Host ("검사: 파일 {0}개 × 코드 페이지 {1} → 실패 {2}건" -f $files.Count, ($codePages -join ','), $failed)
if ($failed -gt 0) { exit 1 }
exit 0

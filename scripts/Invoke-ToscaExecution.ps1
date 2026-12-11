<#
.SYNOPSIS
    Tosca Server Execution API로 TestEvent를 실행하고 결과를 저장합니다 (CI/CD·수동 실행 공용).

.DESCRIPTION
    공식 Tosca Execution Client(github.com/Tricentis/ToscaExecutionClient)와 같은 REST 흐름을 사용합니다.
      1) POST {url}/tua/connect/token                                      (client_credentials, HTTPS/인증 사용 시)
      2) POST {url}/automationobjectservice/api/execution/enqueue          → ExecutionId
      3) GET  {url}/automationobjectservice/api/execution/{id}/status      (…Completed… / Error / Cancelled 까지 폴링)
      4) GET  {url}/automationobjectservice/api/execution/{id}/results     → 결과 XML 저장
    요구사항: Tosca Server 15.2 LTS 이상, AOS 기반 DEX.
    비밀값은 매개변수 대신 환경 변수 TOSCA_CLIENT_ID / TOSCA_CLIENT_SECRET 사용을 권장합니다.

    성공(종료 코드 0)은 "전체 결과(HTTP 200)를 받았고, JUnit XML로 검증됐고(testcase 1개 이상), 실패한 testcase가 없을 때"만 반환합니다.
    결과 파일 (-ResultsFolder 기준):
      {id}_results.xml                     검증된 전체 결과 — CI의 JUnit 게시 대상은 이 파일뿐
      incomplete\{id}_results.partial.xml  부분 결과 (HTTP 206 등) — 진단용 보존, 성공 판정에 쓰지 않음
      incomplete\{id}_results.invalid.xml  HTTP 200이지만 JUnit으로 검증되지 않은 응답 — 진단용 보존
    부분·무효 결과를 하위 폴더에 두므로 "results/*.xml" 같은 게시 패턴에 섞이지 않습니다.

    종료 코드:
      0  전체 결과 검증 완료, 실패한 테스트 없음
      1  전체 결과 검증 완료, 실패/오류 테스트 있음
      2  실행 상태가 Error 또는 Cancelled
      3  상태 폴링 시간 초과 (가능하면 부분 결과를 보존)
      4  결과 수집 실패 (부분 결과만 받음, XML 검증 실패, testcase 없음, 결과 조회 불가)
      5  요청·설정 오류 (큐 등록 실패, 인증 실패, 매개변수 오류 등)

.EXAMPLE
    $env:TOSCA_CLIENT_ID = '<id>'; $env:TOSCA_CLIENT_SECRET = '<secret>'   # CI에서는 비밀 변수로 주입
    .\Invoke-ToscaExecution.ps1 -ToscaServerUrl https://tosca.corp.local -ProjectName MyProject -Events Nightly_Regression
.EXAMPLE
    .\Invoke-ToscaExecution.ps1 -ToscaServerUrl https://tosca.corp.local -ProjectName MyProject -Events Smoke -EnqueueOnly
.EXAMPLE
    .\Invoke-ToscaExecution.ps1 -ToscaServerUrl https://tosca.corp.local -FetchResultsOnly -ExecutionId 1234abcd
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ToscaServerUrl,

    [string]$ProjectName,

    [string[]]$Events,

    [string]$ClientId = $env:TOSCA_CLIENT_ID,

    [string]$ClientSecret = $env:TOSCA_CLIENT_SECRET,

    [ValidateSet('Dex', 'ElasticExecutionGrid')]
    [string]$ExecutionEnvironment = 'Dex',

    [bool]$ImportResults = $true,

    [string]$Creator = 'Invoke-ToscaExecution',

    [int]$PollingIntervalSec = 60,

    [int]$TimeoutSec = 36000,

    [int]$RequestTimeoutSec = 180,

    # 실행이 끝난 뒤 전체 결과(HTTP 200)가 준비될 때까지 기다리는 최대 시간. 0이면 한 번만 조회.
    [int]$ResultWaitSec = 300,

    [int]$ResultRetryIntervalSec = 15,

    [string]$ResultsFolder = 'results',

    [switch]$EnqueueOnly,

    [switch]$FetchResultsOnly,

    [string]$ExecutionId
)

$ErrorActionPreference = 'Stop'

# 처리되지 않은 오류는 테스트 실패(1)와 구분되도록 5로 끝냅니다.
trap {
    Write-Host ("{0} [ERR] 요청·설정 오류: {1}" -f (Get-Date -Format 'HH:mm:ss'), $_.Exception.Message)
    exit 5
}

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$base = $ToscaServerUrl.TrimEnd('/')
$script:token = $null
$script:tokenExpires = [datetime]::MinValue

function Write-ExecLog([string]$Level, [string]$Message) {
    Write-Host ("{0} [{1}] {2}" -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message)
}

function Get-Headers {
    if ($ClientId -and $ClientSecret -and (Get-Date) -ge $script:tokenExpires) {
        Write-ExecLog 'INF' '액세스 토큰 발급 중...'
        $body = @{ grant_type = 'client_credentials'; client_id = $ClientId; client_secret = $ClientSecret }
        $resp = Invoke-RestMethod -Uri "$base/tua/connect/token" -Method Post -Body $body `
            -ContentType 'application/x-www-form-urlencoded' -TimeoutSec $RequestTimeoutSec
        $script:token = $resp.access_token
        $script:tokenExpires = (Get-Date).AddSeconds([int]$resp.expires_in * 0.8)
    }
    $h = @{ 'X-Tricentis' = 'OK' }
    if ($script:token) { $h['Authorization'] = "Bearer $($script:token)" }
    return $h
}

function Get-ExecutionStatus {
    $st = Invoke-RestMethod -Uri "$base/automationobjectservice/api/execution/$ExecutionId/status" -Method Get `
        -Headers (Get-Headers) -TimeoutSec $RequestTimeoutSec
    return [string]$st.status
}

function Test-FinishedStatus([string]$Status) {
    return ($Status -like '*Completed*' -or $Status -eq 'Error' -or $Status -eq 'Cancelled')
}

function Get-ResultResponse([switch]$Partial) {
    $uri = "$base/automationobjectservice/api/execution/$ExecutionId/results"
    if ($Partial) { $uri += '?partial=true' }
    $res = Invoke-WebRequest -Uri $uri -Method Get -Headers (Get-Headers) -TimeoutSec $RequestTimeoutSec -UseBasicParsing
    $content = $res.Content
    if ($content -is [byte[]]) { $content = [Text.Encoding]::UTF8.GetString($content) }
    return [pscustomobject]@{ StatusCode = [int]$res.StatusCode; Content = [string]$content }
}

function Save-ResultFile([string]$Suffix, [string]$Content, [switch]$Incomplete) {
    $folder = $ResultsFolder
    if ($Incomplete) { $folder = Join-Path $ResultsFolder 'incomplete' }
    if (-not (Test-Path $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    $path = Join-Path (Resolve-Path $folder).Path "$($ExecutionId)_$Suffix"
    [IO.File]::WriteAllText($path, $Content, (New-Object Text.UTF8Encoding($false)))
    return $path
}

# JUnit XML 검증: 파싱 가능, 루트가 testsuites/testsuite, testcase 1개 이상.
function Test-JUnitResult([string]$Content) {
    $r = [pscustomobject]@{ Valid = $false; Reason = ''; Tests = 0; Failed = 0; FailedNames = @() }
    if (-not $Content -or -not $Content.Trim()) { $r.Reason = '빈 응답'; return $r }
    try {
        $doc = New-Object System.Xml.XmlDocument
        $doc.XmlResolver = $null
        $doc.LoadXml($Content)
    } catch {
        $r.Reason = "XML 파싱 실패: $($_.Exception.Message)"
        return $r
    }
    $root = $doc.DocumentElement.LocalName
    if ($root -ne 'testsuites' -and $root -ne 'testsuite') { $r.Reason = "JUnit 형식이 아닙니다 (루트 요소 <$root>)"; return $r }
    $cases = @($doc.SelectNodes('//testcase'))
    if ($cases.Count -eq 0) { $r.Reason = 'testcase가 하나도 없습니다'; return $r }
    $failedCases = @($cases | Where-Object { $null -ne $_.SelectSingleNode('failure|error') })
    $attrFailed = 0
    foreach ($s in @($doc.SelectNodes('//testsuite'))) {
        $f = 0; $e = 0
        [void][int]::TryParse([string]$s.GetAttribute('failures'), [ref]$f)
        [void][int]::TryParse([string]$s.GetAttribute('errors'), [ref]$e)
        $attrFailed += $f + $e
    }
    $r.Valid = $true
    $r.Tests = $cases.Count
    $r.Failed = [Math]::Max($failedCases.Count, $attrFailed)
    $r.FailedNames = @($failedCases | ForEach-Object { $_.GetAttribute('name') })
    return $r
}

if ($base.StartsWith('https') -and -not ($ClientId -and $ClientSecret)) {
    Write-ExecLog 'WRN' 'HTTPS에서는 TUA Access Token(Client ID/Secret)이 필요합니다 (TOSCA_CLIENT_ID / TOSCA_CLIENT_SECRET).'
}

# ── 1. 큐 등록 ───────────────────────────────────────────────────────────────────────
if (-not $FetchResultsOnly) {
    if (-not $ProjectName -or -not $Events) { throw '-ProjectName 과 -Events 가 필요합니다.' }
    $payload = [ordered]@{
        ProjectName          = $ProjectName
        ExecutionEnvironment = $ExecutionEnvironment
        Events               = @($Events)
        ImportResult         = $ImportResults
        Creator              = $Creator
    } | ConvertTo-Json -Depth 5
    Write-ExecLog 'INF' "큐 등록: 프로젝트 '$ProjectName', 이벤트 $($Events -join ', '), 환경 $ExecutionEnvironment"
    $enq = Invoke-RestMethod -Uri "$base/automationobjectservice/api/execution/enqueue" -Method Post `
        -Headers (Get-Headers) -Body $payload -ContentType 'application/json' -TimeoutSec $RequestTimeoutSec
    $ExecutionId = $enq.ExecutionId
    if (-not $ExecutionId) { throw "응답에 ExecutionId가 없습니다: $($enq | ConvertTo-Json -Compress)" }
    Write-ExecLog 'INF' "ExecutionId: $ExecutionId"
    if ($EnqueueOnly) {
        Write-Output $ExecutionId
        exit 0
    }
} elseif (-not $ExecutionId) {
    throw '-FetchResultsOnly 에는 -ExecutionId 가 필요합니다.'
}

# ── 2. 상태 확인 ─────────────────────────────────────────────────────────────────────
$status = ''
if ($FetchResultsOnly) {
    try { $status = Get-ExecutionStatus; Write-ExecLog 'INF' "상태: $status" }
    catch { Write-ExecLog 'WRN' "상태 조회 실패 — 결과 응답으로만 판정합니다: $($_.Exception.Message)" }
} else {
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $finished = $false
    while ((Get-Date) -lt $deadline) {
        try {
            $status = Get-ExecutionStatus
            Write-ExecLog 'INF' "상태: $status"
            if (Test-FinishedStatus $status) { $finished = $true; break }
        } catch {
            Write-ExecLog 'WRN' "상태 조회 실패(재시도): $($_.Exception.Message)"
        }
        Start-Sleep -Seconds $PollingIntervalSec
    }
    if (-not $finished) {
        try {
            $p = Get-ResultResponse -Partial
            if ($p.Content) { Write-ExecLog 'INF' "부분 결과 보존: $(Save-ResultFile 'results.partial.xml' $p.Content -Incomplete)" }
        } catch {
            Write-ExecLog 'WRN' "부분 결과를 가져오지 못했습니다: $($_.Exception.Message)"
        }
        Write-ExecLog 'ERR' "시간 초과($TimeoutSec 초). 나중에 -FetchResultsOnly -ExecutionId $ExecutionId 로 결과를 조회하세요."
        exit 3
    }
}

# ── 3. 결과 수집: 전체 결과(HTTP 200)를 받을 때까지 재시도 ───────────────────────────
$resultDeadline = (Get-Date).AddSeconds([Math]::Max(0, $ResultWaitSec))
$final = $null
$lastPartial = $null
while ($true) {
    try {
        $resp = Get-ResultResponse
        if ($resp.StatusCode -eq 200) { $final = $resp; break }
        $lastPartial = $resp
        Write-ExecLog 'WRN' "결과 응답 코드 $($resp.StatusCode) — 전체 결과가 아직 준비되지 않았습니다."
    } catch {
        Write-ExecLog 'WRN' "결과 조회 실패: $($_.Exception.Message)"
    }
    if ((Get-Date) -ge $resultDeadline) { break }
    Start-Sleep -Seconds ([Math]::Max(1, $ResultRetryIntervalSec))
}

$executionFailed = ($status -eq 'Error' -or $status -eq 'Cancelled')

if (-not $final) {
    if ($lastPartial -and $lastPartial.Content) {
        Write-ExecLog 'WRN' "부분 결과 보존(성공 판정에 사용하지 않음): $(Save-ResultFile 'results.partial.xml' $lastPartial.Content -Incomplete)"
    }
    if ($executionFailed) { Write-ExecLog 'ERR' "실행 상태: $status"; exit 2 }
    Write-ExecLog 'ERR' "전체 결과를 받지 못했습니다 (대기 $ResultWaitSec 초). 나중에 -FetchResultsOnly -ExecutionId $ExecutionId 로 다시 조회하세요."
    exit 4
}

# ── 4. 검증과 종료 코드 ──────────────────────────────────────────────────────────────
$check = Test-JUnitResult $final.Content
if (-not $check.Valid) {
    $kept = Save-ResultFile 'results.invalid.xml' $final.Content -Incomplete
    Write-ExecLog 'ERR' "결과 검증 실패: $($check.Reason) — 응답 보존: $kept"
    if ($executionFailed) { Write-ExecLog 'ERR' "실행 상태: $status"; exit 2 }
    exit 4
}

$resultFile = Save-ResultFile 'results.xml' $final.Content
Write-ExecLog 'INF' "결과 저장: $resultFile (testcase $($check.Tests)개, 실패 $($check.Failed)개)"
if ($executionFailed) { Write-ExecLog 'ERR' "실행 상태: $status"; exit 2 }
if ($check.Failed -gt 0) {
    Write-ExecLog 'ERR' ("실패/오류 테스트 {0}건: {1}" -f $check.Failed, (($check.FailedNames | Select-Object -First 20) -join ', '))
    exit 1
}
Write-ExecLog 'INF' '완료 — 모든 테스트 통과'
exit 0

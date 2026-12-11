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

    [string]$ResultsFolder = 'results',

    [switch]$EnqueueOnly,

    [switch]$FetchResultsOnly,

    [string]$ExecutionId
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$base = $ToscaServerUrl.TrimEnd('/')
$script:token = $null
$script:tokenExpires = [datetime]::MinValue

function Write-Log([string]$Level, [string]$Message) {
    Write-Host ("{0} [{1}] {2}" -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message)
}

function Get-Headers {
    if ($ClientId -and $ClientSecret -and (Get-Date) -ge $script:tokenExpires) {
        Write-Log 'INF' '액세스 토큰 발급 중...'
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

if ($base.StartsWith('https') -and -not ($ClientId -and $ClientSecret)) {
    Write-Log 'WRN' 'HTTPS에서는 TUA Access Token(Client ID/Secret)이 필요합니다 (TOSCA_CLIENT_ID / TOSCA_CLIENT_SECRET).'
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
    Write-Log 'INF' "큐 등록: 프로젝트 '$ProjectName', 이벤트 $($Events -join ', '), 환경 $ExecutionEnvironment"
    $enq = Invoke-RestMethod -Uri "$base/automationobjectservice/api/execution/enqueue" -Method Post `
        -Headers (Get-Headers) -Body $payload -ContentType 'application/json' -TimeoutSec $RequestTimeoutSec
    $ExecutionId = $enq.ExecutionId
    if (-not $ExecutionId) { throw "응답에 ExecutionId가 없습니다: $($enq | ConvertTo-Json -Compress)" }
    Write-Log 'INF' "ExecutionId: $ExecutionId"
    if ($EnqueueOnly) {
        Write-Output $ExecutionId
        exit 0
    }
} elseif (-not $ExecutionId) {
    throw '-FetchResultsOnly 에는 -ExecutionId 가 필요합니다.'
}

# ── 2. 상태 폴링 ─────────────────────────────────────────────────────────────────────
$deadline = (Get-Date).AddSeconds($TimeoutSec)
$status = ''
if (-not $FetchResultsOnly) {
    while ((Get-Date) -lt $deadline) {
        try {
            $st = Invoke-RestMethod -Uri "$base/automationobjectservice/api/execution/$ExecutionId/status" -Method Get `
                -Headers (Get-Headers) -TimeoutSec $RequestTimeoutSec
            $status = [string]$st.status
            Write-Log 'INF' "상태: $status"
            if ($status -like '*Completed*' -or $status -eq 'Error' -or $status -eq 'Cancelled') { break }
        } catch {
            Write-Log 'WRN' "상태 조회 실패(재시도): $($_.Exception.Message)"
        }
        Start-Sleep -Seconds $PollingIntervalSec
    }
    if ((Get-Date) -ge $deadline) {
        Write-Log 'ERR' "시간 초과($TimeoutSec 초). 나중에 -FetchResultsOnly -ExecutionId $ExecutionId 로 결과를 조회하세요."
        exit 3
    }
}

# ── 3. 결과 저장 ─────────────────────────────────────────────────────────────────────
if (-not (Test-Path $ResultsFolder)) { New-Item -ItemType Directory -Path $ResultsFolder -Force | Out-Null }
$resultFile = Join-Path $ResultsFolder "$($ExecutionId)_results.xml"
$res = Invoke-WebRequest -Uri "$base/automationobjectservice/api/execution/$ExecutionId/results" -Method Get `
    -Headers (Get-Headers) -TimeoutSec $RequestTimeoutSec -UseBasicParsing
if ($res.StatusCode -eq 200) {
    $resultFile = Join-Path (Resolve-Path $ResultsFolder).Path "$($ExecutionId)_results.xml"
    [IO.File]::WriteAllText($resultFile, $res.Content, (New-Object Text.UTF8Encoding($false)))
    Write-Log 'INF' "결과 저장: $resultFile"
} else {
    Write-Log 'WRN' "결과 응답 코드 $($res.StatusCode) — 아직 전체 결과가 준비되지 않았을 수 있습니다."
}

# ── 4. 종료 코드 ─────────────────────────────────────────────────────────────────────
$failed = 0
try {
    [xml]$xml = $res.Content
    $failed = [int](@($xml.SelectNodes('//testsuite') | ForEach-Object { [int]$_.failures + [int]$_.errors }) | Measure-Object -Sum).Sum
} catch { }
if ($status -eq 'Error' -or $status -eq 'Cancelled') { Write-Log 'ERR' "실행 상태: $status"; exit 2 }
if ($failed -gt 0) { Write-Log 'ERR' "실패/오류 테스트 $failed 건"; exit 1 }
Write-Log 'INF' '완료'
exit 0

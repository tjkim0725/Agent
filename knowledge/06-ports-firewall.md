# 06. 포트와 방화벽

## 포트 표

| 구성요소 | 기본 포트 | 프로토콜 | 방향(서버 기준) | 변경 가능 | 근거 |
|----------|-----------|----------|-----------------|-----------|------|
| Tosca Gateway (+ Landing Page) | **443** (HTTPS) / **80** (HTTP) | TCP | 인바운드 | 예 (`LANDINGPAGE_PORT`, Service Configuration) | ✅ |
| Tricentis Authentication Service | 5000 | TCP (서버 내부) | 내부 | 예 | ✅ (2026.1 문서 기본값) |
| Project Service | 5003 | TCP (서버 내부) | 내부 | 예 | ✅ (2024.1 문서) |
| Interactive Testing Server | 5009 | TCP (서버 내부) | 내부 | 예 | ✅ (2024.1 문서) |
| 기타 Tosca Server 서비스 | 서비스별 | TCP (서버 내부) | 내부 | 예 | ⚠️ Service Configuration에서 확인 |
| Service Discovery (Consul) | 8500(HTTP), 8300(RPC), 8301/8302(Serf), 8600(DNS) | TCP/UDP | 서버 내부 | — | ⚠️ Consul 기본값. Tosca 문서: "Consul 포트도 비어 있어야 함" ✅ |
| Tricentis License Server | **7070** | TCP (HTTP) | 인바운드/아웃바운드 | 예 (License Server 설정) | ✅ |
| Commander MCP (2026.1 P1+) | **46248** (127.0.0.1 전용) | HTTP | 로컬 | 예 (Commander MCP 설정) | ✅ (Tricentis/mcp-skills) |
| Tosca Cloud MCP — `mcp-remote` OAuth 콜백 | **56874** (127.0.0.1) | HTTP | 로컬 | 변경 시 연결 오류 | ✅ |
| SQL Server (공용 저장소) | 1433 | TCP | Tosca Server/클라이언트 → DB | 예 | ⚠️ SQL Server 기본값 |
| Oracle (공용 저장소) | 1521 | TCP | → DB | 예 | ⚠️ Oracle 기본값 |

> ✅ 모든 통신은 Tosca Gateway를 경유하므로, 클라이언트는 서비스 포트에 직접 접근할 수 없습니다.
> 즉 **클라이언트↔서버 방화벽은 Gateway 포트(443 또는 80)만** 열면 됩니다. 서비스 포트(5000번대)와 Consul 포트는 **서버 내부(localhost)에서 비어 있기만** 하면 됩니다.

## 방화벽 규칙 예시 (Windows Defender 방화벽, 관리자 PowerShell)

```powershell
# Tosca Server: Gateway HTTPS 인바운드
New-NetFirewallRule -DisplayName 'Tosca Gateway HTTPS 443' -Direction Inbound -Protocol TCP -LocalPort 443 -Action Allow -Profile Domain

# (HTTP를 사용하는 경우에만)
New-NetFirewallRule -DisplayName 'Tosca Gateway HTTP 80' -Direction Inbound -Protocol TCP -LocalPort 80 -Action Allow -Profile Domain

# License Server: 7070 인바운드 (라이선스 서버 머신에서)
New-NetFirewallRule -DisplayName 'Tricentis License Server 7070' -Direction Inbound -Protocol TCP -LocalPort 7070 -Action Allow -Profile Domain
```

## 포트 충돌 확인

```powershell
# 특정 포트를 누가 쓰고 있는지
$ports = 80,443,5000,5003,5009,7070,8300,8301,8302,8500,8600
Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
  Where-Object LocalPort -in $ports |
  Select-Object LocalAddress, LocalPort, OwningProcess,
    @{n='Process';e={(Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName}} |
  Sort-Object LocalPort | Format-Table -AutoSize

# HTTP.sys 예약(443을 IIS 등 다른 서비스가 잡고 있는지)
netsh http show urlacl | Select-String ':443|:80'
netsh http show sslcert
```

- ⚠️ 같은 서버에 IIS(Default Web Site 80/443), SQL Server Reporting Services, 다른 웹 앱이 있으면 Gateway 포트가 충돌합니다 → 다른 포트로 Gateway를 지정하거나 해당 사이트 바인딩 제거
- ⚠️ 원격 데스크톱 게이트웨이, 백신의 웹 보호 기능이 443을 점유하는 경우도 있습니다

## 네트워크 경로 점검 (클라이언트 → 서버)

```powershell
Test-NetConnection tosca.corp.local -Port 443     # Gateway
Test-NetConnection licsrv.corp.local -Port 7070   # License Server
Resolve-DnsName tosca.corp.local                  # DNS
# 프록시 사용 환경: 사내 프록시 예외(bypass)에 Tosca Server/License Server FQDN 추가 여부 확인
netsh winhttp show proxy
```

# 08. 운영관리

## 일일 점검 (5분 체크리스트)
- [ ] Tosca/Tricentis 서비스 전부 Running — `scripts/Get-ToscaServerHealth.ps1`
- [ ] Landing Page(`https://<FQDN>/`) 응답 200, 로그인 가능
- [ ] Gateway 인증서 만료까지 30일 이상
- [ ] DATADIR·DB 디스크 여유 20% 이상
- [ ] 최근 24시간 로그의 ERROR/FATAL 급증 없음
- [ ] License Server(7070) 응답, 라이선스 풀 여유
- [ ] 야간 DEX/CI 실행 결과 정상 (실패 시 `10-dex-ci-cd.md`)

## 주간/월간 점검
| 주기 | 항목 |
|------|------|
| 주간 | 라이선스 사용 피크 분석, DEX Agent 가용성, 실패 실행 추세, 백업 복원 가능 여부(샘플) |
| 월간 | Windows/SQL 보안 패치(변경 창), Tosca 패치 노트 검토, 사용자·권한 재검토(퇴사자 비활성화), 인증서 만료 일정 |
| 분기 | 복구 리허설(DB + 설정 복원), 용량 계획(저장소 DB 증가율), LTS 업그레이드 계획 |

## 로그 위치
| 대상 | 경로 | 근거 |
|------|------|------|
| Tosca Server 서비스 로그 | `%PROGRAMDATA%\TRICENTIS\ToscaServer\Logs` 또는 `%PROGRAMDATA%\TRICENTIS\Logs` (서비스별 하위 폴더: AdministrationConsole, Gateway, File, RestApi, Notification 등) | ✅ (Tricentis KB) |
| Authentication Service 로그 | `C:\ProgramData\TRICENTIS\Logs\AuthenticationService\` | ✅ |
| Authentication 감사(audit) 로그 | `C:\ProgramData\TRICENTIS\ToscaServer\Audit\AuthenticationService` (활성화 시) | ✅ |
| Tosca Server 데이터/로그 루트 | DATADIR (기본 `C:\ProgramData\TRICENTIS\ToscaServer`) | ✅ |
| Administration Console UserData | `C:\ProgramData\TRICENTIS\ToscaServer\AdministrationConsole` | ✅ |
| Commander/클라이언트 로그 | `%APPDATA%\TRICENTIS\` 및 `%PROGRAMDATA%\TRICENTIS\` 하위 | ⚠️ 버전별 상이 |
| 설치 로그 | `%TEMP%`의 MSI 로그 (무인 설치 시 `/l*v <파일>` 지정 권장) | ⚠️ |

- ✅ ProgramData에 없으면 Tosca Server가 설치된 드라이브의 `\ProgramData\Tricentis\` 폴더 확인
- 지원 티켓용 일괄 수집: `scripts/Collect-ToscaLogs.ps1 -Days 3` → ZIP 생성. `-IncludeConfig`를 주면 `appsettings*.json`을 JSON으로 파싱해 `ConnectionStrings`·password·secret·token 등 비밀 항목을 하위까지 마스킹하고, 파싱되지 않는 설정 파일은 제외합니다. ⚠️ 외부 전송 전 ZIP 내용을 한 번 검토

## 백업 / 복구

### 백업 대상
| 대상 | 방법 | 주기 |
|------|------|------|
| 공용 저장소 DB (SQL Server/Oracle) | DB 네이티브 전체+로그 백업 (DBA) | 매일 전체 + 트랜잭션 로그 |
| Tosca Server 설정 (`appsettings.json` 전체) | `scripts/Backup-ToscaServer.ps1` | 변경 전/후 + 주간 |
| DATADIR (`C:\ProgramData\TRICENTIS\ToscaServer`) | 서비스 중지 후 파일 백업 또는 VSS 스냅샷 | 주간 |
| 사용자 저장소 `%PROGRAMDATA%\TRICENTIS\IdentityManagement\UserStore.db` | 서비스 중지 후 파일 복사 | 사용자 변경 후 + 주간 |
| HTTPS 인증서 (PFX, 개인 키 포함) | 내보내기 후 금고/키 관리 시스템 보관 | 발급·갱신 시 |
| License Server 머신 | VM 스냅샷/백업 | 변경 시 |
| Single-user 워크스페이스 | TCShell `Backup Project` 작업(`.tcb`) 또는 폴더 백업 | 사용자 정책 |

### Tosca Server 파일 백업 스크립트
```powershell
# 변경 창에서: 서비스 중지 → 설정·UserStore·DATADIR·인증서 백업 → 서비스 재시작·상태 확인
.\scripts\Backup-ToscaServer.ps1 -Destination D:\ToscaBackup -StopServices -IncludeDataDir `
  -CertificateThumbprint <TP> -PfxPassword (Read-Host -AsSecureString 'PFX 보호 비밀번호')
if ($LASTEXITCODE -ne 0) { Write-Warning '백업 실패 — ToscaServer_<시각>_FAILED\manifest.json 의 problems 확인' }
```
- 종료 코드 0=완료, 1=실패. 실패 시 폴더가 `ToscaServer_<시각>_FAILED`가 되고 `manifest.json`에 `status`/`problems`가 남으며, **이전 백업은 지우지 않습니다**(보존 기간 정리는 성공 시에만).
- `-StopServices` 중 하나라도 중지에 실패하면 그때까지 중지한 서비스를 즉시 다시 시작하고 Running 여부를 확인합니다. 재시작 실패도 백업 실패로 보고됩니다.
- 작업 스케줄러(비대화형)에서는 PFX 비밀번호 입력을 기다리지 않고 실패하므로 `-PfxPassword`를 비밀 금고·자격 증명 관리자에서 읽어 넘기거나 인증서 백업을 별도 작업으로 분리합니다.

### SQL Server 백업 예시 (DBA 협의)
```sql
BACKUP DATABASE [ToscaRepository] TO DISK = N'E:\Backup\ToscaRepository_full.bak'
WITH COMPRESSION, CHECKSUM, INIT, STATS = 10;
RESTORE VERIFYONLY FROM DISK = N'E:\Backup\ToscaRepository_full.bak' WITH CHECKSUM;
```

### TCShell로 프로젝트 백업 (✅ 작업 이름)
```text
// backup.tcs
JumpToNode "/"
task "Backup Project"
"D:\ToscaBackups"
exit
```
```bat
"%COMMANDER_HOME%\TCShell\TCShell.exe" -workspace "D:\Tosca_Workspaces\Prod\Prod.tws" -login <사용자> <비밀번호> "D:\scripts\backup.tcs"
```
⚠️ 비밀번호를 스크립트에 하드코딩하지 말고 비밀 변수에서 주입

### 복구 순서 (서버 장애)
1. 동일 버전·패치의 Tosca Server 설치 (`04-install-server.md`)
2. 서비스 중지 → 백업한 `appsettings.json`, DATADIR, `UserStore.db` 복원
3. 인증서(PFX) 가져오기 → Thumbprint가 같으면 그대로, 다르면 Service Configuration에서 재지정
4. DB 연결 확인 → 서비스 시작 → Landing Page/로그인/Update All/실행 스모크 테스트

## 사용자·권한 관리
- ✅ Tosca Server 사용자·토큰은 **Tricentis User Administration(TUA)** 에서 관리 (`https://<FQDN>/tua`)
- ✅ 기본 Admin 계정은 이메일이 없어 자기 비밀번호를 재설정할 수 없음 → 별도 관리자 계정 2개 이상 운영
- CI/Execution Client용 계정은 사람 계정과 분리된 **API Access Token(Client ID/Secret)** 사용, 만료·회수 정책 수립
- 퇴사/이동 시: TUA 계정 비활성화, 발급 토큰 회수, Multi-user 워크스페이스에서 해당 사용자가 Check-out한 객체 정리(관리자 권한으로 Revert/Check-in) ⚠️

## 패치·변경 관리
1. 패치 노트(Server/Client) 검토 → 수정 사항이 우리 환경과 관련 있는지 판단
2. 테스트 서버 적용 → 스모크 테스트
3. 변경 창 공지 → 운영 Server 적용 → 클라이언트 배포(무인 설치)
4. 적용 기록: 버전, 패치, 일시, 담당자, 롤백 계획

## 성능·용량 관리 ⚠️
- 저장소 DB: 실행 결과(ExecutionLog) 누적이 가장 큰 증가 요인 → 오래된 실행 로그 정리 정책 수립(보관 기간 합의)
- DB 인덱스 유지관리/통계 갱신을 DBA 정기 작업에 포함
- Single-user/SQLite 워크스페이스가 커지면 Multi-user(SQL Server)로 전환 검토
- 클라이언트: 백신 실시간 검사 예외(워크스페이스 폴더), 충분한 RAM(16 GB 권장)

## 모니터링 연계 (선택)
- `scripts/Get-ToscaServerHealth.ps1 -Json` 출력을 모니터링 시스템(Zabbix, PRTG, Azure Monitor 등)에서 주기 실행 → `overall`이 `FAIL`이면 알림
- Windows 이벤트 로그의 서비스 중지 이벤트(System 7034/7036) 알림

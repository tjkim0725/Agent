# 09. 저장소(Repository)·워크스페이스

## 저장소 유형
| 유형 | 저장소 | 특징 |
|------|--------|------|
| Single-user | 로컬 SQLite | 개인 학습·PoC. 다른 사용자와 공유 불가 |
| Multi-user (SQLite 공용) | 공유 폴더의 SQLite 파일 | 소규모. 네트워크 파일 잠금 문제에 취약 ⚠️ |
| Multi-user (MS SQL Server) | SQL Server DB | ✅ 운영 표준. 2014~2022, Azure SQL Database 지원(2025.1/2026.1) |
| Multi-user (Oracle) | Oracle DB | ✅ Tosca Server 2025.1 문서: Oracle 11g, 12c, 19c |

## Multi-user 동작 원리
- 워크스페이스(`.tws`)는 공용 저장소의 로컬 사본
- **Check-out**(잠금) → 수정 → **Save**(로컬 저장) → **Check-in**(공용 저장소 반영) → 다른 사용자는 **Update All**로 수신
- ✅ MCP의 `save_workspace`는 로컬(Multi-user면 로컬 저장소)까지만 저장하며 다른 사용자에게 게시하지 않음 → `check_in_all` 필요
- ✅ TCShell 작업: `Checkout`, `Checkin`, `Checkout Tree`, `Checkin Tree`, `Checkin all`, `Revert CheckOut`, `Update`, `Update all`

## 워크스페이스 생성

### GUI
Commander → New Workspace → 저장소 유형 선택(SQLite / MS SQL Server / Oracle / Tosca Server) → 연결 정보 입력 → 이름 지정

### TCShell (✅ 공식 구문)
```bat
:: Single-user SQLite
TCShell.exe -newworkspace "D:\Tosca_Workspaces\WS1" SQLITE

:: 공용 SQLite 저장소에 연결된 Multi-user
TCShell.exe -newworkspace "D:\Tosca_Workspaces\WS2" SQLITE "\\fileserver\tosca\common.db"

:: MS SQL Server (연결 문자열)
TCShell.exe -newworkspace "D:\Tosca_Workspaces\WS3" "MS SQL Server" "Server=DBSERVER;Database=ToscaRepo;Integrated Security=True;"

:: Oracle (데이터소스 / 사용자 / 비밀번호)
TCShell.exe -newworkspace "D:\Tosca_Workspaces\WS4" "Oracle" "dbserver/ORCL" "<user>" "<password>"
```
- ✅ DB 유형 이름은 New Workspace 마법사에 표시되는 이름과 같습니다 ("MS SQL Server", "Oracle", "DB2" 등)
- ⚠️ 운영에서는 SQL 인증 대신 Windows 통합 인증(`Integrated Security=True`) 권장, 비밀번호를 스크립트에 넣지 않음

## SQL Server 저장소 준비 (DBA 협업) ⚠️
```sql
CREATE DATABASE [ToscaRepository];
GO
-- 서비스 계정(또는 AD 그룹)에 권한 부여
CREATE LOGIN [CORP\svc_tosca] FROM WINDOWS;
USE [ToscaRepository];
CREATE USER [CORP\svc_tosca] FOR LOGIN [CORP\svc_tosca];
ALTER ROLE db_datareader ADD MEMBER [CORP\svc_tosca];
ALTER ROLE db_datawriter ADD MEMBER [CORP\svc_tosca];
ALTER ROLE db_ddladmin  ADD MEMBER [CORP\svc_tosca];   -- 스키마 생성/마이그레이션 시 필요
```
- ✅ 스키마 마이그레이션에는 ALTER, CREATE, DELETE 권한 필요. 마이그레이션 후에는 최소 권한으로 축소 검토
- 데이터 정렬(collation)·복구 모델(FULL)·백업 정책은 DBA 표준을 따르되 Tosca 문서의 요구사항 확인

## 스키마 마이그레이션 (업그레이드 시)
- ✅ Multi-user 환경만 필요. Single-user는 처음 열 때 자동
- ✅ 스키마 버전은 12.3 이후 동일 → 12.3 이상에서 올리는 경우 대부분 생략 가능
- ✅ **롤백 불가** → DB 백업 + 테스트 DB 리허설 필수
- ✅ 이후 워크스페이스는 처음 열 때 마이그레이션. 그 전에 **프로젝트 루트 Check-out**
- ✅ 2025.1: Administration Console의 자동 마이그레이션 기능으로 업그레이드 단순화

## 워크스페이스 잠금 문제
- ✅ `{workspace}.tws.txt` 파일이 배타 잠금. Commander GUI가 열고 있으면 TCShell/TCAPI가 "workspace locked"로 실패
- 해결: Commander 종료 후 실행, 또는 GUI가 열린 상태라면 Remote Control/Commander MCP 사용
- ⚠️ Commander가 비정상 종료돼 잠금 파일이 남았다면: 모든 Commander 프로세스가 종료됐는지 확인(`Get-Process *Tosca*`) 후 잠금 파일을 백업 이름으로 변경

## 다른 사용자가 Check-out한 객체 정리 ⚠️
- 퇴사자·장기 부재자의 Check-out 객체는 관리자 권한으로 해제(Revert CheckOut)하거나 해당 사용자로 Check-in
- 해제 시 그 사용자의 미체크인 변경은 손실되므로, 가능하면 사용자 PC 워크스페이스에서 Check-in 먼저 시도

## Subset(부분) 이관
- ✅ TCShell 작업 `Export Subset`(출력 경로) / `Import Subset`(`.tce` 경로)
- ✅ 2026.1: Subset 가져오기/내보내기 권한 제거 가능, 권한 없는 자산 포함 내보내기 차단
- 활용: 개발 → 운영 프로젝트 승격, 다른 고객사·부서로 자산 전달, Tosca Cloud 이관 전 정리

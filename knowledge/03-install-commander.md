# 03. Tosca Commander(클라이언트) 설치

## 설치 전 체크리스트
- [ ] OS: 지원되는 Windows 10/11 또는 Windows Server (버전별 시스템 요구사항 확인)
- [ ] 로컬 관리자 권한
- [ ] 하드웨어: RAM 8 GB 이상(권장 16 GB), 디스크 여유 200 GB (✅ 2025.1 기준)
- [ ] .NET 런타임: 2024.x~2025.1 → .NET 8, 2026.1 → .NET 10 (설치 프로그램이 재배포 패키지를 포함하지만, 폐쇄망·재부팅 통제가 필요하면 사전 설치)
- [ ] 라이선스 방식 결정 (Cloud / On-premise 서버 주소:7070 / Node-locked)
- [ ] Multi-user라면 저장소 DB 접속 정보 또는 Tosca Server URL
- [ ] 백신/EDR 예외: 설치 폴더, `TRICENTIS_PROJECTS` 폴더 (실행 성능·파일 잠금 문제 예방) ⚠️
- [ ] 사전 점검 스크립트: `scripts/Test-ToscaPrerequisites.ps1 -Role Commander`

## GUI 설치 절차
1. Tricentis Support Hub에서 해당 버전 설치 패키지(zip) 다운로드 → 압축 해제
2. `Tricentis Tosca <버전> LTS.exe`를 **관리자 권한**으로 실행
3. 설치 유형 선택: 전체 또는 사용자 지정(기능 선택: Commander, DEX Agent, TBox, BI/Data Testing, Vision AI Engine, Copilot 등)
4. 설치 경로(INSTALLDIR)와 프로젝트 경로(TOSCA_PROJECTS) 지정
5. 완료 후 재부팅 요구 시 재부팅
6. 라이선스 연결: 시작 메뉴 **Tosca License Configuration** → `07-license.md`
7. 첫 실행: Commander 실행 → 새 워크스페이스 생성 또는 기존 워크스페이스 열기

## 무인(silent) 설치 — 공식 구문
- ✅ 구문 (2026.1 LTS 문서):
```bat
"Tricentis Tosca 2026.1.0 LTS.exe" /s <arguments> /qn
```
- ✅ `/s` = silent 모드, `/qn` = Windows Installer UI 숨김. 기본값을 쓸 인자는 생략 가능
- ✅ 주요 인자

| 인자 | 의미 |
|------|------|
| `INSTALLDIR="<경로>"` | 설치 폴더 |
| `TOSCA_PROJECTS="<경로>"` | 프로젝트/워크스페이스 기본 폴더 |
| `DIAGNOSTICS=0/1` | Tosca Diagnostics 사용 여부 |
| `ADDLOCAL=<기능,기능>` | 설치할 선택 기능. **ADDLOCAL 자체를 생략하면 모든 기능 설치**, `ADDLOCAL=` 뒤에 아무 기능도 없으면 선택 기능을 **하나도 설치하지 않음** |
| `EXAMPLE_WORKSPACES=1` | 예제 워크스페이스 설치 (16.0 문서) |
| `FIREFOX_INSTALL=1 CHROME_INSTALL=1` | 브라우저 확장 설치 (16.0 문서) |
| `MOBILE_TESTING=1` | 모바일 테스트 구성요소 (16.0 문서) |

- ✅ ADDLOCAL 기능 이름 (2026.1): `ToscaCommander`, `DexAgent`, `TricentisTBox`, `ToscaBIDataTesting`, `Tosca_VisionAIEngine`, `ToscaCopilot`

### 예시
```bat
:: 1) 표준 클라이언트 (Commander + TBox), 경로 지정
"Tricentis Tosca 2026.1.0 LTS.exe" /s INSTALLDIR="D:\Tricentis\Tosca" TOSCA_PROJECTS="D:\Tosca_Projects" ADDLOCAL=ToscaCommander,TricentisTBox DIAGNOSTICS=0 /qn

:: 2) 실행 전용 머신 (DEX Agent + TBox)
"Tricentis Tosca 2026.1.0 LTS.exe" /s ADDLOCAL=TricentisTBox,DexAgent /qn

:: 3) 모든 기능 (ADDLOCAL 생략)
"Tricentis Tosca 2026.1.0 LTS.exe" /s /qn
```

### PowerShell로 실행하고 종료 코드 확인 (✅ 공식 권장 방식)
```powershell
$process = Start-Process -FilePath ".\Tricentis Tosca 2026.1.0 LTS.exe" `
  -ArgumentList '/s ADDLOCAL=ToscaCommander,TricentisTBox /qn' -Wait -PassThru
$process.ExitCode   # 0 = 성공, 3010 = 성공(재부팅 필요) — 그 외는 로그 확인
```
- 래퍼 스크립트: `scripts/Install-ToscaCommander.ps1` (사전 점검 + 종료 코드 해석 + 로그 보관)
- ⚠️ 종료 코드 0/3010/1603/1618 해석은 Windows Installer 표준 코드를 따릅니다 (1603 = 치명적 오류 → 로그, 1618 = 다른 설치 진행 중).

## 대량 배포 (SCCM/Intune/GPO)
- ⚠️ 무인 설치 명령을 그대로 배포 도구의 설치 명령으로 사용, 감지 규칙은 설치 폴더의 실행 파일 버전 또는 제거 레지스트리 항목(`HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall`의 DisplayName/DisplayVersion) 사용
- ⚠️ 라이선스 연결까지 자동화: 설치 후 `ToscaLicenseConfiguration.exe connect-on-premise -a <서버> -o 7070` (`07-license.md`)
- ⚠️ 버전 혼재 금지: 같은 프로젝트를 쓰는 모든 클라이언트와 Tosca Server의 버전을 일치시킵니다.

## 설치 확인
```powershell
# 설치 버전 확인 (제거 레지스트리 기준)
Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
  Where-Object DisplayName -match 'Tosca|Tricentis' | Select-Object DisplayName, DisplayVersion, InstallLocation

# 환경 변수 확인
[Environment]::GetEnvironmentVariable('COMMANDER_HOME','Machine')
[Environment]::GetEnvironmentVariable('TRICENTIS_PROJECTS','Machine')
[Environment]::GetEnvironmentVariable('TRICENTIS_LICENSING_HOME','Machine')
```

## 패치 적용
- ⚠️ 패치는 같은 버전 위에 설치하는 전체/증분 설치 패키지로 제공됩니다. 패치 노트(Tosca client patch notes)에서 수정 사항과 알려진 문제를 확인한 뒤 적용
- 클라이언트와 Server 패치 수준을 맞춥니다 (Server patch notes 별도)
- 2026.1에서 MCP를 쓰려면 Patch 1 이상 (✅)

## 제거
- 제어판(프로그램 및 기능) 또는 `winget uninstall`/배포 도구 사용
- ⚠️ 제거 전 라이선스 반환: `ToscaLicenseConfiguration.exe return-all-licenses` (✅ 명령 존재)
- 워크스페이스 폴더(`TRICENTIS_PROJECTS`)는 제거되지 않으므로 필요 시 백업 후 수동 정리

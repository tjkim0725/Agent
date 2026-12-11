# 07. 라이선스

## 라이선스 유형
| 유형 | 동작 | 적합한 환경 |
|------|------|-------------|
| **Cloud 라이선스** | ✅ Tricentis가 호스팅하는 클라우드 라이선스 서버에서 대여. 로컬 설치 불필요. Support Hub 계정으로 로그인 후 서버 선택 | 인터넷 연결 가능한 조직 |
| **On-premise (Concurrent/Floating)** | ✅ 사내 Tricentis License Server(기본 7070)에 라이선스 풀을 두고, 컴포넌트 실행 시 대여 → 종료 시 반환 | 클라우드 연결이 차단된 조직, 대규모 공유 |
| **Node-locked** | ✅ 특정 머신에 고정. 오프라인 머신은 인터넷 가능한 다른 머신으로 Support Hub에 요청/응답 파일을 업로드·다운로드해 활성화 | 폐쇄망 단일 머신, 실행 전용 머신 |

- ✅ Cloud·On-premise 라이선스는 **기본 1일 단위로 발급**됩니다 → 테스트 사이클 종료 시 `return-all-licenses`로 반환 권장
- ✅ 비활성화(반환)한 라이선스는 Tosca에서는 즉시 해제되지만 **Support Hub 반영은 최대 3시간** 걸릴 수 있음

## Tricentis License Server 설치 (On-premise)
1. ✅ 시스템 요구사항 확인 (License Server 7.0 문서의 "System Requirements for the Tricentis License Server")
2. Support Hub에서 License Server 설치 파일과 **Activation ID** 확보
3. 설치 마법사 실행 → ✅ **Online / Offline 모드 선택**, ✅ **포트 지정(기본 7070)**
4. 활성화
   - Online: Activation ID 입력 → 바로 활성화
   - ✅ Offline: **요청 파일(request file) 생성** → 인터넷 가능한 PC에서 Support Hub에 업로드 → **응답 파일(response file)** 다운로드 → 라이선스 서버에서 응답 파일로 활성화.
     활성화 작업을 하는 머신에서 License Server에 접근 가능해야 함
5. 방화벽 7070 인바운드 허용 (`06-ports-firewall.md`)
6. 서비스 상태 확인: `scripts/Test-ToscaLicense.ps1 -LicenseServer <host> -Port 7070`

## 클라이언트(Commander/DEX Agent/Server) 연결

### GUI
- ✅ 시작 메뉴 **Tosca License Configuration** 또는 Commander의 **Project → License**
- On-premise: 서버 주소와 포트(기본 7070) 입력
- Cloud: **Cloud** 선택 → Support Hub 자격 증명으로 로그인 → 드롭다운에서 서버 선택
- ✅ **Tosca License Administration**(Tosca Server의 웹 앱)에서 라이선스 사용 현황 모니터링. 서버는 여러 개 추가할 수 있지만 동시에 하나에만 연결

### 명령줄 (무인 배포·CI 에이전트) ✅
- 실행 파일: `ToscaLicenseConfiguration.exe` (기본 위치 `%TRICENTIS_LICENSING_HOME%`)

| 동사(verb) | 용도 |
|------------|------|
| `connect-on-premise` | On-premise Tricentis License Server 연결 (`-a <주소> -o <포트>`) |
| `connect-cloud` | Cloud 라이선스 서버 연결 (`-u <사용자> -p <비밀번호> -i <서버ID>`) |
| `return-all-licenses` | 이 머신의 모든 라이선스 반환 |
| `<verb> --help` | 옵션 도움말 |

```powershell
cd $env:TRICENTIS_LICENSING_HOME

# On-premise 서버 연결
.\ToscaLicenseConfiguration.exe connect-on-premise -a licsrv.corp.local -o 7070

# Cloud 연결 — 비밀번호를 명령줄에 직접 쓰지 말고 보안 저장소/CI 비밀 변수에서 주입
$cred = Get-Credential   # 또는 CI 비밀 변수
.\ToscaLicenseConfiguration.exe connect-cloud -u $cred.UserName -p $cred.GetNetworkCredential().Password -i <ServerID>

# 테스트 사이클 종료 후 반환
.\ToscaLicenseConfiguration.exe return-all-licenses
```
- ⚠️ 명령줄 비밀번호는 프로세스 목록·셸 기록에 남을 수 있음 → 대화형 GUI 또는 비밀 변수 주입 사용, 실행 후 기록 삭제

## 라이선스 운영 체크리스트
- [ ] 라이선스 사용 현황 주간 점검 (Tosca License Administration) — 피크 시간 대여 실패 여부
- [ ] 실행 전용 머신(DEX Agent)은 실행 종료 후 반환 정책 적용 (CI 파이프라인 마지막 단계에 `return-all-licenses`)
- [ ] License Server 서비스 자동 시작, 머신 백업/스냅샷 (재설치 시 재활성화 필요할 수 있음 ⚠️)
- [ ] License Server 머신 교체(rehost) 전: 기존 서버 라이선스 비활성화/반환 → Support Hub에서 확인(최대 3시간) → 새 서버 활성화
- [ ] Tosca 업그레이드 전: License Server 버전 호환성 확인 (License Server 릴리스 노트) ⚠️

## 라이선스 장애 빠른 진단
| 증상 | 우선 확인 |
|------|-----------|
| "No valid license" / 라이선스 없음 | License Configuration에서 연결 대상(Cloud/On-prem)·서버 주소·포트 재확인, 라이선스 풀 소진 여부(License Administration) |
| On-premise 연결 실패 | `Test-NetConnection <licsrv> -Port 7070`, License Server 서비스 상태, 방화벽, 사내 프록시 예외 |
| Cloud 연결 실패 | 프록시/SSL 검사 장비가 Tricentis 클라우드 연결을 차단하는지, Support Hub 계정 권한 |
| 반환했는데 다른 머신에서 못 씀 | Support Hub 반영 지연(최대 3시간) ✅ |
| 실행 머신이 라이선스를 계속 점유 | 1일 대여 기본값 ✅ → `return-all-licenses` 자동화 |

상세 장애 사례: `14-troubleshooting.md`의 `LIC-*` 항목

# Tosca Expert 지식베이스 (Knowledge Base)

이 폴더는 Tosca Expert Agent가 답변 근거로 사용하는 문서 모음입니다.
`mcp-server`의 `search` / `fetch` 도구가 이 폴더의 Markdown을 **제목(##, ###) 단위로 색인**합니다.

## 근거 등급 범례

| 표시 | 의미 |
|------|------|
| ✅ | Tricentis 공식 문서 또는 Tricentis 공식 GitHub에서 확인된 사실 (출처: `15-sources.md`) |
| ⚠️ | 버전·패치·환경에 따라 다르거나 현장 관례 기반 — **적용 전 해당 버전 문서/실제 화면에서 확인** |

## 문서 목록

| 파일 | 내용 |
|------|------|
| [01-architecture.md](01-architecture.md) | 제품 구성요소와 아키텍처 |
| [02-versions.md](02-versions.md) | 버전 체계, 버전별 요구사항, 주요 변경, 업그레이드 경로 |
| [03-install-commander.md](03-install-commander.md) | Tosca Commander(클라이언트) 설치 — GUI / 무인 설치 |
| [04-install-server.md](04-install-server.md) | Tosca Server 설치 — 사전요구사항 / GUI / 무인 설치 |
| [05-server-http-https.md](05-server-http-https.md) | HTTP·HTTPS 구축, 인증서 준비·교체 |
| [06-ports-firewall.md](06-ports-firewall.md) | 포트 표와 방화벽 규칙 |
| [07-license.md](07-license.md) | 라이선스 유형, License Server, 적용·반환·모니터링 |
| [08-operations.md](08-operations.md) | 운영관리: 점검, 로그, 백업/복구, 사용자, 패치 |
| [09-repository-workspace.md](09-repository-workspace.md) | 저장소(DB)·워크스페이스·스키마 마이그레이션 |
| [10-dex-ci-cd.md](10-dex-ci-cd.md) | 분산 실행(DEX), Execution Client/API, CI/CD |
| [11-mcp-ai-integration.md](11-mcp-ai-integration.md) | Tosca MCP를 VS Code·Claude·GPT에 연결 |
| [12-automation-cli.md](12-automation-cli.md) | TCShell, TCAPI, Remote Control |
| [13-test-design-automation.md](13-test-design-automation.md) | 테스트 설계·자동화 모범사례 |
| [14-troubleshooting.md](14-troubleshooting.md) | 증상별 장애 해결 |
| [15-sources.md](15-sources.md) | 출처 |

## 문서 작성 규칙 (지식 추가 시)
1. 한 섹션(`##`/`###`)은 한 주제만 다룹니다 — 검색 단위가 섹션이기 때문입니다.
2. 버전 의존 정보에는 적용 버전을 적습니다. 예: `(2025.1 LTS 기준)`
3. 사실마다 ✅/⚠️ 등급을 붙이고, ✅는 `15-sources.md`에 출처를 추가합니다.
4. 비밀번호·토큰·라이선스 키 같은 비밀정보는 절대 기록하지 않습니다.
5. 트러블슈팅 항목은 `14-troubleshooting.md`의 `### [ID] 증상` 형식을 따릅니다 (`diagnose` 도구가 파싱).

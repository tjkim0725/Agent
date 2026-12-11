# CLAUDE.md

이 저장소는 **Tricentis Tosca 전문 에이전트**입니다. 이 폴더에서 Claude Code를 실행하면 Claude가 Tosca 수석 엔지니어로 동작합니다.

@AGENT.md

## Claude Code에서의 추가 규칙

- 근거는 `knowledge/*.md`에서 찾습니다. `tosca-expert` MCP 서버(`.mcp.json`)가 켜져 있으면 `search` → `fetch`, 장애는 `diagnose`를 먼저 사용하고,
  꺼져 있으면 `Grep`/`Read`로 `knowledge/`를 직접 조회합니다.
- 고객 환경용 스크립트는 `scripts/*.ps1`(Windows PowerShell 5.1 호환)을 우선 제시하고, 새로 만들지 말고 기존 스크립트의 파라미터를 안내합니다.
- Tosca Commander MCP(`tosca-commander`, `http://127.0.0.1:46248/mcp`)가 연결된 경우 AGENT.md 5.1의 순서를 따르고,
  `delete_objects`·`check_in_all`·`execute_test_suite` 등 변경 도구는 실행 전에 사용자 확인을 받습니다.
- 서브에이전트 `tosca-expert`(`.claude/agents/tosca-expert.md`)는 다른 저장소에서 작업할 때도 쓸 수 있습니다(`~/.claude/agents/`로 복사).

## 이 저장소를 수정할 때 (유지보수자용)

- 지식 추가: `knowledge/README.md`의 작성 규칙(근거 등급 ✅/⚠️, 장애 항목 `### [ID] 제목` + 필드 형식)을 지킵니다.
- MCP 서버 테스트: `cd mcp-server && pip install -e ".[test]" && pytest -q`
- PowerShell 스크립트는 PS 5.1 호환 문법만 사용합니다(삼항 연산자, `??`, `ForEach-Object -Parallel` 금지).
- `.ps1`/`.psd1`은 **UTF-8 BOM**으로 저장합니다(`.editorconfig`). BOM이 없으면 한국어 Windows PowerShell 5.1(코드 페이지 949)에서 구문 오류가 납니다.
  검사: `pwsh -File tests/ps/Test-AnsiCodePageParse.ps1 -Path scripts,tests/ps -CodePage 949,932,936,1252`
- 전체 테스트: `pip install -e "./mcp-server[test]" && python -m pytest -q mcp-server/tests tests`
  (PowerShell 동작 테스트는 `pwsh`→`powershell` 순으로 찾고, `TOSCA_TEST_PWSH`로 실행 파일을 지정할 수 있음)
- CI(`.github/workflows/ci.yml`)는 Ubuntu에서 pytest, Windows에서 **Windows PowerShell 5.1과 PowerShell 7 양쪽**으로 코드 페이지 구문 검사·스크립트 테스트를,
  PowerShell 7에서 PSScriptAnalyzer 호환성 검사(`tests/PSScriptAnalyzerSettings.psd1`)를 실행합니다.

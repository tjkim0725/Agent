"""Symptom-based troubleshooting over knowledge/14-troubleshooting.md."""

from __future__ import annotations

import re
from dataclasses import dataclass, field

from .kb import KnowledgeBase

TROUBLE_DOC = "14-troubleshooting"
_ENTRY_TITLE = re.compile(r"^\[(?P<id>[A-Z]+-\d+)\]\s*(?P<title>.+)$")
_FIELD = re.compile(r"^- \*\*(?P<name>[^*]+)\*\*:\s*(?P<value>.*)$")

FIELD_KEYS = {
    "키워드": "keywords",
    "증상": "symptom",
    "원인": "cause",
    "확인": "check",
    "조치": "fix",
    "근거": "evidence",
}

FIRST_RESPONSE = [
    "버전·패치·배포 형태(On-prem/Cloud)·HTTP/HTTPS·라이선스 유형을 먼저 확인",
    "scripts/Get-ToscaServerHealth.ps1 로 서비스·Gateway·인증서·디스크·로그를 1차 점검",
    "변경 직전 작업(업그레이드, 인증서 갱신, Windows 업데이트, 방화벽 변경) 확인",
    "지원 티켓이 필요하면 scripts/Collect-ToscaLogs.ps1 로 로그 ZIP 생성",
]


@dataclass
class Entry:
    id: str
    title: str
    section_id: str
    fields: dict[str, str] = field(default_factory=dict)

    @property
    def keywords(self) -> list[str]:
        return [k.strip().lower() for k in self.fields.get("keywords", "").split(",") if k.strip()]

    def to_dict(self, score: float | None = None) -> dict:
        d = {"id": self.id, "title": self.title, "section_id": self.section_id, **self.fields}
        if score is not None:
            d["score"] = round(score, 3)
        return d


def parse_entries(kb: KnowledgeBase) -> dict[str, Entry]:
    entries: dict[str, Entry] = {}
    doc = kb.documents.get(TROUBLE_DOC)
    if not doc:
        return entries
    for sec in doc.sections:
        m = _ENTRY_TITLE.match(sec.title)
        if not m:
            continue
        entry = Entry(id=m.group("id"), title=m.group("title").strip(), section_id=sec.id)
        for line in sec.text.splitlines():
            fm = _FIELD.match(line.strip())
            if fm and fm.group("name").strip() in FIELD_KEYS:
                entry.fields[FIELD_KEYS[fm.group("name").strip()]] = fm.group("value").strip()
        entries[entry.id] = entry
    return entries


def diagnose(kb: KnowledgeBase, symptom: str, top_k: int = 3) -> dict:
    entries = parse_entries(kb)
    by_section = {e.section_id: e for e in entries.values()}
    scored: dict[str, float] = {}

    # Direct ID lookup, e.g. "LIC-02"
    for m in re.finditer(r"\b([A-Z]{2,4}-\d{2})\b", symptom.upper()):
        if m.group(1) in entries:
            scored[m.group(1)] = 100.0

    for sec, score in kb.search(symptom, top_k=15, doc=TROUBLE_DOC):
        e = by_section.get(sec.id)
        if e:
            scored[e.id] = max(scored.get(e.id, 0.0), score)

    low = symptom.lower()
    for e in entries.values():
        hits = sum(1 for k in e.keywords if k and k in low)
        if hits:
            scored[e.id] = scored.get(e.id, 0.0) + 2.5 * hits

    ranked = sorted(scored.items(), key=lambda kv: kv[1], reverse=True)[:top_k]
    matches = [entries[i].to_dict(s) for i, s in ranked]
    return {
        "symptom": symptom,
        "matches": matches,
        "first_response": FIRST_RESPONSE,
        "note": (
            "일치 항목이 없으면 search 도구로 관련 문서를 찾고, 버전·로그를 확인한 뒤 Tricentis Support Hub 티켓을 고려하세요."
            if not matches
            else "가장 위 항목부터 '확인' 단계를 실행해 원인을 좁히세요. 근거가 ⚠️인 항목은 현장 확인이 필요합니다."
        ),
    }

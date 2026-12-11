"""Knowledge base loading and search for the Tosca Expert agent.

Markdown files in the ``knowledge/`` folder are split into sections at ``##``/``###``
headings. Each section is indexed with BM25 over a tokenizer that handles both
English/identifier tokens (``appsettings.json``, ``2026.1``, ``46248``) and Korean
(Hangul runs are indexed as whole words plus character bigrams, so partial Korean
words still match).
"""

from __future__ import annotations

import math
import os
import re
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

_HEADING = re.compile(r"^(#{1,3})\s+(.*\S)\s*$")
_ASCII_TOKEN = re.compile(r"[a-z0-9][a-z0-9_.\-/:]*[a-z0-9]|[a-z0-9]")
_HANGUL_RUN = re.compile(r"[가-힣]+")

# Very common words that carry no meaning for retrieval.
_STOPWORDS = {
    "the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "is", "are", "be", "with",
    "how", "what", "do", "i", "my", "it", "this", "that", "can",
    "및", "또는", "등", "수", "있음", "있습니다", "합니다", "하는", "방법", "어떻게", "알려줘", "해줘",
}


def tokenize(text: str) -> list[str]:
    """Tokenize mixed Korean/English technical text."""
    lowered = text.lower()
    tokens: list[str] = []
    for tok in _ASCII_TOKEN.findall(lowered):
        tok = tok.strip(".-/:")
        if not tok or tok in _STOPWORDS:
            continue
        tokens.append(tok)
        # Also index the parts of compound tokens: "appsettings.json" -> "appsettings", "json"
        parts = [p for p in re.split(r"[._\-/:]", tok) if p and p != tok]
        if len(parts) > 1:
            tokens.extend(p for p in parts if p not in _STOPWORDS)
    for run in _HANGUL_RUN.findall(lowered):
        if run in _STOPWORDS:
            continue
        tokens.append(run)
        if len(run) > 2:
            tokens.extend(run[i : i + 2] for i in range(len(run) - 1))
    return tokens


@dataclass
class Section:
    id: str
    doc: str
    title: str
    heading_path: str
    text: str
    tokens: Counter = field(repr=False, default_factory=Counter)
    length: int = 0


@dataclass
class Document:
    stem: str
    path: Path
    title: str
    text: str
    sections: list[Section]


def default_kb_dir() -> Path:
    """Locate the knowledge folder: env var, bundled copy, then the repository checkout."""
    env = os.environ.get("TOSCA_KB_DIR")
    if env:
        return Path(env).expanduser().resolve()
    here = Path(__file__).resolve().parent
    bundled = here / "knowledge"
    if bundled.is_dir():
        return bundled
    for parent in here.parents:
        candidate = parent / "knowledge"
        if candidate.is_dir() and any(candidate.glob("*.md")):
            return candidate
    raise FileNotFoundError(
        "knowledge 폴더를 찾을 수 없습니다. 환경 변수 TOSCA_KB_DIR 로 경로를 지정하세요."
    )


class KnowledgeBase:
    def __init__(self, kb_dir: Path | None = None, base_url: str | None = None):
        self.kb_dir = Path(kb_dir) if kb_dir else default_kb_dir()
        self.base_url = (base_url if base_url is not None else os.environ.get("TOSCA_KB_BASE_URL", "")).rstrip("/")
        self.documents: dict[str, Document] = {}
        self.sections: dict[str, Section] = {}
        self._df: Counter = Counter()
        self._avg_len = 1.0
        self._load()

    # ── loading ────────────────────────────────────────────────────────────────────────
    def _load(self) -> None:
        files = sorted(p for p in self.kb_dir.glob("*.md") if p.name.lower() not in {"readme.md", "agent.md"})
        if not files:
            raise FileNotFoundError(f"{self.kb_dir} 에 Markdown 문서가 없습니다.")
        for path in files:
            text = path.read_text(encoding="utf-8")
            doc = self._split(path, text)
            self.documents[doc.stem] = doc
            for sec in doc.sections:
                self.sections[sec.id] = sec
        total = 0
        for sec in self.sections.values():
            self._df.update(set(sec.tokens))
            total += sec.length
        self._avg_len = total / max(len(self.sections), 1)

    def _split(self, path: Path, text: str) -> Document:
        stem = path.stem
        lines = text.splitlines()
        doc_title = stem
        sections: list[Section] = []
        current_title = ""
        h2 = ""
        buf: list[str] = []
        in_code = False

        def flush() -> None:
            body = "\n".join(buf).strip()
            if not body:  # heading-only category headers carry no content of their own
                return
            idx = len(sections)
            heading_path = " > ".join(x for x in (doc_title, h2 if h2 != current_title else "", current_title) if x)
            sec = Section(
                id=f"{stem}:{idx}",
                doc=stem,
                title=current_title or doc_title,
                heading_path=heading_path,
                text=(f"## {current_title}\n\n{body}" if current_title else body).strip(),
            )
            weighted = tokenize(sec.title) * 3 + tokenize(doc_title) + tokenize(body)
            sec.tokens = Counter(weighted)
            sec.length = len(weighted)
            sections.append(sec)

        for line in lines:
            if line.strip().startswith("```"):
                in_code = not in_code
            m = None if in_code else _HEADING.match(line)
            if m and len(m.group(1)) == 1:
                doc_title = m.group(2)
                continue
            if m:
                flush()
                buf = []
                current_title = m.group(2)
                if len(m.group(1)) == 2:
                    h2 = current_title
                continue
            buf.append(line)
        flush()
        return Document(stem=stem, path=path, title=doc_title, text=text, sections=sections)

    # ── search ─────────────────────────────────────────────────────────────────────────
    def search(self, query: str, top_k: int = 8, doc: str | None = None) -> list[tuple[Section, float]]:
        q_tokens = tokenize(query)
        if not q_tokens:
            return []
        n = len(self.sections)
        k1, b = 1.5, 0.75
        scores: list[tuple[Section, float]] = []
        q_counts = Counter(q_tokens)
        for sec in self.sections.values():
            if doc and sec.doc != doc:
                continue
            score = 0.0
            for term, qf in q_counts.items():
                tf = sec.tokens.get(term, 0)
                if not tf:
                    continue
                df = self._df.get(term, 0)
                idf = math.log(1 + (n - df + 0.5) / (df + 0.5))
                score += qf * idf * (tf * (k1 + 1)) / (tf + k1 * (1 - b + b * sec.length / self._avg_len))
            if score > 0:
                # Small boost when the literal query (or a long query word) appears verbatim.
                low = sec.text.lower()
                if query.lower() in low:
                    score *= 1.3
                scores.append((sec, score))
        scores.sort(key=lambda x: x[1], reverse=True)
        return scores[:top_k]

    # ── helpers ────────────────────────────────────────────────────────────────────────
    def url_for(self, section_or_doc: str) -> str:
        stem = section_or_doc.split(":", 1)[0]
        if self.base_url:
            return f"{self.base_url}/{stem}.md"
        return f"kb://knowledge/{stem}.md"

    def get(self, item_id: str) -> dict | None:
        """Return a section (``stem:n``) or a whole document (``stem`` or ``stem.md``)."""
        item_id = item_id.strip()
        if item_id in self.sections:
            sec = self.sections[item_id]
            return {
                "id": sec.id,
                "title": f"{self.documents[sec.doc].title} — {sec.title}",
                "text": sec.text,
                "url": self.url_for(sec.id),
                "metadata": {"document": sec.doc, "heading_path": sec.heading_path},
            }
        stem = item_id[:-3] if item_id.endswith(".md") else item_id
        if stem in self.documents:
            d = self.documents[stem]
            return {
                "id": d.stem,
                "title": d.title,
                "text": d.text,
                "url": self.url_for(d.stem),
                "metadata": {"document": d.stem, "sections": [s.id for s in d.sections]},
            }
        return None

    def topics(self) -> list[dict]:
        return [
            {
                "id": d.stem,
                "title": d.title,
                "sections": [{"id": s.id, "title": s.title} for s in d.sections if s.title != d.title],
            }
            for d in self.documents.values()
        ]


def snippet(text: str, query: str, width: int = 280) -> str:
    """Return a short excerpt around the first query token found in text."""
    flat = re.sub(r"\s+", " ", text)
    low = flat.lower()
    pos = -1
    for tok in sorted(set(tokenize(query)), key=len, reverse=True):
        pos = low.find(tok)
        if pos >= 0:
            break
    if pos < 0:
        return flat[:width]
    start = max(0, pos - width // 3)
    excerpt = flat[start : start + width]
    return ("…" if start > 0 else "") + excerpt + ("…" if start + width < len(flat) else "")

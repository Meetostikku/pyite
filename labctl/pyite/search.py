"""Full-text search over the workbooks, the glossary and the lab summaries (Gitea #1486).

The browser searches with MiniSearch (MIT, labctl/ui/vendor/minisearch-*). This module builds its index
in Python, in MiniSearch's own serialized form (`MiniSearch.toJSON()`, serializationVersion 2), so the
browser loads it with `MiniSearch.loadJS()` and tokenizes nothing itself: the index costs one download
and the term maps, never the 14 MB of workbook text.

What is a search hit (a "document"):

- a workbook Part: each `##` section of a README (the text before the first one is Part 0, under the
  lab's title). Its heading and its prose; fenced blocks (code, show cards, quizzes, figures) are left
  out, inline code is kept, so `show ip ospf neighbor` is found;
- a glossary term: its letters, expansion, explanation and example, every meaning and sense;
- a lab: its title, summary and objectives.

The index is never committed: `labctl ui` builds it at start into .run/search/ and rebuilds it when a
workbook, the glossary or a lab.yaml changes (see `ensure`). Nothing here needs the VM or the network,
and the core only gives the list of labs, so the website (pyite-site, which reads a checkout) can call
`documents()` and `build()` with its own list, or run `python -m pyite.search --out FILE`.

The browser must split a query the way `tokens()` splits text and drop what `dropped()` drops: the index
file carries the pattern and the stop words (`meta`), and labctl/ui/search-worker.js reads them there.
"""
from __future__ import annotations

import gzip
import hashlib
import json
import re
import threading
import unicodedata
from pathlib import Path

from .vblocks import readme_path_of, workbook_of

FORMAT = 1   # this file's own layout (meta + index); bump when tokens() or the fields change
# A term: letters and digits, with dots inside kept (10.0.0.1, 802.1q, v2.0); anything else splits.
TOKEN = r"[a-z0-9]+(?:\.[a-z0-9]+)*"
_TOKEN = re.compile(TOKEN)
# Words in nearly every Part: indexed, they would cost a posting per Part and rank nothing.
STOP = sorted(set("""
a about after again all also am an and any are as at be because been before being between both but by
can could did do does doing done down during each else even every few for from further had has have
having he her here hers him his how i if in into is it its itself just let me more most my no nor not
now of off on once one only or other our ours out over own same she should so some such than that the
their theirs them then there these they this those through to too under until up upon us very was we
were what when where which while who whom why will with would you your yours
""".split()))
_STOP = frozenset(STOP)


def dropped(w: str) -> bool:
    """A token that isn't indexed: a stop word, or one letter ("s" of "it's"); a digit alone is kept."""
    return w in _STOP or (len(w) == 1 and not w.isdigit())


FIELDS = ["title", "body", "lab"]          # searched, in this order (MiniSearch fieldIds)
STORE = ["k", "l", "h", "n", "x"]          # kept per hit: kind, lab id, heading, Part number, expansion
BOOST = {"title": 3, "lab": 1.5, "body": 1}

_FENCE = re.compile(r"^\s*(`{3,}|~{3,})")
_H2 = re.compile(r"^##\s+(.+?)\s*#*\s*$")
_COMMENT = re.compile(r"<!--.*?-->", re.S)
_TAG = re.compile(r"</?[A-Za-z][^>]*>")
_LINK = re.compile(r"!?\[([^\]]*)\]\([^)]*\)")
_EMPH = re.compile(r"[*`]+")                                   # bold, italic, inline code: just the text
_RULE = re.compile(r"^\s*\|?\s*:?-{3,}.*$|^\s*(?:[*_-]\s*){3,}$", re.M)   # table rules, horizontal rules
_LEAD = re.compile(r"^\s*(?:>\s*)+|^\s*#{1,6}\s+", re.M)          # quote marks, headings


def tokens(text: str) -> list[str]:
    """The terms of a text, in order, as the index and the browser's query both split them."""
    t = unicodedata.normalize("NFKD", text.lower())
    return _TOKEN.findall("".join(c for c in t if not unicodedata.combining(c)))


def terms(text: str) -> list[str]:
    """tokens() without the stop words: what is indexed."""
    return [w for w in tokens(text) if not dropped(w)]


def plain(md: str) -> str:
    """Markdown prose as plain text: no comments, tags, link targets or emphasis marks."""
    md = _LINK.sub(r"\1", _TAG.sub(" ", _COMMENT.sub(" ", md)))
    md = _EMPH.sub("", _LEAD.sub("", _RULE.sub(" ", md))).replace("|", " ")
    return re.sub(r"\s+", " ", md).strip()


def parts(readme: str) -> list[tuple[str, str]]:
    """A workbook as [(heading, prose)]: one per `##` section, the text before the first one as the
    first (heading ""). Fenced blocks are dropped; a `##` inside one isn't a heading."""
    out, head, buf, fence = [], "", [], None
    for line in _COMMENT.sub("", readme).splitlines():
        m = _FENCE.match(line)
        if m:
            mark = m.group(1)
            if fence is None:
                fence = mark
            elif mark[0] == fence[0] and len(mark) >= len(fence):
                fence = None
            continue
        if fence is not None:
            continue
        h = _H2.match(line)
        if h:
            out.append((head, plain("\n".join(buf))))
            head, buf = plain(h.group(1)), []
        elif not line.startswith("# "):
            buf.append(line)
    out.append((head, plain("\n".join(buf))))
    return out


def snippet(text: str, query: str, width: int = 180) -> str:
    """About `width` characters of `text` around the first word of `query` it contains (start, if none)."""
    words = [w for w in tokens(query) if not dropped(w)] or tokens(query)
    low, at = text.lower(), -1
    for w in sorted(words, key=len, reverse=True):
        m = re.search(r"(?<![a-z0-9])" + re.escape(w), low)
        if m and (at < 0 or m.start() < at):
            at = m.start()
    if at < 0 or len(text) <= width:
        return text[:width] + ("…" if len(text) > width else "")
    start = max(0, at - width // 3)
    start = text.rfind(" ", 0, start) + 1 if start else 0
    end = text.find(" ", start + width)
    end = len(text) if end < 0 else end
    return ("…" if start else "") + text[start:end] + ("…" if end < len(text) else "")


def gloss_text(e) -> tuple[str, str]:
    """(expansion, everything else) of a glossary entry, its meanings and senses included."""
    if not isinstance(e, dict):
        return str(e or ""), ""
    exps, rest = [], []
    for x in [e, *(e.get("meanings") or []), *(e.get("senses") or {}).values()]:
        if not isinstance(x, dict):
            continue
        if x.get("expansion"):
            exps.append(str(x["expansion"]))
        rest += [str(x[k]) for k in ("short", "explain", "example") if x.get(k)]
    return " · ".join(dict.fromkeys(exps)), " ".join(rest)


def documents(labs: list[dict], glossary: dict) -> list[dict]:
    """Every search hit. `labs`: [{id, title, readme (text), summary?, objectives?, module_title?}], in
    course order; `glossary`: glossary.yaml as loaded."""
    docs = []
    for lab in labs:
        lid, title, mod = lab["id"], lab.get("title") or lab["id"], lab.get("module_title") or ""
        about = " ".join([lab.get("summary") or "", *map(str, lab.get("objectives") or [])])
        docs.append({"id": f"l:{lid}", "title": title, "body": plain(about), "lab": mod,
                     "k": "lab", "lab_id": lid, "h": title})
        for n, (head, prose) in enumerate(parts(lab.get("readme") or "")):
            if not prose and not head:
                continue
            docs.append({"id": f"p:{lid}:{n}", "title": head or title, "body": prose, "lab": title,
                         "k": "part", "lab_id": lid, "h": head or title, "n": n})
    for term, e in glossary.items():
        exp, rest = gloss_text(e)
        lab = e.get("lab") if isinstance(e, dict) else None
        docs.append({"id": f"g:{term}", "title": f"{term} {exp}", "body": rest, "lab": "",
                     "k": "gloss", "lab_id": lab, "h": str(term), "x": exp})
    return docs


def build(docs: list[dict]) -> dict:
    """The index file: {format, meta, index}, `index` in MiniSearch's serialized form, loaded with
    MiniSearch.loadJS(index, {fields: meta.fields, storeFields: meta.store, ...})."""
    field_ids = {f: i for i, f in enumerate(FIELDS)}
    postings: dict[str, dict[int, dict[int, int]]] = {}
    ids, lengths, stored = {}, {}, {}
    totals = [0] * len(FIELDS)
    for short, d in enumerate(docs):
        ids[short] = d["id"]
        keep = {"k": d["k"], "l": d.get("lab_id"), "h": d.get("h")}
        if d.get("n") is not None:
            keep["n"] = d["n"]
        if d.get("x"):
            keep["x"] = d["x"]
        stored[short] = keep
        lens = []
        for f, fid in field_ids.items():
            toks = tokens(d.get(f) or "")
            # MiniSearch counts a field's length in distinct tokens, before its processTerm drops any
            lens.append(len(set(toks)))
            totals[fid] += lens[-1]
            for w in toks:
                if dropped(w):
                    continue
                per = postings.setdefault(w, {}).setdefault(fid, {})
                per[short] = per.get(short, 0) + 1
        lengths[short] = lens
    n = len(docs)
    index = {
        "documentCount": n, "nextId": n,
        "documentIds": {str(k): v for k, v in ids.items()},
        "fieldIds": field_ids,
        "fieldLength": {str(k): v for k, v in lengths.items()},
        "averageFieldLength": [t / n if n else 0 for t in totals],
        "storedFields": {str(k): v for k, v in stored.items()},
        "dirtCount": 0,
        "index": [[w, {str(f): {str(s): c for s, c in per.items()} for f, per in fs.items()}]
                  for w, fs in sorted(postings.items())],
        "serializationVersion": 2,
    }
    return {"format": FORMAT, "meta": {"fields": FIELDS, "store": STORE, "boost": BOOST,
                                       "token": TOKEN, "stop": STOP, "drop_single_letters": True, "docs": n}, "index": index}


# ---- the UI server's copy: built once per change, kept gzipped on disk ------------------------------

def _lab_rows(labs) -> list[dict]:
    """core.Lab objects as documents() wants them."""
    rows = []
    for lab in labs:
        rows.append({"id": lab.id, "title": lab.title, "module_title": lab.data.get("module_title"),
                     "summary": lab.data.get("summary"), "objectives": lab.data.get("objectives"),
                     "readme": workbook_of(lab) or ""})
    return rows


def stamp(labs, glossary_file: Path) -> str:
    """Changes when any workbook, lab.yaml or the glossary does (size and mtime), or the format."""
    h = hashlib.sha256(f"{FORMAT}".encode())
    for lab in labs:
        h.update(lab.id.encode())
        for f in (readme_path_of(lab), lab.path / "lab.yaml"):   # an FRR version's workbook is its base lab's README
            try:
                s = f.stat()
                h.update(f"{s.st_size}:{s.st_mtime_ns}".encode())
            except OSError:
                h.update(b"-")
    s = glossary_file.stat()
    h.update(f"{s.st_size}:{s.st_mtime_ns}".encode())
    return h.hexdigest()[:16]


_LOCK = threading.Lock()


def ensure(out_dir: Path, labs, glossary_file: Path, glossary: dict) -> Path:
    """The gzipped index for these labs, built if it is missing or stale; older copies are removed."""
    with _LOCK:
        key = stamp(labs, glossary_file)
        f = out_dir / f"index-{key}.json.gz"
        if f.is_file():
            return f
        data = json.dumps(build(documents(_lab_rows(labs), glossary)), separators=(",", ":")).encode()
        out_dir.mkdir(parents=True, exist_ok=True)
        tmp = f.with_suffix(".tmp")
        tmp.write_bytes(gzip.compress(data, 6))
        tmp.replace(f)
        for old in out_dir.glob("index-*.json.gz"):
            if old != f:
                old.unlink(missing_ok=True)
        return f


def part_text(readme: str, n: int) -> tuple[str, str] | None:
    """Part n of a workbook as (heading, prose), the same split the index used."""
    ps = parts(readme)
    return ps[n] if 0 <= n < len(ps) else None


def main(argv=None):
    """python -m pyite.search --out FILE [--no-gzip]: the index for this checkout (for the website)."""
    import argparse
    from . import core
    p = argparse.ArgumentParser(prog="python -m pyite.search", description=main.__doc__)
    p.add_argument("--out", required=True, type=Path)
    p.add_argument("--no-gzip", action="store_true", help="write plain JSON")
    a = p.parse_args(argv)
    data = json.dumps(build(documents(_lab_rows(core.all_labs()), core.load_glossary())), separators=(",", ":")).encode()
    a.out.write_bytes(data if a.no_gzip else gzip.compress(data, 6))
    print(f"{a.out}: {len(data) // 1024} KiB of JSON")


if __name__ == "__main__":
    main()

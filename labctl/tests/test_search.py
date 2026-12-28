"""Full-text search index (pyite/search.py, Gitea #1486). The browser half, MiniSearch loading this index
and the results list, is scripts/ui-tests/tests/search.spec.mjs."""
from __future__ import annotations

import gzip
import json
import os
from pathlib import Path
from types import SimpleNamespace

from pyite import search

README = """# OSPF on a LAN

Routers on a shared segment elect a **DR**.

## Part 1 — The DR election

The router with the highest priority wins the [DR election](https://example.com/x).

```text
## not a heading: inside a fence
show ip ospf neighbor
```

Run `show ip ospf interface` on r1.

<!-- MEASURE: author note, never shown -->

## Part 2 — Moving the DR

Raise the priority on r2. It's not preemptive.
"""


def test_parts_split_on_h2_and_skip_fences():
    ps = search.parts(README)
    assert [h for h, _ in ps] == ["", "Part 1 — The DR election", "Part 2 — Moving the DR"]
    assert ps[0][1] == "Routers on a shared segment elect a DR."
    body = ps[1][1]
    assert "DR election" in body and "example.com" not in body   # link text kept, target dropped
    assert "not a heading" not in body and "show ip ospf neighbor" not in body   # fenced block dropped
    assert "show ip ospf interface" in body                       # inline code kept
    assert "MEASURE" not in body


def test_tokens_keep_dotted_terms_and_drop_stop_words():
    assert search.tokens("Ping 10.0.0.1, then 802.1Q. Café") == ["ping", "10.0.0.1", "then", "802.1q", "cafe"]
    assert search.terms("It's the DR, not a BDR: 1 of 2") == ["dr", "bdr", "1", "2"]   # "s" dropped, digits kept


def test_snippet_centers_on_the_first_match():
    text = "word " * 100 + "the designated router election " + "more " * 100
    s = search.snippet(text, "election", width=60)
    assert "election" in s and s.startswith("…") and s.endswith("…") and len(s) < 90
    assert search.snippet("short text", "absent") == "short text"


def _labs():
    return [{"id": "ospf-lan", "title": "OSPF on a LAN", "module_title": "OSPF", "readme": README,
             "summary": "Elect and move the DR", "objectives": ["Explain the DR election"]}]


GLOSSARY = {
    "DR": {"expansion": "Designated Router", "explain": "The router that speaks for a LAN.", "lab": "ospf-lan"},
    "CE": {"meanings": [{"expansion": "Customer Edge", "short": "the customer's router"},
                        {"expansion": "Congestion Experienced", "short": "an ECN mark"}]},
}


def test_documents_cover_parts_labs_and_glossary():
    docs = {d["id"]: d for d in search.documents(_labs(), GLOSSARY)}
    assert set(docs) == {"l:ospf-lan", "p:ospf-lan:0", "p:ospf-lan:1", "p:ospf-lan:2", "g:DR", "g:CE"}
    assert docs["p:ospf-lan:0"]["title"] == "OSPF on a LAN"         # Part 0 goes under the lab's title
    assert docs["p:ospf-lan:2"]["n"] == 2 and docs["p:ospf-lan:2"]["lab"] == "OSPF on a LAN"
    assert docs["g:CE"]["x"] == "Customer Edge · Congestion Experienced"
    assert "ECN mark" in docs["g:CE"]["body"]
    assert "Explain the DR election" in docs["l:ospf-lan"]["body"]


def test_build_writes_minisearch_serialized_form():
    out = search.build(search.documents(_labs(), GLOSSARY))
    ix, meta = out["index"], out["meta"]
    assert ix["serializationVersion"] == 2 and ix["documentCount"] == ix["nextId"] == 6
    assert meta["fields"] == list(ix["fieldIds"]) == ["title", "body", "lab"]
    short = {v: k for k, v in ix["documentIds"].items()}
    post = dict((t, f) for t, f in ix["index"])
    p1 = short["p:ospf-lan:1"]
    assert post["election"]["0"][p1] == 1          # in Part 1's heading (field 0)...
    assert post["election"]["1"][p1] == 1          # ...and once in its body (field 1)
    assert "the" not in post and "s" not in post   # stop words and single letters aren't indexed
    assert ix["storedFields"][p1] == {"k": "part", "l": "ospf-lan", "h": "Part 1 — The DR election", "n": 1}
    # MiniSearch's field length: distinct tokens before its processTerm drops stop words
    assert ix["fieldLength"][p1][0] == len(set(search.tokens("Part 1 — The DR election")))


def _lab(tmp: Path, text: str):
    d = tmp / "labs" / "ospf-lan"
    d.mkdir(parents=True, exist_ok=True)
    (d / "README.md").write_text(text)
    (d / "lab.yaml").write_text("id: ospf-lan\n")
    return SimpleNamespace(id="ospf-lan", title="OSPF on a LAN", path=d, data={"summary": "Elect the DR"})


def test_ensure_caches_and_rebuilds_after_a_change(tmp_path):
    gf = tmp_path / "glossary.yaml"
    gf.write_text("DR: {expansion: Designated Router}\n")
    lab = _lab(tmp_path, README)
    out = tmp_path / "run" / "search"
    f1 = search.ensure(out, [lab], gf, GLOSSARY)
    assert f1.is_file() and search.ensure(out, [lab], gf, GLOSSARY) == f1   # no change: same file
    data = json.loads(gzip.decompress(f1.read_bytes()))
    assert data["meta"]["docs"] == 6
    (lab.path / "README.md").write_text(README + "\n## Part 3 — More\n\nNew words.\n")
    os.utime(lab.path / "README.md", ns=(1, 1))
    f2 = search.ensure(out, [lab], gf, GLOSSARY)
    assert f2 != f1 and not f1.exists() and list(out.glob("index-*")) == [f2]


def test_server_snippets(monkeypatch, tmp_path):
    from pyite import core, ui_server
    lab = _lab(tmp_path, README)
    lab.data["objectives"] = ["Explain the DR election"]
    monkeypatch.setattr(core, "all_labs", lambda: [lab])
    monkeypatch.setattr(core, "load_glossary", lambda: GLOSSARY)
    got = ui_server.search_snippets("priority", ["p:ospf-lan:2", "l:ospf-lan", "g:DR", "p:nope:1", "p:ospf-lan:9", "x"])
    assert got == {"p:ospf-lan:2": "Raise the priority on r2. It's not preemptive.",
                   "l:ospf-lan": "Elect the DR Explain the DR election",
                   "g:DR": "The router that speaks for a LAN."}

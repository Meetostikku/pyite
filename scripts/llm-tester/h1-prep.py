#!/usr/bin/env python3
"""H1 prep: one checklist per module for the user's hand review, written by the local model.

The sheet copies, word for word, the parts of the agents' reports and the reviews a reviewer needs:
the accuracy logs and factual corrections (with their evidence), what the agents could not verify,
and the labs with open review notes. The model only adds a short "look here first" list on top, and
each of its items must quote a source or it is dropped. (Letting the model extract everything
missed the accuracy log in a trial, 2026-11-30, so the extraction is done by code.)

Sources per module: agy's reports (`~/Workspace/pyite-agents/{td,tg,fg}-<name>.out`), the latest
review of each pass (`reviews/<name>-*.md`) and the module's commits since 2026-11-28.
  .venv/bin/python scripts/llm-tester/h1-prep.py                    # every module in the queues
  .venv/bin/python scripts/llm-tester/h1-prep.py labs/06-ospf
Sheets: ~/Workspace/pyite-llm/h1/<module>.md (outside the repo).
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
AGENTS = Path.home() / "Workspace/pyite-agents"
OUT = Path(os.environ.get("H1_OUT", Path.home() / "Workspace/pyite-llm/h1"))
MODEL = os.environ.get("H1_MODEL", "pyite-tester:latest")
PASSES = ("td", "tg", "fg")          # teaching pass, gap pass, figure pass
CAP = 12000                          # characters per source: keeps a module inside the 32k context

SYSTEM = """You help a human expert review one module of a network course by hand. Below are the
parts of the AI agents' reports and automated reviews that matter: the facts the agents corrected,
what they could not verify, and open review notes. Pick the items most worth the reviewer's time
first: corrected facts that learners will rely on, numbers and protocol behaviour, anything not
verified. Use ONLY what the sources say.

Answer with JSON only, at most 8 items, most important first:
{"items": [{"lab": "<lab id or folder>", "why": "<one plain sentence: what to check and why>",
            "quote": "<exact words copied from the sources, 5 to 40 words>"}]}"""

# headings in agent reports whose sections go into the sheet word for word
KEEP = re.compile(r"accuracy|correct|unverif|not verif|could not|couldn.t|verification|platform|bug|issue|problem", re.I)


def modules() -> dict[str, list[str]]:
    """labs folder → queue names (td-ospf, tg-ospf, fg-…) from every queue file."""
    out: dict[str, list[str]] = {}
    for q in sorted(AGENTS.glob("next-queue*.txt")):
        for line in q.read_text().splitlines():
            parts = line.split("|")
            if len(parts) >= 2 and parts[0].split("-")[0] in PASSES:
                out.setdefault(parts[1].strip(), [])
                if parts[0] not in out[parts[1].strip()]:
                    out[parts[1].strip()].append(parts[0])
    return out


def sections(text: str) -> list[str]:
    """Markdown sections of an agent report whose heading matches KEEP (to the next heading of the
    same or a higher level)."""
    lines, out, i = text.splitlines(), [], 0
    while i < len(lines):
        m = re.match(r"^(#{1,4})\s+(.*)", lines[i])
        if m and KEEP.search(m.group(2)):
            level, j = len(m.group(1)), i + 1
            while j < len(lines) and not (re.match(r"^(#{1,4})\s", lines[j]) and len(re.match(r"^(#+)", lines[j]).group(1)) <= level):
                j += 1
            out.append("\n".join(lines[i:j]).strip())
            i = j
        else:
            i += 1
    return out


def review_notes(text: str) -> str:
    """From a review: its summary line, and the Details of each lab that failed or has notes."""
    summary = next((l for l in text.splitlines() if re.search(r"labs pass", l)), "")
    flagged = set()
    for m in re.finditer(r"^\|\s*(\S+)\s*\|\s*`([^`]+)`\s*\|([^|]*)\|\s*(\d+)\s*\|\s*(\d+)\s*\|", text, re.M):
        if m.group(1) != "✅" or int(m.group(4)) or int(m.group(5)):
            flagged.add(m.group(2))
    details = [s for s in re.split(r"(?=^### )", text, flags=re.M)
               if (h := re.match(r"^### `([^`]+)`", s)) and h.group(1) in flagged]
    return "\n\n".join([summary] + [d.strip() for d in details])


def sources(names: list[str]) -> list[tuple[str, str]]:
    src = []
    for n in names:
        rep = AGENTS / f"{n}.out"
        if rep.exists():
            keep = sections(rep.read_text(errors="replace"))
            if keep:
                src.append((f"agent report {n}", "\n\n".join(keep)[:CAP]))
        reviews = sorted((REPO / "reviews").glob(f"{n}-2*.md"))
        if reviews:
            src.append((f"review {reviews[-1].name}", review_notes(reviews[-1].read_text(errors="replace"))[:CAP]))
    return src


def ask(src: list[tuple[str, str]]) -> list[dict]:
    text = "\n\n".join(f"# SOURCE: {name}\n\n{body}" for name, body in src)
    # think "low": at the default effort gpt-oss reasoned for 26k tokens and never answered (2026-11-30)
    body = {"model": MODEL, "stream": False, "think": "low",
            "options": {"temperature": 0.1, "num_ctx": 32768, "num_predict": 6000},
            "messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": text}]}
    req = urllib.request.Request("http://localhost:11434/api/chat", json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    out = json.load(urllib.request.urlopen(req, timeout=3600))["message"]["content"]
    m = re.search(r"\{.*\}", out, re.S)
    try:
        return (json.loads(m.group(0)).get("items") or []) if m else []
    except json.JSONDecodeError:
        return []


def norm(s: str) -> str:
    return re.sub(r"\s+", " ", re.sub(r"[`*_|]", "", s)).strip().lower()


def sheet(folder: str, names: list[str]) -> tuple[str, int, int]:
    src = sources(names)
    if not src:
        return "", 0, 0
    t0 = time.time()
    items = ask(src)
    corpus = norm("\n".join(b for _, b in src))
    kept = [i for i in items if len(norm(str(i.get("quote", "")))) >= 15 and norm(str(i["quote"])) in corpus]
    commits = subprocess.run(["git", "log", "--since=2026-11-28", "--format=- %h %ad %s", "--date=short", "--", folder],
                             cwd=REPO, capture_output=True, text=True).stdout.strip()
    lines = [f"# H1 checklist: {folder}", "",
             f"From {', '.join(n for n, _ in src)}. The first list is the local model's pick, a rough guide only ({MODEL}, "
             f"{round(time.time() - t0)} s; {len(items) - len(kept)} item(s) without a matching quote dropped). "
             "Everything after it is copied word for word from the sources.", "",
             f"## Look here first ({len(kept)})", ""]
    lines += [f"- [ ] **{i.get('lab', '')}**: {i.get('why', '')}\n  > {i['quote']}" for i in kept] or ["None picked."]
    for name, body in src:
        lines += ["", f"## From {name}", "", body]
    lines += ["", "## Commits since Nov 28", "", commits or "None.", ""]
    return "\n".join(lines), len(kept), len(items) - len(kept)


def main() -> int:
    mods = modules()
    want = [a.rstrip("/") for a in sys.argv[1:]]
    OUT.mkdir(parents=True, exist_ok=True)
    for folder, names in sorted(mods.items()):
        if want and folder not in want:
            continue
        print(f"{time.strftime('%H:%M:%S')} {folder} ({', '.join(names)})", flush=True)
        text, kept, dropped = sheet(folder, names)
        if text:
            (OUT / f"{Path(folder).name}.md").write_text(text)
        print(f"   {kept} items, {dropped} dropped", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())

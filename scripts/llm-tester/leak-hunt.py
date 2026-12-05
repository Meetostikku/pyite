#!/usr/bin/env python3
"""Local-model leak hunter: does a troubleshooting lab's workbook give its faults away?

The token lint in scripts/review-labs.py catches a broken value written in the README. This catches
what it can't: a paraphrase that points at the fault ("keep an eye on r2's timers" when r2's timers
are the fault). The model gets the workbook and the solution (the fixes, per task) and quotes every
sentence it thinks gives a fault away. Each quote is checked against the README, so a quote the
model made up is dropped. It only reports: Claude checks each finding, and fixes go through the
normal Gitea issue (Gitea #29 is the rule).

Runs on the Mac (no VM, no lab), on the local Ollama model, no quota:
  .venv/bin/python scripts/llm-tester/leak-hunt.py                 # every troubleshooting lab
  .venv/bin/python scripts/llm-tester/leak-hunt.py ospf-troubleshooting
Reports: ~/Workspace/pyite-llm/leaks/<lab>.md and SUMMARY-<date>.md (outside the repo).
"""
from __future__ import annotations

import datetime
import json
import os
import re
import sys
import time
import urllib.request
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "labctl"))
from pyite import core  # noqa: E402

OUT = Path(os.environ.get("LEAK_OUT", Path.home() / "Workspace/pyite-llm/leaks"))
MODEL = os.environ.get("LEAK_MODEL", "pyite-tester:latest")   # same weights as the lab tester: one model loaded
TSHOOT = re.compile(r"-troubleshooting(?:-\d+)?(?:-[a-z]+)?$")   # as review-labs.py

SYSTEM = """You audit one troubleshooting lab of a network course for spoilers.
In a troubleshooting lab the learner gets tickets (symptoms) and must find each fault alone. You are
given the faults, as the fix commands from the lab's solution, one task per fault, and the workbook.

Find every place in the workbook that gives a fault away. A place gives a fault away when it:
- names the broken setting, the wrong value, or the cause;
- names or shows the fix;
- points the learner straight at the faulty device AND feature (e.g. "check the MTU on r2" when the
  fault is r2's MTU), including in hints, tips, "Concepts", "Further consideration" or reference
  lines that single out exactly the thing that is broken here.
These are fine and are NOT findings:
- symptoms a user would report (what fails, between which hosts, error messages);
- general teaching about the protocol or the troubleshooting method that does not single out this
  lab's broken setting;
- the lab's addressing and topology.

Answer with JSON only:
{"findings": [{"task": <task number>, "quote": "<exact words copied from the workbook, 5 to 40 words>",
  "gives_away": "<which fault>", "how": "cause|fix|points-at|other", "confidence": "high|medium|low"}]}
Copy each quote character for character from the workbook. If nothing gives a fault away, answer
{"findings": []}."""


def norm(s: str) -> str:
    return re.sub(r"\s+", " ", re.sub(r"[`*_>|]", "", s)).strip().lower()


def lab_inputs(lab) -> tuple[str, str]:
    readme = (lab.path / "README.md").read_text()
    readme = re.split(r"^## Reference\b", readme, flags=re.M)[0]      # citations, not hints
    fixes = []
    sol = lab.path / "solution"
    for task in sorted(sol.glob("task*"), key=lambda p: int(re.sub(r"\D", "", p.name) or 0)):
        for f in sorted(p for p in task.rglob("*") if p.is_file()):
            fixes.append(f"### {task.name} ({f.relative_to(task)})\n{f.read_text()[:3000]}")
    return readme, "\n\n".join(fixes)


def ask(fixes: str, part: str, what: str = "The workbook") -> list[dict]:
    # no "format": "json": with it, gpt-oss missed a planted, obvious hint (trial 2026-11-30)
    body = {"model": MODEL, "stream": False, "options": {"temperature": 0.1, "num_ctx": 32768},
            "messages": [{"role": "system", "content": SYSTEM},
                         {"role": "user", "content": f"## The faults (fixes from the solution)\n\n{fixes}\n\n"
                                                     f"## {what}\n\n{part}"}]}
    req = urllib.request.Request("http://localhost:11434/api/chat", json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    out = json.load(urllib.request.urlopen(req, timeout=1800))["message"]["content"]
    m = re.search(r"\{.*\}", out, re.S)
    try:
        return json.loads(m.group(0)).get("findings") or [] if m else []
    except (json.JSONDecodeError, AttributeError):
        return []


def hunt(lab) -> dict:
    """Two passes, merged: the whole workbook, then section by section (a small model reads a short
    text more closely). Each kept quote must be in the README."""
    readme, fixes = lab_inputs(lab)
    t0 = time.time()
    found = ask(fixes, readme)
    for sec in re.split(r"(?=^## )", readme, flags=re.M):
        if len(sec.split()) >= 20:
            found += ask(fixes, sec, "One section of the workbook")
    nr = norm(readme)
    kept, seen, dropped = [], set(), 0
    for f in found:
        q = norm(str(f.get("quote", "")))
        if len(q) < 15 or q not in nr:
            dropped += 1
        elif q not in seen:
            seen.add(q)
            kept.append(f)
    order = {"high": 0, "medium": 1, "low": 2}
    kept.sort(key=lambda f: (order.get(f.get("confidence"), 3), f.get("task") or 0))
    return {"lab": lab.id, "path": str(lab.path.relative_to(REPO)), "findings": kept, "dropped": dropped,
            "secs": round(time.time() - t0), "error": None}


def report(r: dict) -> str:
    lines = [f"# Leak hunt: {r['lab']}", "", f"Workbook: `{r['path']}/README.md`. Model: {MODEL}, {r['secs']} s.",
             f"Quotes not found in the README (dropped): {r['dropped']}.", ""]
    if r["error"]:
        lines += [f"**Model answer was not JSON:** {r['error']}", ""]
    if not r["findings"]:
        lines.append("No findings.")
    for i, f in enumerate(r["findings"], 1):
        lines += [f"## {i}. task {f.get('task')}, {f.get('how')}, {f.get('confidence')} confidence", "",
                  f"> {f.get('quote')}", "", f"Gives away: {f.get('gives_away')}", ""]
    return "\n".join(lines) + "\n"


def main() -> int:
    want = sys.argv[1:]
    labs = [l for l in core.all_labs(include_off=True)
            if TSHOOT.search(l.id) and (l.path / "solution").is_dir() and (not want or l.id in want)]
    OUT.mkdir(parents=True, exist_ok=True)
    summary = OUT / f"SUMMARY-{datetime.date.today():%Y%m%d}.md"
    rows = ["# Leak hunt summary", "", "| Lab | High | Medium | Low | Dropped | Seconds |", "|---|---|---|---|---|---|"]
    for n, lab in enumerate(labs, 1):
        print(f"{time.strftime('%H:%M:%S')} [{n}/{len(labs)}] {lab.id}", flush=True)
        try:
            r = hunt(lab)
        except Exception as e:                       # one bad lab doesn't stop the run
            print(f"   error: {e}", flush=True)
            rows.append(f"| `{lab.id}` | error | | | | |")
            continue
        (OUT / f"{lab.id}.md").write_text(report(r))
        c = {k: sum(f.get("confidence") == k for f in r["findings"]) for k in ("high", "medium", "low")}
        rows.append(f"| `{lab.id}` | {c['high']} | {c['medium']} | {c['low']} | {r['dropped']} | {r['secs']} |")
        print(f"   {c} dropped={r['dropped']} {r['secs']}s", flush=True)
        summary.write_text("\n".join(rows) + "\n")
    print(f"done: {summary}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

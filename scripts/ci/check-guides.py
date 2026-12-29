#!/usr/bin/env python3
"""CI gate: every committed lab guide (<id>.clab.md) matches its workbook, and none holds a capture placeholder.

The guides are generated (clabguide.py: "edit the README, then write it again") but committed, next to each
lab's .clab.yml, for the containerlab VS Code extension. A README edit without `labctl guide <id> --write`
leaves the guide stale (Gitea #1942); `labctl clab --check` looks only at the .clab.yml. This builds each guide
in memory exactly as `labctl guide <id> --write` does and compares it with the committed file. Nothing is
written. All 394 guides take about 5 s after the labs load.

  scripts/ci/check-guides.py                 # every lab (the CI validate job)
  scripts/ci/check-guides.py --base <rev>    # only the labs <rev>..HEAD touches, with the rest of their series

Prints one line per problem and the command that fixes it; exit 1 on any, 0 if all are fresh.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "labctl"))
from pyite import clabguide, core   # noqa: E402

# the markers the validate job's placeholder step looks for in labs/, plus the capture stand-ins left in outputs
PLACEHOLDER = re.compile(r"CAPTURE-(?:ONLY|PENDING)|TODO-CAPTURE|PLACEHOLDER-SOLUTION|\(capture pending\)|<capture[^>\n]*>", re.I)


def changed(labs: list, base: str) -> list:
    """The labs the diff base..HEAD touches, and every other step of their series (they share one guide)."""
    files = [f for f in subprocess.run(["git", "diff", "--name-only", f"{base}..HEAD", "--", "labs"], cwd=REPO,
                                       capture_output=True, text=True, check=True).stdout.split("\n") if f]
    want_series, want_labs = set(), set()
    for f in files:
        full = str(REPO / f)
        hit = [l for l in labs if full.startswith(str(l.path).rstrip("/") + "/")]
        if hit:
            l = max(hit, key=lambda l: len(str(l.path)))
            sid = (l.series or {}).get("id", "")
            (want_series.add(sid) if sid else want_labs.add(l.id))
            continue
        d = os.path.dirname(full)   # a series-level file (series.yaml, the shared topology)
        for l in labs:
            if (l.series or {}).get("id") and os.path.dirname(str(l.path)) == d:
                want_series.add(l.series["id"])
    return [l for l in labs if l.id in want_labs or (l.series or {}).get("id") in want_series]


def check(labs: list) -> tuple[list, list, list, int]:
    stale, holes, errs, seen = [], [], [], set()
    for l in labs:
        if not l.clab_source or l.data.get("type") == "reading":   # a reading has no topology, so no guide
            continue
        g = l.clab_source.with_name(l.clab_source.name.removesuffix(".clab.yml") + ".clab.md")
        rel = os.path.relpath(g, REPO)
        if rel in seen:   # a series' steps share one guide: built once
            continue
        seen.add(rel)
        try:
            want = clabguide.guide(l)
        except Exception as e:   # a lab the generator can't build: say so, don't hide it
            errs.append(f"{l.id}: {e}")
            continue
        have = g.read_text() if g.exists() else None
        if have != want:
            stale.append((l.id, rel, "missing" if have is None else "stale"))
        n = len(PLACEHOLDER.findall(have or ""))
        if n:
            holes.append((l.id, rel, n))
    return stale, holes, errs, len(seen)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--base", help="check only the labs this revision..HEAD changes")
    a = ap.parse_args(argv)
    os.chdir(REPO)
    labs = core.all_labs(include_off=True)
    if a.base:
        labs = changed(labs, a.base)
    stale, holes, errs, n = check(labs)
    for i, rel, why in stale:
        print(f"FAIL (guide {why}): {rel}  (fix: labctl guide {i} --write)")
    for i, rel, k in holes:
        print(f"FAIL (guide placeholder): {rel} holds {k} capture placeholder(s): replace them in the lab's README "
              f"with real output, then labctl guide {i} --write")
    for e in errs:
        print(f"FAIL (guide): {e}")
    if stale:
        ids = " ".join(sorted({i for i, _, _ in stale}))
        print(f"fix all stale guides: for l in {ids}; do labctl/labctl guide $l --write; done   (then commit them)")
    bad = len(stale) + len(holes) + len(errs)
    print(f"{n} lab guide(s) checked, {bad} problem(s)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

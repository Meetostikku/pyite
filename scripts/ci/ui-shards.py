#!/usr/bin/env python3
"""Deal the Playwright suite into CI's UI shards by measured time, not by test count (Gitea #1767).

  usage: scripts/ci/ui-shards.py <shard> <total> <list.json>     prints shard <shard>'s --test-list file
         scripts/ci/ui-shards.py --plan <total> <list.json>      every shard's estimate, for a person
         scripts/ci/ui-shards.py --write <junit-ui.xml...>       writes scripts/ci/ui-times.txt from CI reports

<list.json> is `npx playwright test --list --reporter=json [specs]`: every test the run would have, so each
one lands in exactly one shard and a new test or spec can't be left out (an unmeasured one counts as
DEFAULT s). Playwright's own --shard deals whole files in file order by test count (fullyParallel is off): the
two long files each took one shard to 576-712 s while the other four took 66-136 s (run 1726).

Files in SPLIT are dealt test by test; every other file goes whole, its tests in file order as before.
ONCE is a cost a file pays once in each shard it runs in: scene-overlap scans the course for scene cards
(~125 s) before its first part. Its parts go to the fewest shards that keep the longest shard shortest. With
SCENE_IDS set (a content-only pull request), or SCENE_ALL and SCENE_KNOWN (scripts/ci/scene-ids.py, every
full run), the scan is skipped, so there is no such cost.
Same inputs, same plan: every shard works it out alone and they agree.
"""
from __future__ import annotations

import json
import os
import statistics
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

TIMES = Path(__file__).resolve().parent / "ui-times.txt"
SPLIT = {"scene-overlap.spec.mjs", "card-stability.spec.mjs"}
DEFAULT = 30.0   # s: a spec or test with no measured time yet
SEP = " › "      # Playwright's test-list separator


def read_times() -> tuple[dict, dict]:
    """ui-times.txt: '<s> <file>', '<s> <file> › <title>', or 'once <s> <file>'."""
    times, once = {}, {}
    if TIMES.exists():
        for line in TIMES.read_text().splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("once "):
                _, s, f = line.split(None, 2)
                once[f] = float(s)
            else:
                s, key = line.split(None, 1)
                times[key] = float(s)
    return times, once


def units(listing: dict, times: dict) -> list[tuple[float, str, str | None]]:
    """(seconds, file, title or None for the whole file), from a --list --reporter=json listing."""
    out = []
    for fs in listing["suites"]:
        f = fs["title"]
        tests = []
        def walk(s, path):
            for sp in s.get("specs", []):
                tests.append(path + [sp["title"]])
            for c in s.get("suites", []):
                walk(c, path + [c["title"]])
        walk(fs, [])
        if not tests:
            continue
        if f in SPLIT:
            known = [times[f + SEP + SEP.join(t)] for t in tests if f + SEP + SEP.join(t) in times]
            guess = statistics.median(known) if known else DEFAULT
            out += [(times.get(f + SEP + SEP.join(t), guess), f, SEP.join(t)) for t in tests]
        else:
            out.append((times.get(f, DEFAULT), f, None))
    return out


def plan(items: list, total: int, once: dict) -> list[list]:
    """Longest first into the shard that ends soonest; a file with a once cost is dealt first and held to its
    first k shards, for the k (1..total) whose longest shard is shortest. Ties: the smaller k, the lower shard."""
    # a once-cost file's tests first, into its k shards; then the rest, longest first, anywhere
    order = sorted(items, key=lambda u: (u[1] not in once, -u[0], u[1], u[2] or ""))
    best = None
    for k in (range(1, total + 1) if any(u[1] in once for u in items) else [total]):
        bins = [[0.0, []] for _ in range(total)]
        for u in order:
            t, f, _ = u
            allowed = bins[:k] if f in once else bins
            def cost(b):
                return b[0] + t + (once[f] if f in once and not any(x[1] == f for x in b[1]) else 0)
            b = min(allowed, key=cost)
            b[0] = cost(b)
            b[1].append(u)
        worst = max(b[0] for b in bins)
        if best is None or worst < best[0]:
            best = (worst, bins)
    return best[1]


def write(reports: list[str]) -> None:
    """Average each spec's time (a SPLIT spec's, each test's) over the reports; the once cost is the gap
    between a SPLIT file's slowest test and the median of the rest (the scan rides on its first test)."""
    per = defaultdict(list)
    for r in reports:
        for ts in ET.parse(r).getroot().iter("testsuite"):
            f = ts.get("name")
            if f in SPLIT:
                cases = [(c.get("name"), float(c.get("time") or 0)) for c in ts.iter("testcase")]
                ts_ = sorted(t for _, t in cases)
                # the scan rode on a shard's first part: its slowest, more than twice the rest (~190 s against
                # ~58 s in run 1742). A run with CI's scene list (scripts/ci/scene-ids.py) has no scan to take out.
                if f == "scene-overlap.spec.mjs" and len(cases) > 2 and ts_[-1] > 2 * statistics.median(ts_[:-1]):
                    per["once " + f].append(max(0.0, ts_[-1] - statistics.median(ts_[:-1])))
                    top = max(cases, key=lambda c: c[1])
                    cases = [(n, statistics.median(ts_[:-1]) if (n, t) == top else t) for n, t in cases]
                for n, t in cases:
                    per[f + SEP + n].append(t)
            else:
                per[f].append(float(ts.get("time") or 0))
    lines = ["# UI spec times in s, for scripts/ci/ui-shards.py (Gitea #1767): '<s> <file>', '<s> <file> › <test>',",
             "# 'once <s> <file>'. Written by scripts/ci/ui-shards.py --write <the shards' junit-ui.xml>."]
    for k in sorted(per):
        s = statistics.mean(per[k])
        lines.append(f"once {s:.0f} {k[5:]}" if k.startswith("once ") else f"{s:.0f} {k}")
    TIMES.write_text("\n".join(lines) + "\n")
    print(f"{TIMES}: {len(per)} entries from {len(reports)} reports")


def main(argv: list[str]) -> int:
    if argv[:1] == ["--write"]:
        write(argv[1:])
        return 0
    show = argv[:1] == ["--plan"]
    if show:
        argv = ["0", *argv[1:]]
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    shard, total = int(argv[0]), int(argv[1])
    times, once = read_times()
    if os.environ.get("SCENE_IDS") or os.environ.get("SCENE_KNOWN"):   # no scan: CI gave the list (#1767)
        once = {}
    items = units(json.loads(Path(argv[2]).read_text()), times)
    bins = plan(items, total, once)
    if show:
        for i, (t, us) in enumerate(bins, 1):
            print(f"shard {i}: ~{t:.0f} s, {len(us)} units: " + ", ".join(sorted({u[1] for u in us})))
        return 0
    if not 1 <= shard <= total:
        print(f"shard {shard} is not in 1..{total}", file=sys.stderr)
        return 2
    for t, f, title in sorted(bins[shard - 1][1], key=lambda u: (u[1], u[2] or "")):
        print(f if title is None else f + SEP + title)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

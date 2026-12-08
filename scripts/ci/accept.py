#!/usr/bin/env python3
"""CI wrapper around scripts/test-labs.py, run as root inside the lab VM on a copy of the commit.

    python3 accept.py --junit out.xml <lab|series|prefix ...>     # the labs a push changed
    python3 accept.py --junit out.xml --all --shard 2/4           # nightly: every 4th group, from the 2nd

It adds what CI needs and test-labs.py doesn't do:
- skips (SKIP-BUSY) a lab or series that is already running in the VM: the VM is shared with people and
  agents, and testing a lab someone has up would redeploy and then stop theirs;
- waits for memory (MIN_FREE_GB, default 6) before starting, and skips (SKIP-MEM) if it never frees up;
- shards the full course for the nightly run;
- writes a JUnit file: one test case per lab, failed for BAD/DEPLOY-FAIL, skipped for SKIP-*.
Exit status: 0 when every lab that ran is OK (skips don't fail the job), else 1.

It runs from a copy (scripts/ci/labs-in-vm.sh puts the commit in /var/tmp/pyite-ci/<run>), so `labctl`
here is the copy's: its labs/, .run/ and packs/ are the commit's, not the /pyite checkout's.
"""
from __future__ import annotations

import argparse
import importlib.util
import os
import re
import sys
import time
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

REPO = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("test_labs", REPO / "scripts" / "test-labs.py")
tl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tl)
core = tl.core
LINE = re.compile(r"^(OK|BAD|DEPLOY-FAIL)\s+(\S+)\s*(.*)$")


def mem_available_gb() -> float:
    for line in Path("/proc/meminfo").read_text().splitlines():
        if line.startswith("MemAvailable:"):
            return int(line.split()[1]) / 1024 / 1024
    return 0.0


def junit(path: Path, cases: list[dict], seconds: float) -> None:
    fails = sum(c["status"] == "failed" for c in cases)
    skips = sum(c["status"] == "skipped" for c in cases)
    out = [f'<?xml version="1.0" encoding="utf-8"?>',
           f'<testsuites><testsuite name="lab-acceptance" tests="{len(cases)}" failures="{fails}" '
           f'skipped="{skips}" errors="0" time="{seconds:.1f}">']
    for c in cases:
        attrs = f'classname={quoteattr(c["group"])} name={quoteattr(c["id"])} time="{c.get("time", 0):.1f}"'
        if c["status"] == "failed":
            out.append(f'<testcase {attrs}><failure message={quoteattr(c["line"])}>{escape(c["line"])}</failure></testcase>')
        elif c["status"] == "skipped":
            out.append(f'<testcase {attrs}><skipped message={quoteattr(c["line"])}/></testcase>')
        else:
            out.append(f'<testcase {attrs}/>')
    out.append("</testsuite></testsuites>")
    path.write_text("\n".join(out) + "\n")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("targets", nargs="*", help="lab ids, series ids or prefixes, as test-labs.sh takes them")
    ap.add_argument("--all", action="store_true", help="every lab (the nightly run)")
    ap.add_argument("--shard", default="1/1", help="i/N: run every Nth group starting at the i-th (1-based)")
    ap.add_argument("--junit", type=Path, required=True)
    ap.add_argument("--max-groups", type=int, default=0,
                    help="test at most this many labs/series, skip the rest (SKIP-CAP; the nightly run has them)")
    a = ap.parse_args()
    if not a.targets and not a.all:
        print("no labs to test")
        junit(a.junit, [], 0)
        return 0
    i, n = (int(x) for x in a.shard.split("/"))
    groups = tl.selected([] if a.all else a.targets)
    groups = sorted(groups, key=lambda g: g[0])[i - 1::n]
    cases: list[dict] = []
    t0 = time.time()

    def skip(target, labs, why):
        print(f"{why} {target}")
        cases.extend({"group": target, "id": l.id, "status": "skipped", "line": f"{why} {target}"} for l in labs)

    min_gb = float(os.environ.get("MIN_FREE_GB", "6"))
    for _ in range(20):   # up to 10 minutes for another session's labs to finish
        if mem_available_gb() >= min_gb:
            break
        time.sleep(30)
    else:
        for target, labs in groups:
            skip(target, labs, f"SKIP-MEM (under {min_gb:g} GB available)")
        junit(a.junit, cases, time.time() - t0)
        return 0

    running = core.running_labs()
    todo = []
    for target, labs in groups:
        if a.max_groups and len(todo) >= a.max_groups:
            skip(target, labs, f"SKIP-CAP (over {a.max_groups} per push; the nightly run tests it)")
        elif any(l.clab_name in running for l in labs):
            skip(target, labs, "SKIP-BUSY (running in the VM now)")
        else:
            todo.append((target, labs))

    # time each lab, and remember which group it belongs to, as test-labs.py runs it
    timing: dict[str, float] = {}
    run_one = tl.test_one

    def timed(target, lab, step, settle):
        s = time.time()
        try:
            return run_one(target, lab, step, settle)
        finally:
            timing[lab.id] = time.time() - s

    tl.test_one = timed

    # The VM is shared and a shard runs for an hour or more: check again right before each group, so a lab
    # someone started after this run began is skipped too, not redeployed under them (Gitea #162).
    late: set[str] = set()

    class Todo:
        def __bool__(self):
            return bool(todo)

        def __iter__(self):
            for target, labs in todo:
                if any(l.clab_name in core.running_labs() for l in labs):
                    skip(target, labs, "SKIP-BUSY (started in the VM while this run was going)")
                    late.add(target)
                    continue
                yield target, labs

    tl.selected = lambda args: Todo()
    rc = 0
    if todo:
        # test-labs.py prints one summary line per lab at the end; capture them from its return path
        lines: list[str] = []
        real_print = print

        def tee(*args, **kw):
            text = " ".join(str(x) for x in args)
            lines.extend(text.splitlines())
            real_print(*args, **kw)

        tl.print = tee   # test-labs.py's own prints only (module global)
        sys.argv = ["test-labs.py"]
        rc = tl.main()
        results = {m.group(2): m for m in (LINE.match(l) for l in lines) if m}
        for target, labs in todo:
            if target in late:
                continue
            for l in labs:
                m = results.get(l.id)
                if m is None:
                    cases.append({"group": target, "id": l.id, "status": "failed",
                                  "line": "not run: an earlier step of the series did not deploy"})
                else:
                    cases.append({"group": target, "id": l.id, "time": timing.get(l.id, 0),
                                  "status": "passed" if m.group(1) == "OK" else "failed", "line": m.group(0).strip()})
    junit(a.junit, cases, time.time() - t0)
    ran = [c for c in cases if c["status"] != "skipped"]
    print(f"\nlab acceptance: {len(ran)} ran, {sum(c['status'] == 'failed' for c in ran)} failed, "
          f"{len(cases) - len(ran)} skipped")
    return 1 if rc or any(c["status"] == "failed" for c in ran) else 0


if __name__ == "__main__":
    sys.exit(main())

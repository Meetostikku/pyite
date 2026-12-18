#!/usr/bin/env python3
"""Acceptance test for labs: deploy, expect EVERY check to fail, apply the solution, expect every check to pass.

    sudo scripts/test-labs.sh [--prefix] [lab ...]      (inside the VM; run by scripts/test-labs.sh)

Each argument is a lab id, a series id (`ospf-adjacencies` tests the whole series), an old id from
`aliases:`, or a module (`ospf`, or its old key `06-ospf`), matched exactly: `bgp-ebgp` does not also test
`bgp-ebgp-frr` (Gitea #253). With --prefix, an argument also selects every lab, series or module whose
name starts with it (the old behaviour; `ospf-` tests every OSPF lab). No argument tests every lab. A series runs end to end on one
deploy: each of its labs must fail at its own start and pass after its own solution.

Every check must fail before the solution, not just one: a check that already passes at the start
proves nothing (a loss check can pass while the lab is still converging). A check that is meant to
pass from the start, such as "r1 still reaches r2", says so with `baseline: true` or a name
that starts with "Baseline:".
A lab whose checks are all baselines is informational (the big labs): it has no solution, and every
check must pass once it has converged.

Before judging the start, the run waits up to a minute for the lab's baseline checks to pass, so a lab
that is still converging isn't mistaken for one whose fault is missing.

Only the lab under test is started and stopped; other running labs are left alone. Two sessions can test
the same lab at once when each sets its own PYITE_LAB_PREFIX (e.g. `sudo -n env PYITE_LAB_PREFIX=fx1
python3 scripts/test-labs.py <id>`): the lab then runs as fx1--<id> (Gitea #252).
Environment: SETTLE seconds to wait after a deploy (20), WAIT seconds for checks after solving (180). A check that passes before the solution is looked at again for up to a minute, since a fault can take that long to show on a busy VM.

Output (scripts/review-labs.py reads it): a "===== <id>" block per lab with the check results,
then one summary line per lab, "OK|BAD|DEPLOY-FAIL <id> before=… after=…".
"""
from __future__ import annotations

import os
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "labctl"))
from pyite import core  # noqa: E402

SETTLE, WAIT = int(os.environ.get("SETTLE", "20")), int(os.environ.get("WAIT", "180"))   # 180: parallel runs (#65)


def labctl(*args: str, quiet: bool = False) -> int:
    """Run labctl; quiet keeps its output to itself, except on failure, when its last lines are printed
    so a DEPLOY-FAIL says why (#684)."""
    if not quiet:
        return subprocess.run(["labctl", *args]).returncode
    p = subprocess.run(["labctl", *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if p.returncode:
        tail = (p.stdout or "").rstrip().splitlines()[-15:]
        print(f"  labctl {' '.join(args)} exited {p.returncode}:", *(f"    | {ln}" for ln in tail), sep="\n", flush=True)
    return p.returncode


def selected(args: list[str], prefix: bool = False) -> list[tuple[str, list[core.Lab]]]:
    """(what to start, its labs in order): a plain lab alone, or a series with its steps. An argument
    names a lab, series, module or alias exactly; with prefix=True, anything starting with it."""
    groups: dict[str, list[core.Lab]] = {}
    for lab in core.all_labs():
        if lab.reading or lab.data.get("builder"):   # reading lessons and builder sandboxes have no tasks to test
            continue
        sid = lab.series["id"] if lab.series else None
        names = [lab.id, sid or "", lab.data.get("module", ""), *(lab.data.get("aliases") or []),
                 *(lab.data.get("_module_aliases") or [])]   # an old module key (06-ospf) too (ADR-0017)
        if args and not any(n and (n.startswith(a) if prefix else n == a) for a in args for n in names):
            continue
        groups.setdefault(sid or lab.id, []).append(lab)
    return list(groups.items())


def is_baseline(check: dict) -> bool:
    """Meant to pass from the start: `baseline: true`, or the existing "Baseline: …" naming convention."""
    return bool(check.get("baseline")) or str(check.get("name", "")).lower().startswith("baseline:")


def show(results: list[dict]) -> None:
    """After the solution, as `labctl check -v` prints it (review-labs.py reads the FAIL lines)."""
    for r in results:
        print(f"  {'PASS' if r['ok'] else 'FAIL'}  [{r['node']}] {r['name']}")
        if not r["ok"]:
            for extra in (r.get("detail"), r.get("hint") and f"hint: {r['hint']}"):
                if extra:
                    print(f"        {extra}")
            print("".join(f"        | {ln}\n" for ln in (r.get("output") or "").rstrip().splitlines()[-15:]), end="")


def test_one(target: str, lab: core.Lab, step: int | None, settle: int) -> str:
    print(f"=================== {lab.id}", flush=True)
    start = [target, "--at", str(step)] if step else [target]
    if labctl("start", "--keep", *start, quiet=True):
        return f"DEPLOY-FAIL {lab.id}"
    time.sleep(settle)
    checks = lab.data.get("checks") or []
    if not checks:
        return f"BAD  {lab.id}  before=- after=- (no checks)"
    before = core.run_checks(lab, check_waits=False)
    for _ in range(12):   # a lab still converging (a BGP session not up yet) can't show its fault: wait for its baselines
        if all(r["ok"] for c, r in zip(checks, before) if is_baseline(c)):
            break
        time.sleep(5)
        before = core.run_checks(lab, check_waits=False)
    if all(is_baseline(c) for c in checks):   # an informational lab (the big labs): nothing to solve, all must pass
        print("  informational lab (baseline checks only):")
        show(before)
        bad = sum(not r["ok"] for r in before)
        return f"{'BAD' if bad else 'OK '}  {lab.id}  baseline={'pass' if not bad else f'FAIL({bad})'}"
    early = [r for c, r in zip(checks, before) if r["ok"] and not is_baseline(c)]
    for _ in range(6):   # on a busy VM a fault can take a while to show (a leak still spreading, #65): look again
        if not early:
            break
        time.sleep(10)
        before = core.run_checks(lab, check_waits=False)
        early = [r for c, r in zip(checks, before) if r["ok"] and not is_baseline(c)]
    print(f"  before the solution: {sum(not r['ok'] for r in before)}/{len(before)} checks fail")
    for r in early:   # these should have failed: the lab gives them away, or they test nothing
        print(f"  PASSED-BEFORE  [{r['node']}] {r['name']}")
    labctl("solve", lab.id)
    after = core.run_checks(lab, wait=WAIT)
    print("  after the solution:")
    show(after)
    ok_after = all(r["ok"] for r in after)
    b = f"{len(early)}-passed-early" if early else "fails"
    a = "pass" if ok_after else f"FAIL({sum(not r['ok'] for r in after)})"
    return f"{'OK ' if ok_after and not early else 'BAD'}  {lab.id}  before={b} after={a}"


def main() -> int:
    sys.stdout.reconfigure(line_buffering=True)   # keep our lines in order with labctl's own output
    args = sys.argv[1:]
    prefix = "--prefix" in args
    args = [a for a in args if a != "--prefix"]
    groups = selected(args, prefix)
    if not groups:
        hint = "" if prefix else " exactly (--prefix matches the start of ids)"
        print(f"no lab matches {' '.join(args)}{hint}")
        return 1
    summary = []
    for target, labs in groups:
        series = labs[0].series is not None
        for n, lab in enumerate(labs, 1):
            # the step's own number, so testing one later step deploys at that step (earlier solutions applied)
            step = lab.series["step"] if series else None
            line = test_one(target, lab, step, SETTLE if n == 1 else 2)
            summary.append(line)
            if line.startswith("DEPLOY-FAIL"):
                break
        freq = core.clock_freq()   # a lab that steers the VM's shared clock (Gitea #19): say so before stop resets it
        if freq is not None and abs(freq) >= 0.5 and core._lab_owns_clock_drift():
            print(f"WARN-CLOCK {target} left the VM's clock frequency at {freq:+.1f} ppm: a time daemon in it steers the shared clock")
        labctl("stop", target, quiet=True)
    print("\n" + "\n".join(summary))
    return 0 if all(s.startswith("OK") for s in summary) else 1


if __name__ == "__main__":
    sys.exit(main())

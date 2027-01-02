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

Before judging the start, the run waits up to 90 s for the lab's baseline checks to pass, so a lab
that is still converging isn't mistaken for one whose fault is missing; a baseline still failing then
prints a BASELINE-FAILING line (an informational lab keeps waiting up to 12 passes of its checks).

Only the lab under test is started and stopped; other running labs are left alone. Two sessions can test
the same lab at once when each sets its own PYITE_LAB_PREFIX (e.g. `sudo -n env PYITE_LAB_PREFIX=fx1
python3 scripts/test-labs.py <id>`): the lab then runs as fx1--<id> (Gitea #252).
Environment: SETTLE seconds to wait after a deploy (20), WAIT seconds for checks after solving (180). A check that passes before the solution is looked at again for up to a minute, since a fault can take that long to show on a busy VM.

With --live (or LIVE_CARDS=1) each lab's ▶ Live cards are played too (labctl/pyite/livecheck.py, Gitea #1492):
the solution is then applied one solution/task<N>/ step at a time, and at each step the cards whose state
it brings run their named tests while capturing on their link, as a learner pressing ▶ Live would. A card
passes when one packet matches its filter and match; LIVE-PASS / LIVE-FAIL lines follow the checks, and a
failing card makes the lab BAD. LIVE_SECONDS (65) is the longest a card with no test watches, LIVE_TAIL (15) how long
a card still watches after its tests end; each stops at its first match.

Output (scripts/review-labs.py reads it): a "===== <id>" block per lab with the check results,
then one summary line per lab, "OK|BAD|DEPLOY-FAIL <id> before=… after=…" (and live=… with --live). A lab whose
node setup script failed is "BAD <id> setup failed on <node> (exit N)", before any check runs (#1948).

Memory: while a lab runs, its containers' memory is sampled every few seconds (as the UI's meter reads it),
and its peak goes into labs/_sizes/<lab id>.json, a committed file per lab that the lab's size estimate
prefers (Gitea #1488). A "SIZE <id> <MB> MB peak" line in each lab's block says what was measured, so
the CI box's logs carry it too (scripts/dev/sizes-from-ci.py). The file is rewritten only when the peak
moves by more than 10%. PYITE_NO_SIZES=1 measures without writing.

Failure records (Gitea #2992): when infra/ci-obs/failrec/failrec.py is there, every check (before, after, live),
solution, setup and deploy outcome also goes into a ci-failrec/1 record (runner test-labs, case = lab id), through
that library's own folder and CI_* variables (plans/ci-observability.md §6.6). A pass before the solution is a
fail there (the lab gives the check away); a check failing before it is a pass. Each record says its phase
(before, after, baseline, live, setup, deploy), and a before record its raw result too, the check's own pass or
fail (#3002). Without the library nothing changes and no record is written.
"""
from __future__ import annotations

import ast
import importlib.util
import json
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "labctl"))
from pyite import core, livecheck, resources  # noqa: E402

SETTLE, WAIT = int(os.environ.get("SETTLE", "20")), int(os.environ.get("WAIT", "180"))   # 180: parallel runs (#65)
BASELINE_WAIT, EARLY_WAIT = 90, 60   # before the solution: baselines to pass, an early pass to fail (#2806)
LIVE = os.environ.get("LIVE_CARDS", "") not in ("", "0")   # --live sets it too (main())


LAST_OUTPUT = [""]   # the last quiet labctl's output, for a DEPLOY-FAIL's failure record (#2992)


def labctl(*args: str, quiet: bool = False) -> int:
    """Run labctl; quiet keeps its output to itself, except on failure, when its last lines are printed
    so a DEPLOY-FAIL says why (#684). Its heartbeat lines (`labctl: still …`) pass through at once."""
    if not quiet:
        return subprocess.run(["labctl", *args]).returncode
    p = subprocess.Popen(["labctl", *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    lines = []
    for ln in p.stdout:
        if ln.startswith("labctl: still "):
            print(f"  {ln.rstrip()}", flush=True)
        else:
            lines.append(ln)
    p.wait()
    LAST_OUTPUT[0] = "".join(lines)
    if p.returncode and p.returncode != 3:   # 3: a setup script failed, which the caller reports itself (#1948)
        tail = "".join(lines).rstrip().splitlines()[-15:]
        print(f"  labctl {' '.join(args)} exited {p.returncode}:", *(f"    | {ln}" for ln in tail), sep="\n", flush=True)
    return p.returncode


def selected(args: list[str], prefix: bool = False) -> list[tuple[str, list[core.Lab]]]:
    """(what to start, its labs in order): a plain lab alone, or a series with its steps. An argument
    names a lab, series, module or alias exactly; with prefix=True, anything starting with it."""
    groups: dict[str, list[core.Lab]] = {}
    for lab in core.all_labs():
        if lab.reading or lab.data.get("builder"):   # reading lessons and builder sandboxes have no tasks to test
            continue
        if core.sets_missing(lab):   # its images are left out of this install (install.sh --areas, Gitea #1487)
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


# ---------------------------------------------------------------- failure records (ci-failrec/1, Gitea #2992)

FAILREC_PY = REPO / "infra" / "ci-obs" / "failrec" / "failrec.py"
FAILREC = None   # the open failrec.Run while main() runs, when the library loaded


def load_failrec(path: Path = FAILREC_PY):
    """The failrec writer module, or None when it is missing or fails to import: the test runs as before."""
    try:
        if not path.is_file():
            return None
        spec = importlib.util.spec_from_file_location("failrec", path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod
    except Exception:
        return None


def fr_record(outcome: str, lab, step: str, name: str, **kw) -> None:
    """One record; never lets the writer (or a stand-in lab missing a field) fail the test."""
    if FAILREC is None:
        return
    try:
        FAILREC.record(outcome, case=getattr(lab, "id", str(lab)), step=step, name=name, **kw)
    except Exception:
        pass


def _expected(check: dict) -> str | None:
    """What the check matches its output against, in its own words."""
    parts = []
    if "contains" in check:
        parts.append(f"output contains {str(check['contains'])!r}")
    if "not_contains" in check:
        parts.append(f"output does not contain {str(check['not_contains'])!r}")
    if "regex" in check:
        parts.append(f"output matches /{check['regex']}/")
    if "jq" in check:
        return str(check.get("equals", "true"))   # a jq check's actual is the value it got
    return "; ".join(parts) or None


def _actual(check: dict, r: dict) -> str | None:
    detail = r.get("detail") or None
    if detail and "jq" in check:   # "jq .x = 'got', expected 'want'" (core.eval_check)
        m = re.match(r"jq .* = (.*), expected .*$", detail, re.S)
        if m:
            try:
                return str(ast.literal_eval(m.group(1)))
            except (ValueError, SyntaxError):
                return m.group(1)
    return detail


def fr_checks(phase: str, lab, checks: list[dict], results: list[dict], before: bool = False) -> None:
    """A record per check of one phase. Before the solution a check is meant to fail (unless it is a
    baseline), so there its outcome is the test's verdict: a pass there is the fail. Each record carries its
    phase (before, after, baseline); before the solution `raw` is the check's own result (#3002)."""
    if FAILREC is None:
        return
    for c, r in zip(checks, results):
        meant = is_baseline(c) or not before
        good = bool(r.get("ok")) == meant
        name = str(r.get("name") or c.get("name") or c.get("cmd"))
        kw = {"duration_s": r.get("duration_s"), "phase": phase}
        if before:   # outcome is the verdict there: keep the check's own result next to it
            kw["raw"] = "pass" if r.get("ok") else "fail"
            if is_baseline(c) and not r.get("ok"):   # still converging before the solution (BASELINE-FAILING): not the
                # verdict, which the after phase gives for this same check, so a skip, not a failure (#3036)
                fr_record("skip", lab, f"{phase} / {c.get('part') or name}", name, command=r.get("cmd") or c.get("cmd"),
                          message="baseline still failing before the solution; the after phase judges it", **kw)
                continue
        if not good:
            if r.get("ok"):   # passed before the solution
                kw.update(expected="the check fails before the solution", actual="it passed",
                          message="passed before the solution: the lab gives it away, or it tests nothing")
            else:
                kw.update(expected=_expected(c), actual=_actual(c, r), message=r.get("detail") or "check failed")
            kw.update(command=r.get("cmd") or c.get("cmd"), stdout=r.get("output") or None)
        else:
            kw["command"] = r.get("cmd") or c.get("cmd")
        fr_record("pass" if good else "fail", lab, f"{phase} / {c.get('part') or name}", name, **kw)


def fr_live(lab, results: list[dict]) -> None:
    """A record per Live card played (livecheck.result)."""
    for r in results:
        name = str(r.get("title"))
        kw = {"phase": "live"}
        if not r.get("ok"):
            kw.update({"expected": f"a packet on {r.get('link')} matching filter {r.get('filter') or '(none)'!r},"
                                   f" match {r.get('match') or '(any)'!r}",
                       "actual": r.get("detail"), "message": r.get("detail"),
                       "stdout": "\n".join([f"traffic: {', '.join(r.get('tests') or []) or 'the lab’s own'}",
                                            *(r.get("notes") or [])])})
        fr_record("pass" if r.get("ok") else "fail", lab, f"live / {name}", name, **kw)


def fr_start_failed(lab, start_args: list[str], rc: int, failed: dict) -> None:
    """SETUP-FAIL and DEPLOY-FAIL: the runner could not build the lab, so outcome error."""
    run_dir = getattr(lab, "run_dir", None)
    setup_log = Path(run_dir) / core.SETUP_FILE if run_dir else None
    arts = [{"kind": "log", "path": str(setup_log)}] if setup_log and setup_log.is_file() else []
    for n, f in sorted(failed.items()):
        fr_record("error", lab, f"setup / {n}", f"setup script on {n}", phase="setup", command=f.get("command"),
                  actual=f"exited {f.get('rc')}", message=f"setup script on {n} exited {f.get('rc')}",
                  stderr="\n".join(f.get("tail") or []) or None, artifacts=arts)
    if not failed and rc:
        fr_record("error", lab, "deploy", "labctl start", phase="deploy",
                  command=" ".join(["labctl", "start", "--keep", *start_args]),
                  actual=f"exited {rc}", message=f"labctl start exited {rc}", stderr=LAST_OUTPUT[0] or None,
                  artifacts=arts)


def timed(fn):
    """core.eval_check with its duration_s, for the records."""
    def eval_check(*a, **k):
        t0 = time.monotonic()
        r = fn(*a, **k)
        if isinstance(r, dict):
            r["duration_s"] = round(time.monotonic() - t0, 3)
        return r
    eval_check.failrec_timed = True
    return eval_check


_CI_IMAGES_SET = "CI_IMAGES" in os.environ   # the pipeline's own CI_IMAGES wins


def set_images(lab) -> None:
    """CI_IMAGES for this lab's records: each image of its deployed topology and its local image id."""
    if FAILREC is None or _CI_IMAGES_SET:
        return
    os.environ.pop("CI_IMAGES", None)
    try:
        imgs = core.topo_images(core._load_yaml(Path(lab.topo_file).read_text()))
        out = {}
        for i in sorted(imgs):
            r = core.priv.docker_read(["image", "inspect", "--format", "{{.Id}}", i])
            out[i] = r.stdout.strip() if not r.returncode else None
        os.environ["CI_IMAGES"] = json.dumps(out)
    except Exception:
        pass


class Peak:
    """Samples one running topology's memory in the background; stop() gives its peak (MB) and node count."""
    EVERY = 3

    def __init__(self, clab_name: str):
        self.name, self.peak, self.nodes = clab_name, 0.0, 0
        self._done = threading.Event()
        self._t = threading.Thread(target=self._run, daemon=True)
        self._t.start()

    def _run(self) -> None:
        while not self._done.is_set():
            try:
                labs, _ = resources.measure(only={self.name})
                L = labs.get(self.name)
                if L and L["mem_mb"] > self.peak:
                    self.peak, self.nodes = L["mem_mb"], len(L["nodes"])
                resources.learn(labs)          # each image's footprint, for labs not measured yet
            except Exception:   # a failed sample doesn't stop the test
                pass
            self._done.wait(self.EVERY)

    def stop(self) -> tuple[float, int]:
        self._done.set()
        self._t.join(timeout=30)
        return self.peak, self.nodes


def record_size(lab: core.Lab, peak_mb: float, nodes: int) -> None:
    """Say the lab's measured peak, and record it in labs/_sizes/ (a lab of the course, not a pack's)."""
    if not peak_mb:
        return
    wrote = False
    if core.LABS_DIR in lab.path.parents and not os.environ.get("PYITE_NO_SIZES"):
        try:
            vm = resources.vm_size(resources._meminfo()["MemTotal"])
        except (OSError, KeyError):
            vm = None
        wrote = resources.record(lab.id, peak_mb, nodes, vm)
    print(f"SIZE {lab.id} {round(peak_mb)} MB peak, {nodes} nodes, size {resources.size_for(round(peak_mb))}"
          + (" (recorded)" if wrote else ""), flush=True)


def apply_step(lab: core.Lab, task: int | None) -> bool:
    """One solution step (all of it for None), printed as `labctl solve` prints it."""
    ok = True
    for node, r in core.solve(lab, task):
        print(f"  applied solution to {node}: {'ok' if r.returncode == 0 else f'exit {r.returncode}'}")
        if r.returncode:
            ok = False
            print("".join(f"    {ln}\n" for ln in (r.stdout + r.stderr).strip().splitlines()), end="")
    return ok


def live_pass(lab: core.Lab, cards: list[livecheck.Card], solve: bool, after_checks=None) -> tuple[list[dict], bool]:
    """Play the Live cards (livecheck.py). With `solve`, apply the solution a step at a time, each step's
    no-test cards capturing while it is applied; `after_checks()` runs once the last step is in, before
    that step's cards that run tests, so they play on a lab that has converged. Returns the cards' results
    and whether every solution step applied (#1704). Each card's LIVE- line prints as soon as it has played,
    so a long pass keeps the dispatcher's no-output watchdog fed (#1633)."""
    stages = livecheck.stages(lab, cards) if solve else [(0, [c for c in cards if not c.skip])]
    results, solved = [], True
    for n, (task, group) in enumerate(stages):
        last = n == len(stages) - 1
        passive, tested = [c for c in group if not c.tests], [c for c in group if c.tests]
        apply = (lambda: True) if task == 0 else (lambda t=task: apply_step(lab, t))
        if group or task != 0:
            res, ok = livecheck.play_while(lab, passive, apply)
            livecheck.show(res, [])
            results += res
            solved = solved and bool(ok)
        if last and after_checks:
            after_checks()
        elif tested and task != 0 and not passive:
            time.sleep(10)   # a step just applied: let it take hold before its tests run
        for c in tested:
            results.append(livecheck.play(lab, c))
            livecheck.show(results[-1:], [])
    return results, solved


def test_one(target: str, lab: core.Lab, step: int | None, settle: int) -> str:
    print(f"=================== {lab.id}", flush=True)
    peak = Peak(lab.clab_name)
    try:
        line = _test_one(target, lab, step, settle)
    finally:
        mb, nodes = peak.stop()
    if not line.startswith("DEPLOY-FAIL"):
        record_size(lab, mb, nodes)
    return line


def _test_one(target: str, lab: core.Lab, step: int | None, settle: int) -> str:
    cards = livecheck.cards(lab) if LIVE else []
    start = [target, "--at", str(step)] if step else [target]
    rc = labctl("start", "--keep", *start, quiet=True)
    set_images(lab)
    failed = core.setup_failed(lab)   # a node's setup script failed: the lab is half built, its checks mean nothing (#1948)
    for n, f in sorted(failed.items()):
        print(f"  SETUP-FAIL  {n}: {f['command']} exited {f['rc']}", *(f"    | {ln}" for ln in f["tail"]), sep="\n")
    if failed or rc:
        fr_start_failed(lab, start, rc, failed)
    if failed:
        return f"BAD  {lab.id}  {core.setup_text(failed, tail=False)}"
    if rc:
        return f"DEPLOY-FAIL {lab.id}"
    time.sleep(settle)
    leaks = core.exposed(lab)   # a troubleshooting lab's setup scripts plant its faults: none readable (#1854)
    for x in leaks:
        print(f"  SETUP-READABLE  {x}")
    if leaks:
        fr_record("fail", lab, "setup", "setup scripts not readable on the nodes", phase="setup",
                  actual="\n".join(map(str, leaks)),
                  message=f"setup scripts readable on the nodes ({len(leaks)})")
        return f"BAD  {lab.id}  setup scripts readable on the nodes ({len(leaks)})"
    checks = lab.data.get("checks") or []
    if not checks:
        fr_record("fail", lab, "checks", "the lab has checks", message="no checks")
        return f"BAD  {lab.id}  before=- after=- (no checks)"
    before = core.run_checks(lab, check_waits=False)
    # A lab still converging (a BGP session not up yet) can't show its fault: wait for its baselines. A lab with
    # a solution waits BASELINE_WAIT s of wall time, not 12 passes: one pass of a 13-check lab can take 45 s, and
    # 12 of them overran the dispatcher's 10-minute watchdog with no output when a baseline never passed (#2806).
    # An informational lab (all baselines, a big topology converging) keeps its 12 passes.
    informational = all(is_baseline(c) for c in checks)
    deadline = time.monotonic() + BASELINE_WAIT
    for _ in range(12):
        if all(r["ok"] for c, r in zip(checks, before) if is_baseline(c)):
            break
        if not informational and time.monotonic() >= deadline:
            for c, r in zip(checks, before):
                if is_baseline(c) and not r["ok"]:
                    print(f"  BASELINE-FAILING  [{r['node']}] {r['name']} (still failing after {BASELINE_WAIT} s,"
                          " before the solution)", flush=True)
            break
        time.sleep(5)
        before = core.run_checks(lab, check_waits=False)
    if informational:   # an informational lab (the big labs): nothing to solve, all must pass
        print("  informational lab (baseline checks only):")
        show(before)
        fr_checks("baseline", lab, checks, before)
        bad = sum(not r["ok"] for r in before)
        lv = live_pass(lab, cards, solve=False)[0] if cards else []
        fr_live(lab, lv)
        livecheck.show([], [c for c in cards if c.skip])
        return f"{'BAD' if bad or not all(r['ok'] for r in lv) else 'OK '}  {lab.id}  baseline={'pass' if not bad else f'FAIL({bad})'}{live_word(cards, lv)}"
    early = [r for c, r in zip(checks, before) if r["ok"] and not is_baseline(c)]
    deadline = time.monotonic() + EARLY_WAIT   # wall time, not 6 passes (#2806)
    while early and time.monotonic() < deadline:   # on a busy VM a fault can take a while to show (a leak still spreading, #65): look again
        time.sleep(10)
        before = core.run_checks(lab, check_waits=False)
        early = [r for c, r in zip(checks, before) if r["ok"] and not is_baseline(c)]
    print(f"  before the solution: {sum(not r['ok'] for r in before)}/{len(before)} checks fail")
    for r in early:   # these should have failed: the lab gives them away, or they test nothing
        print(f"  PASSED-BEFORE  [{r['node']}] {r['name']}")
    fr_checks("before", lab, checks, before, before=True)
    after: list[dict] = []

    def checks_after():
        after[:] = core.run_checks(lab, wait=WAIT)
        print("  after the solution:")
        show(after)
        fr_checks("after", lab, checks, after)
    if cards:
        t0 = time.monotonic()
        lv, solved = live_pass(lab, cards, solve=True, after_checks=checks_after)
        print(f"  live cards: {len(lv)} played in {time.monotonic() - t0:.0f} s (with the solution steps and checks)")
        livecheck.show([], [c for c in cards if c.skip])
    else:
        lv = []
        solved = labctl("solve", lab.id) == 0   # a node's solution that fails makes the lab BAD, checks or not (#1704)
        checks_after()
    fr_live(lab, lv)
    if not solved:
        fr_record("fail", lab, "solve", "the solution applies", command=f"labctl solve {lab.id}",
                  message="a node's solution step failed")
    ok_after = all(r["ok"] for r in after)
    b = f"{len(early)}-passed-early" if early else "fails"
    a = "pass" if ok_after else f"FAIL({sum(not r['ok'] for r in after)})"
    s = "" if solved else " solve=FAIL"   # checks that pass after a failed solution step don't cover that step
    ok = ok_after and not early and solved and all(r["ok"] for r in lv)
    return f"{'OK ' if ok else 'BAD'}  {lab.id}  before={b} after={a}{s}{live_word(cards, lv)}"


def live_word(cards: list, results: list[dict]) -> str:
    """ live=… on the summary line: pass(played), FAIL(failed of played), or nothing when the pass is off or
    the lab has no Live card."""
    if not cards:
        return ""
    bad = sum(not r["ok"] for r in results)
    return f" live={f'pass({len(results)})' if not bad else f'FAIL({bad} of {len(results)})'}"


RESULTS = Path("/var/log/pyite/test-labs.jsonl")


def record(line: str) -> None:
    """Append one lab's summary line to a log in the VM, so CI status screens can show results
    of tests run straight over ssh (their output only goes back to the caller). Best effort."""
    try:
        RESULTS.parent.mkdir(parents=True, exist_ok=True)
        verdict, lab_id, *rest = line.split(None, 2) + [""]
        with RESULTS.open("a") as f:
            f.write(json.dumps({"time": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "pid": os.getpid(),
                                "root": str(Path(__file__).resolve().parent.parent), "verdict": verdict,
                                "lab": lab_id, "detail": " ".join(rest).strip()}) + "\n")
    except (OSError, ValueError):
        pass


def main() -> int:
    sys.stdout.reconfigure(line_buffering=True)   # keep our lines in order with labctl's own output
    global LIVE
    # test mode (#1633): labctl, here and in every labctl started below, prints a heartbeat while a long step
    # runs and keeps its deploy and host-solution limits under the dispatcher's 600 s no-output watchdog. The
    # dispatcher's per-lab limit, PYITE_LAB_LIMIT_S, reaches labctl unchanged through this environment.
    os.environ[core.TEST_LIMITS_ENV] = "1"
    args = sys.argv[1:]
    prefix = "--prefix" in args
    LIVE = LIVE or "--live" in args
    args = [a for a in args if a not in ("--prefix", "--live")]
    groups = selected(args, prefix)
    if not groups:
        hint = "" if prefix else " exactly (--prefix matches the start of ids)"
        print(f"no lab matches {' '.join(args)}{hint}")
        return 1
    open_failrec()
    try:
        return _run(groups)
    finally:
        close_failrec()


def open_failrec() -> None:
    """Start this run's failure records (#2992), when the writer library is there."""
    global FAILREC
    mod = load_failrec()
    if mod is None:
        return
    try:
        FAILREC = mod.Run("test-labs", case_kind="lab")
    except Exception:
        FAILREC = None
        return
    if not getattr(core.eval_check, "failrec_timed", False):
        core.eval_check = timed(core.eval_check)   # run_checks calls it by name: each result gets its duration


def close_failrec() -> None:
    global FAILREC
    if FAILREC is not None:
        try:
            FAILREC.close()
        except Exception:
            pass
    FAILREC = None


def _run(groups: list[tuple[str, list[core.Lab]]]) -> int:
    summary = []
    for target, labs in groups:
        series = labs[0].series is not None
        for n, lab in enumerate(labs, 1):
            # the step's own number, so testing one later step deploys at that step (earlier solutions applied)
            step = lab.series["step"] if series else None
            line = test_one(target, lab, step, SETTLE if n == 1 else 2)
            summary.append(line)
            record(line)
            if line.startswith("DEPLOY-FAIL"):
                break
        freq = core.clock_freq()   # a lab that steers the VM's shared clock (Gitea #19): say so before stop resets it
        if freq is not None and abs(freq) >= 0.5 and core._lab_owns_clock_drift():
            print(f"WARN-CLOCK {target} left the VM's clock frequency at {freq:+.1f} ppm: a time daemon in it steers the shared clock")
        print(f"  stopping {target}", flush=True)   # runners show the teardown as STOPPING
        labctl("stop", target, quiet=True)
    print("\n" + "\n".join(summary))
    return 0 if all(s.startswith("OK") for s in summary) else 1


if __name__ == "__main__":
    sys.exit(main())

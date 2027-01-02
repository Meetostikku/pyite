"""Command line interface for labctl."""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import textwrap
from pathlib import Path

from . import core, priv
from .core import LabError

HELPER_ROOT = {"rootd"}   # root even with root_helper on: the helper itself (labctl agent then only says the helper has it)
NO_ROOT = {"list", "show", "validate", "render", "clab", "guide", "new", "prompt", "export", "import", "packs", "move", "plugins", "import-from", "lessons", None}

C = {"ok": "\033[32m", "bad": "\033[31m", "dim": "\033[2m", "b": "\033[1m", "x": "\033[0m"}
if not sys.stdout.isatty():
    C = {k: "" for k in C}


def cmd_list(a):
    running = set()
    if core.which("docker") and (os.geteuid() == 0 or priv.remote()):
        try:
            running = core.running_labs()
        except LabError:   # the root helper isn't up: list the labs anyway
            pass
    module = None
    for lab in core.all_labs():
        s = lab.summary()
        if a.module and not s["module"].startswith(a.module):
            continue
        if s["module"] != module:
            module = s["module"]
            print(f"\n{C['b']}{module}{C['x']}")
        state = f" {C['ok']}[running]{C['x']}" if core.is_running(lab, running) else ""
        if s["not_installed"]:   # image sets this install leaves out (Gitea #1487)
            state = f" {C['dim']}[not installed: {', '.join(s['not_installed'])}]{C['x']}"
        dur = f"{s['duration']}m" if s["duration"] else ""
        print(f"  {lab.id:<34} {s['level']:<13} {dur:>5}  {lab.title}{state}")
    if core.BROKEN:   # a lab whose file doesn't parse must not just vanish from the list (#17)
        print(f"\n{C['bad']}{len(core.BROKEN)} lab files don't load (labctl validate shows them):{C['x']}")
        for name, err in sorted(core.BROKEN.items()):
            print(f"  labs/{name}: {err}")
    off = core.kinds_off() - core.GREYED_KINDS   # guest VMs: listed, marked [not installed]
    if off:
        n = len(core.all_labs(include_off=True)) - len(core.all_labs())
        print(f"\n{C['dim']}{n} labs not listed: they need {', '.join(sorted(off))}, which this install leaves out "
              f"({core.kinds_back(off)}).{C['x']}")
    grey = sorted({x for l in core.all_labs() for x in core.sets_missing(l)})
    if grey:
        print(f"\n{C['dim']}Labs marked [not installed] need image sets this install leaves out "
              f"({', '.join(grey)}). To add them, run: {core.sets_add_cmd(grey)}{C['x']}")
    print()


def cmd_show(a):
    lab = core.find_lab(a.lab)
    text = lab.readme()
    pager = shutil.which("glow") or shutil.which("less")
    if sys.stdout.isatty() and pager:
        subprocess.run([pager] + (["-R"] if pager.endswith("less") else []), input=text, text=True)
    else:
        print(text)


def _at_source(lab):
    """For an FRR version whose workbook is rendered from its base lab's README (vblocks.py): turn 'README line N'
    in its messages into the base file's line. Other labs: messages as they are."""
    if lab.readme_path == lab.path / "README.md" or not lab.readme_path.is_file():
        return lambda msgs: msgs
    from . import vblocks
    src, where = lab.readme_path.read_text(), lab.data.get("variant_of") or str(lab.readme_path.parent)
    return lambda msgs: vblocks.point_at_source(msgs, src, "frr", where)


def cmd_validate(a):
    # one check of the lab files for the whole run: without it each lab lookup stat-walked the whole tree
    # again, 795 walks and ~70% of a full validate (Gitea #2028)
    with core.one_scan():
        return _validate(a)


def _validate(a):
    labs = []
    for x in a.labs:
        if x == "checkins" or x.startswith("checkin:"):
            continue
        lab = core.find_lab(x)   # a series name validates every lab in it
        labs += core.load_series(lab.series["path"]) if lab.series and x == lab.series["id"] else [lab]
    labs = labs or ([] if a.labs else core.all_labs(include_off=True))   # validate every lab, run or not
    bad = warned = 0
    by_id = {l.id: l for l in core.all_labs(include_off=True)}   # the FRR twins, for twin_lint
    glossary = core.yaml.load(core.GLOSSARY.read_text(), Loader=core._FAST) or {}
    from . import lite, resources
    fp = resources._footprint()
    for lab in labs:
        # an unknown lab.yaml key is an error here (every lab was clean, Dec 28), not at lab start: an
        # older pack with a stray key still runs
        errs = core.validate(lab) + core.keys_lint(lab)
        at_source = _at_source(lab)
        errs = at_source(errs)
        mark = f"{C['ok']}ok{C['x']}" if not errs else f"{C['bad']}FAIL{C['x']}"
        sz = resources.lab_size(lab, fp) if lab.nodes else None
        size = (f"  {C['dim']}size {sz['size']} (~{sz['need_mb'] / 1024:.1f} GB of nodes"
                f"{', measured' if sz['measured'] else ''}){C['x']}") if sz else ""
        print(f"{mark:>12}  {lab.id}{size}")
        for e in errs:
            print(f"              - {e}")
        warns = core.glossary_lint(lab, glossary) + core.restart_lint(lab) + core.twin_lint(lab, by_id) + core.link_lint(lab) + core.part_show_lint(lab) + core.preset_lint(lab) + core.scene_lint(lab) + ([] if core.SUMMARY_IS_ERROR else core.summary_lint(lab)) + ([] if core.INTRO_IS_ERROR else core.intro_lint(lab)) + resources.size_lint(lab, fp) + lite.warnings(lab)
        warns = at_source(warns)
        for w in warns:   # warnings: they don't fail the lab, unless --strict
            print(f"              {C['dim']}warn: {w}{C['x']}")
        warned += len(warns)
        bad += bool(errs)
    if not a.labs or any(x == "checkins" or x.startswith("checkin:") for x in a.labs):
        from . import checkins
        # every file present, not just the ones that parse: a broken file must FAIL, not vanish
        want = [x.split(":", 1)[1] for x in a.labs if x.startswith("checkin:")] or \
            [f.stem for f in sorted(checkins.DIR.glob("*.yaml"))]
        for mod in want:
            errs = checkins.validate(mod)
            mark = f"{C['ok']}ok{C['x']}" if not errs else f"{C['bad']}FAIL{C['x']}"
            print(f"{mark:>12}  check-in {mod}")
            for e in errs:
                print(f"              - {e}")
            bad += bool(errs)
    if not a.labs:   # every glossary protocol gets a capture preset (labctl/ui/protocols.yaml)
        from . import protocols
        curriculum = core.REPO / "docs" / "CURRICULUM.md"
        pw = protocols.lint_glossary(glossary, curriculum.read_text() if curriculum.exists() else "")
        if pw:
            mark = f"{C['dim']}warn{C['x']}"
            print(f"{mark:>12}  capture presets")
            for w in pw:
                print(f"              {C['dim']}warn: {w}{C['x']}")
        warned += len(pw)
        for name, err in core.BROKEN.items():
            mark = f"{C['bad']}FAIL{C['x']}"
            print(f"{mark:>12}  labs/{name}\n              - does not load: {err}")
            bad += 1
        from . import imagesets   # images.yaml sets: (Gitea #1487; default: off, Dec 24)
        errs = imagesets.lint(core.image_sets())
        if errs:
            mark = f"{C['bad']}FAIL{C['x']}"
            print(f"{mark:>12}  images.yaml sets")
            for e in errs:
                print(f"              - {e}")
            bad += 1
        for name, errs in sorted(core.LAYOUT.items()):   # lists, uids and areas (ADR-0017)
            mark = f"{C['bad']}FAIL{C['x']}"
            print(f"{mark:>12}  layout labs/{name}")
            for e in errs:
                print(f"              - {e}")
            bad += 1
    if warned:
        print(f"\n{warned} warning(s)" + (": --strict fails on them" if getattr(a, "strict", False) else ""))
    return 1 if bad or (getattr(a, "strict", False) and warned) else 0


def cmd_render(a):
    lab = core.find_lab(a.lab)
    print(core.render(lab).read_text())


def cmd_clab(a):
    """A lab's committed containerlab topology: print what labctl writes, write it, or move it out of lab.yaml."""
    from . import clabguide, clabsrc
    lab = core.find_lab(a.lab)
    if a.migrate:
        if lab.clab_source:
            raise LabError(f"{lab.id} already has {lab.clab_source.name}")
        f = clabsrc.migrate(lab)
        lab = core.find_lab(a.lab)
    elif a.write:
        f = clabsrc.write(lab)
    elif a.check:
        stale = clabsrc.drift(lab) if lab.clab_source else ["no .clab.yml"]
        for line in stale:
            print(line)
        return 1 if stale else 0
    else:
        topo, _ = clabsrc.build(lab, clabsrc.topo_dir(lab))
        print(clabsrc.dump(topo, lab.title), end="")
        return 0
    print("wrote", f, "and", clabsrc.annotations_path(f).name)
    for g in clabguide.write(lab):
        print("wrote", g)
    return 0


def cmd_guide(a):
    from . import clabguide
    lab = core.find_lab(a.lab)
    if lab.data.get("type") == "reading":   # a reading has no topology, so no VS Code lab guide (#834)
        print(f"{lab.id} is a reading: it has no topology, so no lab guide. Open it in the browser or as README.md.")
        return 0
    if a.write:
        for f in clabguide.write(lab):
            print("wrote", f)
    else:
        print(clabguide.guide(lab), end="")


def cmd_agent(a):
    from . import agent
    return agent.run()


def cmd_rootd(a):
    """The root helper in the foreground (ADR-0022): systemd's pyite-rootd.service runs this."""
    from pathlib import Path

    from . import rootd
    rootd.serve(Path(a.socket) if a.socket else None)
    return 0


SETUP_FAILED_EXIT = 3   # labctl start/reset/next: the lab is up, but a node's setup script failed (#1948)


def setup_report(lab) -> dict:
    """Say which of the running lab's setup scripts failed, with their last lines (core.setup_failed)."""
    failed = core.setup_failed(lab)
    if failed:
        print(f"\n{C['bad']}labctl: {lab.id}: {core.setup_text(failed)}{C['x']}\n"
              f"  The lab is only partly built. labctl reset {lab.id} starts it again from scratch; if a node fails "
              f"again, the machine may be short of memory, or the lab has a bug.", file=sys.stderr, flush=True)
    return failed


def cmd_start(a):
    if not getattr(a, "json", False):
        lab, _ = _start(a)
        return SETUP_FAILED_EXIT if setup_report(lab) else 0
    import contextlib
    import json
    out, lab_id = sys.stdout, a.lab
    try:
        with contextlib.redirect_stdout(sys.stderr):   # the progress lines; stdout stays one JSON line
            lab, w = _start(a)
    except LabError as e:
        print(json.dumps({"lab": lab_id, "ready": False, "error": str(e)}), file=out, flush=True)
        raise
    failed = setup_report(lab)
    print(json.dumps({"lab": lab.id, "topology": lab.clab_name, "containers": lab.containers(), "ready": True,
                      "bgp_converging": bool(w and w["state"] == "converging"), "bgp": w,
                      **({"setup_failed": failed} if failed else {})}), file=out, flush=True)
    return SETUP_FAILED_EXIT if failed else 0


def _start(a):
    """Deploy (or move a series on) and print the summary. Returns the running lab and its BGP wait
    state (peers.bgp_wait: None when there's nothing to wait for)."""
    lab = core.find_lab(a.lab)
    if getattr(a, "at", None):
        if not lab.series:
            raise LabError(f"{lab.id} is not part of a series; --at needs a series")
        lab = core.series_lab(lab, a.at)
        a.lab = lab.id
    errs = core.validate(lab)
    # workbook lint problems are for authors; only lab.yaml problems stop a deploy
    for e in (e for e in errs if e.startswith("README")):
        print(f"warning: {e}")
    errs = [e for e in errs if not e.startswith("README")]
    if errs:
        raise LabError("lab file has errors:\n  " + "\n  ".join(errs))
    from . import hostcheck   # settings a newer install.sh added, missing on this VM: warn, change nothing (#250)
    for line in hostcheck.warnings():
        print(line)
    others = core.running_labs() - {lab.clab_name}
    if getattr(a, "exclusive", False):
        for other in sorted(others):
            print(f"stopping running lab {other} (--exclusive)")
            _stop_running(other)
    elif others:
        make_room(lab, others, "stop" if getattr(a, "stop_others", False)
                  else "keep" if getattr(a, "keep_others", False) or getattr(a, "keep", False) else None)
    if lab.series and core.topo_up(lab):
        print(f"series {lab.series['id']} is up: moving to lab {lab.series['step']} ...")
    else:
        print(f"deploying {lab.clab_name} ({len(lab.nodes)} nodes, {len(lab.links)} links) ...")
    for done in priv.lab_start(lab):
        print(f"  applied the solution of {done}")
    if a.solved:
        cmd_solve(a)
    print(f"\n{C['b']}{lab.title}{C['x']} is up.")
    print(f"  workbook:  labctl show {lab.id}")
    print(f"  connect:   labctl connect {lab.id} <node>   (nodes: {', '.join(lab.nodes)})")
    print(f"  verify:    labctl check {lab.id}")
    print("  web UI:    labctl ui  ->  http://localhost:8080")
    now = core.current_lab(lab)
    print(f"  {core.containers_line(now)}   (docker exec, or labctl exec {lab.id} <node> --shell)")
    return now, bgp_hint(now, started=True)


def bgp_hint(lab, started: bool = False) -> dict | None:
    """The "BGP still converging" line while a lab's BGP sessions come up (peers.bgp_wait): start returns before
    they are, and routes are missing until then. Returns the wait state (None: nothing to wait for)."""
    from . import peers
    try:
        w = peers.bgp_wait(lab)
    except Exception:   # never fail a start or a status over the hint
        return None
    if w:
        more = ": routes and pings may fail until it's done (labctl status shows progress)" \
            if started and w["state"] == "converging" else ""
        print(f"{chr(10) if started else ''}  {C['dim']}{peers.bgp_text(w)}{more}{C['x']}")
    return w


SPARE_MB = 512   # room left over after a new lab's estimated memory (the web UI's Start keeps the same)


def _stop_running(name: str) -> None:
    try:
        priv.lab_destroy(core.find_lab(core.unscoped(name)))
    except LabError:
        pass


def _mem_free_mb() -> int | None:
    from . import resources
    try:
        return resources._meminfo()["MemAvailable"]
    except (OSError, KeyError, ValueError):
        return None


def make_room(lab, others: set[str], choice: str | None = None) -> list[str]:
    """Other labs keep running (Gitea #251). When the VM hasn't the memory for this lab, labctl names the
    running labs it would stop (largest first, until the estimate fits) and stops them only with approval
    (#501): choice "stop" (--stop-others) stops exactly those; "keep" (--keep-others) starts alongside them,
    at the risk of a slow or failed start; with neither, it asks on a terminal and otherwise refuses.
    Returns the names of the labs it stopped."""
    from . import resources
    free = _mem_free_mb()
    if free is None or core.topo_up(lab):   # a series moving on deploys nothing new
        return []
    need = resources.estimate_mb(lab)
    if need + SPARE_MB <= free:
        return []
    fp = resources._footprint()

    def size(name):
        try:
            return resources.estimate_mb(core.find_lab(core.unscoped(name)), fp)
        except LabError:
            return 0
    plan, est = [], free
    for other in sorted(others, key=lambda n: (-size(n), n)):
        if need + SPARE_MB <= est:
            break
        plan.append(other)
        est += size(other)
    print(f"{lab.id} needs about {need} MB (+{SPARE_MB} MB spare) and the VM has {free} MB free. "
          f"To make room, labctl would stop: " + ", ".join(f"{n} (~{size(n)} MB)" for n in plan))
    if choice is None:
        if not sys.stdin.isatty():
            raise LabError("not started: other labs would have to stop, and none is stopped without approval. "
                           "Run again with --stop-others to stop them, or --keep-others to start alongside them "
                           "at the risk of a slow or failed start.")
        ans = input("[s] stop them and start, [k] keep them and start anyway (may be slow or fail), "
                    "[c] cancel (default): ").strip().lower()
        choice = {"s": "stop", "k": "keep"}.get(ans[:1])
        if choice is None:
            raise LabError("not started (canceled); nothing was stopped")
    if choice == "keep":
        print(f"warning: starting {lab.id} alongside the running labs: with {free} MB free for about {need} MB "
              f"it may start slowly or fail")
        return []
    stopped = []
    for other in plan:
        print(f"stopping running lab {other} (approved; start it again later with: labctl start {other})")
        _stop_running(other)
        stopped.append(other)
    free = _mem_free_mb() or 0
    if need + SPARE_MB > free:
        print(f"warning: the VM still has only {free} MB free for {lab.id} (about {need} MB): it may start slowly or fail")
    return stopped


def cmd_stop(a):
    if a.lab is not None and not a.lab.strip():   # an unset shell variable is not "every lab" (#577)
        raise LabError("empty lab id: name a lab, or run labctl stop --all to stop them all")
    if not a.lab and not a.all:   # stopping every lab takes an explicit --all (#597)
        raise LabError("name a lab to stop, or run labctl stop --all to stop every running lab")
    targets = [core.find_lab(core.unscoped(x)) for x in core.running_labs()] if a.all else [core.find_lab(a.lab)]
    if not targets:
        print("no labs running")
    for lab in targets:
        print(f"destroying {lab.id} ...")
        for line in (priv.lab_destroy(lab) or "").splitlines():   # what containerlab left and labctl cleaned up (#623)
            if line.startswith(core.STOP_NOTE):
                print(line)


def cmd_reset(a):
    lab = core.find_lab(a.lab)
    priv.lab_destroy(lab)
    a.exclusive, a.solved = False, False
    return cmd_start(a)


def cmd_next(a):
    """Move a running series on to its next lab, without redeploying."""
    ups = [core.current_lab(core.find_lab(core.unscoped(r))) for r in core.running_labs()]
    ups = [l for l in ups if l.series and (not a.series or a.series in (l.series["id"], l.id))]
    if len(ups) != 1:
        raise LabError("no series running" if not ups else "several series running: name one (labctl next <series>)")
    lab = ups[0]
    if lab.series["step"] == len(lab.series["labs"]):
        raise LabError(f"{lab.id} is the last lab of {lab.series['id']}")
    a.lab, a.at, a.exclusive, a.solved = lab.series["id"], lab.series["step"] + 1, False, False
    return cmd_start(a)


def cmd_status(a):
    running = core.running_labs()
    if not running:
        print("no labs running  (labctl list, then labctl start <lab>)")
        return
    for rid in sorted(running):
        try:
            lab = core.current_lab(core.find_lab(core.unscoped(rid)))
        except LabError:
            print(f"{rid} (unknown lab)")
            continue
        at = f"  (lab {lab.series['step']} of {len(lab.series['labs'])} in {rid})" if lab.series else ""
        print(f"{C['b']}{lab.id}{C['x']}  {lab.title}{at}")
        print(f"  {C['dim']}{core.containers_line(lab)}{C['x']}")
        r = priv.docker_read(["ps", "--filter", f"label=containerlab={rid}", "--format",
                              "  {{.Names}}\t{{.Status}}"])
        print(r.stdout.rstrip())
        failed = core.setup_failed(lab)
        if failed:   # #1948: the lab came up partly built
            print(f"  {C['bad']}{core.setup_text(failed, tail=False)}{C['x']}  (labctl reset {lab.id} to start it again)")
        if core.is_running(lab, running):
            bgp_hint(lab)


def _lab_at(ref: str) -> core.Lab:
    """A lab; a series' own id means the lab that series is at (the VS Code canvas buttons name the series)."""
    lab = core.find_lab(ref)
    return core.current_lab(lab) if lab.series and ref == lab.series["id"] else lab


def cmd_check(a):
    lab = _lab_at(a.lab)
    results = core.run_checks(lab, wait=a.wait)
    if not results:
        print("this lab has no automated checks")
        return 0
    for r in results:
        mark = f"{C['ok']}PASS{C['x']}" if r["ok"] else f"{C['bad']}FAIL{C['x']}"
        print(f"  {mark}  [{r['node']}] {r['name']}")
        if not r["ok"]:
            if r["detail"]:
                print(f"        {C['dim']}{r['detail']}{C['x']}")
            if r["hint"]:
                print(f"        hint: {r['hint']}")
            if a.verbose:
                print(textwrap.indent(r["output"].rstrip(), "        | "))
    passed = sum(r["ok"] for r in results)
    print(f"\n  {passed}/{len(results)} checks passed")
    return 0 if passed == len(results) else 1


def cmd_link(a):
    lab = core.find_lab(a.lab)
    r = core.set_link(lab, a.end, a.state == "up")
    print(f"  {r['link']}: {a.state} (set {', '.join(r['changed'])})")


def cmd_solve(a):
    lab = _lab_at(a.lab)
    failed = []
    for node, r in core.solve(lab, getattr(a, "task", None)):
        state = "ok" if r.returncode == 0 else f"exit {r.returncode}"
        print(f"  applied solution to {node}: {state}")
        if r.returncode:
            print(textwrap.indent((r.stdout + r.stderr).strip(), "    "))
            failed.append(node)
    if failed:   # a node's solution that failed is a failed solve, not a quiet 0 (#1704)
        print(f"error: the solution failed on {', '.join(failed)}", file=sys.stderr)
        return 1


def cmd_connect(a):
    lab = core.find_lab(a.lab)
    k = lab.kind(a.node)
    shell = ["bash"] if a.shell else k.get("shell", ["sh"])
    if a.shell and core.is_frr(lab.nodes[a.node]["kind"]):
        shell = ["sh"]
    priv.node_execvp(lab, a.node, shell)


def cmd_traffic(a):
    from . import traffic
    lab = core.find_lab(a.lab)
    if a.action == "stop":
        traffic.stop(lab)
        print("crafted traffic stopped")
    elif a.action == "start":
        res = traffic.start(lab)
        if not res:
            print(f"{lab.id} has no crafted flows (traffic.generator in lab.yaml)")
        for node, what in res.items():
            print(f"  {node}: {what}")
    else:
        for fid, st in traffic.status(lab).items():
            s, r = st["send"] or {}, st["recv"] or {}
            line = f"{fid}: {st['from']} → {st['to']}  sent {s.get('sent', '-')} ({s.get('pps', '-')} pps)"
            if s.get("errors"):
                line += f", {s['errors']} send errors ({s.get('error')})"
            if r:
                line += (f"  received {r['received']}, lost {r['lost']}, reordered {r['reordered']}"
                         f", delay {r['delay_ms']} ms")
            print(line)


def cmd_exec(a):
    # argparse's REMAINDER swallows options written after the node (`exec lab r1 --shell ip a`),
    # so take labctl's own options and a `--` separator off the front of the command here (#37)
    for k, v in (("file", None), ("stdin", False), ("timeout", None), ("lines", False), ("shell", False)):
        if not hasattr(a, k):
            setattr(a, k, v)
    while a.command and (a.command[0] in ("--shell", "--lines", "--stdin", "--")
                         or a.command[0].split("=", 1)[0] in ("--file", "--timeout")):
        flag = a.command.pop(0)
        if flag == "--":
            break
        name, eq, val = flag[2:].partition("=")
        if name in ("file", "timeout"):
            if not eq:
                if not a.command:
                    raise LabError(f"--{name} needs a value")
                val = a.command.pop(0)
            setattr(a, name, val)
        else:
            setattr(a, name, True)
    if a.timeout is not None:
        try:
            a.timeout = int(a.timeout)
        except ValueError:
            raise LabError(f"--timeout {a.timeout!r}: give whole seconds, e.g. --timeout 300") from None
        if a.timeout <= 0:
            raise LabError("--timeout must be at least 1 second")
    block = None
    if a.file or a.stdin:
        if a.command:
            raise LabError("give the command either as arguments or with --file/--stdin, not both")
        if a.file in (None, "-"):
            block = sys.stdin.read()
        else:
            try:
                block = Path(a.file).expanduser().read_text()
            except OSError as e:
                raise LabError(f"--file {a.file}: {e.strerror}") from None
    elif not a.command:
        raise LabError("no command: labctl exec <lab> <node> \"<cmd>\" (or --file <path> / --stdin)")
    lab = core.find_lab(a.lab)
    via = "sh" if a.shell else None
    t = {"timeout": a.timeout} if a.timeout else {}   # defaults: 60 s for one command, 120 s for a block
    if block is not None:   # one session: SR Linux config that sr_cli refuses as one argument ("Newline not supported")
        r = core.run_lines(lab, a.node, block.rstrip("\n").split("\n"), via=via, **t)
    elif a.lines:   # each argument is one line, typed into one CLI session (enter candidate … commit now)
        r = core.run_lines(lab, a.node, a.command, via=via, **t)
    else:
        r = core.run(lab, a.node, " ".join(a.command), via=via, **t)
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr + ("\n" if r.stderr and not r.stderr.endswith("\n") else ""))
    return r.returncode


def _capture_target(a) -> tuple[str, str, str]:
    """(node, iface, filter) from `capture <lab> <node> <if> [filter]` or `capture <lab> <node:if> [filter]`."""
    node, iface, bpf = a.node, a.iface, a.filter
    if ":" in node:
        node, _, rest = node.partition(":")
        if iface is not None:          # with node:if, the second positional is the filter
            if bpf is not None:
                raise LabError("capture: give node:iface and at most one filter")
            bpf = iface
        iface = rest
    if not iface:
        raise LabError("capture: name the interface, as <node> <iface> or <node:iface>")
    if getattr(a, "bpf", None):
        if bpf:
            raise LabError("capture: give the filter once (positional or --filter)")
        bpf = a.bpf
    return node, iface, bpf or ""


def _solve_steps(lab, after: str) -> list[int | None]:
    """The solve() calls `--after` stands for: each per-task step up to and including task N, or the whole
    solution for `all`."""
    if after == "all":
        return [None]
    try:
        n = int(after)
    except ValueError:
        raise LabError(f"--after takes a task number or 'all', not {after!r}") from None
    tasks = core.solution_tasks(lab)
    if not tasks:
        raise LabError(f"lab {lab.id} has no per-task solution steps (solution/task<N>/); use --after all")
    steps = [t for t in tasks if t <= n]
    if not steps:
        raise LabError(f"lab {lab.id} has no solution steps up to task {n} (per-task steps: {sorted(tasks)})")
    return steps


def pcap_count(path) -> int:
    """Packets in a classic pcap file (0 for an empty or headerless one); a cut-off last record isn't counted."""
    import struct
    data = Path(path).read_bytes()
    if len(data) < 24:
        return 0
    magic = data[:4]
    end = {b"\xd4\xc3\xb2\xa1": "<", b"\x4d\x3c\xb2\xa1": "<",
           b"\xa1\xb2\xc3\xd4": ">", b"\xa1\xb2\x3c\x4d": ">"}.get(magic)
    if end is None:
        raise ValueError(f"{path}: not a pcap file")
    n, off = 0, 24
    while off + 16 <= len(data):
        incl = struct.unpack_from(end + "I", data, off + 8)[0]
        if off + 16 + incl > len(data):
            break
        n, off = n + 1, off + 16 + incl
    return n


def _wait_listening(proc, timeout: float = 15) -> str:
    """Wait for tcpdump's 'listening on' line on stderr, so packets sent after this are caught."""
    import select
    import time
    seen, deadline = b"", time.monotonic() + timeout
    while b"listening on" not in seen and time.monotonic() < deadline:
        if proc.poll() is not None:
            break
        r, _, _ = select.select([proc.stderr], [], [], 0.2)
        if r:
            chunk = os.read(proc.stderr.fileno(), 4096)
            if not chunk:
                break
            seen += chunk
    return seen.decode(errors="replace")


def _apply_steps(lab, steps) -> bool:
    ok = True
    for step in steps:
        for node, r in core.solve(lab, step):
            state = "ok" if r.returncode == 0 else f"exit {r.returncode}"
            print(f"  applied solution to {node}: {state}")
            if r.returncode:
                ok = False
                print(textwrap.indent((r.stdout + r.stderr).strip(), "    "))
    return ok


def cmd_capture(a):
    import time
    lab = core.find_lab(a.lab)
    node, iface, bpf = _capture_target(a)
    after, during, seconds = getattr(a, "after", None), getattr(a, "during", False), getattr(a, "seconds", 0) or 0
    if during and after is None:
        raise LabError("--during goes with --after <task>")
    steps = _solve_steps(lab, after) if after is not None else []
    if after is not None and not seconds and not a.count:
        seconds = 30            # a check run by an agent must end on its own
    out = a.write
    if after is not None and not out:   # a saved capture is the point of --after: default under .run/<lab>/captures/
        d = lab.run_dir / "captures"
        d.mkdir(parents=True, exist_ok=True)
        out = str(d / f"{node}_{iface}_after{after}{'_during' if during else ''}_{time.strftime('%Y%m%d-%H%M%S')}.pcap")

    if after is not None and not during and not _apply_steps(lab, steps):
        print("solution step failed: not capturing", file=sys.stderr)
        return 1
    f = open(out, "wb") if out else None
    proc = None
    try:
        proc = priv.capture_open(lab, node, iface, "tcpdump", bpf=bpf, pcap=bool(out), count=a.count,
                                 stdout=f or None, stderr=subprocess.PIPE if f else None)
        if f:
            # stdout, not tcpdump -w <file>: labctl writes the file, so tcpdump's own write limits (AppArmor,
            # dropped privileges) can't leave an empty pcap behind (Q83)
            msg = _wait_listening(proc)
            if proc.poll() is not None:
                print(msg.strip() or f"tcpdump exited {proc.returncode}", file=sys.stderr)
                return 1
            print(f"capturing {node}:{iface}{f' ({bpf})' if bpf else ''} to {out}")
        ok = True
        if during:
            ok = _apply_steps(lab, steps)
        try:
            proc.wait(timeout=seconds or None)
        except subprocess.TimeoutExpired:
            pass
        except KeyboardInterrupt:
            pass
    finally:
        if proc is not None and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        if f:
            f.close()
    if out:
        n = pcap_count(out)
        print(f"{n} packet{'s' if n != 1 else ''} in {out}")
        if n == 0:
            print("nothing captured: check the interface, the filter and --seconds", file=sys.stderr)
            return 1
    return 0 if ok else 1


def cmd_ui(a):
    from .ui_server import serve
    serve(a.host, a.port)


def cmd_new(a):
    from .scaffold import new_lab
    path = new_lab(a.where, a.title or a.where.split("/")[-1], a.kind, a.routers, series=a.series)
    lab = core.load_lab(path)
    print(f"created {path} (id {lab.id})\n  edit lab.yaml, configs/ and README.md, then: labctl validate {lab.id}")


def cmd_export(a):
    from . import packs
    data, name = packs.export(a.ref, a.as_id)
    out = Path(a.output) if a.output else Path.cwd() / name
    if out.is_dir():
        out = out / name
    out.write_bytes(data)
    print(f"wrote {out} ({len(data) // 1024 + 1} KB). Share it; others add it with: labctl import {out.name}")


def _print_review(r: dict) -> None:
    print(f"{C['b']}{r['title']}{C['x']}  (pack {r['id']}{', version ' + str(r['version']) if r.get('version') else ''}"
          f"{', license ' + r['license'] if r.get('license') else ''}): {len(r['labs'])} labs, {r['scripts']} scripts")
    for l in r["labs"]:
        print(f"  {l['id']}  {C['dim']}{l['title']} · {l['nodes']} nodes{C['x']}")
    for lid, ps in r["problems"].items():
        for x in ps:
            print(f"  {C['bad']}problem{C['x']} {lid}: {x}")
    if r["asks"]:
        print(f"{C['bad']}It asks for settings that reach outside its own containers:{C['x']}")
        for lid, xs in r["asks"].items():
            for x in xs:
                print(f"  {lid}: {x}")
    print(f"{C['dim']}A lab runs its own scripts and commands in its nodes: import packs only from people you trust.{C['x']}")


def cmd_import(a):
    from . import packs
    src = a.source
    data = packs.fetch(src) if re.match(r"^https?://", src, re.I) else Path(src).expanduser().read_bytes()
    r = packs.stage(data, a.as_id)
    _print_review(r)
    if r["reserved"]:
        packs.discard(r["token"])
        raise LabError(f"'{r['id']}' is your own labs' pack: import it with --as <another-id>")
    if r["exists"] and not a.replace:
        packs.discard(r["token"])
        raise LabError(f"a pack called '{r['id']}' is already installed: add --replace, or --as <another-id>")
    if r["asks"] and not a.allow:
        packs.discard(r["token"])
        raise LabError("not imported: add --allow if you trust it with those settings")
    if not a.yes and sys.stdin.isatty():
        if input("Import it? [y/N] ").strip().lower() not in ("y", "yes"):
            packs.discard(r["token"])
            print("not imported")
            return 1
    done = packs.commit(r["token"], replace=a.replace, allow=a.allow)
    print(f"{C['ok']}imported{C['x']} {done['id']} into {done['path']}: {len(done['labs'])} labs (labctl list {done['id']})")
    if done.get("allow_note"):
        print(f"{C['bad']}note{C['x']} {done['allow_note']}")


def cmd_plugins(a):
    from . import plugins
    d = plugins.listing()
    if not d["plugins"] and not d["errors"]:
        print("no plugins installed")
    for p in d["plugins"]:
        print(f"{p['name']:<16} {', '.join(p['kinds']):<28} {p['title']}")
    for k, e in sorted(d["errors"].items()):
        print(f"{C['bad']}not loaded{C['x']} {k}: {e}")
    return 0


def _params(pairs: list[str]) -> dict:
    out = {}
    for kv in pairs or []:
        if "=" not in kv:
            raise LabError(f"--param takes key=value, not '{kv}'")
        k, v = kv.split("=", 1)
        out[k.strip()] = v
    return out


def cmd_import_from(a):
    from . import plugins
    done = plugins.import_from(a.plugin, _params(a.param), replace=a.replace, allow=a.allow)
    print(f"{C['ok']}imported{C['x']} {done['id']} into {done['path']}: {len(done['labs'])} labs (labctl list {done['id']})")
    if done.get("allow_note"):
        print(f"{C['bad']}note{C['x']} {done['allow_note']}")


def cmd_lessons(a):
    from . import plugins
    r = plugins.lessons(a.lab, a.generator)
    print(f"{C['ok']}saved{C['x']} {r['id']}: {', '.join(r['changed']) or 'nothing changed'}")


def cmd_packs(a):
    from . import packs
    if a.remove:
        packs.remove(a.remove)
        print(f"removed pack {a.remove}")
        return
    if a.allow:
        r = priv.pack_allow(a.allow)
        if r is None:
            print(f"pack {a.allow}: nothing to record (the root helper is off)")
        else:
            print(f"allowed pack {a.allow}: " + (", ".join(f"{k} ({len(v)})" for k, v in r["labs"].items())
                                                  or "it asks for nothing beyond the policy"))
        return
    labs = core.all_labs(include_off=True)
    for d in core.pack_dirs():
        meta = core._yaml(d / "pack.yaml")
        n = sum(1 for l in labs if l.path.is_relative_to(d))
        print(f"{d.name:16} {n:3} labs  {meta.get('title', '')}  {C['dim']}{d}{C['x']}")


def cmd_prompt(a):
    from .scaffold import authoring_prompt
    text = authoring_prompt(a.describe or "<describe the lab you want here>")
    if a.gemini:
        gem = shutil.which("gemini")
        if not gem:
            raise LabError("gemini CLI not found; install with: npm install -g @google/gemini-cli")
        os.execvp(gem, [gem, "-p", text])
    print(text)


def version_line() -> str:
    """`PYITE 0.2.0 (commit 1a2b3c4d)`: the release from VERSION and, when PYITE is a git checkout (on the
    host, or in the VM on Windows), the commit. Put it in every report (USER_GUIDE "Getting help")."""
    f = core.REPO / "VERSION"
    version = f.read_text().strip() if f.exists() else "unknown"
    try:
        r = subprocess.run(["git", "-c", "safe.directory=*", "-C", str(core.REPO), "rev-parse", "--short=8", "HEAD"],
                           capture_output=True, text=True, timeout=5)
        sha = r.stdout.strip() if r.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        sha = ""
    return f"PYITE {version}" + (f" (commit {sha})" if sha else "")


class _Version(argparse.Action):
    def __call__(self, parser, namespace, values, option_string=None):
        print(version_line())
        parser.exit()


def build_parser():
    p = argparse.ArgumentParser(
        prog="labctl", description="PYITE lab controller",
        epilog=f"{core.PREFIX_ENV}=<name> (1-12 lowercase letters/digits) runs labs under a per-session name "
               f"(<name>--<lab>), so several sessions (agents, CI) can run the same lab at once; such a "
               f"session sees and stops only its own labs. Unset: the usual names.")
    p.add_argument("--version", action=_Version, nargs=0, help="print the release and the commit, then exit")
    sub = p.add_subparsers(dest="cmd")

    s = sub.add_parser("list", help="list labs"); s.add_argument("module", nargs="?"); s.set_defaults(fn=cmd_list)
    s = sub.add_parser("show", help="print a lab's workbook"); s.add_argument("lab"); s.set_defaults(fn=cmd_show)
    s = sub.add_parser("validate", help="lint lab files"); s.add_argument("labs", nargs="*")
    s.add_argument("--strict", action="store_true", help="fail on warnings too, not just errors")
    s.set_defaults(fn=cmd_validate)
    s = sub.add_parser("render", help="print the generated containerlab topology"); s.add_argument("lab"); s.set_defaults(fn=cmd_render)
    s = sub.add_parser("clab", help="a lab's containerlab topology (<id>.clab.yml): print, --write or --migrate it")
    s.add_argument("lab")
    g = s.add_mutually_exclusive_group()
    g.add_argument("--write", action="store_true", help="write it again (after configs or the workbook change), with the lab guide")
    g.add_argument("--migrate", action="store_true", help="move a lab.yaml topology: into <id>.clab.yml")
    g.add_argument("--check", action="store_true", help="exit 1 if the committed file isn't what --write writes")
    s.set_defaults(fn=cmd_clab)
    s = sub.add_parser("guide", help="a lab's workbook as a containerlab lab guide (.clab.md) and canvas buttons")
    s.add_argument("lab"); s.add_argument("--write", action="store_true", help="write the files next to the lab's .clab.yml")
    s.set_defaults(fn=cmd_guide)
    s = sub.add_parser("agent", help="keep lab state right when labs are deployed or destroyed outside labctl "
                                     "(the containerlab VS Code extension)")
    s.set_defaults(fn=cmd_agent)
    s = sub.add_parser("rootd", help="the root helper (ADR-0022, root_helper: on): serve the web server's root actions "
                                     "on a Unix socket")
    s.add_argument("--socket", help="listen here instead of systemd's socket or /run/pyite/rootd.sock")
    s.set_defaults(fn=cmd_rootd)

    s = sub.add_parser("start", help="deploy a lab (other running labs keep running; none is stopped without approval)",
                       description="Deploy a lab. Other running labs keep running. When the VM hasn't the memory "
                                   "for this one, labctl names the labs it would stop (largest first) and asks; "
                                   "--stop-others approves stopping them, --keep-others starts alongside them at "
                                   "the risk of a slow or failed start. Without a terminal and without either, it "
                                   "refuses.")
    s.add_argument("lab"); s.add_argument("--solved", action="store_true", help="also apply the solution")
    s.add_argument("--at", type=int, help="for a series: start at lab N (earlier labs' solutions applied)")
    s.add_argument("--exclusive", action="store_true", help="stop every other running lab first")
    s.add_argument("--stop-others", action="store_true",
                   help="if memory is short, stop the labs labctl names (largest first) without asking")
    s.add_argument("--keep-others", action="store_true",
                   help="if memory is short, start anyway alongside the other labs (may be slow or fail)")
    s.add_argument("--keep", action="store_true", help="same as --keep-others (older scripts)")
    s.add_argument("--json", action="store_true",
                   help='for scripts: the progress goes to stderr and stdout gets one JSON line, {"lab", '
                        '"containers", "ready", "bgp_converging", "bgp"} ("error" when it failed); exit 0 '
                        "only when the deploy succeeded")
    s.set_defaults(fn=cmd_start)
    s = sub.add_parser("next", help="move a running series on to its next lab (no redeploy)")
    s.add_argument("series", nargs="?"); s.set_defaults(fn=cmd_next)
    s = sub.add_parser("stop", help="destroy a lab (--all: every running lab of this session)")
    s.add_argument("lab", nargs="?"); s.add_argument("--all", action="store_true"); s.set_defaults(fn=cmd_stop)
    s = sub.add_parser("reset", help="redeploy a lab from its starting configs"); s.add_argument("lab"); s.set_defaults(fn=cmd_reset)
    s = sub.add_parser("status", help="show running labs"); s.set_defaults(fn=cmd_status)

    s = sub.add_parser("check", help="run a lab's verification checks")
    s.add_argument("lab"); s.add_argument("--wait", type=int, default=0, help="retry failures for N seconds")
    s.add_argument("-v", "--verbose", action="store_true"); s.set_defaults(fn=cmd_check)
    s = sub.add_parser("link", help="take a link down or bring it back up, like pulling a cable")
    s.add_argument("lab"); s.add_argument("end", help="either end, e.g. r1:e1-1, or the link id")
    s.add_argument("state", choices=["up", "down"]); s.set_defaults(fn=cmd_link)
    s = sub.add_parser("solve", help="apply the reference solution to a running lab"); s.add_argument("lab")
    s.add_argument("--task", type=int, help="apply only this task's step (labs with solution/task<N>/ folders)")
    s.set_defaults(fn=cmd_solve)

    s = sub.add_parser("connect", help="open a node's CLI"); s.add_argument("lab"); s.add_argument("node")
    s.add_argument("--shell", action="store_true", help="Linux shell instead of the router CLI"); s.set_defaults(fn=cmd_connect)
    s = sub.add_parser("exec", help="run one command on a node"); s.add_argument("lab"); s.add_argument("node")
    s.description = ("Run a command on a node: in its router CLI (vtysh, sr_cli), or with --shell in its Linux "
                     "shell (sh on FRR, bash elsewhere) for tcpdump, tc, ip. Options may come before or after "
                     "the node; `--` ends them. Exit code is the command's (124 on timeout).")
    s.epilog = ('examples:  labctl exec bgp-ebgp r1 "show bgp summary"\n'
                '           labctl exec bgp-ebgp r1 --shell "ip -br addr"\n'
                '           labctl exec srl-lab srl1 --file srl1.cfg     (enter candidate ... commit now)\n'
                '           cat r1.conf | labctl exec bgp-ebgp r1 --stdin --timeout 300')
    s.formatter_class = argparse.RawDescriptionHelpFormatter
    s.add_argument("--shell", action="store_true",
                   help="the node's Linux shell (sh on FRR, bash elsewhere) instead of the router CLI")
    s.add_argument("--lines", action="store_true",
                   help="each argument is one line of a block, typed into one session of the node's CLI")
    s.add_argument("--file", metavar="PATH",
                   help="send this file's lines through one CLI session (a multi-line config block); "
                        "with --shell, run it as a shell script. '-' reads stdin")
    s.add_argument("--stdin", action="store_true", help="like --file, from standard input")
    s.add_argument("--timeout", metavar="N", help="give up after N seconds (default 60; 120 for a block)")
    s.add_argument("command", nargs=argparse.REMAINDER); s.set_defaults(fn=cmd_exec)
    s = sub.add_parser("traffic", help="crafted traffic (flows with traffic.generator): start, stop, status")
    s.add_argument("lab"); s.add_argument("action", nargs="?", default="status", choices=["start", "stop", "status"])
    s.set_defaults(fn=cmd_traffic)
    from . import videos; videos.add_parser(sub)   # labctl videos list|get|rm (pyite videos, the installers)
    from . import move; move.add_parser(sub)   # labctl move: a lesson to another module, a module to another area (#1489)
    from . import flowgen; flowgen.add_parser(sub)   # labctl flows list|capture (the viewer's flow skeletons)
    s = sub.add_parser("capture", help="tcpdump a node interface (or -o file.pcap; --after N solves first)")
    s.add_argument("lab"); s.add_argument("node", help="node, or node:iface")
    s.add_argument("iface", nargs="?"); s.add_argument("filter", nargs="?", help='BPF filter, e.g. "tcp port 179"')
    s.add_argument("--filter", dest="bpf", help="BPF filter (instead of the positional one)")
    s.add_argument("-w", "-o", "--write", "--output", dest="write", help="save a pcap here")
    s.add_argument("-c", "--count", type=int, default=0, help="stop after N packets")
    s.add_argument("--seconds", type=int, default=0, help="stop after N seconds, counted once the solution is applied (--after alone: 30)")
    s.add_argument("--after", metavar="TASK", help="first apply the solution up to and including this task "
                   "(or 'all'), then capture; saves under .run/<lab>/captures/ unless -o")
    s.add_argument("--during", action="store_true", help="with --after: start capturing before the solution is "
                   "applied, so the task's own packets are caught")
    s.set_defaults(fn=cmd_capture)

    s = sub.add_parser("ui", help="web UI: topology, captures, configs, LLDP, workbook")
    s.add_argument("--host", default="127.0.0.1"); s.add_argument("--port", type=int, default=8080); s.set_defaults(fn=cmd_ui)

    s = sub.add_parser("new", help="scaffold a new lab")
    s.add_argument("where", help="<slug> for your own lab (packs/my/), <module>/<slug> for a course lab, "
                   "<module>/<series>/<slug> for a series step")
    s.add_argument("--series", action="store_true",
                   help="with <module>/<series>/<slug>: make a new series, <slug> its first step")
    s.add_argument("--title"); s.add_argument("--kind", default="frr", choices=["frr", "srl"])
    s.add_argument("--routers", type=int, default=2); s.set_defaults(fn=cmd_new)
    s = sub.add_parser("export", help="write a lab, its series, or a whole pack as one file to share")
    s.add_argument("ref", help="a lab id (a series step exports the whole series) or a pack id (e.g. my)")
    s.add_argument("-o", "--output", help="file or folder to write (default: ./<pack>.pyite.tgz)")
    s.add_argument("--as", dest="as_id", help="pack id inside the file (default: from the lab or pack)")
    s.set_defaults(fn=cmd_export)
    s = sub.add_parser("import", help="add a shared pack of labs from a file or an http(s) address")
    s.add_argument("source", help="a .pyite.tgz file or an http(s):// address")
    s.add_argument("--as", dest="as_id", help="install under another pack id")
    s.add_argument("--replace", action="store_true", help="replace an installed pack of the same id")
    s.add_argument("--allow", action="store_true", help="accept settings that reach outside the lab's containers")
    s.add_argument("-y", "--yes", action="store_true", help="don't ask before importing")
    s.set_defaults(fn=cmd_import)
    s = sub.add_parser("plugins", help="list installed plugins (importers, lesson generators, panels)")
    s.set_defaults(fn=cmd_plugins)
    s = sub.add_parser("import-from", help="build a pack with a plugin's importer; installed only if every lab validates")
    s.add_argument("plugin"); s.add_argument("--param", action="append", metavar="KEY=VALUE", help="an importer parameter (repeatable)")
    s.add_argument("--replace", action="store_true", help="replace an installed pack of the same id")
    s.add_argument("--allow", action="store_true", help="accept settings that reach outside the lab's containers")
    s.set_defaults(fn=cmd_import_from)
    s = sub.add_parser("lessons", help="rewrite a pack lab's workbook with a plugin's lesson generator (kept only if it validates)")
    s.add_argument("lab"); s.add_argument("--generator", required=True); s.set_defaults(fn=cmd_lessons)
    s = sub.add_parser("packs", help="list installed packs, or remove one")
    s.add_argument("--remove", metavar="PACK", help="delete an installed pack (not your own labs)")
    s.add_argument("--allow", metavar="PACK", help="allow an installed pack's settings beyond the root helper's "
                   "topology policy (ADR-0022), as you did at import")
    s.set_defaults(fn=cmd_packs)
    s = sub.add_parser("prompt", help="print an LLM prompt that writes a lab for you (Gemini, Claude...)")
    s.add_argument("describe", nargs="?"); s.add_argument("--gemini", action="store_true", help="send it to the gemini CLI")
    s.set_defaults(fn=cmd_prompt)
    return p


def main(argv=None):
    p = build_parser()
    a = p.parse_args(argv)
    if not getattr(a, "fn", None):
        p.print_help()
        return 0
    # with root_helper on, root work goes to the helper (ADR-0022): only the helper itself and the event follower
    # still run as root here
    needs_root = a.cmd not in NO_ROOT and (a.cmd in HELPER_ROOT or not priv.remote())
    if needs_root and os.geteuid() != 0:
        # keep PYITE_PACKS, or a pack outside packs/ lists fine but can't be started; PYITE_LAB_PREFIX, or
        # a session's labs would start under the shared names (#252)
        env = [k for k in ("PYITE_PACKS", core.PREFIX_ENV, "PYITE_ROOT_HELPER") if os.environ.get(k)]
        keep = [f"--preserve-env={','.join(env)}"] if env else []
        os.execvp("sudo", ["sudo", *keep, sys.executable, os.path.realpath(sys.argv[0]), *sys.argv[1:]])
    core.share_run_dir()   # .run stays the learner's to clean up, though labctl runs as root
    try:
        return a.fn(a) or 0
    except LabError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130

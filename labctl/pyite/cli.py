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

from . import core
from .core import LabError

NO_ROOT = {"list", "show", "validate", "render", "new", "prompt", "export", "import", "packs", None}

C = {"ok": "\033[32m", "bad": "\033[31m", "dim": "\033[2m", "b": "\033[1m", "x": "\033[0m"}
if not sys.stdout.isatty():
    C = {k: "" for k in C}


def cmd_list(a):
    running = core.running_labs() if core.which("docker") and os.geteuid() == 0 else set()
    module = None
    for lab in core.all_labs():
        s = lab.summary()
        if a.module and not s["module"].startswith(a.module):
            continue
        if s["module"] != module:
            module = s["module"]
            print(f"\n{C['b']}{module}{C['x']}")
        state = f" {C['ok']}[running]{C['x']}" if core.is_running(lab, running) else ""
        dur = f"{s['duration']}m" if s["duration"] else ""
        print(f"  {lab.id:<34} {s['level']:<13} {dur:>5}  {lab.title}{state}")
    if core.BROKEN:   # a lab whose file doesn't parse must not just vanish from the list (#17)
        print(f"\n{C['bad']}{len(core.BROKEN)} lab files don't load (labctl validate shows them):{C['x']}")
        for name, err in sorted(core.BROKEN.items()):
            print(f"  labs/{name}: {err}")
    off = core.kinds_off()
    if off:
        n = len(core.all_labs(include_off=True)) - len(core.all_labs())
        print(f"\n{C['dim']}{n} labs not listed: they need {', '.join(sorted(off))}, which this install leaves out "
              f"(sudo scripts/install.sh --with-srlinux adds it back).{C['x']}")
    print()


def cmd_show(a):
    lab = core.find_lab(a.lab)
    text = lab.readme()
    pager = shutil.which("glow") or shutil.which("less")
    if sys.stdout.isatty() and pager:
        subprocess.run([pager] + (["-R"] if pager.endswith("less") else []), input=text, text=True)
    else:
        print(text)


def cmd_validate(a):
    labs = []
    for x in a.labs:
        if x == "checkins" or x.startswith("checkin:"):
            continue
        lab = core.find_lab(x)   # a series name validates every lab in it
        labs += core.load_series(lab.series["path"]) if lab.series and x == lab.series["id"] else [lab]
    labs = labs or ([] if a.labs else core.all_labs(include_off=True))   # validate every lab, run or not
    bad = 0
    glossary = core.yaml.load(core.GLOSSARY.read_text(), Loader=core._FAST) or {}
    from . import resources
    fp = resources._footprint()
    for lab in labs:
        errs = core.validate(lab)
        mark = f"{C['ok']}ok{C['x']}" if not errs else f"{C['bad']}FAIL{C['x']}"
        sz = resources.lab_size(lab, fp) if lab.nodes else None
        size = f"  {C['dim']}size {sz['size']} (~{sz['need_mb'] / 1024:.1f} GB of nodes){C['x']}" if sz else ""
        print(f"{mark:>12}  {lab.id}{size}")
        for e in errs:
            print(f"              - {e}")
        for w in core.glossary_lint(lab, glossary):   # warnings: they don't fail the lab
            print(f"              {C['dim']}warn: {w}{C['x']}")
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
    if not a.labs:
        for name, err in core.BROKEN.items():
            mark = f"{C['bad']}FAIL{C['x']}"
            print(f"{mark:>12}  labs/{name}\n              - does not load: {err}")
            bad += 1
    return 1 if bad else 0


def cmd_render(a):
    lab = core.find_lab(a.lab)
    print(core.render(lab).read_text())


def cmd_start(a):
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
    others = core.running_labs() - {lab.clab_name}
    if others and not a.keep:
        for other in others:
            print(f"stopping running lab {other} (use --keep to run several at once)")
            try:
                core.destroy(core.find_lab(other))
            except LabError:
                pass
    if lab.series and core.topo_up(lab):
        print(f"series {lab.series['id']} is up: moving to lab {lab.series['step']} ...")
    else:
        print(f"deploying {lab.clab_name} ({len(lab.nodes)} nodes, {len(lab.links)} links) ...")
    for done in core.start(lab):
        print(f"  applied the solution of {done}")
    if a.solved:
        cmd_solve(a)
    print(f"\n{C['b']}{lab.title}{C['x']} is up.")
    print(f"  workbook:  labctl show {lab.id}")
    print(f"  connect:   labctl connect {lab.id} <node>   (nodes: {', '.join(lab.nodes)})")
    print(f"  verify:    labctl check {lab.id}")
    print("  web UI:    labctl ui  ->  http://localhost:8080")


def cmd_stop(a):
    targets = [core.find_lab(x) for x in core.running_labs()] if a.all or not a.lab else [core.find_lab(a.lab)]
    if not targets:
        print("no labs running")
    for lab in targets:
        print(f"destroying {lab.id} ...")
        core.destroy(lab)


def cmd_reset(a):
    lab = core.find_lab(a.lab)
    core.destroy(lab)
    a.keep, a.solved = True, False
    cmd_start(a)


def cmd_next(a):
    """Move a running series on to its next lab, without redeploying."""
    ups = [core.current_lab(core.find_lab(r)) for r in core.running_labs()]
    ups = [l for l in ups if l.series and (not a.series or a.series in (l.series["id"], l.id))]
    if len(ups) != 1:
        raise LabError("no series running" if not ups else "several series running: name one (labctl next <series>)")
    lab = ups[0]
    if lab.series["step"] == len(lab.series["labs"]):
        raise LabError(f"{lab.id} is the last lab of {lab.series['id']}")
    a.lab, a.at, a.keep, a.solved = lab.series["id"], lab.series["step"] + 1, True, False
    cmd_start(a)


def cmd_status(a):
    running = core.running_labs()
    if not running:
        print("no labs running  (labctl list, then labctl start <lab>)")
        return
    for rid in sorted(running):
        try:
            lab = core.current_lab(core.find_lab(rid))
        except LabError:
            print(f"{rid} (unknown lab)")
            continue
        at = f"  (lab {lab.series['step']} of {len(lab.series['labs'])} in {rid})" if lab.series else ""
        print(f"{C['b']}{lab.id}{C['x']}  {lab.title}{at}")
        r = core.sh(["docker", "ps", "--filter", f"label=containerlab={rid}", "--format",
                     "  {{.Names}}\t{{.Status}}"])
        print(r.stdout.rstrip())


def cmd_check(a):
    lab = core.find_lab(a.lab)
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
    lab = core.find_lab(a.lab)
    for node, r in core.solve(lab, getattr(a, "task", None)):
        state = "ok" if r.returncode == 0 else f"exit {r.returncode}"
        print(f"  applied solution to {node}: {state}")
        if r.returncode:
            print(textwrap.indent((r.stdout + r.stderr).strip(), "    "))


def cmd_connect(a):
    lab = core.find_lab(a.lab)
    k = lab.kind(a.node)
    shell = ["bash"] if a.shell else k.get("shell", ["sh"])
    if a.shell and lab.nodes[a.node]["kind"] == "frr":
        shell = ["sh"]
    os.execvp("docker", ["docker", "exec", "-it", lab.container(a.node), *shell])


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
    # so take --shell, --lines and a `--` separator off the front of the command here (#37)
    while a.command and a.command[0] in ("--shell", "--lines", "--"):
        flag = a.command.pop(0)
        if flag == "--":
            break
        setattr(a, flag[2:], True)
    lab = core.find_lab(a.lab)
    if a.lines:   # each argument is one line, typed into one CLI session (enter candidate … commit now)
        r = core.run_lines(lab, a.node, a.command)
    else:
        r = core.run(lab, a.node, " ".join(a.command), via="sh" if a.shell else None)
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    return r.returncode


def cmd_capture(a):
    lab = core.find_lab(a.lab)
    argv = core.tcpdump_argv(lab, a.node, a.iface, a.filter or "", pcap=bool(a.write), count=a.count)
    if a.write:
        with open(a.write, "wb") as f:
            print(f"writing {a.write} (Ctrl-C to stop)")
            try:
                subprocess.run(argv, stdout=f)
            except KeyboardInterrupt:
                pass
    else:
        try:
            subprocess.run(argv)
        except KeyboardInterrupt:
            pass


def cmd_ui(a):
    from .ui_server import serve
    serve(a.host, a.port)


def cmd_new(a):
    from .scaffold import new_lab
    path = new_lab(a.where, a.title or a.where.split("/")[-1], a.kind, a.routers)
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
          f"{', licence ' + r['license'] if r.get('license') else ''}): {len(r['labs'])} labs, {r['scripts']} scripts")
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


def cmd_packs(a):
    from . import packs
    if a.remove:
        packs.remove(a.remove)
        print(f"removed pack {a.remove}")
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


def build_parser():
    p = argparse.ArgumentParser(prog="labctl", description="PYITE lab controller")
    version = (core.REPO / "VERSION").read_text().strip() if (core.REPO / "VERSION").exists() else "unknown"
    p.add_argument("--version", action="version", version=f"PYITE {version}")
    sub = p.add_subparsers(dest="cmd")

    s = sub.add_parser("list", help="list labs"); s.add_argument("module", nargs="?"); s.set_defaults(fn=cmd_list)
    s = sub.add_parser("show", help="print a lab's workbook"); s.add_argument("lab"); s.set_defaults(fn=cmd_show)
    s = sub.add_parser("validate", help="lint lab files"); s.add_argument("labs", nargs="*"); s.set_defaults(fn=cmd_validate)
    s = sub.add_parser("render", help="print the generated containerlab topology"); s.add_argument("lab"); s.set_defaults(fn=cmd_render)

    s = sub.add_parser("start", help="deploy a lab (stops other running labs)")
    s.add_argument("lab"); s.add_argument("--solved", action="store_true", help="also apply the solution")
    s.add_argument("--at", type=int, help="for a series: start at lab N (earlier labs' solutions applied)")
    s.add_argument("--keep", action="store_true", help="keep other labs running"); s.set_defaults(fn=cmd_start)
    s = sub.add_parser("next", help="move a running series on to its next lab (no redeploy)")
    s.add_argument("series", nargs="?"); s.set_defaults(fn=cmd_next)
    s = sub.add_parser("stop", help="destroy a lab (default: all running)")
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
    s.add_argument("--shell", action="store_true")
    s.add_argument("--lines", action="store_true",
                   help="each argument is one line of a block, typed into one session of the node's CLI")
    s.add_argument("command", nargs=argparse.REMAINDER); s.set_defaults(fn=cmd_exec)
    s = sub.add_parser("traffic", help="crafted traffic (flows with traffic.generator): start, stop, status")
    s.add_argument("lab"); s.add_argument("action", nargs="?", default="status", choices=["start", "stop", "status"])
    s.set_defaults(fn=cmd_traffic)
    from . import flowgen; flowgen.add_parser(sub)   # labctl flows list|capture (the viewer's flow skeletons)
    s = sub.add_parser("capture", help="tcpdump a node interface (or -w file.pcap)")
    s.add_argument("lab"); s.add_argument("node"); s.add_argument("iface")
    s.add_argument("filter", nargs="?", help='BPF filter, e.g. "tcp port 179"')
    s.add_argument("-w", "--write"); s.add_argument("-c", "--count", type=int, default=0); s.set_defaults(fn=cmd_capture)

    s = sub.add_parser("ui", help="web UI: topology, captures, configs, LLDP, workbook")
    s.add_argument("--host", default="127.0.0.1"); s.add_argument("--port", type=int, default=8080); s.set_defaults(fn=cmd_ui)

    s = sub.add_parser("new", help="scaffold a new lab")
    s.add_argument("where", help="<slug> for your own lab (packs/my/), or <NN-module>/<NN-slug> for a course lab")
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
    s = sub.add_parser("packs", help="list installed packs, or remove one")
    s.add_argument("--remove", metavar="PACK", help="delete an installed pack (not your own labs)")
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
    if a.cmd not in NO_ROOT and os.geteuid() != 0:
        # keep PYITE_PACKS, or a pack outside packs/ lists fine but can't be started
        keep = ["--preserve-env=PYITE_PACKS"] if os.environ.get("PYITE_PACKS") else []
        os.execvp("sudo", ["sudo", *keep, sys.executable, os.path.realpath(sys.argv[0]), *sys.argv[1:]])
    try:
        return a.fn(a) or 0
    except LabError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130

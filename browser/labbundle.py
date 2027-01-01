"""The labs of the browser preview, made from the same lab folders the installed PYITE runs.

For each lab in browser/modules/*.json (modules.py) this writes, from labctl's own lab model (core.load_lab):
  <labs_dir>/<id>/up.sh        what containerlab would do, as calls into guest lib.sh (nodes, links, configs)
  <labs_dir>/<id>/configs/     the lab's start configs, as they are
  <labs_dir>/<id>/solution/    the lab's solution steps, as they are
  <labs_dir>/<id>/names        the PYITE_NAMES table (every node's /etc/hosts)
and <dist>/labs/<id>.json, what the page needs: nodes, links, checks, solution steps and how to run each.
labs_dir goes into the image under /pyite/labs.
"""
from __future__ import annotations

import json
import re
import shlex
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(REPO / "labctl"))
from pyite import clabsrc, core, lite  # noqa: E402

lite.use("browser")   # every lab loads as the browser runs it: a lite copy's topology, browser blocks, no vm-only checks

GUEST = "/pyite/labs"
KINDS = ("host", "frr")   # what the browser VM can run today (guest lib.sh)
# group `exec:` lines the browser runtime does itself, or that only matter with Docker's eth0
INIT_EXEC = ("bash /pyite-init.sh", "sh /pyite-init.sh")   # clabsrc's init line: where the node's init runs
SKIP_EXEC = ("pyite-ifindex.sh", "pyite-rp-nht.sh", "PYITE_NAMES",
             "ip route del default dev eth0", "bash /pyite-init.sh", "sh /pyite-init.sh")


def labs() -> list[core.Lab]:
    sys.path.insert(0, str(HERE))
    import modules
    return [core.load_lab(REPO / p) for p in modules.lab_paths()]


def _raw_nodes(lab: core.Lab) -> dict:
    return (lab.data.get("topology") or {}).get("nodes") or {}


def _image_env(fam: str) -> dict:
    """The ENV lines of the node's PYITE image (images/<host|frr>/Dockerfile): the defaults a container starts with."""
    f = REPO / "images" / fam / "Dockerfile"
    env = {}
    for line in (f.read_text().splitlines() if f.exists() else []):
        if line.startswith("ENV "):
            for w in shlex.split(line[4:]):
                k, _, v = w.partition("=")
                env[k] = v
    return env


def _env(lab: core.Lab, node: str) -> dict:
    topo = lab.data.get("topology") or {}
    raw = _raw_nodes(lab).get(node) or {}
    grp = ((topo.get("groups") or {}).get(raw.get("group")) or {})
    img = _image_env(core.family(lab.nodes[node]["kind"])) if node in lab.nodes else {}
    return {**img, **((topo.get("defaults") or {}).get("env") or {}), **(grp.get("env") or {}), **(raw.get("env") or {})}


def _daemons(lab: core.Lab) -> dict[str, list[str]]:
    """Each FRR node's daemons besides zebra and mgmtd, as labctl picks them: a committed topology's
    PYITE_FRR_DAEMONS (images/frr/pyite-start.sh) is read by the caller; otherwise core.frr_daemons, where None
    means every daemon images/frr/daemons turns on."""
    base = re.findall(r"^(\w+d)=yes$", (REPO / "images" / "frr" / "daemons").read_text(), flags=re.M)
    every = [d for d in base if d not in ("zebra", "mgmtd", "watchfrr")]
    return {n: every if on is None else [d for d in every if d in on] for n, on in core.frr_daemons(lab).items()}


def _exec(lab: core.Lab, node: str) -> list[str]:
    """A node's clab `exec:` lines, defaults', kind's, group's and its own, merged as containerlab does
    (clabsrc.merged_nodes); a lab.yaml-only lab's node exec otherwise (#2854)."""
    if lab.clab_source:
        return list((clabsrc.merged_nodes(core._read_mapping(lab.clab_source)).get(node) or {}).get("exec") or [])
    return list(lab.nodes[node].get("exec") or [])


def up_script(lab: core.Lab) -> str:
    g = f"{GUEST}/{lab.id}"
    q = shlex.quote
    out = [f"# {lab.id}: written by browser/labbundle.py from {lab.clab_source.relative_to(REPO) if lab.clab_source else 'lab.yaml'}",
           ". /usr/local/lib/pyite/lib.sh", "lab_reset"]
    out += [f"modprobe {m} 2>/dev/null || echo 'modprobe {m} failed' >&2" for m in core.kernel_needs(lab)]   # kernel_preflight
    for n, s in lab.nodes.items():
        fam = core.family(s["kind"])
        if fam not in KINDS:
            raise SystemExit(f"labbundle: {lab.id}: node {n} is kind {s['kind']}; the browser VM runs only {KINDS}")
        out.append(f"node {n} {fam}")
        out.append(f"node_env {n} {g}/env/{n}")
    out += [f"link {l.a} {l.a_if} {l.b} {l.b_if}" for l in lab.links]
    out.append(f"names {g}/names")
    # a host container starts its image's CMD (nf-services: /srv/index.html, the node's NF_LISTEN listeners)
    out += [f"host_start {n}" for n, s in lab.nodes.items() if not core.is_frr(s["kind"])]
    frr = [n for n, s in lab.nodes.items() if core.is_frr(s["kind"])]
    for n in frr:   # start every router's daemons first, then load the configs: zebra needs a moment
        daemons = _env(lab, n).get("PYITE_FRR_DAEMONS") or " ".join(_daemons(lab)[n])
        out.append(f"frr_init {n} {g}/configs/{lab.nodes[n]['config']} {q(daemons)}")
    out += [f"frr_load {n}" for n in frr]
    for n, s in lab.nodes.items():
        init = []
        if not core.is_frr(s["kind"]) and s.get("config"):
            init.append(f"host_init {n} {g}/configs/{s['config']}")
        if s.get("init") and s["kind"] != "host":   # core.clab_topology: a non-host node's `sh /pyite-init.sh`
            init.append(f"node_exec {n} {q('sh ' + g + '/configs/' + s['init'])}")
        # the clab exec lines in containerlab's order: the node's init runs where its `/pyite-init.sh` line is, after
        # the group's nf-links (which turns IPv6 on, so an init that turns it off must come later: #2854)
        lines, placed = [], False
        for e in _exec(lab, n):
            if e in INIT_EXEC and init and not placed:
                lines += init
                placed = True
            elif not any(k in e for k in SKIP_EXEC):
                lines.append(f"node_exec {n} {q(e)}")
        out += lines if placed else init + lines
    hosts = [n for n, s in lab.nodes.items() if not core.is_frr(s["kind"])]
    if hosts:   # their listeners are up before the lab counts as started (#2885)
        out.append("host_ready " + " ".join(hosts))
    out.append(f"echo LAB_UP {lab.id}")
    return "\n".join(out) + "\n"


def _how(lab: core.Lab, node: str, via: str | None) -> str:
    """How the page runs a check's command on a node: sh (the node's Linux shell) or the node's CLI."""
    if via == "sh":
        return "sh" if core.is_frr(lab.nodes[node]["kind"]) else "bash"
    return "vtysh" if core.is_frr(lab.nodes[node]["kind"]) else "bash"


def _solution_steps(lab: core.Lab, guest_dir: str) -> list[dict]:
    """core.solve()'s order: per-task folders in task order, else the solution's files (_sol_order).
    guest_dir is where the lab's solution/ folder sits in the image."""
    def step(f: Path, rel: str) -> dict:
        frr = core.is_frr(lab.nodes[f.stem]["kind"])
        mode = ("sh" if frr else "bash") if f.suffix == ".sh" else ("vtysh-f" if frr else "bash")
        return {"node": f.stem, "file": f"{guest_dir}/{rel}", "mode": mode}
    tasks = core.solution_tasks(lab)
    if tasks:
        return [{"task": t, "steps": [step(f, f"task{t}/{f.name}") for f in files if f.stem in lab.nodes]}
                for t, files in tasks.items()]
    sol = lab.path / "solution"
    files = sorted((f for f in sol.iterdir() if f.is_file() and f.stem in lab.nodes), key=core._sol_order) if sol.is_dir() else []
    return [{"task": 1, "steps": [step(f, f.name) for f in files]}] if files else []


def earlier_steps(lab: core.Lab) -> list[core.Lab]:
    """The labs before this one in its series: labctl applies their solutions when it starts this one (series_goto)."""
    if not lab.series:
        return []
    return [l for l in core.load_series(lab.series["path"]) if l.series["step"] < lab.series["step"]]


def _defense(lab: core.Lab, c: dict) -> dict:
    """A check's defense test, which core.eval_check runs first, then waits `pause` s (WORKBOOK_ICD §8.10)."""
    if not c.get("defense_test"):
        return {}
    t = next(t for t in lab.data.get("tests") or [] if t.get("name") == c["defense_test"] and t.get("defense_test"))
    return {"defense": {"name": t["name"], "node": t["node"], "cmd": t["cmd"], "how": _how(lab, t["node"], "sh")},
            "pause": c.get("pause", 2)}


def lab_json(lab: core.Lab) -> dict:
    g = f"{GUEST}/{lab.id}"
    steps = _solution_steps(lab, f"{g}/solution")
    pre = [st for e in earlier_steps(lab) for t in _solution_steps(e, f"{g}/before/{e.id}") for st in t["steps"]]
    checks = []
    for c in lab.data.get("checks") or []:
        checks.append({k: c[k] for k in ("name", "node", "cmd", "contains", "not_contains", "regex", "jq", "equals",
                                         "baseline", "wait", "hint", "timeout") if k in c}
                      | {"how": _how(lab, c["node"], c.get("via"))}
                      | _defense(lab, c))
    return {"id": lab.id, "title": lab.title, "summary": lab.data.get("summary", ""), "solution": steps, "before": pre,
            "checks": checks, "first": next(iter(lab.nodes))}


def build(labs_dir: Path, dist: Path) -> list[core.Lab]:
    if labs_dir.exists():
        shutil.rmtree(labs_dir)
    (dist / "labs").mkdir(parents=True, exist_ok=True)
    out = labs()
    for lab in out:
        d = labs_dir / lab.id
        d.mkdir(parents=True)
        shutil.copytree(lab.cfg_dir, d / "configs")
        if (lab.path / "solution").is_dir():
            shutil.copytree(lab.path / "solution", d / "solution")
        for e in earlier_steps(lab):   # the series labs before it: their solutions bring the nodes to its start
            if (e.path / "solution").is_dir():
                shutil.copytree(e.path / "solution", d / "before" / e.id)
        names = _env(lab, next(iter(lab.nodes))).get("PYITE_NAMES", "")
        (d / "names").write_text(names.strip() + "\n" if names.strip() else "")
        (d / "env").mkdir()
        for n in lab.nodes:   # the node's environment, as Docker gives every process in the container
            (d / "env" / n).write_text("".join(f"export {k}={shlex.quote(str(v))}\n" for k, v in _env(lab, n).items()))
        (d / "up.sh").write_text(up_script(lab))
        (dist / "labs" / f"{lab.id}.json").write_text(json.dumps(lab_json(lab), indent=1))
    return out

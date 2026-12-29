"""The labs of the browser preview, made from the same lab folders the installed PYITE runs.

For each lab in labs.json this writes, from labctl's own lab model (core.load_lab):
  <labs_dir>/<id>/up.sh        what containerlab would do, as calls into guest lib.sh (nodes, links, configs)
  <labs_dir>/<id>/configs/     the lab's start configs, as they are
  <labs_dir>/<id>/solution/    the lab's solution steps, as they are
  <labs_dir>/<id>/names        the PYITE_NAMES table (every node's /etc/hosts)
and <dist>/labs/<id>.json, what the page needs: nodes, links, checks, solution steps and how to run each.
labs_dir goes into the image under /pyite/labs.
"""
from __future__ import annotations

import json
import shlex
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(REPO / "labctl"))
from pyite import core  # noqa: E402

GUEST = "/pyite/labs"
KINDS = ("host", "frr")   # what the browser VM can run today (guest lib.sh)
# group `exec:` lines the browser runtime does itself, or that only matter with Docker's eth0
SKIP_EXEC = ("nf-links", "pyite-ifindex.sh", "pyite-links.sh", "pyite-rp-nht.sh", "PYITE_NAMES",
             "ip route del default dev eth0", "bash /pyite-init.sh")


def labs() -> list[core.Lab]:
    return [core.load_lab(REPO / p) for p in json.loads((HERE / "labs.json").read_text())["labs"]]


def _raw_nodes(lab: core.Lab) -> dict:
    return (lab.data.get("topology") or {}).get("nodes") or {}


def _env(lab: core.Lab, node: str) -> dict:
    topo = lab.data.get("topology") or {}
    raw = _raw_nodes(lab).get(node) or {}
    grp = ((topo.get("groups") or {}).get(raw.get("group")) or {})
    return {**((topo.get("defaults") or {}).get("env") or {}), **(grp.get("env") or {}), **(raw.get("env") or {})}


def up_script(lab: core.Lab) -> str:
    g = f"{GUEST}/{lab.id}"
    q = shlex.quote
    out = [f"# {lab.id}: written by browser/labbundle.py from {lab.clab_source.relative_to(REPO) if lab.clab_source else 'lab.yaml'}",
           ". /usr/local/lib/pyite/lib.sh", "lab_reset"]
    for n, s in lab.nodes.items():
        fam = core.family(s["kind"])
        if fam not in KINDS:
            raise SystemExit(f"labbundle: {lab.id}: node {n} is kind {s['kind']}; the browser VM runs only {KINDS}")
        out.append(f"node {n} {fam}")
    out += [f"link {l.a} {l.a_if} {l.b} {l.b_if}" for l in lab.links]
    out.append(f"names {g}/names")
    frr = [n for n, s in lab.nodes.items() if core.is_frr(s["kind"])]
    for n in frr:   # start every router's daemons first, then load the configs: zebra needs a moment
        daemons = _env(lab, n).get("PYITE_FRR_DAEMONS") or "staticd"
        out.append(f"frr_init {n} {g}/configs/{lab.nodes[n]['config']} {q(daemons)}")
    out += [f"frr_load {n}" for n in frr]
    for n, s in lab.nodes.items():
        if not core.is_frr(s["kind"]) and s.get("config"):
            out.append(f"host_init {n} {g}/configs/{s['config']}")
        for e in s.get("exec") or []:
            if not any(k in e for k in SKIP_EXEC):
                out.append(f"node_exec {n} {q(e)}")
    out.append(f"echo LAB_UP {lab.id}")
    return "\n".join(out) + "\n"


def _how(lab: core.Lab, node: str, via: str | None) -> str:
    """How the page runs a check's command on a node: sh (the node's Linux shell) or the node's CLI."""
    if via == "sh":
        return "sh" if core.is_frr(lab.nodes[node]["kind"]) else "bash"
    return "vtysh" if core.is_frr(lab.nodes[node]["kind"]) else "bash"


def lab_json(lab: core.Lab) -> dict:
    g = f"{GUEST}/{lab.id}"
    steps = []
    for task, files in core.solution_tasks(lab).items():
        st = []
        for f in files:
            if f.stem not in lab.nodes:
                continue
            frr = core.is_frr(lab.nodes[f.stem]["kind"])
            mode = ("sh" if frr else "bash") if f.suffix == ".sh" else ("vtysh-f" if frr else "bash")
            st.append({"node": f.stem, "file": f"{g}/solution/task{task}/{f.name}", "mode": mode})
        steps.append({"task": task, "steps": st})
    checks = []
    for c in lab.data.get("checks") or []:
        checks.append({k: c[k] for k in ("name", "node", "cmd", "contains", "not_contains", "regex", "jq", "equals",
                                         "baseline", "wait", "hint", "timeout") if k in c}
                      | {"how": _how(lab, c["node"], c.get("via"))})
    return {"id": lab.id, "title": lab.title, "summary": lab.data.get("summary", ""), "solution": steps,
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
        names = _env(lab, next(iter(lab.nodes))).get("PYITE_NAMES", "")
        (d / "names").write_text(names.strip() + "\n" if names.strip() else "")
        (d / "up.sh").write_text(up_script(lab))
        (dist / "labs" / f"{lab.id}.json").write_text(json.dumps(lab_json(lab), indent=1))
    return out

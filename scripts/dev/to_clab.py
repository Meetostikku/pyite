#!/usr/bin/env python3
"""Move a lab's topology out of lab.yaml into a committed <id>.clab.yml (docs/proposals/vscode-containerlab.md).

    python3 scripts/dev/to_clab.py labs/03-routing-frr/07-redistribution [--image-tag <tag>]

Writes <id>.clab.yml and <id>.clab.yml.annotations.json (node positions) next to lab.yaml, and removes the
`topology:` block from lab.yaml. Prototype: FRR and host nodes only, single labs only (no series yet).
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "labctl"))

import yaml  # noqa: E402

from pyite import clabsrc, core  # noqa: E402

KNOWN = {"kind", "config", "init", "label", "pos", "level", "exec", "role"}


def group_for(kind: str, tag: str | None) -> dict:
    k = core.kinds()[kind]
    image = k["image"] if not tag or kind != "frr" else k["image"].rsplit(":", 1)[0] + f":{tag}"
    g = {"kind": k["clab_kind"], "image": image, "labels": {"nf-kind": kind}}
    node = k.get("node", {})
    if node.get("cmd"):
        g["cmd"] = node["cmd"]
    g["exec"] = list(node.get("exec", [])) + [core.MGMT_CUT]
    return g


def build(lab: core.Lab, tag: str | None) -> tuple[dict, dict]:
    if lab.series:
        raise SystemExit(f"{lab.id}: series are not handled by this prototype yet")
    kinds_used = sorted({s["kind"] for s in lab.nodes.values()})
    bad = [k for k in kinds_used if k not in ("frr", "host")]
    if bad:
        raise SystemExit(f"{lab.id}: kinds {bad} not handled by this prototype (frr and host only)")
    daemons = core.frr_daemons(lab) if "frr" in kinds_used else {}
    nodes, notes = {}, []
    for name, spec in lab.nodes.items():
        extra = set(spec) - KNOWN
        if extra:
            raise SystemExit(f"{lab.id}: node {name} uses {sorted(extra)}, not handled by this prototype")
        n: dict = {"group": spec["kind"]}
        labels = {"graph-level": spec.get("level", 1)}
        if spec.get("label"):
            labels["pyite-label"] = spec["label"]
        if spec.get("role"):
            labels["nf-role"] = spec["role"]
        n["labels"] = labels
        if spec["kind"] == "frr" and daemons.get(name) is not None:
            n["env"] = {"PYITE_FRR_DAEMONS": " ".join(sorted(daemons[name]))}
        binds, ex = [], list(spec.get("exec") or [])
        if spec.get("config"):
            target = clabsrc.START_FRR if spec["kind"] == "frr" else clabsrc.START_INIT
            binds.append(f"configs/{spec['config']}:{target}:ro")
            if spec["kind"] == "host":
                ex.append(f"bash {clabsrc.START_INIT}")
        elif spec["kind"] == "frr":
            notes.append(f"{name}: no config")
        if spec.get("init"):
            binds.append(f"configs/{spec['init']}:{clabsrc.START_INIT}:ro")
            ex.append(f"sh {clabsrc.START_INIT}")
        if binds:
            n["binds"] = binds
        if ex:
            n["exec"] = ex
        nodes[name] = n
    topo = {
        "name": lab.id,
        "prefix": core.PREFIX,
        "topology": {
            "groups": {k: group_for(k, tag) for k in kinds_used},
            "nodes": nodes,
            "links": [{"endpoints": [f"{l.a}:{l.a_if}", f"{l.b}:{l.b_if}"]} for l in lab.links],
        },
    }
    ann = {"nodeAnnotations": [{"id": n, "position": {"x": s["pos"][0], "y": s["pos"][1]}}
                               for n, s in lab.nodes.items() if s.get("pos")]}
    return topo, ann


def strip_topology(text: str) -> str:
    """lab.yaml without its top-level `topology:` block (comments right above it go too)."""
    lines = text.splitlines(keepends=True)
    out, i = [], 0
    while i < len(lines):
        if re.match(r"^topology:\s*(#.*)?$", lines[i]):
            while out and out[-1].lstrip().startswith("#"):
                out.pop()
            i += 1
            while i < len(lines) and (not lines[i].strip() or lines[i][0] in " \t#"):
                i += 1
            continue
        out.append(lines[i])
        i += 1
    return "".join(out)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("lab_dir", type=Path)
    ap.add_argument("--image-tag", help="use this tag for the FRR image (the prototype's pyite/frr:vscode-compat)")
    a = ap.parse_args()
    d = a.lab_dir.resolve()
    lab = core.load_lab(d)
    if lab.clab_source:
        raise SystemExit(f"{lab.id} already has {lab.clab_source.name}")
    topo, ann = build(lab, a.image_tag)
    f = d / f"{lab.id}.clab.yml"
    f.write_text(f"# {lab.title}: containerlab topology (PYITE reads it too; lab.yaml holds the rest)\n"
                 + yaml.safe_dump(topo, sort_keys=False, allow_unicode=True, width=120))
    clabsrc.annotations_path(f).write_text(json.dumps(ann, indent=2) + "\n")
    (d / "lab.yaml").write_text(strip_topology((d / "lab.yaml").read_text()))
    back = core.load_lab(d)
    assert back.clab_source == f, back.clab_source
    diffs = [n for n in lab.nodes if {k: v for k, v in lab.nodes[n].items()} != back.nodes.get(n)]
    if diffs or [l.id for l in lab.links] != [l.id for l in back.links]:
        for n in diffs:
            print(f"  {n}: before {lab.nodes[n]}\n  {n}: after  {back.nodes.get(n)}")
        raise SystemExit("round trip differs")
    print(f"wrote {f.relative_to(REPO)} and its annotations; lab.yaml has no topology now")
    return 0


if __name__ == "__main__":
    sys.exit(main())

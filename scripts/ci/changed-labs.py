#!/usr/bin/env python3
"""Which labs a change affects, as scripts/test-labs.sh targets: a lab's id, or its series' id (Gitea #1490).

    scripts/ci/changed-labs.py <base-sha> [<head-sha>]          # targets, space separated, most direct first
    scripts/ci/changed-labs.py --json [--max-labs N] <base> [<head>]   # each target with its reasons (below)

A changed file affects labs in one of these ways, most direct first (the order targets are printed in):

  lab       a file under labs/ belongs to the lab whose folder holds it. A change anywhere in a series
            (series.yaml, a step, the series' shared configs) tests the whole series, since its steps build
            on each other. Workbooks (*.md) give nothing: a lab test reads lab.yaml, configs and solutions,
            not the README (drop ".md" from PROSE if test-labs.py starts playing README cards). Files that belong to no lab (a module's README), labs the commit deleted, reading
            lessons and builder sandboxes give nothing (test-labs.py has nothing to test there).
  image     images/<name>/ builds pyite/<name>:latest: every lab with a node that runs that image, and the
            labs of every image built FROM it (pyite/voip starts FROM pyite/host). images/pins/ is part of
            every build, so it affects every built image.
  kind      a kind whose entry in images.yaml changed (its image, digest, binds, node defaults): every lab
            with a node of that kind.
  feature   a labctl module behind one lab.yaml feature (FEATURES below): the labs that use the feature.
  core      a module every lab test goes through (CORE below): too many labs to test, so a spread, the
            smallest lab or series of every module.

Other files (the UI, docs, videos, other labctl modules, which have their own unit tests) affect no lab:
the rotating full runs cover everything anyway.

--json prints {"base", "head", "files", "targets": [{"target", "labs", "module", "mac", "why"}], "run",
"mac", "left", "run_labs"}: `mac` is true for a target with an SR Linux node (those labs run on the Mac
only); `run` are the other targets, most direct first and round-robin over modules within a tier, until
--max-labs labs (0: no cap; a series is never split); `left` are the ones over the cap, left to the rotating
full runs; `mac` lists the SR Linux targets (not capped).

Labs are read from the checkout, so run it with the checkout at <head>. An unknown or all-zero base (a new branch, a force push) compares with the head's parent.
"""
from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

# A lab.yaml feature -> the labctl modules (labctl/pyite/) that run it during a lab test.
FEATURES = {
    "web": ["webproxy.py"],
    "views": ["levers.py", "conditions.py", "measure.py"],
    "flows": ["traffic.py", "tgen.py", "flowgen.py", "flows.py", "pktparse.py"],
}
# Paths every lab test goes through (labctl start, check, solve, stop, and the VM's install).
CORE = ["labctl/labctl", "labctl/pyite/core.py", "labctl/pyite/loader.py", "labctl/pyite/validation.py",
        "labctl/pyite/cli.py", "labctl/pyite/clabsrc.py",
        "labctl/pyite/names.py", "labctl/pyite/engines.py", "labctl/pyite/hostcheck.py",
        "labctl/pyite/resources.py", "labctl/pyite/protocols.py", "labctl/pyite/radios.py",
        "scripts/test-labs.py", "scripts/test-labs.sh", "scripts/install.sh"]
PROSE = (".md",)   # lab files a lab test never reads
TIERS = ["lab", "image", "kind", "feature", "core"]
PINS = "images/pins/"


def git(*args: str) -> str:
    return subprocess.run(["git", "-C", str(REPO), *args], capture_output=True, text=True, check=True).stdout


def resolve_base(base: str, head: str) -> str:
    try:
        if not base or set(base) == {"0"}:
            raise subprocess.CalledProcessError(1, "no base")
        git("cat-file", "-e", f"{base}^{{commit}}")
        return base
    except subprocess.CalledProcessError:
        return f"{head}~1"


def changed_files(base: str, head: str) -> list[str]:
    return [f for f in git("diff", "--name-only", f"{base}..{head}").splitlines() if f]


def old_kinds(base: str) -> dict:
    """images.yaml's kinds at base ({} if the file was not there)."""
    import yaml
    try:
        return (yaml.safe_load(git("show", f"{base}:images.yaml")) or {}).get("kinds") or {}
    except subprocess.CalledProcessError:
        return {}


def image_parents(images_dir: Path) -> dict[str, set[str]]:
    """{image folder: the pyite/<name> images its Dockerfile starts FROM}, from images/*/Dockerfile."""
    out: dict[str, set[str]] = {}
    for df in sorted(images_dir.glob("*/Dockerfile")):
        out[df.parent.name] = set(re.findall(r"(?im)^FROM\s+pyite/([a-z0-9._-]+)(?::\S+)?", df.read_text()))
    return out


def built_images(changed: list[str], parents: dict[str, set[str]]) -> set[str]:
    """The pyite/<name> images a change rebuilds: the folders it touches, then every image FROM those."""
    hit: set[str] = set()
    for f in changed:
        if f.startswith(PINS):
            hit |= set(parents)
        elif f.startswith("images/") and f.count("/") >= 2 and f.split("/")[1] in parents:
            hit.add(f.split("/")[1])
    grew = True
    while grew:
        more = {d for d, ps in parents.items() if ps & hit} - hit
        grew, hit = bool(more), hit | more
    return hit


def changed_kinds(before: dict, after: dict) -> set[str]:
    return {k for k in set(before) | set(after) if before.get(k) != after.get(k)}


def groups_of(labs) -> dict[str, dict]:
    """{target: {labs, module, path, images, kinds, features, mac, order}} for every testable lab, a series
    as one target. A node's image is its own, else its kind's (images.yaml)."""
    from pyite import core
    kinds = core.kinds()
    out: dict[str, dict] = {}
    for i, lab in enumerate(labs):
        if lab.reading or lab.data.get("builder"):
            continue
        tgt = lab.series["id"] if lab.series else lab.id
        g = out.setdefault(tgt, {"labs": [], "module": lab.data.get("module", ""), "order": i,
                                 "path": (lab.path.parent if lab.series else lab.path).resolve(),
                                 "images": set(), "kinds": set(), "features": set(), "mac": False})
        g["labs"].append(lab.id)
        for n in lab.nodes.values():
            k = kinds.get(n.get("kind")) or {}
            g["kinds"].add(n.get("kind"))
            img = n.get("image") or k.get("image")
            if img:
                g["images"].add(img)
            g["mac"] |= k.get("clab_kind") == "nokia_srlinux"
        g["features"] |= {f for f in FEATURES if lab.data.get(f)}
    return out


def affected(files: list[str], groups: dict[str, dict], parents: dict[str, set[str]],
             kinds_changed: set[str], repo: Path = REPO) -> dict[str, dict]:
    """{target: {"tier": the most direct tier that hit it (0 = lab ... 4 = core), "why": [...]}}, ordered by
    tier, then course order."""
    why: dict[str, list[tuple[int, str]]] = {}

    def hit(t: str, tier: str, text: str) -> None:
        why.setdefault(t, []).append((TIERS.index(tier), text))

    owner = {g["path"]: t for t, g in groups.items()}
    labs_dir = (repo / "labs").resolve()
    for f in files:
        if not f.startswith("labs/") or f.endswith(PROSE):
            continue
        p = (repo / f).resolve()
        for d in [p, *p.parents]:
            if d in owner:
                hit(owner[d], "lab", f)
                break
            if d == labs_dir:
                break
    for img in sorted(built_images(files, parents)):
        for t, g in groups.items():
            if any(i.split(":")[0] == f"pyite/{img}" for i in g["images"]):
                hit(t, "image", f"image pyite/{img}")
    for k in sorted(kinds_changed):
        for t, g in groups.items():
            if k in g["kinds"]:
                hit(t, "kind", f"kind {k} (images.yaml)")
    for feat, mods in FEATURES.items():
        touched = [f for f in files if f in {f"labctl/pyite/{m}" for m in mods}]
        for t, g in groups.items():
            if touched and feat in g["features"]:
                hit(t, "feature", f"{feat}: {', '.join(touched)}")
    core_files = [f for f in files if f in CORE or f.startswith("vm/")]
    if core_files:
        smallest: dict[str, str] = {}
        for t, g in sorted(groups.items(), key=lambda tg: (tg[1]["mac"], len(tg[1]["labs"]), tg[1]["order"])):
            smallest.setdefault(g["module"], t)
        for t in smallest.values():
            hit(t, "core", f"spread: {', '.join(core_files[:3])}{' …' if len(core_files) > 3 else ''}")
    order = sorted(why, key=lambda t: (min(w[0] for w in why[t]), groups[t]["order"]))
    return {t: {"tier": min(w[0] for w in why[t]), "why": [w for _, w in sorted(why[t])]} for t in order}


def plan(hits: dict[str, dict], groups: dict[str, dict], max_labs: int = 0) -> dict:
    """Split the affected targets: the Mac's (SR Linux), the run (most direct tier first, round-robin over modules
    inside a tier, within max_labs labs; the first target always runs) and what is left over the cap."""
    targets = [{"target": t, "labs": groups[t]["labs"], "module": groups[t]["module"],
                "mac": groups[t]["mac"], "why": h["why"]} for t, h in hits.items()]
    mac = [x["target"] for x in targets if x["mac"]]
    ordered = []
    for n in range(len(TIERS)):
        by_mod: dict[str, list[dict]] = {}
        for x in targets:
            if not x["mac"] and hits[x["target"]]["tier"] == n:
                by_mod.setdefault(x["module"], []).append(x)
        while any(by_mod.values()):
            ordered += [q.pop(0) for q in by_mod.values() if q]
    run, left, n = [], [], 0
    for x in ordered:
        if not max_labs or n + len(x["labs"]) <= max_labs or not run:
            run.append(x["target"])
            n += len(x["labs"])
        else:
            left.append(x["target"])
    return {"targets": targets, "run": run, "mac": mac, "left": left, "run_labs": n}


def main() -> int:
    args = sys.argv[1:]
    as_json = "--json" in args
    args = [a for a in args if a != "--json"]
    max_labs = 0
    if "--max-labs" in args:
        i = args.index("--max-labs")
        max_labs = int(args[i + 1])
        del args[i:i + 2]
    if not args:
        print(__doc__, file=sys.stderr)
        return 2
    head = args[1] if len(args) > 1 else "HEAD"
    base = resolve_base(args[0], head)
    sys.path.insert(0, str(REPO / "labctl"))
    import yaml
    from pyite import core
    files = changed_files(base, head)
    new = (yaml.safe_load(git("show", f"{head}:images.yaml")) or {}).get("kinds") or {}
    groups = groups_of(core.all_labs(include_off=True))
    hits = affected(files, groups, image_parents(REPO / "images"), changed_kinds(old_kinds(base), new))
    if as_json:
        print(json.dumps({"base": base, "head": head, "files": len(files), **plan(hits, groups, max_labs)}, indent=1))
    else:
        print(" ".join(hits))
    return 0


if __name__ == "__main__":
    sys.exit(main())

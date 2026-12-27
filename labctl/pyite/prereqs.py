"""Prerequisites as data (Gitea #1478): `requires:` in module.yaml and lab.yaml.

A module or a lesson names what a learner should know first: whole modules, or single lessons, in any
area. `after:` (a module's place in the course) counts as one more prerequisite. Nothing here blocks a
learner: the home page and a lesson's "Before you start" only show what is met and what isn't. A module
counts as met once its check-in passes or all its lessons are done; a lesson once it is done.

    requires: [ip-services, security-reading-authentication]   # a module key, or a lesson id
    requires: ip-services                                       # one is fine too

validate (through LAYOUT and each lab's layout problems) checks that every target exists and that the
graph has no cycles. A lesson inherits its module's prerequisites; a module takes on its lessons' ones,
so "module A needs a lesson of B" and "B needs A" is a cycle too.
"""
from __future__ import annotations

from pathlib import Path

import yaml


def _yaml(p: Path) -> dict:
    try:
        return (yaml.safe_load(p.read_text()) or {}) if p.is_file() else {}
    except (OSError, yaml.YAMLError):
        return {}   # a broken module.yaml is reported where it is loaded


def _refs(v, where: str, probs: list[str]) -> list[str]:
    if v is None:
        return []
    if isinstance(v, str):
        return [v.strip()] if v.strip() else []
    if isinstance(v, list) and all(isinstance(x, str) and x.strip() for x in v):
        return [x.strip() for x in v]
    probs.append(f"{where}: requires must be a module key or lesson id, or a list of them")
    return []


def _series(labs: list) -> dict[str, list[str]]:
    """{series id: its step ids, in order}; an FRR version's series id finds its original's steps."""
    out: dict[str, list[str]] = {}
    for lab in labs:
        if lab.series and not lab.data.get("variant"):
            out.setdefault(lab.series["id"], []).append(lab.id)
    for lab in labs:
        if lab.series and lab.data.get("variant") and lab.series["id"] not in out:
            orig = next((k for k, ids in out.items() if lab.data.get("variant_of") in ids), None)
            if orig:
                out[lab.series["id"]] = out[orig]
    return out


def _resolver(mods: dict, names: dict, series: dict):
    by_alias = {}
    for k, m in mods.items():
        for a in m.get("aliases") or []:
            by_alias.setdefault(str(a), k)
        if m.get("uid"):
            by_alias.setdefault(str(m["uid"]).upper(), k)

    def resolve(ref: str) -> dict | None:
        """{kind: module, ref: key}, {kind: series, ref: id} or {kind: lab, ref: id}. An FRR version
        (a lab or a series) resolves to its original."""
        k = ref if ref in mods else by_alias.get(ref) or by_alias.get(ref.upper())
        if k:
            return {"kind": "module", "ref": k}
        if ref in series:
            first = names[series[ref][0]]
            return {"kind": "series", "ref": first.series["id"]}
        lab = names.get(ref)
        if lab is not None:
            orig = lab.data.get("variant_of") if lab.data.get("variant") else None
            return {"kind": "lab", "ref": orig if orig in names else lab.id}
        return None
    return resolve


def check(labs: list, mods: dict, names: dict, layout: dict, rel) -> None:
    """Resolve every `requires:` (and `after:`), store them on the labs for the UI, note problems.

    Each lab gets data["requires"] (its own) and data["module_requires"] (its module's), lists of
    {kind, ref}. Module problems go in layout under the module's folder, lab ones in the lab's _layout."""
    steps = _series(labs)
    resolve = _resolver(mods, names, steps)
    home = lambda t: (names[t["ref"]].data.get("module") if t["kind"] == "lab"   # noqa: E731
                      else names[steps[t["ref"]][0]].data.get("module") if t["kind"] == "series" else t["ref"])
    mod_reqs: dict[str, list[dict]] = {}
    for k, m in mods.items():
        if m.get("dir") is None:
            continue
        where, probs = rel(m["dir"]), []
        d = _yaml(m["dir"] / "module.yaml")
        refs = _refs(d.get("requires"), "module.yaml", probs)
        out: list[dict] = []
        if d.get("after"):
            t = resolve(str(d["after"]))
            if t and t["kind"] == "module" and t["ref"] != k:
                out.append(t)
        for r in refs:
            t = resolve(r)
            if t is None:
                probs.append(f"module.yaml: requires '{r}' is not a module or lesson")
            elif t["kind"] == "module" and t["ref"] == k:
                probs.append(f"module.yaml: requires '{r}' is this module itself")
            elif t["kind"] != "module" and home(t) == k:
                probs.append(f"module.yaml: requires '{r}', a lesson of this module (its labs: order sets that)")
            elif t not in out:
                out.append(t)
        mod_reqs[k] = out
        if probs:
            layout.setdefault(where, []).extend(probs)
    lab_reqs: dict[str, list[dict]] = {}
    for lab in labs:
        probs: list[str] = []
        out = []
        for r in _refs(lab.data.get("requires"), "requires", probs):
            t = resolve(r)
            if t is None:
                probs.append(f"requires '{r}' is not a module or lesson")
            elif t["kind"] == "module" and t["ref"] == lab.data.get("module"):
                probs.append(f"requires '{r}' is this lesson's own module")
            elif t["kind"] == "lab" and t["ref"] in (lab.id, lab.data.get("variant_of")):
                probs.append(f"requires '{r}' is this lesson itself")
            elif t["kind"] == "series" and lab.series and steps.get(lab.series["id"]) is steps[t["ref"]]:
                probs.append(f"requires '{r}', this lesson's own series")
            elif t not in out:
                out.append(t)
        lab.data["requires"] = out
        lab.data["module_requires"] = mod_reqs.get(lab.data.get("module"), [])
        if not lab.data.get("variant"):
            lab_reqs[lab.id] = out
        if probs:   # a course lab's own layout problems, else (a flat legacy lab) its folder's
            (lab.data["_layout"] if "_layout" in lab.data else layout.setdefault(rel(lab.path), [])).extend(probs)
    # the graph: a module needs its own targets and its lessons'; a lesson its own and its module's
    by_mod: dict[str, list[str]] = {}
    for lid in lab_reqs:
        by_mod.setdefault(names[lid].data.get("module"), []).append(lid)
    node = lambda t: {"module": "m:", "series": "s:", "lab": "l:"}[t["kind"]] + t["ref"]   # noqa: E731
    edges: dict[str, set[str]] = {}
    for sid, ids in steps.items():   # a series needs what each of its steps needs
        edges.setdefault("s:" + sid, set()).update("l:" + i for i in ids)
    for k, ts in mod_reqs.items():
        e = edges.setdefault("m:" + k, set())
        e.update(node(t) for t in ts)
        for lid in by_mod.get(k, []):
            e.update(node(t) for t in lab_reqs[lid] if not (t["kind"] != "module" and home(t) == k))
    for lid, ts in lab_reqs.items():
        e = edges.setdefault("l:" + lid, set())
        e.update(node(t) for t in ts)
        e.update(node(t) for t in mod_reqs.get(names[lid].data.get("module"), []))
    for cyc in _cycles(edges):
        path = " → ".join(n[2:] for n in [*cyc, cyc[0]])
        first = cyc[0]
        if first.startswith("m:") and mods.get(first[2:], {}).get("dir") is not None:
            layout.setdefault(rel(mods[first[2:]]["dir"]), []).append(f"requires: a cycle, {path}")
        elif first.startswith("l:") and first[2:] in names:
            lab = names[first[2:]]
            (lab.data["_layout"] if "_layout" in lab.data else layout.setdefault(rel(lab.path), [])).append(
                f"requires: a cycle, {path}")


def _cycles(edges: dict[str, set[str]]) -> list[list[str]]:
    """One cycle per strongly connected group (Tarjan), each from its first module, else first lesson."""
    index: dict[str, int] = {}
    low: dict[str, int] = {}
    stack: list[str] = []
    on: set[str] = set()
    groups: list[list[str]] = []
    n = 0
    for root in sorted(edges):
        if root in index:
            continue
        work = [(root, iter(sorted(edges.get(root, ()))))]
        index[root] = low[root] = n
        n += 1
        stack.append(root)
        on.add(root)
        while work:
            v, it = work[-1]
            w = next(it, None)
            if w is None:
                work.pop()
                if work:
                    low[work[-1][0]] = min(low[work[-1][0]], low[v])
                if low[v] == index[v]:
                    g = []
                    while True:
                        x = stack.pop()
                        on.discard(x)
                        g.append(x)
                        if x == v:
                            break
                    if len(g) > 1 or v in edges.get(v, ()):
                        groups.append(g)
            elif w not in index:
                index[w] = low[w] = n
                n += 1
                stack.append(w)
                on.add(w)
                work.append((w, iter(sorted(edges.get(w, ())))))
            elif w in on:
                low[v] = min(low[v], index[w])
    out = []
    for g in groups:   # the shortest cycle through the group's first module (else its first lesson)
        members, start = set(g), min(g, key=lambda x: (not x.startswith("m:"), x))
        prev: dict[str, str] = {}
        todo, found = [start], None
        while todo and found is None:
            nxt = []
            for v in todo:
                for w in sorted(edges.get(v, ())):
                    if w == start:
                        found = v
                        break
                    if w in members and w not in prev:
                        prev[w] = v
                        nxt.append(w)
                if found is not None:
                    break
            todo = nxt
        path, v = [], found
        while v is not None and v != start:
            path.append(v)
            v = prev.get(v)
        out.append([start, *reversed(path)])
    return sorted(out)

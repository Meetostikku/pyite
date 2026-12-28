#!/usr/bin/env python3
"""Move every flat lab folder into the course tree (docs/adr/0013-lab-layout-and-packs.md).

    scripts/dev/migrate-layout.py                 dry run: print the plan, change nothing
    scripts/dev/migrate-layout.py --apply         do it (git mv, edit yaml, rewrite references)
    scripts/dev/migrate-layout.py --apply --extra ~/Workspace/pyite-llm/overnight-rest.txt ...

What --apply does:
  1. labs/<module>/module.yaml for every module (title from docs/CURRICULUM.md, track below)
  2. git mv labs/<old> labs/<NN-module>/<NN-slug>   (NN from the lab's old `order:`)
  3. drops id:/module:/order: from lab.yaml and series.yaml, keeps each old id in `aliases:`
  4. rewrites old ids, labs/<old> paths and nf-<old>- container names in tracked text files
     (and in --extra files, e.g. the tester's queue, where `<old series>/NN-step` paths are rewritten too)
  5. renames lab ids in saved learner progress (.run/progress/profiles.json, backup kept)
It refuses to run while a lab whose id changes is up (its containers are named after the old id) or
while a folder it would move has uncommitted changes. Folders not committed yet are skipped; run it
again once they are. Review with `git status` / `labctl validate`, then commit.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "labctl"))
from pyite import core  # noqa: E402

TRACKS = {"01-basics": "basics", "02-switching": "switching", "03-routing": "routing", "04-ip-services": "services",
          "05-tcp": "tcp", "06-ospf": "ospf", "07-isis": "isis", "08-bgp": "bgp", "09-internet-edge": "inet",
          "10-multicast": "mcast", "11-qos": "qos", "12-mpls": "mpls", "13-sr-mpls": "srmpls", "14-srv6": "srv6",
          "15-datacenter": "dc", "16-ai-networking": "ai", "17-automation": "auto", "18-troubleshooting": "tshoot",
          "90-my-labs": "demo"}
TEXT = {".md", ".yaml", ".yml", ".txt", ".sh", ".py", ".js", ".json", ".html", ".css", ".toml"}
SKIP = {"docs/adr/0013-lab-layout-and-packs.md", "labctl/tests/test_layout.py", "scripts/dev/migrate-layout.py"}


def module_titles() -> dict[str, str]:
    t = {}
    for m in re.finditer(r"^### (\d\d-[a-z0-9-]+) — (.+)$", (ROOT / "docs/CURRICULUM.md").read_text(), re.M):
        t[m.group(1)] = m.group(2).strip()
    t.setdefault("90-my-labs", "Demos and your own labs")
    return t


def plan() -> tuple[list[dict], dict[str, str]]:
    """One entry per flat folder: where it goes and every id that changes (old -> new)."""
    items, ids = [], {}
    tracked = set(subprocess.run(["git", "ls-files", "labs"], cwd=ROOT, capture_output=True, text=True).stdout.split())
    for d in sorted(core.LABS_DIR.iterdir()):
        if not d.is_dir() or core.NUM_DIR.match(d.name) or d.name.startswith("_"):
            continue
        if not any(t.startswith(f"labs/{d.name}/") for t in tracked):
            print(f"skip {d.name}: not committed yet (someone is still writing it); run this again later")
            continue
        series = (d / "series.yaml").is_file()
        if not series and not (d / "lab.yaml").is_file():
            continue
        labs = core.load_series(d) if series else [core.load_lab(d)]
        meta = core._yaml(d / ("series.yaml" if series else "lab.yaml"))
        module = str(meta.get("module") or labs[0].data.get("module") or "90-my-labs")
        track = TRACKS[module]
        num = int(meta.get("order") or 1)
        slug = re.sub(r"^\d\d-", "", d.name[len(track) + 1:] if d.name.startswith(track + "-") else d.name)
        new_id = f"{track}-{slug}"
        item = {"old": d, "new": core.LABS_DIR / module / f"{num:02d}-{slug}", "module": module, "track": track,
                "series": series, "old_id": labs[0].series["id"] if series else labs[0].id, "new_id": new_id,
                "steps": []}
        ids[item["old_id"]] = new_id
        for l in labs if series else []:
            step_slug = re.sub(r"^\d\d-", "", l.path.name)
            ids[l.id] = f"{new_id}-{step_slug}"
            item["steps"].append((l.path.name, l.id, ids[l.id]))
        items.append(item)
    return items, ids


def check(items: list[dict], ids: dict[str, str]) -> list[str]:
    errs = []
    news = [i["new"] for i in items]
    errs += [f"two folders would move to {p}" for p in {p for p in news if news.count(p) > 1}]
    vals = list(ids.values())
    errs += [f"two labs would get id {v}" for v in {v for v in vals if vals.count(v) > 1}]
    errs += [f"{i['new']} already exists" for i in items if i["new"].exists()]
    return errs


def edit_yaml(f: Path, alias: list[str]):
    """Drop top-level id/module/order lines and add aliases, keeping the rest of the file as written."""
    lines = [ln for ln in f.read_text().splitlines(keepends=True) if not re.match(r"^(id|module|order):", ln)]
    alias = [a for a in alias if a]
    if alias:
        at = next((i + 1 for i, ln in enumerate(lines) if ln.startswith("title:")), 0)
        lines.insert(at, f"aliases: [{', '.join(alias)}]   # ids before ADR-0013; saved progress and links still work\n")
    f.write_text("".join(lines))


def rewrite(text: str, ids: dict[str, str], paths: dict[str, str], queue: bool) -> str:
    """Old ids, labs/<old> paths and container names -> new; `aliases:` lines keep their old ids."""
    return "".join(ln if ln.lstrip().startswith("aliases:") else _rewrite(ln, ids, paths, queue)
                   for ln in text.splitlines(keepends=True))


def _rewrite(text: str, ids: dict[str, str], paths: dict[str, str], queue: bool) -> str:
    for old in sorted(paths, key=len, reverse=True):     # folder paths first: labs/<old>[/...]
        text = re.sub(rf"(?<![\w-])labs/{re.escape(old)}(?![\w-])", f"labs/{paths[old]}", text)
        if queue:                                          # the tester's queue: "<id> <series>/<NN-step>"
            text = re.sub(rf"(?<![\w/-]){re.escape(old)}/", f"{paths[old]}/", text)
    for old in sorted(ids, key=len, reverse=True):
        if old == ids[old]:
            continue
        text = re.sub(rf"(?<![\w-])nf-{re.escape(old)}-", f"nf-{ids[old]}-", text)       # container names
        text = re.sub(rf"(?<![\w./-]){re.escape(old)}(?![\w-])", ids[old], text)
    return text


def known_aliases() -> dict[str, str]:
    """Every old id of a lab already in the tree -> its id, so references to labs moved in an
    earlier run are rewritten too (a lab moved later may still mention them)."""
    out = {}
    for l in core.all_labs():
        if "_layout" in l.data:
            for al in l.data.get("aliases") or []:
                out[al] = l.id
            if l.series:                      # series folders: old series id -> new series id
                sd = core._yaml(l.series["path"] / "series.yaml")
                for al in sd.get("aliases") or []:
                    out[al] = l.series["id"]
    return out


def rewrite_repo(ids: dict[str, str], paths: dict[str, str], extra: list[str]) -> int:
    files = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split()
    changed = 0
    for rel in files:
        f = ROOT / rel
        if rel in SKIP or f.suffix not in TEXT or not f.is_file() or "/fixtures/" in rel:
            continue
        old = f.read_text(errors="strict")
        new = rewrite(old, ids, paths, queue=False)
        if new != old:
            f.write_text(new); changed += 1
            print(f"  references: {rel}")
    for x in extra:
        f = Path(x).expanduser()
        old = f.read_text()
        new = rewrite(old, ids, paths, queue=True)
        if new != old:
            if not (bak := f.with_suffix(f.suffix + ".pre-0013")).exists():   # keep the first backup
                shutil.copy2(f, bak)
            f.write_text(new); changed += 1
    return changed


def labs_running() -> list[str]:
    try:
        out = subprocess.run(["limactl", "shell", "pyite", "--", "sudo", "-n", "docker", "ps", "--format", "{{.Names}}"],
                             capture_output=True, text=True, timeout=60).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ["(could not ask the VM which labs are running)"]
    return sorted({n for n in out.split() if n.startswith(core.PREFIX + "-")})


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--extra", nargs="*", default=[], help="files outside git to rewrite too (tester queues)")
    ap.add_argument("--skip-running-check", action="store_true", help="only for tests on a copy of the repo")
    ap.add_argument("--refs-only", action="store_true", help="move nothing; rewrite references to every old id")
    a = ap.parse_args()
    if a.refs_only:
        print(f"rewrote references in {rewrite_repo(known_aliases(), {}, a.extra)} files"); return
    items, ids = plan()
    titles = module_titles()
    for i in items:
        print(f"{i['old'].relative_to(ROOT)}  ->  {i['new'].relative_to(ROOT)}   id {i['old_id']} -> {i['new_id']}")
        for name, old, new in i["steps"]:
            print(f"    {name}: {old} -> {new}")
    errs = check(items, ids)
    for e in errs:
        print("ERROR:", e)
    if errs or not a.apply:
        print(f"\n{len(items)} folders, {sum(o != n for o, n in ids.items())} ids change." +
              ("" if a.apply else " Dry run: nothing changed (add --apply)."))
        sys.exit(1 if errs else 0)

    # only labs whose topology name changes matter: a running series keeps its id, so its containers stay valid
    renamed = {f"{core.PREFIX}-{o}-" for o, n in ids.items() if o != n}
    if not a.skip_running_check and (up := [c for c in labs_running() if any(c.startswith(r) for r in renamed) or c.startswith("(")]):
        sys.exit(f"labs are running whose ids change ({', '.join(up[:5])}): stop them first")
    dirty = subprocess.run(["git", "status", "--porcelain", "--", *[str(i["old"]) for i in items]], cwd=ROOT,
                           capture_output=True, text=True).stdout.strip()
    if dirty:
        sys.exit(f"uncommitted changes in folders that would move:\n{dirty}")

    for m in sorted({i["module"] for i in items}):
        md = core.LABS_DIR / m
        md.mkdir(exist_ok=True)
        if not (md / "module.yaml").exists():
            (md / "module.yaml").write_text(f"title: {json.dumps(titles.get(m, m))}\ntrack: {TRACKS[m]}\n")
    paths = {}
    for i in items:
        subprocess.run(["git", "mv", str(i["old"]), str(i["new"])], cwd=ROOT, check=True)
        paths[i["old"].name] = str(i["new"].relative_to(core.LABS_DIR))
    subprocess.run(["git", "add", "--", *[f"labs/{m}/module.yaml" for m in {i["module"] for i in items}]], cwd=ROOT, check=True)

    changed = rewrite_repo({**known_aliases(), **ids}, paths, a.extra)
    print(f"rewrote references in {changed} files")
    for i in items:   # after the rewrite, so the old ids in aliases: stay old
        if i["series"]:
            edit_yaml(i["new"] / "series.yaml", [i["old_id"]] if i["old_id"] != i["new_id"] else [])
            for name, old_id, _new in i["steps"]:
                edit_yaml(i["new"] / name / "lab.yaml", [old_id])
        else:
            edit_yaml(i["new"] / "lab.yaml", [i["old_id"]] if i["old_id"] != i["new_id"] else [])

    prof = core.RUN_DIR / "progress" / "profiles.json"
    if prof.is_file():
        if not (bak := prof.with_suffix(".json.pre-0013")).exists():         # keep the first backup
            shutil.copy2(prof, bak)
        d = json.loads(prof.read_text())
        for p in d.get("profiles", {}).values():
            p["labs"] = {ids.get(k, k): v for k, v in (p.get("labs") or {}).items()}
        prof.write_text(json.dumps(d, indent=1, sort_keys=True))
        print(f"progress: lab ids renamed in {len(d.get('profiles', {}))} profiles (backup {prof.name}.pre-0013)")
    print("done. Next: labctl validate, git status, review, commit.")


if __name__ == "__main__":
    main()

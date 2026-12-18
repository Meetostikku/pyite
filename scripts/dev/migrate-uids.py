#!/usr/bin/env python3
"""Move the course (labs/) to the ADR-0017 layout: a uid per lab, series and module, order lists,
folders without NN- numbers. Dry run by default.

  scripts/dev/migrate-uids.py              # what it would do
  scripts/dev/migrate-uids.py --apply      # do it (renames with git mv, then the edits)
  scripts/dev/migrate-uids.py --apply --commit   # and commit: (a) renames only, (b) edits only

Idempotent: on a migrated tree it only fixes what is missing. After rebasing a branch onto the
migration, run it with --apply: a new NN- lab gets its name, a uid and its list line, at the place
its number implied; a new module gets its line in labs/areas.yaml.

It checks its own result: every module keeps the same labs in the same order (compared by id), the same
FRR version pairs, and a clean `labctl validate` for the layout.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "labctl"))

from pyite import core, uidmigrate  # noqa: E402


def snapshot() -> list[tuple]:
    """(id, module, area, FRR original, series step) of every course lab, in list order."""
    core._LABS["key"] = None
    core._COURSE["key"] = None
    return [(l.id, l.data.get("module"), l.data.get("area"), l.data.get("variant_of"), (l.series or {}).get("step"))
            for l in core.all_labs(include_off=True) if not l.data.get("pack")]


def per_module(snap: list[tuple], keys: dict[str, str]) -> dict:
    """Each module's labs in order (with area, FRR original, step): what must not change. The module
    order itself does: modules now group by area (ADR-0017), so the security modules come together."""
    out: dict = {}
    for i, mod, area, orig, step in snap:
        out.setdefault(keys.get(mod, mod), []).append((i, area, orig, step))
    return out


def git(*a) -> str:
    return subprocess.run(["git", *a], cwd=REPO, check=True, capture_output=True, text=True).stdout


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--apply", action="store_true", help="make the changes (default: show them)")
    ap.add_argument("--commit", action="store_true", help="with --apply: commit the renames, then the edits")
    ap.add_argument("--trailer", action="append", default=[], help="a line added to both commit messages")
    a = ap.parse_args()
    before = snapshot()
    p = uidmigrate.plan(core.LABS_DIR, course=True)
    print(f"{len(p.renames)} folders to rename, {len(p.module_keys)} module keys to change, "
          f"{sum(1 for f, (k, e) in p.lists.items() if f.parent.exists() or True)} lists to write")
    for n in p.notes:
        print(f"  note: {n}")
    if not a.apply:
        for old, new in p.renames[:15]:
            print(f"  {old.relative_to(REPO)} -> {new.name}")
        if len(p.renames) > 15:
            print(f"  ... and {len(p.renames) - 15} more")
        print("dry run: nothing changed (--apply to do it)")
        return 0
    if a.commit and git("status", "--porcelain", "--untracked-files=no").strip():
        sys.exit("the working tree has changes: commit or set them aside first")
    uidmigrate.apply_renames(p, git=True)
    if a.commit and p.renames:
        git("commit", "-q", "-s", "-m", "Lab folders lose their NN- numbers (ADR-0017): renames only\n\n"
            "Pure git mv, so git follows every file through a rebase. The uids, order lists and\n"
            "references are the next commit; the tree doesn't load between the two.\n"
            + "".join(f"\n{t}" for t in a.trailer))
    counts = uidmigrate.apply_edits(p)
    if p.renames:
        rows = uidmigrate.id_map_rows(p)
        old_rows = uidmigrate.ID_MAP.read_text().splitlines()[1:] if uidmigrate.ID_MAP.is_file() else []
        uidmigrate.ID_MAP.write_text("\n".join(rows[:1] + old_rows + rows[1:]) + "\n")
    print("edits: " + ", ".join(f"{k} {v}" for k, v in counts.items()))
    after = snapshot()
    ok = True
    want, got = per_module(before, p.module_keys), per_module(after, {})
    if want != got:
        ok = False
        for m in sorted(set(want) | set(got)):
            if want.get(m) != got.get(m):
                print(f"FAIL: module {m} changed: {len(want.get(m) or [])} labs before, {len(got.get(m) or [])} after")
                for x, y in zip(want.get(m) or [], got.get(m) or []):
                    if x != y:
                        print(f"  first difference: {x} -> {y}")
                        break
    problems = {k: v for k, v in core.LAYOUT.items()}
    layout = [(l.id, e) for l in core.all_labs(include_off=True) for e in l.data.get("_layout") or []]
    for k, v in list(problems.items())[:10]:
        print(f"FAIL layout {k}: {v[0]}")
    for i, e in layout[:10]:
        print(f"FAIL {i}: {e}")
    ok = ok and not problems and not layout and not core.BROKEN
    for k, v in list(core.BROKEN.items())[:10]:
        print(f"FAIL {k} doesn't load: {v}")
    left = subprocess.run(["git", "grep", "-nE", r"labs/[0-9]{2}-[a-z]", "--", ".", ":!CHANGELOG.md", ":!docs/adr",
                           ":!labctl/tests/test_layout.py", ":!labctl/tests/test_uid_layout.py",
                           ":!scripts/dev/migrate-layout.py", ":!scripts/dev/migrate-uids.py", ":!docs/RELEASE_NOTES_*"],
                          cwd=REPO, capture_output=True, text=True).stdout.splitlines()
    if left:
        print(f"note: {len(left)} lines still name a labs/NN- path (a folder that no longer exists?):")
        for ln in left[:10]:
            print(f"  {ln[:160]}")
    if ok and a.commit:
        git("add", "-A", "labs", "docs", "scripts", "labctl", "vscode", "packs", "images", "README.md", "CONTRIBUTING.md")
        git("commit", "-q", "-s", "-m", "Lab uids, order lists and references (ADR-0017): edits only\n\n"
            "scripts/dev/migrate-uids.py --apply: a uid in every lab, series and module yaml; labs:/steps:\n"
            "lists and areas.yaml modules: lists from the old folder order; variant_of: <uid> in FRR\n"
            "versions; old module keys kept in aliases:; check-ins, after:, code spans and labs/ paths\n"
            "rewritten; docs/adr/0017-id-map.tsv.\n" + "".join(f"\n{t}" for t in a.trailer))
    print("OK: same ids, same order, layout clean" if ok else "NOT OK: see above")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

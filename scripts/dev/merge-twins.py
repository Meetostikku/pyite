#!/usr/bin/env python3
"""merge-twins.py [--apply] [lab-id ...]: one README per lab and its FRR version (cleanup step 5, user Dec 28).

For each FRR version (a lab with variant_of:) that still has its own README.md, write the base lab's README as one
file with version blocks (labctl/pyite/vblocks.py) and remove the FRR version's README. Lossless: before writing,
it checks that the merged file renders back to both old READMEs byte for byte, and refuses the pair otherwise.
Dry run by default (prints what it would do and the line counts); --apply writes and stages with git.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "labctl"))
from pyite import core, vblocks   # noqa: E402


def pairs(ids: list[str]) -> list[tuple]:
    labs = core.all_labs(include_off=True)
    by = {l.id: l for l in labs}
    out = []
    for t in labs:
        if not t.data.get("variant") or (ids and t.id not in ids):
            continue
        b = by.get(t.data.get("variant_of"))
        if b and (t.path / "README.md").is_file() and (b.path / "README.md").is_file():
            out.append((b, t))
    return out


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("labs", nargs="*", help="FRR version ids (default: every one)")
    a = ap.parse_args(argv)
    before = after = bad = done = 0
    for base, twin in pairs(a.labs):
        bf, tf = base.path / "README.md", twin.path / "README.md"
        old_b, old_t = bf.read_text(), tf.read_text()
        if vblocks.has_blocks(old_b) or vblocks.has_blocks(old_t):
            print(f"skip {twin.id}: a README already has version blocks")
            bad += 1
            continue
        merged = vblocks.merge(old_b, old_t)
        if vblocks.render(merged, "srl") != old_b or vblocks.render(merged, "frr") != old_t or vblocks.lint(merged):
            print(f"REFUSED {twin.id}: the merge does not round-trip")
            bad += 1
            continue
        nb, nm = old_b.count("\n") + old_t.count("\n") + 2, merged.count("\n") + 1
        before, after, done = before + nb, after + nm, done + 1
        print(f"{base.id} + {twin.id}: {nb} -> {nm} lines, {vblocks.block_lines(merged)}")
        if a.apply:
            bf.write_text(merged)
            subprocess.run(["git", "rm", "-q", str(tf)], cwd=REPO, check=True)
            subprocess.run(["git", "add", str(bf)], cwd=REPO, check=True)
    print(f"{done} pair(s){' merged' if a.apply else ' would merge'}: {before} -> {after} lines"
          f"{f'; {bad} refused or skipped' if bad else ''}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

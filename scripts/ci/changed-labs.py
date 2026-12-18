#!/usr/bin/env python3
"""Which labs a push changed, as scripts/test-labs.sh targets: a lab's id, or its series' id.

    scripts/ci/changed-labs.py <base-sha> [<head-sha>]       # prints targets, space separated

A file under labs/ belongs to the lab whose folder holds it. A change anywhere in a series (series.yaml, a
step, the series' shared configs) tests the whole series, since its steps build on each other. Files
that belong to no lab (a module's README) and labs the commit deleted are left out, as are reading
lessons and builder sandboxes (test-labs.py has nothing to test there). Changes outside labs/ give
nothing: the platform has its own tests, and the nightly run covers everything.

An unknown or all-zero base (a new branch, a force push) compares with the head's parent.
"""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "labctl"))
from pyite import core  # noqa: E402


def git(*args: str) -> str:
    return subprocess.run(["git", "-C", str(REPO), *args], capture_output=True, text=True, check=True).stdout


def changed_files(base: str, head: str) -> list[str]:
    try:
        if not base or set(base) == {"0"}:
            raise subprocess.CalledProcessError(1, "no base")
        git("cat-file", "-e", f"{base}^{{commit}}")
    except subprocess.CalledProcessError:
        base = f"{head}~1"
    return [f for f in git("diff", "--name-only", f"{base}..{head}", "--", "labs/").splitlines() if f]


def targets(files: list[str]) -> list[str]:
    owner: dict[Path, str] = {}   # a lab's folder, or a series' folder -> what test-labs.sh is given
    for lab in core.all_labs():
        if lab.reading or lab.data.get("builder"):
            continue
        if lab.series:
            owner[lab.path.parent.resolve()] = lab.series["id"]
        else:
            owner[lab.path.resolve()] = lab.id
    out: dict[str, None] = {}
    for f in files:
        p = (REPO / f).resolve()
        for d in [p, *p.parents]:
            if d in owner:
                out[owner[d]] = None
                break
            if d == core.LABS_DIR.resolve():
                break
    return list(out)


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    base, head = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "HEAD"
    print(" ".join(targets(changed_files(base, head))))
    return 0


if __name__ == "__main__":
    sys.exit(main())

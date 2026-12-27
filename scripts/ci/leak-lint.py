#!/usr/bin/env python3
"""CI gate: no troubleshooting lab's README names a token from its own fix (a fault leak, Gitea #20-#22).

The same heuristic review-labs.py runs per module (leak_lint), over every troubleshooting lab in the
course, static only (no VM). A false positive is silenced in the README with <!-- leak-ok: token -->.
Exit 1 when any lab leaks. About 2 s.
"""
from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("review_labs", REPO / "scripts" / "review-labs.py")
review = importlib.util.module_from_spec(spec)
spec.loader.exec_module(review)


def main() -> int:
    checked, leaks = 0, []
    for lab in review.core.all_labs():
        if not review.TSHOOT.search(lab.id):
            continue
        readme = lab.path / "README.md"
        if not readme.exists():
            continue
        checked += 1
        for w in review.leak_lint(lab, readme.read_text()):
            leaks.append(f"{lab.id}: {w}")
    for line in leaks:
        print(line)
    print(f"leak lint: {checked} troubleshooting labs, {len(leaks)} with a possible fault leak")
    return 1 if leaks else 0


if __name__ == "__main__":
    sys.exit(main())

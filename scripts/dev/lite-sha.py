#!/usr/bin/env python3
"""Record that a lite browser copy was checked against its full parent (labctl/pyite/lite.py).

    scripts/dev/lite-sha.py labs/routing/foo/routing-foo.browser.yml [...]

Writes the parent's sha256 into the lite file's `pyite.parent_sha` line, changing nothing else in the file. Run it
after you have looked at a parent change and made the lite copy match (or decided it needs nothing): `labctl
validate` warns while the recorded hash and the parent differ.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "labctl"))
from pyite import lite  # noqa: E402

LINE = re.compile(r"^(\s*parent_sha:\s*).*$", re.M)


def main(argv: list[str]) -> int:
    if not argv:
        print(__doc__.strip())
        return 2
    bad = 0
    for a in argv:
        f = Path(a)
        if not f.name.endswith(lite.SUFFIX) or not f.is_file():
            print(f"{a}: not a lite copy (<name>{lite.SUFFIX})", file=sys.stderr)
            bad += 1
            continue
        parent = f.with_name(f.name.removesuffix(lite.SUFFIX) + ".clab.yml")
        if lite.meta(f).get("lite_of") != parent.name or not parent.is_file():
            print(f"{a}: pyite.lite_of must be {parent.name}, beside it", file=sys.stderr)
            bad += 1
            continue
        text = f.read_text()
        if not LINE.search(text):
            print(f"{a}: no pyite.parent_sha line to update", file=sys.stderr)
            bad += 1
            continue
        f.write_text(LINE.sub(lambda m: m.group(1) + lite.sha(parent), text, count=1))
        print(f"{a}: parent_sha = sha256 of {parent.name}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

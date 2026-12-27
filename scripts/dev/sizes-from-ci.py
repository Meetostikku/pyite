#!/usr/bin/env python3
"""Copy the lab sizes the CI box measured into labs/_sizes/ (Gitea #1488).

    scripts/dev/sizes-from-ci.py                 # read the CI box's logs over ssh (host pyite-ci)
    scripts/dev/sizes-from-ci.py --host other    # another host with ~/pyite-ci/logs
    scripts/dev/sizes-from-ci.py --logs DIR      # logs already copied here (*.log)

Every lab test run prints "SIZE <lab id> <MB> MB peak, <n> nodes, size <S|M|...>" for each lab
(scripts/test-labs.py). This reads those lines, the newest log last so its value wins, and records each
lab's peak the same way a local test run does: a lab's file is written when it has none or the peak
moved by more than 10%. Only reads the CI box. Review `git status labs/_sizes` and commit the files.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "labctl"))
from pyite import resources  # noqa: E402

LINE = re.compile(r"^SIZE (\S+) (\d+) MB peak, (\d+) nodes(?:, size (\w+))?")


def parse(text: str) -> dict[str, tuple[int, int]]:
    """{lab id: (peak MB, nodes)} from test-labs output; a later line for a lab replaces an earlier one."""
    out = {}
    for line in text.splitlines():
        m = LINE.match(line.strip())
        if m:
            out[m.group(1)] = (int(m.group(2)), int(m.group(3)))
    return out


def ci_logs(host: str) -> str:
    """The CI box's run logs, oldest first (their names are their start times)."""
    r = subprocess.run(["ssh", "-o", "ConnectTimeout=10", host,
                        "cd ~/pyite-ci/logs && for f in $(ls *.log | sort); do grep -h '^SIZE ' \"$f\"; done"],
                       capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"could not read {host}'s logs: {r.stderr.strip()}")
    return r.stdout


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--host", default="pyite-ci")
    ap.add_argument("--logs", type=Path, help="a folder of copied logs instead of ssh")
    ap.add_argument("--vm", default="S", help="the CI VM's size (default S)")
    a = ap.parse_args()
    text = "\n".join(f.read_text(errors="ignore") for f in sorted(a.logs.glob("*.log"))) if a.logs else ci_logs(a.host)
    sizes = parse(text)
    known = {l.id for l in resources.core.all_labs(include_off=True)}
    wrote = 0
    for lab_id, (mb, nodes) in sorted(sizes.items()):
        if lab_id not in known:
            print(f"skip {lab_id}: no such lab here")
            continue
        if resources.record(lab_id, mb, nodes, a.vm):
            wrote += 1
            print(f"{lab_id}: {mb} MB ({resources.size_for(mb)})")
    print(f"{len(sizes)} lab(s) measured, {wrote} file(s) written in {resources.SIZES_DIR.relative_to(REPO)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

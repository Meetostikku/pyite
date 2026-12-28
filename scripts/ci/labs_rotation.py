"""The nightly lab run's two rules, kept apart from accept.py so they can be unit-tested without the VM.

rotation_shard(day, n): which of n shards runs on a date. Deterministic from the date alone (the day
number counted from 1970-01-01 UTC, modulo n), so the whole course runs every n nights, and two runs on
the same date pick the same shard. accept.py --rotate n uses today's UTC date; --rotate-date overrides it.

judge(failed, known): "fail only on new reds". `failed` are the lab ids that failed this run; `known` is
scripts/ci/labs-known-red.txt, the labs someone already knows are red (one issue each). A failure that is
in the file is reported and does not fail the run; a failure that is not in it does. A listed lab that
passed (or was not in tonight's shard) is only reported when it passed, so the entry can be removed.
"""
from __future__ import annotations

import datetime as dt
from pathlib import Path


def rotation_shard(day: dt.date, n: int) -> int:
    """1-based shard index for this date: consecutive dates run consecutive shards."""
    if n < 1:
        raise ValueError("n must be at least 1")
    return (day - dt.date(1970, 1, 1)).days % n + 1


def load_known_red(path: Path) -> dict[str, str]:
    """{lab id: the rest of its line (issue number, reason)}. Blank lines and # comments are ignored."""
    known: dict[str, str] = {}
    if not path.exists():
        return known
    for raw in path.read_text().splitlines():
        line = raw.split("#", 1)[0].strip() if raw.lstrip().startswith("#") else raw.strip()
        if not line:
            continue
        lab, _, why = line.partition(" ")
        known[lab] = why.strip()
    return known


def judge(failed: list[str], passed: list[str], known: dict[str, str]) -> tuple[list[str], list[str], list[str]]:
    """(new reds, known reds that failed again, known reds that passed tonight: remove from the file)."""
    new = sorted(x for x in failed if x not in known)
    again = sorted(x for x in failed if x in known)
    fixed = sorted(x for x in passed if x in known)
    return new, again, fixed

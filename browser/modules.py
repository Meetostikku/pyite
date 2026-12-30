#!/usr/bin/env python3
"""The preview's labs, one file per course module: browser/modules/<letter>.json, {"title", "labs": [paths]}.

Modules come in file-name order (a.json, b.json, ...), each lab in its module's order. One file per module lets
the sessions that build modules add labs without touching each other's lists. Run it to print the lab paths, one
per line (the CI's browser gate reads them this way):

    python3 browser/modules.py
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

DIR = Path(__file__).resolve().parent / "modules"


def modules() -> list[dict]:
    """Every module, in order: {"file", "title", "labs"}."""
    out = []
    for f in sorted(DIR.glob("*.json")):
        d = json.loads(f.read_text())
        out.append({"file": f.name, "title": d["title"], "labs": list(d["labs"])})
    return out


def lab_paths() -> list[str]:
    """Every lab path, module by module; a path in two modules is an error."""
    seen: dict[str, str] = {}
    for m in modules():
        for p in m["labs"]:
            if p in seen:
                raise SystemExit(f"browser/modules: {p} is in both {seen[p]} and {m['file']}")
            seen[p] = m["file"]
    return list(seen)


if __name__ == "__main__":
    sys.stdout.write("".join(p + "\n" for p in lab_paths()))

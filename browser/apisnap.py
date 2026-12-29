"""The PYITE UI's read-only API answers for the preview labs, written once at build time.

The page runs the real UI (labctl/ui) with no UI server: web/backend.js answers its /api calls, the live ones
from the browser VM and the read-only ones from the JSON this writes. Each answer comes from ui_server.py's own
route, called in-process as if no lab were running (no Docker is needed), so the workbook, topology and lab
list are exactly what the installed PYITE shows.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "labctl"))
from pyite import core, ui_server  # noqa: E402

GLOBAL = ["/areas", "/install", "/profiles", "/checkins", "/videos"]
PER_LAB = ["", "/ipam"]


def _get(path: str):
    h = ui_server.Handler.__new__(ui_server.Handler)
    h.path, h.headers = "/api" + path, {"Host": "127.0.0.1"}
    out: dict = {}
    h._guard = lambda _m: None

    def j(obj, status=200):
        out.update(status=status, body=obj)
    h._json = j
    h._route("GET")
    if out.get("status") != 200:
        raise SystemExit(f"apisnap: GET /api{path}: {out.get('status')} {out.get('body')}")
    return out["body"]


def snapshot(labs: list[core.Lab]) -> dict:
    core.running_labs = lambda *a, **k: {}   # nothing runs at build time; and the build machine has no Docker
    ids = [l.id for l in labs]
    snap = {p: _get(p) for p in GLOBAL}
    snap["/labs"] = [l for l in _get("/labs") if l["id"] in ids]
    snap["/videos"] = {**snap["/videos"], "lessons": {}}   # the preview streams no videos
    for i in ids:
        for p in PER_LAB:
            snap[f"/labs/{i}{p}"] = _get(f"/labs/{i}{p}")
    # the node pages' views (images.yaml `views:`), so GET /labs/<id>/view runs the same commands
    snap["_views"] = {k: v.get("views", {}) for k, v in core.kinds().items() if k in ("host", "frr")}
    return snap


def write(labs: list[core.Lab], out: Path) -> None:
    out.write_text(json.dumps(snapshot(labs), separators=(",", ":"), default=str))

"""Learner profiles and progress: who is learning, and which labs and tasks they have finished.

Local profiles only (a name, no password): one JSON file under .run/progress/, written atomically
under a lock. Built so real accounts could replace the profile id later.

Per profile and lab:
  tasks    task numbers whose checks have all passed at least once (they accumulate, so a check
           that reads live state, like a MAC entry that ages out, doesn't undo progress)
  total    how many tasks the lab has
  done     "checks" (every task passed) or "manual" (the learner marked it), else absent
  seen     the learner used Start solved / Apply solution: checks then don't count as their work
  assisted True while the running lab has the reference solution applied
  opened   last time the lab was opened (for "Continue where you left off")
"""
from __future__ import annotations

import json
import os
import re
import secrets
import threading
import time
from pathlib import Path

from . import core
from .core import RUN_DIR, LabError

FILE = RUN_DIR / "progress" / "profiles.json"
LOCK = threading.Lock()
PID = re.compile(r"^[0-9a-f]{12}$")
TASK = re.compile(r"^\s*Task\s+(\d+)\b", re.I)


def _load() -> dict:
    try:
        return json.loads(FILE.read_text())
    except (OSError, ValueError):
        return {"profiles": {}}


def _save(d: dict):
    FILE.parent.mkdir(parents=True, exist_ok=True)
    tmp = FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(d, indent=1, sort_keys=True))
    os.replace(tmp, FILE)


def _name(name) -> str:
    name = " ".join(str(name or "").split())[:40]
    if not name:
        raise LabError("a profile needs a name")
    return name


def _profile(d: dict, pid: str) -> dict:
    if not PID.match(pid or "") or pid not in d["profiles"]:
        raise LabError("no such profile")
    return d["profiles"][pid]


def listing() -> list[dict]:
    with LOCK:
        d = _load()
    return sorted(({"id": k, "name": v["name"]} for k, v in d["profiles"].items()), key=lambda p: p["name"].lower())


def create(name) -> dict:
    with LOCK:
        d = _load()
        pid = secrets.token_hex(6)
        d["profiles"][pid] = {"name": _name(name), "created": time.time(), "labs": {}, "modules": {}}
        _save(d)
    return {"id": pid, "name": d["profiles"][pid]["name"]}


def rename(pid: str, name) -> dict:
    with LOCK:
        d = _load()
        _profile(d, pid)["name"] = _name(name)
        _save(d)
    return {"id": pid, "name": d["profiles"][pid]["name"]}


def delete(pid: str) -> dict:
    with LOCK:
        d = _load()
        _profile(d, pid)
        del d["profiles"][pid]
        _save(d)
    return {"ok": True}


def get(pid: str) -> dict:
    with LOCK:
        p = _profile(_load(), pid)
    return {"id": pid, "name": p["name"], "labs": p.get("labs", {}), "modules": p.get("modules", {}),
            "lab_mode": p.get("lab_mode", "mixed")}


LAB_MODES = ("mixed", "frr")   # which version of a lab is listed: SR Linux + FRR, or FRR only


def set_mode(pid: str, mode) -> dict:
    if mode not in LAB_MODES:
        raise LabError(f"lab_mode must be one of {', '.join(LAB_MODES)}")
    with LOCK:
        d = _load()
        _profile(d, pid)["lab_mode"] = mode
        _save(d)
    return get(pid)


def _lab(p: dict, lab_id: str) -> dict:
    # an FRR version (ospf-adjacencies-hellos-frr) keeps its progress under the original's id
    return p.setdefault("labs", {}).setdefault(core.progress_id(lab_id), {})


def task_of(check_name: str, index: int) -> int:
    """The task a check grades: from "Task N: …", else one task per check (older labs)."""
    m = TASK.match(check_name or "")
    return int(m.group(1)) if m else 1000 + index


def lab_tasks(checks: list[dict]) -> list[int]:
    return sorted({task_of(c.get("name", ""), i) for i, c in enumerate(checks)
                   if not str(c.get("name", "")).lower().startswith("baseline")})


def _update(pid: str | None, lab_id: str, fn):
    """Apply fn(lab_record) for a profile; quietly does nothing without a valid profile."""
    if not pid:
        return None
    with LOCK:
        d = _load()
        try:
            p = _profile(d, pid)
        except LabError:
            return None
        rec = _lab(p, lab_id)
        fn(rec)
        _save(d)
        return dict(rec)


def opened(pid, lab_id: str):
    return _update(pid, lab_id, lambda r: r.__setitem__("opened", time.time()))


def started(pid, lab_id: str, solved: bool):
    def fn(r):
        r["assisted"] = bool(solved)
        if solved:
            r["seen"] = True
    return _update(pid, lab_id, fn)


def solved(pid, lab_id: str):
    def fn(r):
        r["assisted"] = True
        r["seen"] = True
    return _update(pid, lab_id, fn)


def passed(pid, lab_id: str):
    """A series moved on past this lab by applying its solution: seen, unless already done."""
    def fn(r):
        if not r.get("done") and not r.get("tasks"):
            r["seen"] = True
    return _update(pid, lab_id, fn)


def mark(pid, lab_id: str, done: bool):
    def fn(r):
        if done:
            r["done"] = "manual"
        else:
            r.pop("done", None)
    return _update(pid, lab_id, fn)


def checks_ran(pid, lab_id: str, checks: list[dict], results: list[dict]):
    """Record which tasks passed in this run. Ignored while the reference solution is applied."""
    tasks = lab_tasks(checks)

    def fn(r):
        r["total"] = len(tasks)
        if r.get("assisted"):
            return
        by_task: dict[int, list[bool]] = {}
        for i, res in enumerate(results):
            if str(res.get("name", "")).lower().startswith("baseline"):
                continue
            by_task.setdefault(task_of(res.get("name", ""), i), []).append(bool(res.get("ok")))
        passed = {t for t, oks in by_task.items() if oks and all(oks)}
        r["tasks"] = sorted(set(r.get("tasks", [])) | passed)
        if tasks and set(tasks) <= set(r["tasks"]) and r.get("done") != "manual":
            r["done"] = "checks"
    return _update(pid, lab_id, fn)


def checkin(pid, result: dict):
    """Record a module check-in. A pass marks the module skipped; a later fail doesn't undo that
    (the learner clears it with clear_checkin), so a retry for fun can't lose a skip."""
    if not pid:
        return None
    with LOCK:
        d = _load()
        try:
            p = _profile(d, pid)
        except LabError:
            return None
        m = p.setdefault("modules", {}).setdefault(result["module"], {})
        m["checkin"] = {k: result[k] for k in ("score", "of", "passed")} | {"at": time.time()}
        if result["passed"]:
            m["skipped"] = True
        _save(d)
        return dict(m)


def clear_checkin(pid, module: str):
    with LOCK:
        d = _load()
        m = _profile(d, pid).setdefault("modules", {}).get(module) or {}
        m.pop("skipped", None)
        _save(d)
        return dict(m)

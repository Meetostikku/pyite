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
  opened   last time the lab was opened (for "Continue where you left off"; opening a reading
           lesson doesn't count it as read: the learner marks it, which sets done)
  run_s    seconds the lab ran after this learner started it (see "Lab time" below)
  active_s seconds the learner had the lab's page in front and in use
  days     {"YYYY-MM-DD": [run_s, active_s]} for the last DAYS_KEPT days (the learner's own dates)

Per profile, besides labs and modules:
  open     {lab: {lab, topo, since, seen}}: runs started from the UI and not seen stopped yet
  last_active  the last time this learner used a lab (a Start, or a heartbeat with active time)
  recent   the last RECENT_MAX events (lab done, check-in), oldest first
  tz       the learner's UTC offset in minutes (from the browser), for the per-day buckets

Lab time. Running time is counted from what the server sees, never from an open-ended interval:
a run accrues the time between two observations of its topology being up (start, the reconciler
every minute, stop), a gap longer than GAP counts nothing (the server or VM was down, so we can't
tell), and nothing counts more than IDLE after the learner's last activity on any lab page (a lab
left running overnight stops counting; it counts again once they're back). Active time comes from the page's heartbeats; a
profile can't gain more active time than wall-clock time passes, so two open tabs don't count twice.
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
TASK = re.compile(r"^\s*(?:Task|Ticket)\s+(\d+)\b", re.I)   # troubleshooting labs grade "Ticket N" (#477)
DAYS_KEPT = 14          # per-day buckets kept per lab ("this week" needs at most 7)
RECENT_MAX = 20         # events kept per profile
IDLE = 30 * 60          # running time stops counting this long after the learner's last activity
GAP = 15 * 60           # observations further apart than this: unknown, counted as nothing
BEAT_MAX = 60           # one heartbeat reports at most this many active seconds
BEATS: dict[str, float] = {}   # profile -> time of its last accepted heartbeat (memory only)


def _load() -> dict:
    try:
        d = json.loads(FILE.read_text())
    except (OSError, ValueError):
        return {"profiles": {}, "format": FORMAT}
    try:
        if migrate(d):
            if not BACKUP.exists():
                BACKUP.write_text(FILE.read_text())   # the first rewrite keeps the file as it was
            _save(d)
    except Exception:   # a mapping problem must never lock a learner out of their profile
        pass
    return d


# ---------------------------------------------------------------- keys (ADR-0017)
# Progress is kept under each lab's uid (core.progress_key: an FRR version's is its original's) and
# check-in results under each module's uid. Profiles live on every learner's machine, so the old keys
# (readable lab ids, aliases, module folder names such as 06-ospf) are mapped here, on load, not by a
# one-shot script. A key that matches nothing (a pack not installed yet) is kept and tried again later.

FORMAT = 2
BACKUP = FILE.with_name("profiles.json.pre-0017")
_MAPPED: dict = {"key": None}


def _merge_lab(a: dict, b: dict) -> dict:
    """Two records that turn out to be one lab (an FRR version saved under its own id, before 2026-11-27)."""
    out = {**b, **a}
    out["tasks"] = sorted(set(a.get("tasks") or []) | set(b.get("tasks") or []))
    if not out["tasks"]:
        out.pop("tasks")
    for k in ("run_s", "active_s"):
        if k in a or k in b:
            out[k] = a.get(k, 0) + b.get(k, 0)
    if a.get("opened") or b.get("opened"):
        out["opened"] = max(a.get("opened") or 0, b.get("opened") or 0)
    days = {}
    for src in (a, b):
        for day, v in (src.get("days") or {}).items():
            old = days.get(day, [0, 0])
            days[day] = [old[0] + v[0], old[1] + v[1]]
    if days:
        out["days"] = days
    done = {a.get("done"), b.get("done")} - {None}
    if done:
        out["done"] = "checks" if "checks" in done else "manual"
    for k in ("seen", "assisted"):
        if a.get(k) or b.get(k):
            out[k] = True
    if a.get("total") or b.get("total"):
        out["total"] = max(a.get("total") or 0, b.get("total") or 0)
    return out


def _merge_module(a: dict, b: dict) -> dict:
    out = {**b, **a}
    if a.get("skipped") or b.get("skipped"):
        out["skipped"] = True
    cks = [x["checkin"] for x in (a, b) if x.get("checkin")]
    if cks:
        out["checkin"] = max(cks, key=lambda c: c.get("at") or 0)
    return out


def migrate(d: dict) -> bool:
    """Map every lab and module key of every profile to its progress key. Idempotent; True if changed."""
    labs = core.all_labs(include_off=True)
    key = (core._LABS.get("key") and hash(core._LABS["key"]), json.dumps(d, sort_keys=True).__hash__())
    if not labs or _MAPPED["key"] == key:
        return False
    lab_key, mod_key = core.progress_id, core.module_progress_key
    changed = d.get("format") != FORMAT
    d["format"] = FORMAT
    for p in (d.get("profiles") or {}).values():
        recs: dict = {}
        for k, r in (p.get("labs") or {}).items():
            nk = lab_key(k)
            changed |= nk != k
            recs[nk] = _merge_lab(recs[nk], r) if nk in recs else r
        if "labs" in p:
            p["labs"] = recs
        mods: dict = {}
        for k, m in (p.get("modules") or {}).items():
            nk = mod_key(k)
            changed |= nk != k
            mods[nk] = _merge_module(mods[nk], m) if nk in mods else m
        if "modules" in p:
            p["modules"] = mods
        if p.get("open"):
            opens = {}
            for k, o in p["open"].items():
                nk = lab_key(k)
                changed |= nk != k
                opens.setdefault(nk, o)
            p["open"] = opens
        for e in p.get("recent") or []:
            for f, fn in (("lab", lab_key), ("module", mod_key)):
                if e.get(f):
                    nk = fn(e[f])
                    changed |= nk != e[f]
                    e[f] = nk
    _MAPPED["key"] = (key[0], json.dumps(d, sort_keys=True).__hash__())
    return changed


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
    # the page keys records by readable ids and module keys; the file keeps uids (ADR-0017)
    return {"id": pid, "name": p["name"], "labs": {core.progress_name(k): v for k, v in p.get("labs", {}).items()},
            "modules": {_module_name(k): v for k, v in p.get("modules", {}).items()},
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
    """The task a check grades: from "Task N: …" or "Ticket N: …", else one task per check (older labs)."""
    m = TASK.match(check_name or "")
    return int(m.group(1)) if m else 1000 + index


def lab_tasks(checks: list[dict]) -> list[int]:
    return sorted({task_of(c.get("name", ""), i) for i, c in enumerate(checks)
                   if not str(c.get("name", "")).lower().startswith("baseline")})


def _update(pid: str | None, lab_id: str, fn):
    """Apply fn(lab_record, profile) for a profile; quietly does nothing without a valid profile."""
    if not pid:
        return None
    with LOCK:
        d = _load()
        try:
            p = _profile(d, pid)
        except LabError:
            return None
        rec = _lab(p, lab_id)
        fn(rec, p)
        _save(d)
        return dict(rec)


def opened(pid, lab_id: str):
    return _update(pid, lab_id, lambda r, p: r.__setitem__("opened", time.time()))


def started(pid, lab_id: str, solved: bool):
    def fn(r, p):
        r["assisted"] = bool(solved)
        if solved:
            r["seen"] = True
    return _update(pid, lab_id, fn)


def solved(pid, lab_id: str):
    def fn(r, p):
        r["assisted"] = True
        r["seen"] = True
    return _update(pid, lab_id, fn)


def passed(pid, lab_id: str):
    """A series moved on past this lab by applying its solution: seen, unless already done."""
    def fn(r, p):
        if not r.get("done") and not r.get("tasks"):
            r["seen"] = True
    return _update(pid, lab_id, fn)


def _event(p: dict, ev: dict):
    p["recent"] = (p.get("recent") or [])[-(RECENT_MAX - 1):] + [{"t": round(time.time()), **ev}]


def mark(pid, lab_id: str, done: bool):
    def fn(r, p):
        if done:
            if not r.get("done"):
                _event(p, {"kind": "done", "lab": core.progress_id(lab_id), "how": "manual"})
            r["done"] = "manual"
        else:
            r.pop("done", None)
    return _update(pid, lab_id, fn)


def checks_ran(pid, lab_id: str, checks: list[dict], results: list[dict]):
    """Record which tasks passed in this run. Ignored while the reference solution is applied."""
    tasks = lab_tasks(checks)

    def fn(r, p):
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
            if not r.get("done"):
                _event(p, {"kind": "done", "lab": core.progress_id(lab_id), "how": "checks"})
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
        mkey = core.module_progress_key(result["module"])
        m = p.setdefault("modules", {}).setdefault(mkey, {})
        m["checkin"] = {k: result[k] for k in ("score", "of", "passed")} | {"at": time.time()}
        if result["passed"]:
            m["skipped"] = True
        _event(p, {"kind": "checkin", "module": mkey, "score": result["score"], "of": result["of"],
                   "passed": bool(result["passed"])})
        _save(d)
        return dict(m)


def clear_checkin(pid, module: str):
    with LOCK:
        d = _load()
        m = _profile(d, pid).setdefault("modules", {}).get(core.module_progress_key(module)) or {}
        m.pop("skipped", None)
        _save(d)
        return dict(m)


# ---------------------------------------------------------------- lab time
def _day(p: dict, t: float) -> str:
    """The learner's own date for a moment (their browser's UTC offset, else UTC)."""
    return time.strftime("%Y-%m-%d", time.gmtime(t + 60 * int(p.get("tz") or 0)))


def _add_time(p: dict, key: str, which: int, secs: float, t: float):
    """Add running (which=0) or active (which=1) seconds to a lab's totals and its day bucket."""
    if secs <= 0:
        return
    r = p.setdefault("labs", {}).setdefault(key, {})
    field = ("run_s", "active_s")[which]
    r[field] = round(r.get(field, 0) + secs, 1)
    days = r.setdefault("days", {})
    b = days.setdefault(_day(p, t), [0, 0])
    b[which] = round(b[which] + secs, 1)
    for old in sorted(days)[:-DAYS_KEPT]:
        del days[old]


def _accrue(p: dict, key: str, o: dict, now: float):
    """Count the time since a run was last seen up, if the gap is short enough to trust, up to IDLE
    after the learner's last activity."""
    start = o.get("seen", now)
    if 0 < now - start <= GAP:
        end = min(now, (p.get("last_active") or o.get("since", start)) + IDLE)
        if end > start:
            _add_time(p, key, 0, end - start, end)
    o["seen"] = now


def _close_topo(d: dict, topo: str, now: float, up_until_now: bool) -> bool:
    """End every open run on a topology (any profile). up_until_now: it was running until now."""
    changed = False
    for p in d["profiles"].values():
        for key, o in list((p.get("open") or {}).items()):
            if o.get("topo") == topo:
                if up_until_now:
                    _accrue(p, key, o, now)
                del p["open"][key]
                changed = True
    return changed


def run_started(pid, lab_id: str, topo: str, now: float | None = None):
    """A lab is up after this learner's Start (or Reset): its running time counts from now. Another
    run on the same topology (a series step before this one, or someone else's) ends here."""
    now = time.time() if now is None else now
    with LOCK:
        d = _load()
        _close_topo(d, topo, now, True)
        if pid and PID.match(pid) and pid in d["profiles"]:
            p = d["profiles"][pid]
            p["last_active"] = max(p.get("last_active") or 0, now)   # a Start is activity
            p.setdefault("open", {})[core.progress_id(lab_id)] = {"lab": lab_id, "topo": topo, "since": now, "seen": now}
        _save(d)


def run_stopped(topo: str, now: float | None = None):
    """A topology is being stopped from the UI: its runs count up to now, then end."""
    now = time.time() if now is None else now
    with LOCK:
        d = _load()
        if _close_topo(d, topo, now, True):
            _save(d)


def has_open() -> bool:
    with LOCK:
        return any(p.get("open") for p in _load()["profiles"].values())


def reconcile(running: set[str], now: float | None = None):
    """Match the open runs against the topologies really up (core.running_labs()): a run still up
    accrues the time since it was last seen; one that is gone (labctl stop, a crash, a VM restart)
    ends at the last time it was seen up, so nothing after that is counted."""
    now = time.time() if now is None else now
    with LOCK:
        d = _load()
        changed = False
        for p in d["profiles"].values():
            for key, o in list((p.get("open") or {}).items()):
                if o.get("topo") in running:
                    _accrue(p, key, o, now)
                else:
                    del p["open"][key]
                changed = True
        if changed:
            _save(d)


def beat(pid, lab_id: str, secs, tz=None, now: float | None = None):
    """A heartbeat from a lab's page: `secs` seconds of active use since the last one. Clamped to
    BEAT_MAX and to the wall-clock time since this profile's last heartbeat (two tabs don't double)."""
    now = time.time() if now is None else now
    try:
        secs = max(0.0, min(float(secs), BEAT_MAX))
    except (TypeError, ValueError):
        raise LabError("secs must be a number") from None
    last = BEATS.get(pid)
    if last is not None:
        secs = min(secs, max(0.0, now - last) + 1)
    with LOCK:
        d = _load()
        p = _profile(d, pid)
        if isinstance(tz, (int, float)) and -840 <= tz <= 840:
            p["tz"] = int(tz)
        BEATS[pid] = now
        if secs > 0:
            p["last_active"] = now   # running time counts again (IDLE)
        _add_time(p, core.progress_id(lab_id), 1, secs, now)
        _save(d)
    return {"ok": True, "counted": secs}


# ---------------------------------------------------------------- the home dashboard
COURSE_SKIP_MODULES = {"90-my-labs"}   # the learner's own labs aren't part of the course (track demo, too)


def _module_name(key: str) -> str:
    """A module's key (ospf) for the page, from the uid its check-in is kept under."""
    m = core.find_module(key)
    return m["key"] if m else key


def course_labs(labs: list[dict], mode: str) -> list[dict]:
    """The labs the course counts for a learner, from /api/labs summaries: the version the lab mode
    lists (mixed: SR Linux labs and FRR-only ones without an original; frr: no SR Linux labs), without
    the learner's own labs and demos."""
    ids = {l["id"] for l in labs}
    def listed(l):
        if mode == "frr":
            return not l.get("needs_srl")
        return not (l.get("variant_of") and l["variant_of"] in ids)
    return [l for l in labs if listed(l) and l.get("module") not in COURSE_SKIP_MODULES and l.get("track") != "demo"
            and not l["id"].startswith("demo-")]


def credit(rec: dict, tasks: int, reading: bool) -> tuple[int, int, int]:
    """A lab's (weight, own, assisted) in tasks. Weight: its tasks (a reading lesson, or a lab without
    checks, is 1; it counts once marked read, not when opened). Own: tasks passed by the learner's own checks, all of them once done by checks or
    marked done without a solution used. Assisted: the rest of a lab the solution was used on (Start
    solved, Apply solution, a series moved past it) or that was marked done after one."""
    if reading:
        return 1, int(bool(rec.get("done"))), 0
    w = max(1, int(tasks or 0))
    done, seen = rec.get("done"), bool(rec.get("seen"))
    if done == "checks" or (done == "manual" and not seen):
        own = w
    else:
        own = min(len(rec.get("tasks") or []), w)
    assisted = w - own if (seen or done) else 0
    return w, own, assisted


def _week_start(p: dict, now: float) -> str:
    """The learner's Monday of this week, as a day key."""
    t = now + 60 * int(p.get("tz") or 0)
    return time.strftime("%Y-%m-%d", time.gmtime(t - time.gmtime(t).tm_wday * 86400))


def _pct(n: float, of: float) -> int:
    """A whole percentage that only reads 100 when it is complete."""
    return 0 if not of else 100 if n >= of else int(100 * n / of)


def dashboard(pid: str, labs: list[dict], mode: str | None = None, now: float | None = None) -> dict:
    """The home page's numbers for a learner: course and module progress in tasks (own, assisted, and
    skipped: the labs of a module skipped by a passed check-in count as done, apart from own work),
    labs done, lab time (running and active, all time and this week; per module too) and recent events.
    labs: /api/labs summaries ({id, module, type, tasks, needs_srl, variant_of}). mode: the lab mode in
    force (an install without SR Linux is always frr), else the profile's."""
    now = time.time() if now is None else now
    with LOCK:
        p = _profile(_load(), pid)
    mode = mode or p.get("lab_mode", "mixed")
    recs = p.get("labs", {})
    week = _week_start(p, now)

    def times(keys) -> dict:
        t = {"run": 0.0, "active": 0.0, "week_run": 0.0, "week_active": 0.0}
        for k in keys:
            r = recs.get(k) or {}
            t["run"] += r.get("run_s", 0)
            t["active"] += r.get("active_s", 0)
            for day, (run, act) in (r.get("days") or {}).items():
                if day >= week:
                    t["week_run"] += run
                    t["week_active"] += act
        return {k: round(v) for k, v in t.items()}

    mods: dict[str, dict] = {}
    skipped_mods = {k for k, v in (p.get("modules") or {}).items() if v.get("skipped")}
    for l in course_labs(labs, mode):
        key, mod = l.get("pkey") or l.get("variant_of") or l["id"], l.get("module") or "misc"
        w, own, ast = credit(recs.get(key) or {}, l.get("tasks", 0), l.get("type") == "reading")
        skip = w - own - ast if (l.get("module_pkey") or mod) in skipped_mods else 0   # a passed check-in: the rest counts, lighter
        m = mods.setdefault(mod, {"tasks": 0, "own": 0, "assisted": 0, "skipped": 0, "labs": 0, "labs_done": 0,
                                  "labs_assisted": 0, "labs_skipped": 0, "keys": []})
        m["tasks"] += w
        m["own"] += own
        m["assisted"] += ast
        m["skipped"] += skip
        m["labs"] += 1
        m["labs_done"] += own + ast + skip >= w
        m["labs_assisted"] += own + ast >= w and ast > 0
        m["labs_skipped"] += skip > 0
        m["keys"].append(key)
    course = {k: sum(m[k] for m in mods.values())
              for k in ("tasks", "own", "assisted", "skipped", "labs", "labs_done", "labs_assisted", "labs_skipped")}
    for m in [*mods.values(), course]:
        light = m["assisted"] + m["skipped"]
        m["pct"] = _pct(m["own"] + light, m["tasks"])
        # the lighter part of the bars: assisted or skipped (a "<1" share still shows as 0 here)
        m["light_pct"] = min(m["pct"], _pct(light, m["tasks"])) if light else 0
    for m in mods.values():
        m["time"] = times(m.pop("keys"))

    # recent events: the bounded list, plus check-ins recorded before it existed
    events = list(p.get("recent") or [])
    seen_ck = {(e.get("module"), round(e.get("t", 0))) for e in events if e.get("kind") == "checkin"}
    for mod, m in (p.get("modules") or {}).items():
        ck = m.get("checkin")
        if ck and ck.get("at") and not any(sm == mod and abs(st - ck["at"]) < 5 for sm, st in seen_ck):
            events.append({"t": round(ck["at"]), "kind": "checkin", "module": mod, "score": ck.get("score"),
                           "of": ck.get("of"), "passed": bool(ck.get("passed"))})
    events = [{**e, "module": _module_name(e["module"])} if e.get("module") else e for e in events]
    # a done event keeps the lab's progress key (its uid since ADR-0017): name the lab the page lists, the FRR
    # version in frr mode (#1499)
    lab_ids: dict[str, str] = {}
    for l in labs:
        k = l.get("pkey")
        if k and (k not in lab_ids or bool(l.get("variant_of")) == (mode == "frr")):
            lab_ids[k] = l["id"]
    events = [{**e, "lab": lab_ids.get(e["lab"], e["lab"])} if e.get("lab") else e for e in events]
    events.sort(key=lambda e: e.get("t", 0))
    return {"mode": mode, "course": course, "modules": mods, "time": times(recs.keys()),
            "recent": events[-5:][::-1], "week_start": week}

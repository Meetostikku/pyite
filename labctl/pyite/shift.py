"""Shift runs for the viewer's Runs tab: an on-call shift played, then its pages counted (Gitea #1580).

A lab's `views: runs:` with `workload: shift` plays a fixed sequence of faults (the lab's own player, on one
node) while the lab's alerting sends pages, then reads the pager's log for the shift's window and counts what
reached a person. Levers work as for every Runs lab (levers.py): they are applied before the play starts (an
alert configuration, say), and `{lever}` / `{seconds}` in the play command are filled with checked values.

    views:
      - runs:
          workload: shift
          seconds: 960                 # the most the play may take, 60 to 1800 s
          measured_on: "pyite-pager's log on mon"                # optional: said under the results
          play: {node: mon, cmd: "oncall-shift play --json"}    # the lab's player: prints JSON lines (below)
          pager: {node: mon, log: /var/log/pyite-pager.jsonl, clock: /var/lib/oncall/clock.json}
          outage: [ShopDown]           # alertnames that are the real outage
          acted: [ShopDown, DiskFilling]   # alertnames that need someone to act
          record: /var/lib/oncall/shift-results.jsonl      # optional: each run's tiles, one JSON line, on the pager node
          levers: [...]                # levers.py (a choice lever "alert configuration", say)
          verdict:                     # probes.py's verdict grammar, over the fixed tiles below
            - if: "outage_paged == 0"
              say: "The outage paged nobody."
            - if: "pages > 2 * pinned.pages"
              say: "This configuration paged {pages} times, against {pinned.pages}."
            - say: "{pages} pages; {no_action} of them needed nothing."

The player prints one JSON line per fault as it starts, `{"fault": "<id>", "label": "...", "node": "...",
"ts": <unix seconds>}`, and last `{"shift": "<id>", "start": <unix>, "end": <unix>, "short": false}`; other
lines are ignored. The window is the shift's start to end (the time the play ran, if it printed no last line).
The faults become the run's steps, each at its time into the window.

The pager log is pyite-pager's (docs/ITOPS_COMPONENTS.md §2.5; lines that are not JSON objects are skipped):
`page` is one notification from Alertmanager paging the person on call, `send` a message to a person (`step` 0
the primary, 1 or more an escalation), `suppressed` a page the pager held back in its own quiet hours, `mark`
the person's outcome for a page (acted or no-action; the last one counts). The clock file (`{t0, day, quiet:
[[a, b], ...]}`, seconds) says when a lab "day" starts and which part of it is quiet hours. A fault line with
`"outage": true` is the real outage going in.

Tiles (fixed ids; a verdict names them, with `pinned.` for the pinned run):
- pages: page events in the window (not those the pager suppressed);
- escalations: messages at step 1 or more (not in pages);
- duplicates: pages the pager tied to an open page (`dup_of`), or whose fingerprints already paged in the window
  (a flapping alert pages again after it resolved);
- after_hours: pages in quiet hours ((ts - t0) modulo day inside a quiet range [a, b)); missing without a clock;
- no_action: pages marked no-action, or not marked and with no `acted:` alert in them;
- outage_paged: 1 when a page held an `outage:` alert, else 0 (shown as yes or no);
- outage_page_s: seconds from the outage fault's line to that first page: a system time, never a target;
  missing when the play marked no outage fault or nothing paged.

The result has the probes shape (kind "probes"): one probe, "pages", whose samples are the cumulative
counts at each page (and at the window's start and end), and a series chart of them.
"""
from __future__ import annotations

import json
import re
import shlex
import threading
import time
from datetime import datetime

from . import levers, probes

MIN_SECONDS, MAX_SECONDS = 60, 1800
LOG_LINES = 20000
OUT_TAIL = 1500
PATH = re.compile(r"/[A-Za-z0-9._/-]{1,200}")

# pyite-pager's log (docs/ITOPS_COMPONENTS.md §2.5): one JSON object per line, each with ts (UTC ISO), event, page.
# `page` is a notification Alertmanager sent, paged to the primary (`alerts`, `fingerprints`, `dup_of`);
# `send` is a message to a person (`step` 0 the primary, 1.. an escalation; `kind` page or resolved);
# `suppressed` a page held back by the pager's quiet hours; `mark` the person's outcome, acted or no-action.
PAGE, SEND, SUPPRESSED, MARK = "page", "send", "suppressed", "mark"
ACTED, NO_ACTION = "acted", "no_action"

TILES = [  # (id, label, unit, better, tip)
    ("pages", "Pages to a person", "count", "lower", "Notifications that paged the person on call (escalations not counted)"),
    ("escalations", "Escalations", "count", "lower", "Messages to the next person because nobody acknowledged"),
    ("duplicates", "Duplicate pages", "count", "lower", "Pages for an alert that had already paged in this shift"),
    ("after_hours", "Pages in quiet hours", "count", "lower", "Pages in the clock's quiet hours (the lab's night)"),
    ("no_action", "Pages that needed nothing", "count", "lower", "Marked no action, or not marked and not an alert that needs action"),
    ("outage_paged", "Outage paged someone", "", "higher", "Whether an alert of the real outage reached a person"),
    ("outage_page_s", "Outage: fault to page", "s", None, "From the outage's fault going in to its first page (a system time)"),
]
TILE_IDS = [t[0] for t in TILES]


# ---------------------------------------------------------------- reading the log (pure)
def _ts(x):
    if isinstance(x, bool):
        return None
    if isinstance(x, (int, float)):
        return float(x)
    try:
        return float(str(x))
    except (TypeError, ValueError):
        pass
    try:
        return datetime.fromisoformat(str(x).replace("Z", "+00:00")).timestamp()
    except (TypeError, ValueError):
        return None


def parse_lines(text_or_lines) -> list[dict]:
    """JSON objects, one per line; anything else is skipped."""
    lines = text_or_lines.splitlines() if isinstance(text_or_lines, str) else text_or_lines or []
    out = []
    for ln in lines:
        if isinstance(ln, dict):
            out.append(ln)
            continue
        try:
            d = json.loads(str(ln).strip())
        except ValueError:
            continue
        if isinstance(d, dict):
            out.append(d)
    return out


def _names(e: dict) -> list[str]:
    """A page's alertnames, in order."""
    out = []
    for a in e.get("alerts") or []:
        n = a.get("alertname") if isinstance(a, dict) else None
        if n is None and isinstance(a, dict) and isinstance(a.get("labels"), dict):
            n = a["labels"].get("alertname")
        if n is not None and str(n) not in out:
            out.append(str(n))
    return out


def _keys(e: dict) -> set:
    """What makes two pages the same alert: their fingerprints, else alertname and labels."""
    fps = [str(f) for f in e.get("fingerprints") or [] if f]
    fps += [str(a["fingerprint"]) for a in e.get("alerts") or [] if isinstance(a, dict) and a.get("fingerprint")]
    if fps:
        return {f"fp:{f}" for f in fps}
    out = set()
    for a in e.get("alerts") or []:
        if isinstance(a, dict):
            lb = a.get("labels") if isinstance(a.get("labels"), dict) else {}
            out.add(f"al:{a.get('alertname')}|" + ",".join(f"{k}={lb[k]}" for k in sorted(lb, key=str)))
    return out


def _mark(x):
    return None if x is None else str(x).strip().lower().replace("-", "_").replace(" ", "_")


def _events(events, start: float, end: float) -> list[tuple[float, dict]]:
    out = []
    for e in parse_lines(events):
        t = _ts(e.get("ts"))
        if t is not None and start <= t <= end:
            out.append((t, e))
    out.sort(key=lambda x: x[0])
    return out


def _quiet(t: float, clock) -> bool | None:
    if not isinstance(clock, dict):
        return None
    t0, day = _ts(clock.get("t0")), _ts(clock.get("day"))
    if t0 is None or not day or day <= 0:
        return None
    off = (t - t0) % day
    for r in clock.get("quiet") or []:
        if isinstance(r, (list, tuple)) and len(r) == 2:
            a, b = _ts(r[0]), _ts(r[1])
            if a is not None and b is not None and a <= off < b:
                return True
    return False


def _pages(evs) -> list[tuple[float, dict]]:
    """The window's page events, without those the pager held back (suppressed in its quiet hours)."""
    held = {str(e.get("page")) for _, e in evs if e.get("event") == SUPPRESSED and e.get("page") is not None}
    return [(t, e) for t, e in evs if e.get("event") == PAGE and str(e.get("page")) not in held]


def count(events, start: float, end: float, clock=None, outage=(), acted=(), outage_at=None) -> dict:
    """The tiles' values from the pager log's events (dicts or JSON lines) between start and end.
    outage_at: when the outage's fault went in (the play's fault line), for the time to its page."""
    evs = _events(events, start, end)
    marks = {}
    for _, e in evs:   # the last mark wins (the pager replaces an earlier one)
        if e.get("event") == MARK and e.get("page") is not None and _mark(e.get("outcome")):
            marks[str(e["page"])] = _mark(e["outcome"])
    outage, acted = set(map(str, outage or ())), set(map(str, acted or ()))
    pages = dup = no_act = 0
    esc = sum(1 for _, e in evs if e.get("event") == SEND and (e.get("kind") or "page") == "page"
              and isinstance(e.get("step"), int) and not isinstance(e.get("step"), bool) and e["step"] > 0)
    after = 0 if _quiet(start, clock) is not None else None
    seen, out_paged, out_page = set(), 0, None
    for t, e in _pages(evs):
        names = _names(e)
        pages += 1
        keys = _keys(e)
        if e.get("dup_of") or (keys and keys & seen):
            dup += 1
        seen |= keys
        if after is not None and _quiet(t, clock):
            after += 1
        m = marks.get(str(e.get("page")))
        if m == NO_ACTION or (m != ACTED and not set(names) & acted):
            no_act += 1
        if set(names) & outage:
            out_paged = 1
            if out_page is None:
                out_page = t
    since = _ts(outage_at)
    return {"pages": pages, "escalations": esc, "duplicates": dup, "after_hours": after, "no_action": no_act,
            "outage_paged": out_paged,
            "outage_page_s": round(out_page - since, 3) if out_page is not None and since is not None and out_page >= since else None}


def timeline(events, start: float, end: float) -> list[dict]:
    """The pages probe's samples: the cumulative counts at the start, at each page or escalation and at the end."""
    evs = _events(events, start, end)
    pg = {t for t, _ in _pages(evs)}
    pages = esc = 0
    out = [{"t": 0.0, "ok": True, "v": {"pages": 0, "escalations": 0}}]
    for t, e in evs:
        if e.get("event") == PAGE and t in pg:
            pages += 1
            names = _names(e)
            out.append({"t": round(t - start, 3), "ok": True,
                        "v": {"pages": pages, "escalations": esc, **({"alert": names[0]} if names else {})}})
        elif e.get("event") == SEND and isinstance(e.get("step"), int) and not isinstance(e.get("step"), bool) \
                and e["step"] > 0 and (e.get("kind") or "page") == "page":
            esc += 1
            out.append({"t": round(t - start, 3), "ok": True, "v": {"pages": pages, "escalations": esc}})
    out.append({"t": round(max(0.0, end - start), 3), "ok": True, "v": {"pages": pages, "escalations": esc}})
    return out


def tiles(vals: dict) -> list[dict]:
    out = []
    for tid, label, unit, better, tip in TILES:
        t = {"id": tid, "label": label, "unit": unit, "tip": tip, "value": vals.get(tid)}
        if better:
            t["better"] = better
        if tid == "outage_paged" and vals.get(tid) is not None:
            t["text"] = "yes" if vals[tid] else "no"
        out.append(t)
    return out


def parse_play(text: str) -> tuple[list[dict], dict | None]:
    """The player's output: its faults (in order) and its last line, the shift (or None)."""
    faults, shift = [], None
    for d in parse_lines(text or ""):
        if d.get("fault") is not None:
            faults.append(d)
        elif d.get("shift") is not None:
            shift = d
    return faults, shift


# ---------------------------------------------------------------- the declaration (labctl validate)
def validate(lab, s: dict, known: set) -> list[str]:
    errs = []
    secs = s.get("seconds")
    if not isinstance(secs, int) or isinstance(secs, bool) or not MIN_SECONDS <= secs <= MAX_SECONDS:
        errs.append(f"views: runs seconds must be a whole number from {MIN_SECONDS} to {MAX_SECONDS} for a shift run")
    for k in ("classes", "run", "steps", "probes", "tiles", "chart"):
        if s.get(k):
            errs.append(f"views: runs workload shift has no {k}: its faults come from the play, its tiles are fixed")
    pl = s.get("play")
    if not isinstance(pl, dict) or pl.get("node") not in lab.nodes or not isinstance(pl.get("cmd"), str) or not pl["cmd"].strip():
        errs.append("views: runs play needs node (in the topology) and cmd (the lab's player)")
    else:
        for m in levers.PLACE.finditer(pl["cmd"]):
            if m.group(1) not in known and pl["cmd"][max(0, m.start() - 1):m.start()] != "%":
                errs.append(f"views: runs play cmd uses {{{m.group(1)}}}, which is no lever")
    pg = s.get("pager")
    if not isinstance(pg, dict) or pg.get("node") not in lab.nodes or not PATH.fullmatch(str(pg.get("log", ""))):
        errs.append("views: runs pager needs node (in the topology) and log (an absolute path)")
    elif pg.get("clock") is not None and not PATH.fullmatch(str(pg["clock"])):
        errs.append("views: runs pager clock is an absolute path")
    for k, need in (("outage", True), ("acted", False)):
        v = s.get(k)
        if v is None and not need:
            continue
        if not isinstance(v, list) or (need and not v) or not all(isinstance(x, str) and x.strip() for x in v):
            errs.append(f"views: runs {k} is a list of alertnames{' (at least one)' if need else ''}")
    if s.get("record") is not None and not PATH.fullmatch(str(s["record"])):
        errs.append("views: runs record is an absolute path (on the pager's node)")
    if s.get("measured_on") is not None and not isinstance(s["measured_on"], str):
        errs.append("views: runs measured_on is a line of text")
    if not isinstance(s.get("verdict") or [], list):
        errs.append("views: runs verdict is a list of rules")
    else:
        errs += probes.verdict_errors(s, TILE_IDS, {l.get("id") for l in s.get("levers") or []})
    return errs


# ---------------------------------------------------------------- running one
def run(lab, s: dict, values: dict, job: dict) -> dict:
    """The play, then the pager's log for its window, counted."""
    from . import core
    secs = int(s.get("seconds") or 900)
    pl, pg = s["play"], s["pager"]
    cmd = probes.render(str(pl["cmd"]), {**values, "seconds": secs})
    job.update(seconds=secs)
    t0 = time.time()
    box = {}

    def play():
        box["r"] = core.run(lab, pl["node"], cmd, via="sh", timeout=secs + 60)

    th = threading.Thread(target=play, daemon=True)
    th.start()
    while th.is_alive() and time.time() - t0 < secs + 90:
        job["elapsed"] = round(time.time() - t0, 1)
        th.join(timeout=0.25)
    t1 = time.time()
    r = box.get("r")
    play_out = ((r.stdout or "") + ("\n" + r.stderr if r.stderr else "")) if r is not None else ""
    faults, sh = parse_play(r.stdout if r is not None else "")
    if sh is None and (r is None or r.returncode):
        why = "it did not finish in time" if r is None else f"exit {r.returncode}: {play_out.strip()[-300:]}"
        raise core.LabError(f"the shift did not play on {pl['node']} ({why})")
    start = _ts((sh or {}).get("start")) or t0
    end = _ts((sh or {}).get("end")) or t1
    if end < start:
        end = start
    job["note"] = "reading the pager's log"
    log = core.run(lab, pg["node"], f"tail -n {LOG_LINES} {shlex.quote(str(pg['log']))}", via="sh", timeout=60)
    clock = None
    if pg.get("clock"):
        c = core.run(lab, pg["node"], f"cat {shlex.quote(str(pg['clock']))}", via="sh", timeout=30)
        try:
            clock = json.loads(c.stdout or "")
        except ValueError:
            clock = None
    text = log.stdout or ""
    out_at = next((_ts(f.get("ts")) for f in faults if f.get("outage")), None)
    vals = count(text, start, end, clock, s.get("outage") or [], s.get("acted") or [], out_at)
    tl = tiles(vals)
    steps = []
    for i, f in enumerate(faults):
        ft = _ts(f.get("ts"))
        t = round(ft - start, 3) if ft is not None else None
        steps.append({"id": str(f.get("fault")), "label": str(f.get("label") or f.get("fault")),
                      "node": str(f.get("node") or pl["node"]), "at": t, "t": t})
    tail = "\n".join(text.splitlines()[-20:])[-OUT_TAIL:]
    res = {"workload": "shift", "seconds": max(1, round(end - start)), "ended": time.time(),
           "measured_on": s.get("measured_on") or f"the pager's log on {pg['node']}",
           "shift": {k: sh.get(k) for k in ("shift", "start", "end", "short") if k in sh} if sh else None,
           "play": {"node": pl["node"], "rc": r.returncode if r is not None else None, "out": play_out[-OUT_TAIL:]},
           "steps": steps,
           "probes": [{"id": "pages", "label": "Pages to a person", "node": pg["node"],
                       "samples": timeline(text, start, end), "out": tail}],
           "tiles": tl,
           "chart": {"kind": "series", "title": "Pages over the shift", "probe": "pages", "metrics": ["pages"], "unit": "count"},
           "verdict": s.get("verdict") or []}
    if s.get("record"):   # the lab's checks read each run's tiles from here
        line = json.dumps({"ts": round(time.time(), 3), "shift": (sh or {}).get("shift"), "start": start, "end": end,
                           "values": values, "tiles": {t["id"]: t["value"] for t in tl}}, sort_keys=True)
        path = str(s["record"])
        d = path.rsplit("/", 1)[0] or "/"
        w = core.run(lab, pg["node"], f"mkdir -p {shlex.quote(d)} && printf '%s\\n' {shlex.quote(line)} >> {shlex.quote(path)}",
                     via="sh", timeout=30)
        if w.returncode:
            res["record_error"] = ((w.stderr or w.stdout or "").strip())[-300:]
    return res

"""The method workload: one operations task done two ways, each a Run, measured from system records only (Gitea #1577).

A lab's `views: runs:` with `workload: method` compares how a task went when it was done one way and another:
by following a runbook by hand in a terminal, say, and by starting a workflow. The learner picks the way with
a lever (a choice with no commands: it only labels the run), presses Run, and then does the task. The run
opens its window at once and measures, from what the systems recorded and never from the learner's clock:

- the commands typed (a JSONL command log on a node, one line per command: `{"t": <epoch>, "cmd": "...",
  "rc": <exit code>, "by": "you"}`, written by a bash PROMPT_COMMAND hook the lab provides), and the ones that
  failed (rc not 0), per log or all logs together;
- what a customer saw (ops-probe's log on a node, one JSON object per target per round, `{"ts":
  "2026-12-24T18:02:03.000Z", "node": "cust1", "target": "web1", "kind": "http", "ok": false, "ms": 800.0, ...}`,
  plus aggregate lines such as `"target": "shop", "kind": "any"`): failed probes, and the seconds with any
  failed probe;
- the task's own state (`drained:` a command polled every second on a node; drained while its output matches
  `match:`): seconds drained, and how many separate drained spells there were.

The window closes when the task is done: the drained state was seen on, then off again, and stayed off for
`settle` seconds. Or at `seconds` (the most a run waits; then the run is "not finished"). A run never shows
how long the window was or how fast the learner was (user decision: durations shown are system times, never
a target and never the learner's speed): there is no tile for it, validate refuses one, the result carries
no window length, and the Runs strip says only that it is waiting for the task.

    views:
      - runs:
          workload: method
          seconds: 900                      # the most a run waits for the task, 60 to 1800 s (default 900)
          settle: 10                        # seconds after the restore before the window closes (0 to 120, default 10)
          prompt: "Do the task now: drain edge2, then restore it."   # the Runs strip's words while it waits
          measured_on: "ctl's command log, the workflow's log on git, cust1's and cust2's probes, edge2's BGP state"
          levers:
            - id: method
              label: Method
              default: hand
              choices: [{value: hand, label: Runbook by hand}, {value: workflow, label: Workflow}]   # no cmd
          logs:                             # command logs (JSONL), read once at the window's end
            - {id: you, label: "Typed on ctl", node: ctl, path: /var/log/pyite/commands.jsonl}
            - {id: workflow, label: "Run by the workflow", node: git, path: /var/log/pyite/workflow-commands.jsonl, by: workflow}
          customers:                        # probe logs (JSONL), read once at the window's end
            - {id: cust1, label: "Customer 1", node: cust1, path: /var/log/ops-probe.jsonl}
            - id: cust2
              node: cust2
              path: /var/log/ops-probe.jsonl
              target: shop                  # optional: only this target's lines (ops-probe's aggregate: shop)
              fields: {t: ts, ok: ok, target: target}   # optional: the log's field names (these are the defaults)
              rate: 20                      # optional: lines a second the log grows by at most (how much is read)
          drained: {node: edge2, cmd: "vtysh -c 'show running-config bgpd' | grep -c 'bgp graceful-shutdown'", match: "^[1-9]"}
          tiles:
            - {id: typed, label: Commands typed, value: typed, log: you, better: lower}
            - {id: failed, label: Commands that failed, value: failed, better: lower}
            - {id: lost, label: Probes lost, value: loss_probes, better: lower}
            - {id: lost_s, label: Seconds with loss, value: loss_seconds, unit: s, better: lower}
            - {id: drained_s, label: Time drained, value: drained_seconds, unit: s}
            - {id: spells, label: Drained spells, value: drained_spells}
            - {id: done, label: Task done, value: finished, show: false}
          chart: {kind: bars, title: "This run against the pinned one", tiles: [typed, failed, lost]}
          verdict:
            - if: "done == 0"
              say: "The task wasn't finished: edge2 was never drained and restored."
            - if: "lost > 0"
              say: "Customers lost {lost} probes over {lost_s} with {lever.method}."
            - say: "No customer lost a probe; {typed} commands were typed and {failed} failed."

A tile's `value` is one of: typed (log entries in the window), failed (those with rc not 0), with `log: <id>`
for one log or left out for all of them; loss_probes (failed probes) and loss_seconds (seconds with any failed
probe), with `customer: <id>` or for all customers; drained_seconds, drained_spells; finished (1 when the task
was seen done, else 0). A log or customer file that isn't there gives no value ("none"), not 0. `unit`,
`better`, `show` and `tip` as for probes. `elapsed`, `seconds`, `duration` and the like are refused: the
window's length is the learner's time. The chart is `bars` of tiles (a time axis would show the window). The
verdict's grammar is probes.py's (tiles, numbers, `pinned.<tile>`, `{lever.<id>}` in the text).

Clocks: each node's own clock is read (`date +%s.%N`) when the window opens and closes, and a node's log is
filtered by that node's times, so the labctl host's clock (the Mac, against the VM's) never matters. A record's
time is epoch seconds (a number or numeric string) or ISO-8601 (`...Z`, or no zone: UTC). Log lines that are
no JSON object, or have no readable time, are skipped; blank commands too.

The result (kind "method") has the probes shape the Runs tab draws (tiles, chart, verdict, levers) and, for
the results view, per log the commands in order with their exit codes (no times), per customer its counts,
and the drained state's counts. It has no `seconds`: the UI draws no time axis and no "took N s" for it.
"""
from __future__ import annotations

import datetime
import json
import math
import re
import shlex
import time

from . import levers, probes

MIN_SECONDS, MAX_SECONDS, DEFAULT_SECONDS = 60, 1800, 900
MAX_SETTLE, DEFAULT_SETTLE = 120, 10
VALUES = ("typed", "failed", "loss_probes", "loss_seconds", "drained_seconds", "drained_spells", "finished")
BY_LOG, BY_CUSTOMER = ("typed", "failed"), ("loss_probes", "loss_seconds")
ELAPSED = ("elapsed", "seconds", "window", "duration", "took", "time", "length", "speed", "window_seconds")
PATH = re.compile(r"/[A-Za-z0-9._/-]{1,200}")
FIELD = re.compile(r"[A-Za-z_][A-Za-z0-9_]{0,31}")
LOG_LINES = 20000          # the most lines of a command log read
DEFAULT_RATE = 20          # a customer's probe log: lines a second, at most (one per target per second)
MAX_LINES = 200000
KEEP_CMDS = 300            # commands kept per log in the result
CMD_TEXT = 300
FIELDS = {"t": "ts", "ok": "ok", "target": "target"}   # ops-probe's own names (a customer's fields: changes them)
CLOCK = "date +%s.%N"


# ---------------------------------------------------------------- reading records (pure)
def parse_jsonl(text: str) -> list[dict]:
    """One JSON object per line; anything else is skipped."""
    out = []
    for line in (text or "").splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            x = json.loads(line)
        except ValueError:
            continue
        if isinstance(x, dict):
            out.append(x)
    return out


def epoch(v):
    """A record's time as epoch seconds: a number, a numeric string, or ISO-8601 (`2026-12-24T18:02:03.000Z`;
    no zone: UTC). None if it is none of these."""
    if isinstance(v, bool) or v is None:
        return None
    if not isinstance(v, (int, float)):
        s = str(v).strip()
        try:
            v = float(s)
        except ValueError:
            try:
                d = datetime.datetime.fromisoformat(s[:-1] + "+00:00" if s.endswith(("Z", "z")) else s)
            except ValueError:
                return None
            if d.tzinfo is None:
                d = d.replace(tzinfo=datetime.timezone.utc)
            v = d.timestamp()
    v = float(v)
    return v if math.isfinite(v) else None


def _t(x, field="t"):
    return epoch(x.get(field))


def in_window(entries: list[dict], t0: float, t1: float, field: str = "t") -> list[dict]:
    """The entries whose time is in [t0, t1], in time order (entries without a time are left out)."""
    keep = [(t, i, x) for i, x in enumerate(entries) for t in [_t(x, field)] if t is not None and t0 <= t <= t1]
    return [x for _, _, x in sorted(keep, key=lambda k: (k[0], k[1]))]


def parse_clock(text: str):
    """`date +%s.%N` on a node: epoch seconds. Busybox without %N gives whole seconds. None if unreadable."""
    first = (text or "").strip().split()
    if not first:
        return None
    m = re.match(r"(\d+)(?:\.(\d+))?", first[0])
    if not m:
        return None
    return float(m.group(1) + ("." + m.group(2) if m.group(2) else ""))


def _rc(x):
    rc = x.get("rc")
    if isinstance(rc, bool):
        return int(rc)
    try:
        return int(rc)
    except (TypeError, ValueError):
        return None


def commands(entries: list[dict], by: str | None = None) -> list[dict]:
    """The commands of a log's window entries, in order: {cmd, rc}. Blank commands and other `by`s are left out."""
    out = []
    for x in entries:
        cmd = str(x.get("cmd") or "").strip()
        if not cmd or (by is not None and x.get("by") is not None and x.get("by") != by):
            continue
        out.append({"cmd": cmd[:CMD_TEXT], "rc": _rc(x)})
    return out


def failed(cmds: list[dict]) -> list[dict]:
    return [c for c in cmds if c["rc"] not in (None, 0)]


def loss(entries: list[dict], fields: dict | None = None, target: str | None = None) -> dict:
    """A customer's window entries: probes, failed probes, and the (whole) seconds with any failed probe."""
    f = {**FIELDS, **(fields or {})}
    n, bad, secs = 0, 0, set()
    for x in entries:
        if target is not None and x.get(f["target"]) != target:
            continue
        t = _t(x, f["t"])
        if t is None:
            continue
        n += 1
        ok = x.get(f["ok"])
        if not (ok is True or ok == 1 or str(ok).lower() in ("true", "ok", "yes")):
            bad += 1
            secs.add(int(math.floor(t)))
    return {"probes": n, "failed": bad, "seconds": secs}


def drained_of(spec: dict, text: str) -> bool:
    return re.search(spec["match"], text or "", re.M) is not None


def drained_stats(samples: list) -> dict:
    """[(t, drained)] polled in order: seconds drained (each drained sample until the next), separate spells."""
    secs, spells, prev = 0.0, 0, False
    for i, (t, on) in enumerate(samples):
        if on and not prev:
            spells += 1
        if on and i + 1 < len(samples):
            secs += samples[i + 1][0] - t
        prev = on
    return {"seconds": round(secs, 1), "spells": spells, "seen": any(on for _, on in samples)}


def phase(samples: list, settle: float) -> str:
    """Where the task is: waiting (never drained yet), drained, restored (off again, settling) or done."""
    if not any(on for _, on in samples):
        return "waiting"
    if samples[-1][1]:
        return "drained"
    last_on = max(i for i, (_, on) in enumerate(samples) if on)
    off_since = samples[last_on + 1][0]
    return "done" if samples[-1][0] - off_since >= settle else "restored"


# ---------------------------------------------------------------- tiles (pure)
def tiles(s: dict, logs_out: list, cust_out: list, drain: dict, finished: bool) -> list[dict]:
    lg = {x["id"]: x for x in logs_out}
    cs = {x["id"]: x for x in cust_out}
    out = []
    for t in s.get("tiles") or []:
        how, v = t["value"], None
        if how in BY_LOG:
            pick = [lg.get(t["log"])] if t.get("log") else list(lg.values())
            pick = [x for x in pick if x and x.get("found")]
            if pick:
                v = float(sum(x["typed" if how == "typed" else "failed"] for x in pick))
        elif how in BY_CUSTOMER:
            pick = [cs.get(t["customer"])] if t.get("customer") else list(cs.values())
            pick = [x for x in pick if x and x.get("found")]
            if pick:
                v = float(sum(x["failed"] for x in pick)) if how == "loss_probes" else \
                    float(len(set().union(*(x["_seconds"] for x in pick))))
        elif how == "drained_seconds":
            v = drain.get("seconds")
        elif how == "drained_spells":
            v = float(drain.get("spells", 0)) if drain else None
        elif how == "finished":
            v = 1.0 if finished else 0.0
        out.append({k: t[k] for k in ("id", "label", "unit", "tip", "better", "show") if k in t} | {"value": v})
    return out


# ---------------------------------------------------------------- the declaration (labctl validate)
def _int_in(x, lo, hi) -> bool:
    return isinstance(x, int) and not isinstance(x, bool) and lo <= x <= hi


def _sources(lab, items, kind: str) -> tuple[list[str], list[str]]:
    errs, ids = [], []
    if not isinstance(items, list):
        return [f"views: runs {kind} is a list"], ids
    for x in items:
        if not isinstance(x, dict):
            errs.append(f"views: runs {kind} are mappings")
            continue
        where = f"views: runs {kind[:-1]} {x.get('id')!r}"
        if not isinstance(x.get("id"), str) or not levers.ID.fullmatch(x["id"]) or x["id"] in ids:
            errs.append(f"{where}: needs a distinct id (lowercase letters, digits, _)")
        ids.append(x.get("id"))
        if x.get("node") not in lab.nodes:
            errs.append(f"{where}: needs node (in the topology)")
        if not isinstance(x.get("path"), str) or not PATH.fullmatch(x["path"]) or ".." in x["path"]:
            errs.append(f"{where}: path is the log file's absolute path (letters, digits, . _ - /)")
        if kind == "logs" and x.get("by") is not None and not (isinstance(x["by"], str) and FIELD.fullmatch(x["by"])):
            errs.append(f"{where}: by is a name (letters, digits, _)")
        if kind == "customers":
            f = x.get("fields")
            if f is not None and (not isinstance(f, dict) or any(k not in FIELDS for k in f)
                                  or any(not isinstance(v, str) or not FIELD.fullmatch(v) for v in f.values())):
                errs.append(f"{where}: fields maps t, ok and target to the log's field names")
            if x.get("target") is not None and not isinstance(x["target"], str):
                errs.append(f"{where}: target is a target's name")
            if x.get("rate") is not None and not _int_in(x["rate"], 1, 1000):
                errs.append(f"{where}: rate is lines a second, 1 to 1000")
    return errs, ids


def validate(lab, s: dict, known: set) -> list[str]:
    errs = []
    secs = s.get("seconds", DEFAULT_SECONDS)
    if not _int_in(secs, MIN_SECONDS, MAX_SECONDS):
        errs.append(f"views: runs seconds (the most a method run waits for the task) must be a whole number "
                    f"from {MIN_SECONDS} to {MAX_SECONDS}")
    if not _int_in(s.get("settle", DEFAULT_SETTLE), 0, MAX_SETTLE):
        errs.append(f"views: runs settle is whole seconds after the restore, 0 to {MAX_SETTLE}")
    for k in ("classes", "run", "steps", "probes"):
        if s.get(k):
            errs.append(f"views: runs workload method has no {k}: it measures from logs, customers and drained")
    if s.get("prompt") is not None and (not isinstance(s["prompt"], str) or not s["prompt"].strip()):
        errs.append("views: runs prompt is the words the Runs strip shows while it waits for the task")
    le, log_ids = _sources(lab, s.get("logs") or [], "logs")
    ce, cust_ids = _sources(lab, s.get("customers") or [], "customers")
    errs += le + ce
    if not log_ids:
        errs.append("views: runs workload method needs logs: the command logs it counts")
    d = s.get("drained")
    if not isinstance(d, dict) or d.get("node") not in lab.nodes or not isinstance(d.get("cmd"), str) or not d["cmd"].strip():
        errs.append("views: runs workload method needs drained: {node (in the topology), cmd, match}")
    else:
        errs += probes._regex_errs(d.get("match"), "views: runs drained: match")
        if levers.PLACE.search(d["cmd"]):
            errs.append("views: runs drained: cmd is the lab's own words, with no {placeholders}")
        if d.get("every") is not None and not (probes._num(d["every"]) and 1 <= d["every"] <= 10):
            errs.append("views: runs drained: every is seconds between polls, 1 to 10")

    tile_ids = []
    for t in s.get("tiles") or []:
        if not isinstance(t, dict):
            errs.append("views: runs tiles are mappings")
            continue
        tid, where = t.get("id"), f"views: runs tile {t.get('id')!r}"
        if not isinstance(tid, str) or not levers.ID.fullmatch(tid) or tid in tile_ids or tid == "pinned":
            errs.append(f"{where}: needs a distinct id (lowercase letters, digits, _)")
        tile_ids.append(tid)
        if not t.get("label"):
            errs.append(f"{where}: needs a label")
        how = t.get("value")
        if how in ELAPSED or (isinstance(how, str) and any(w in how for w in ("elapsed", "duration", "window"))):
            errs.append(f"{where}: a method run never shows the window's length or the learner's time "
                        f"(system times only): value is one of {', '.join(VALUES)}")
        elif how not in VALUES:
            errs.append(f"{where}: value is one of {', '.join(VALUES)}")
        if t.get("log") is not None and (how not in BY_LOG or t["log"] not in log_ids):
            errs.append(f"{where}: log names one of the logs, for value typed or failed")
        if t.get("customer") is not None and (how not in BY_CUSTOMER or t["customer"] not in cust_ids):
            errs.append(f"{where}: customer names one of the customers, for value loss_probes or loss_seconds")
        if how in BY_CUSTOMER and not cust_ids:
            errs.append(f"{where}: value {how} needs customers")
        for k in ("probe", "metric", "lever", "since", "skip", "share_of", "scale"):
            if k in t:
                errs.append(f"{where}: {k} is for workload probes, not method")
        if t.get("unit", "") not in probes.UNITS:
            errs.append(f"{where}: unit is one of {', '.join(repr(u) for u in probes.UNITS)}")
        if t.get("show") not in (None, True, False):
            errs.append(f"{where}: show is true or false")
        if t.get("better") not in (None, "lower", "higher"):
            errs.append(f"{where}: better is lower or higher")
    if not tile_ids:
        errs.append("views: runs workload method needs tiles: what a run shows")

    ch = s.get("chart")
    if ch is not None:
        if not isinstance(ch, dict) or ch.get("kind") != "bars":
            errs.append("views: runs chart for workload method is kind: bars (a time axis would show the window)")
        elif not isinstance(ch.get("tiles"), list) or not ch["tiles"] or any(k not in tile_ids for k in ch["tiles"]):
            errs.append("views: runs chart bars needs tiles: a list of tile ids")
    lever_ids = {l.get("id") for l in s.get("levers") or []}
    return errs + probes.verdict_errs(s, tile_ids, lever_ids)


# ---------------------------------------------------------------- running one
def read_cmd(path: str, lines: int) -> str:
    """The last `lines` lines of a log, or exit 3 when there is no such file."""
    if not PATH.fullmatch(path) or ".." in path:
        raise ValueError("bad log path")
    q = shlex.quote(path)
    return f"test -f {q} || exit 3; tail -n {int(lines)} {q}"


def _clock(lab, node: str):
    from . import core
    r = core.run(lab, node, CLOCK, via="sh", timeout=10)
    return parse_clock(r.stdout)


def run(lab, s: dict, values: dict, job: dict) -> dict:
    """The window: poll the drained state until the task is done (or the most a run waits), then read the logs."""
    from . import core
    secs = int(s.get("seconds") or DEFAULT_SECONDS)
    settle = int(s.get("settle", DEFAULT_SETTLE))
    d = s["drained"]
    every = float(d.get("every") or 1)
    prompt = s.get("prompt") or "Do the task now."
    logs_, custs = s.get("logs") or [], s.get("customers") or []
    nodes = sorted({x["node"] for x in logs_ + custs})
    job.update(task=True, note=prompt)
    t0 = {n: _clock(lab, n) for n in nodes}
    start = time.monotonic()
    samples, state = [], "waiting"
    while True:
        tick = time.monotonic()
        r = core.run(lab, d["node"], d["cmd"], via="sh", timeout=10)
        samples.append((round(tick - start, 3), drained_of(d, r.stdout)))
        state = phase(samples, settle)
        job["note"] = {"waiting": prompt, "drained": f"{d['node']} is drained: waiting for the restore",
                       "restored": f"{d['node']} is restored: the run ends in a moment", "done": "reading the records"}[state]
        if state == "done" or tick - start >= secs:
            break
        time.sleep(max(0.05, every - (time.monotonic() - tick)))
    job["note"] = "reading the records"
    t1 = {n: _clock(lab, n) for n in nodes}
    width = max(60.0, time.monotonic() - start + 60)
    now = time.time()

    def window(node):   # a node whose clock can't be read: labctl's own times, the best there is
        a, b = t0.get(node), t1.get(node)
        return (a if a is not None else now - width, b if b is not None else now)

    logs_out = []
    for lg in logs_:
        r = core.run(lab, lg["node"], read_cmd(lg["path"], LOG_LINES), via="sh", timeout=60)
        found = r.returncode != 3
        cmds = commands(in_window(parse_jsonl(r.stdout), *window(lg["node"])), lg.get("by"))
        bad = failed(cmds)
        logs_out.append({"id": lg["id"], "label": lg.get("label", lg["id"]), "node": lg["node"], "found": found,
                         "typed": len(cmds), "failed": len(bad), "entries": cmds[:KEEP_CMDS],
                         "more": max(0, len(cmds) - KEEP_CMDS)})
    cust_out = []
    for c in custs:
        n = min(MAX_LINES, int(width * int(c.get("rate") or DEFAULT_RATE)))
        r = core.run(lab, c["node"], read_cmd(c["path"], n), via="sh", timeout=60)
        f = {**FIELDS, **(c.get("fields") or {})}
        x = loss(in_window(parse_jsonl(r.stdout), *window(c["node"]), field=f["t"]), f, c.get("target"))
        cust_out.append({"id": c["id"], "label": c.get("label", c["id"]), "node": c["node"], "found": r.returncode != 3,
                         "probes": x["probes"], "failed": x["failed"], "failed_seconds": len(x["seconds"]),
                         "_seconds": x["seconds"]})
    drain = {"node": d["node"], **drained_stats(samples)}
    finished = state == "done"
    tl = tiles(s, logs_out, cust_out, drain, finished)
    for c in cust_out:
        c.pop("_seconds")
    return {"measured_on": s.get("measured_on"), "finished": finished, "logs": logs_out, "customers": cust_out,
            "drained": drain, "steps": [], "probes": [], "tiles": tl, "chart": s.get("chart"),
            "verdict": s.get("verdict") or []}

"""The generic Runs workload, declared in data (Gitea #1476; platform review 2026-12-23 item 1).

A lab's `views: runs:` with `workload: probes` says what a run does and measures without new Python: commands
at fixed times (steps), commands run once or again and again during the window (probes), how each probe's
output becomes named numbers (metrics), and the tiles, verdict and chart built from them. Levers work as for
every Runs lab (levers.py): they are applied before the window opens, and `{lever}` / `{seconds}` in a step's or
probe's command are filled with checked values (`%{name}`, curl's -w variables, is left as written).

    views:
      - runs:
          workload: probes
          seconds: 20                       # the window, 3 to 1800 s
          measured_on: "client's dig against resolver"      # optional: said under the results
          levers: [...]                     # levers.py
          steps:                            # optional: things done at a time in the window (the marked event)
            - {id: disable, at: 2, node: dc1, cmd: "samba-tool user disable alice", label: "alice is disabled"}
          probes:
            - id: ask
              label: client asks resolver
              node: client
              cmd: "dig +tries=1 +time=3 www.pyite.lab @10.0.0.53"
              at: 0                         # first run, seconds into the window (default 0); `end`: after it
              every: 2                      # run again every 2 s (left out: once)
              count: 5                      # at most this many runs
              until: fail                   # stop once a run fails (`ok`: once one succeeds)
              timeout: 10                   # seconds per run (default 30, never past the window's end + 30)
              ok: {match: "status: NOERROR"}            # what success is: {rc: 0} (the default), {match: re} or {nomatch: re}
              metrics:
                query_ms: {regex: "Query time: (\\d+) msec"}            # the first match's group 1 (or group: name)
                lines: {count: "^www"}                                   # lines matching (multiline)
                p99_ms: {json: "latencies.p99", scale: 1000}            # a JSON path into the output's first {...} or [...]
                bytes: {json: "nftables[*].counter[name=voice_t1].bytes", reduce: sum}
            - id: srv1
              node: srv1
              every: 1
              state: {units: [cachesvc]}    # host state instead of cmd: hoststate.py gives the command and metrics
          tiles:
            - {id: first, label: First answer, probe: ask, metric: query_ms, value: first, unit: ms}
            - {id: cached, label: Answers after it, probe: ask, metric: query_ms, value: avg, skip: 1, unit: ms}
            - {id: refused, label: SSH refused after, probe: ssh, value: first_fail, since: disable, unit: s}
            - {id: t1_share, label: Voice on tunnel 1, probe: nft, metric: t1, value: delta, share_of: [t1d, t2d], unit: "%"}
          chart: {kind: series, title: "Each answer's time", probe: ask, metrics: [query_ms], unit: ms}
                                            # series: lines over time (rate: true for counters, per second);
                                            # bars: {kind: bars, tiles: [...]}; lanes: per interval, which of the
                                            # metrics grew most (labels: one per metric), as a swimlane
          verdict:                          # the first rule whose `if` holds; a rule without `if` always holds
            - if: "first > 20 and cached < 5"
              say: "The first answer took {first}: the resolver walked down from the root."
              why: ["The next answers came from its cache in {cached} on average."]
            - say: "Every answer took about as long: {first}, then {cached}."

Every sample of a probe has `ok` (1 or 0), `rc` and `elapsed_ms` (how long the command took) besides its own
metrics. JSON paths are dot-separated names, with `[N]` (an index), `[*]` (every item) and `[key=value]` (items
whose key is the value); a path through `[*]` or `[k=v]` gives a list, made one number by `reduce` (count, sum,
min, max, avg; default sum). `scale` multiplies (curl's seconds to ms: 1000).

A tile's `value`: first, last, min, max, avg, sum, delta (last minus first: counters), rate (delta per second;
with `scale: 100` a processor-seconds counter becomes a share of one processor in %), count (samples), ok_count,
fail_count, ok_share (%), first_fail, first_ok (seconds from the window's start, or from step `since:`, to the
first failed or successful run: missing if there was none), elapsed (the probe's first-to-last-run span).
`value: lever` with `lever: <id>` (and no probe) is a number lever's value in this run, for the verdict to compare
with. `skip: N` leaves out the first N samples. `share_of: [tile ids]` turns the tile into its percentage of their
sum. `better: lower` or `higher` lets the UI say which way a change against the pinned run went. `show: false` keeps a
tile out of the row (the verdict still reads it: a lever's value, say).

A verdict `if` is comparisons joined by `and` / `or` (`and` first): `<term> <op> <term>`, op one of
< <= > >= == !=, a term a tile id, `pinned.<tile id>` or a number; or `<term> is missing` / `is present`. A rule
that names `pinned.` holds only when a run is pinned. A tile term may carry a factor: `first > 2 * cached`,
`p99 > 1.5 * pinned.p99`. `say` and `why` fill `{tile}`, `{pinned.tile}` and
`{lever.<id>}` (the lever's text) with formatted values. The UI evaluates the rules (viewer-runs.js); this file
checks them and evaluates them the same way for the tests. Troubleshooting labs get no runs at all (levers.py).

Setting a lab up, capturing, and putting it back (#1847): any lab, any node; nothing here knows a protocol.

          setup:                            # after the levers are applied, before the window, in order
            - {node: cp, cmd: "kubectl patch ippool default-ipv4-ippool --type merge -p '{\"spec\":{\"vxlanMode\":\"{vxlan}\"}}'"}
            - {node: cp, cmd: "kubectl -n kube-system rollout status ds/calico-node --timeout=5s", ready: 180}
            - {node: r1, cmd: "systemctl restart snmpd", when: {mode: [v3]}}
          settle: 5                         # seconds to wait after setup, before the window opens (0 to 600)
          captures:                         # tcpdump on a node's interface, started before the window, stopped after
            - {id: wire, label: "leaf1 eth1, VXLAN", node: leaf1, iface: eth1, filter: "udp port 4789"}
          restore:                          # after every run, also a failed one: errors are reported, not fatal
            - {node: r1, cmd: "tc qdisc del dev eth2 root"}
          tiles:
            - {id: overhead, label: Wire bytes per payload byte, ratio_of: [wire, payload], value: first, probe: wire, metric: bytes}

A setup item that fails stops the run, with its output. `ready: N` runs the item's command again every 2 s until it
exits 0, for at most N seconds (a state switch's "is it done yet" command); `timeout:` caps one run (default 120 s).
`when: {lever: [values]}` runs an item (setup or restore) only when that lever has one of the values: per-choice
commands without one lever per command. Commands are filled like every other ({lever}, {seconds}).

A capture is a probe whose one sample has the metrics `packets` and `bytes` (frame bytes, as tcpdump -e reads
them), so tiles, charts and verdicts use it by its id. Its filter is tcpdump's (lab text, no quotes). It never
outlives the window by more than two minutes.

`ratio_of: [a, b]` makes a tile the value of tile a divided by tile b (after their own scale; then its own `scale`,
100 for a percentage): wire bytes over payload bytes, packets per value.
"""
from __future__ import annotations

import json
import math
import re
import threading
import time
import types

from . import hoststate, levers

MAX_SECONDS = 1800
METRIC = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_./@:-]{0,63}")
BUILTIN = ("ok", "rc", "elapsed_ms")
VALUES = ("first", "last", "min", "max", "avg", "sum", "delta", "rate", "count", "ok_count", "fail_count",
          "ok_share", "first_fail", "first_ok", "elapsed", "lever")
NEEDS_METRIC = ("first", "last", "min", "max", "avg", "sum", "delta", "rate")
REDUCE = ("count", "sum", "min", "max", "avg")
UNITS = ("", "s", "ms", "%", "MB", "MiB", "KB", "Mbit/s", "count")
CHARTS = ("series", "bars", "lanes")
MAX_SETTLE = 600
READY_EVERY = 2
CAP_METRICS = {"packets": {"regex": r"^packets (\d+)"}, "bytes": {"regex": r"^bytes (\d+)"}}
CAP_FILTER = re.compile(r"[A-Za-z0-9 ._:/()!<>=&|\[\]{}-]{1,200}")
OPS = ("<=", ">=", "==", "!=", "<", ">")
MAX_SAMPLES = 2000
OUT_TAIL = 1500
TOKEN = re.compile(r"\s*(<=|>=|==|!=|<|>|(?:\d+(?:\.\d+)?\s*\*\s*)?(?:pinned\.)?[a-z][a-z0-9_]*|-?\d+(?:\.\d+)?)")
FACTOR = re.compile(r"(\d+(?:\.\d+)?)\s*\*\s*(.+)")
TEXT_PLACE = re.compile(r"\{((?:pinned\.)?(?:lever\.)?[a-z][a-z0-9_]*)\}")
PATH_SEG = re.compile(r"([A-Za-z0-9_@$-]+)|\[(\*|\d+|[A-Za-z0-9_-]+=[^\]]*)\]")


# ---------------------------------------------------------------- extracting metrics (pure)
def json_path(doc, path: str):
    """The value at a dotted path; a list when the path goes through [*] or [k=v]. ValueError if malformed."""
    items, many = [doc], False
    for part in path.split("."):
        pos = 0
        while pos < len(part):
            m = PATH_SEG.match(part, pos)
            if not m:
                raise ValueError(f"bad JSON path {path!r}")
            pos = m.end()
            nxt = []
            if m.group(1) is not None:
                nxt = [x[m.group(1)] for x in items if isinstance(x, dict) and m.group(1) in x]
            else:
                sel = m.group(2)
                if sel == "*":
                    many = True
                    for x in items:
                        nxt += list(x.values()) if isinstance(x, dict) else list(x) if isinstance(x, list) else []
                elif sel.isdigit():
                    nxt = [x[int(sel)] for x in items if isinstance(x, list) and int(sel) < len(x)]
                else:
                    many = True
                    k, _, want = sel.partition("=")
                    for x in items:
                        for y in (x if isinstance(x, list) else [x]):
                            if isinstance(y, dict) and k in y and _same(y[k], want):
                                nxt.append(y)
            items = nxt
    return items if many else (items[0] if items else None)


def _same(v, want: str) -> bool:
    if isinstance(v, bool):
        return str(v).lower() == want.lower()
    if isinstance(v, (int, float)):
        try:
            return float(want) == float(v)
        except ValueError:
            return False
    return str(v) == want


def _first_json(text: str):
    t = text or ""
    for i, ch in enumerate(t):
        if ch in "{[":
            try:
                return json.JSONDecoder().raw_decode(t[i:])[0]
            except ValueError:
                continue
    return None


def _number(x):
    if isinstance(x, bool):
        return 1.0 if x else 0.0
    if isinstance(x, (int, float)):
        return float(x) if math.isfinite(x) else None
    try:
        f = float(str(x).strip())
        return f if math.isfinite(f) else None
    except (TypeError, ValueError):
        return None


def extract(spec: dict, text: str, doc=None):
    """One metric from a command's output, or None when it isn't there."""
    scale = spec.get("scale", 1)
    val = None
    if "regex" in spec:
        m = re.search(spec["regex"], text or "", re.M)
        if m:
            g = spec.get("group", 1)
            try:
                val = _number(m.group(g) if m.groups() else m.group(0))
            except IndexError:
                val = None
    elif "count" in spec:
        rx = re.compile(spec["count"])
        val = float(sum(1 for line in (text or "").splitlines() if rx.search(line)))
    elif "json" in spec:
        got = json_path(doc, spec["json"]) if doc is not None else None
        if isinstance(got, list):
            nums = [n for n in map(_number, got) if n is not None]
            how = spec.get("reduce", "sum")
            val = (float(len(got)) if how == "count" else sum(nums) if how == "sum" and nums else
                   min(nums) if how == "min" and nums else max(nums) if how == "max" and nums else
                   sum(nums) / len(nums) if how == "avg" and nums else (0.0 if how == "sum" else None))
        else:
            val = _number(got)
    return None if val is None else round(val * scale, 6)


def ok_of(spec: dict | None, rc: int, text: str) -> bool:
    spec = spec or {}
    if "match" in spec:
        return re.search(spec["match"], text or "", re.M) is not None
    if "nomatch" in spec:
        return re.search(spec["nomatch"], text or "", re.M) is None
    return rc == int(spec.get("rc", 0))


def sample(p: dict, t: float, rc: int, text: str, elapsed_ms: float) -> dict:
    """One run of a probe: when, whether it worked, and its metrics."""
    v = {}
    if p.get("state"):
        v.update(hoststate.parse(p["state"], text))
    else:
        doc = _first_json(text) if any("json" in m for m in (p.get("metrics") or {}).values()) else None
        for name, spec in (p.get("metrics") or {}).items():
            x = extract(spec, text, doc)
            if x is not None:
                v[name] = x
    ok = ok_of(p.get("ok"), rc, text)
    v.update(ok=1 if ok else 0, rc=rc, elapsed_ms=round(elapsed_ms, 1))
    return {"t": round(t, 3), "ok": ok, "v": v}


# ---------------------------------------------------------------- tiles (pure)
def _since(s: dict, steps: list, tile: dict) -> float:
    sid = tile.get("since")
    if not sid:
        return 0.0
    st = next((x for x in steps if x.get("id") == sid), None)
    return float(st["t"]) if st and st.get("t") is not None else 0.0


def tile_value(tile: dict, samples: list, since: float = 0.0):
    xs = samples[int(tile.get("skip") or 0):]
    how = tile["value"]
    if how == "count":
        return float(len(xs))
    if how in ("ok_count", "fail_count"):
        return float(sum(1 for x in xs if x["ok"] == (how == "ok_count")))
    if how == "ok_share":
        return round(100 * sum(1 for x in xs if x["ok"]) / len(xs), 2) if xs else None
    if how in ("first_fail", "first_ok"):
        want = how == "first_ok"
        hit = next((x for x in xs if x["ok"] == want and x["t"] >= since), None)
        return round(hit["t"] - since, 3) if hit else None
    if how == "elapsed":
        return round(xs[-1]["t"] - xs[0]["t"], 3) if len(xs) > 1 else (0.0 if xs else None)
    m = tile.get("metric")
    pts = [(x["t"], x["v"][m]) for x in xs if isinstance(x["v"].get(m), (int, float)) and not isinstance(x["v"].get(m), bool)]
    if not pts:
        return None
    ys = [y for _, y in pts]
    if how == "first":
        return ys[0]
    if how == "last":
        return ys[-1]
    if how == "min":
        return min(ys)
    if how == "max":
        return max(ys)
    if how == "avg":
        return round(sum(ys) / len(ys), 4)
    if how == "sum":
        return round(sum(ys), 4)
    if how == "delta":
        return round(ys[-1] - ys[0], 4)
    if how == "rate":
        dt = pts[-1][0] - pts[0][0]
        return round((ys[-1] - ys[0]) / dt, 4) if dt > 0 else None
    return None


def tiles(s: dict, probes_out: list, steps_out: list, values: dict | None = None) -> list[dict]:
    by = {p["id"]: p for p in probes_out}
    out = []
    for t in s.get("tiles") or []:
        p = by.get(t.get("probe"))
        if t.get("value") == "lever":
            lv = (values or {}).get(t.get("lever"))
            v = float(lv) if isinstance(lv, (int, float)) and not isinstance(lv, bool) else None
        else:
            v = tile_value(t, p["samples"] if p else [], _since(s, steps_out, t)) if p else None
        if v is not None and t.get("scale") is not None and t["value"] not in ("first_fail", "first_ok", "elapsed", "count", "ok_count", "fail_count", "ok_share"):
            v = round(v * t["scale"], 4)
        out.append({k: t[k] for k in ("id", "label", "unit", "tip", "better", "probe", "show") if k in t} | {"value": v})
    vals = {x["id"]: x["value"] for x in out}
    for x, t in zip(out, s.get("tiles") or []):
        if t.get("ratio_of"):
            a, b = (vals.get(k) for k in t["ratio_of"])
            x["value"] = round(a / b * (t.get("scale") or 1), 4) if a is not None and b else None
            vals[t["id"]] = x["value"]
    for x, t in zip(out, s.get("tiles") or []):
        if t.get("share_of"):
            tot = sum(vals.get(k) or 0 for k in t["share_of"])
            x["value"] = round(100 * (vals.get(t["id"]) or 0) / tot, 2) if tot else None
            x["unit"] = "%"
    return out


# ---------------------------------------------------------------- the verdict's conditions
def parse_cond(text: str):
    """A rule's `if` as [[(a, op, b), ...] joined by and], joined by or. ValueError names what's wrong."""
    if not isinstance(text, str) or not text.strip():
        raise ValueError("an if is a condition, such as: first > 100")
    ors = []
    for alt in re.split(r"\s+or\s+", text.strip()):
        ands = []
        for part in re.split(r"\s+and\s+", alt):
            part = part.strip()
            m = re.fullmatch(r"((?:pinned\.)?[a-z][a-z0-9_]*)\s+is\s+(missing|present)", part)
            if m:
                ands.append((m.group(1), m.group(2), None))
                continue
            toks, pos = [], 0
            while pos < len(part):
                tm = TOKEN.match(part, pos)
                if not tm or tm.end() == pos:
                    raise ValueError(f"can't read {part[pos:]!r} in {text!r}")
                toks.append(tm.group(1))
                pos = tm.end()
            if len(toks) != 3 or toks[1] not in OPS or toks[0] in OPS or toks[2] in OPS:
                raise ValueError(f"{part!r} is not <tile or number> <op> <tile or number>")
            ands.append((toks[0], toks[1], toks[2]))
        ors.append(ands)
    return ors


def _terms(cond) -> list[str]:
    out = []
    for ands in cond:
        for a, op, b in ands:
            for x in (a, b):
                if x is None or re.fullmatch(r"-?\d+(?:\.\d+)?", x):
                    continue
                m = FACTOR.fullmatch(x)
                out.append(m.group(2) if m else x)
    return out


def holds(cond, vals: dict, pinned: dict | None) -> bool:
    def term(x):
        if re.fullmatch(r"-?\d+(?:\.\d+)?", x):
            return float(x)
        m = FACTOR.fullmatch(x)
        if m:
            y = term(m.group(2))
            return None if y is None else float(m.group(1)) * y
        if x.startswith("pinned."):
            return None if pinned is None else pinned.get(x[7:])
        return vals.get(x)
    if pinned is None and any(t.startswith("pinned.") for t in _terms(cond)):
        return False
    for ands in cond:
        good = True
        for a, op, b in ands:
            if op in ("missing", "present"):
                good = (term(a) is None) == (op == "missing")
            else:
                x, y = term(a), term(b)
                good = x is not None and y is not None and {"<": x < y, "<=": x <= y, ">": x > y, ">=": x >= y,
                                                           "==": x == y, "!=": x != y}[op]
            if not good:
                break
        if good:
            return True
    return False


def verdict_rule(s: dict, vals: dict, pinned: dict | None = None) -> dict | None:
    """The first rule that holds (as the UI picks it), or None."""
    for r in s.get("verdict") or []:
        if "if" not in r or holds(parse_cond(r["if"]), vals, pinned):
            return r
    return None


# ---------------------------------------------------------------- the declaration (labctl validate)
def _num(x) -> bool:
    return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)


def _regex_errs(rx, where) -> list[str]:
    if not isinstance(rx, str) or not rx:
        return [f"{where} must be a regular expression"]
    try:
        re.compile(rx)
    except re.error as e:
        return [f"{where}: {e}"]
    return []


def verdict_errors(s: dict, tile_ids, lever_ids) -> list[str]:
    """The verdict rules' checks against the tiles a run gives (also shift.py's fixed tiles)."""
    errs = []
    for i, r in enumerate(s.get("verdict") or []):
        where = f"views: runs verdict rule {i + 1}"
        if not isinstance(r, dict) or not isinstance(r.get("say"), str) or not r["say"].strip():
            errs.append(f"{where}: needs say: the headline")
            continue
        if "if" in r:
            try:
                for name in _terms(parse_cond(r["if"])):
                    if name.removeprefix("pinned.") not in tile_ids:
                        errs.append(f"{where}: if names {name!r}, which is no tile")
            except ValueError as e:
                errs.append(f"{where}: {e}")
        why = r.get("why", [])
        if isinstance(why, str):
            why = [why]
        if not isinstance(why, list) or not all(isinstance(x, str) for x in why):
            errs.append(f"{where}: why is a line or a list of lines")
            why = []
        for txt in [r["say"], *why]:
            for name in TEXT_PLACE.findall(txt):
                bare = name.removeprefix("pinned.")
                if bare.startswith("lever."):
                    if bare[6:] not in lever_ids:
                        errs.append(f"{where}: {{{name}}} names no lever")
                elif bare not in tile_ids:
                    errs.append(f"{where}: {{{name}}} names no tile")
    return errs


verdict_errs = verdict_errors   # method.py's name for the same checks


def validate(lab, s: dict, known: set) -> list[str]:
    errs = []
    secs = s.get("seconds", 10)
    if not isinstance(secs, int) or isinstance(secs, bool) or not 3 <= secs <= MAX_SECONDS:
        errs.append(f"views: runs seconds must be a whole number from 3 to {MAX_SECONDS}")
        secs = MAX_SECONDS
    for k in ("classes", "run"):
        if s.get(k):
            errs.append(f"views: runs workload probes has no {k}: measure with probes")
    lever_ids = {l.get("id") for l in s.get("levers") or []}

    def cmd_errs(cmd, where):
        out = []
        if not isinstance(cmd, str) or not cmd.strip():
            return [f"{where}: needs cmd (one line of shell)"]
        for m in levers.PLACE.finditer(cmd):   # curl's -w '%{time_total}' is curl's own: left as written
            name = m.group(1)
            if name not in known and cmd[max(0, m.start() - 1):m.start()] != "%":
                out.append(f"{where}: cmd uses {{{name}}}, which is no lever")
        return out

    def at_errs(at, where, end_ok):
        if at is None or (end_ok and at == "end"):
            return []
        if not _num(at) or not 0 <= at <= secs:
            return [f"{where}: at is seconds into the window (0 to {secs}){' or end' if end_ok else ''}"]
        return []

    step_ids = []
    for st in s.get("steps") or []:
        where = f"views: runs step {st.get('id') or st.get('label')!r}" if isinstance(st, dict) else "views: runs steps"
        if not isinstance(st, dict):
            errs.append(f"{where} are mappings")
            continue
        if st.get("id") is not None:
            if not isinstance(st["id"], str) or not levers.ID.fullmatch(st["id"]) or st["id"] in step_ids:
                errs.append(f"{where}: id must be distinct (lowercase letters, digits, _)")
            step_ids.append(st["id"])
        if st.get("node") not in lab.nodes:
            errs.append(f"{where}: needs node (in the topology)")
        errs += cmd_errs(st.get("cmd"), where) + at_errs(st.get("at", 0), where, False)
    if not isinstance(s.get("steps") or [], list):
        errs.append("views: runs steps is a list")

    errs += _setup_errs(lab, s, cmd_errs)
    probes = s.get("probes")
    if probes is None and s.get("captures"):
        probes = []
    if not isinstance(probes, list) or not probes and not s.get("captures"):
        return errs + ["views: runs workload probes needs probes: a list"]
    metrics: dict[str, set] = {}
    pids = []
    caps = s.get("captures") or []
    if not isinstance(caps, list):
        errs.append("views: runs captures is a list")
        caps = []
    for c in caps:
        where = f"views: runs capture {c.get('id') if isinstance(c, dict) else c!r}"
        if not isinstance(c, dict):
            errs.append(f"{where}: a capture is a mapping")
            continue
        cid = c.get("id")
        if not isinstance(cid, str) or not levers.ID.fullmatch(cid) or cid in pids:
            errs.append(f"{where}: needs a distinct id (lowercase letters, digits, _)")
        pids.append(cid)
        metrics[cid] = set(BUILTIN) | set(CAP_METRICS)
        if c.get("node") not in lab.nodes:
            errs.append(f"{where}: needs node (in the topology)")
        if not isinstance(c.get("iface"), str) or not levers.IFACE.fullmatch(c["iface"]):
            errs.append(f"{where}: needs iface: the node's interface name")
        f = c.get("filter")
        if f is not None and (not isinstance(f, str) or not CAP_FILTER.fullmatch(f)):
            errs.append(f"{where}: filter is a tcpdump filter (letters, digits, spaces and . _ : / ( ) ! < > = & | [ ] -)")
        elif f:
            errs += cmd_errs(f, where)
        extra = set(c) - {"id", "label", "node", "iface", "filter"}
        if extra:
            errs.append(f"{where}: unknown keys {', '.join(sorted(extra))}")
    for p in probes:
        if not isinstance(p, dict):
            errs.append("views: runs probes are mappings")
            continue
        pid, where = p.get("id"), f"views: runs probe {p.get('id')!r}"
        if not isinstance(pid, str) or not levers.ID.fullmatch(pid) or pid in pids:
            errs.append(f"{where}: needs a distinct id (lowercase letters, digits, _)")
        pids.append(pid)
        if p.get("node") not in lab.nodes:
            errs.append(f"{where}: needs node (in the topology)")
        if ("state" in p) == ("cmd" in p):
            errs.append(f"{where}: needs cmd or state (one of them)")
        elif "state" in p:
            errs += hoststate.validate(p["state"], where)
            if p.get("metrics"):
                errs.append(f"{where}: a state probe's metrics come from its sources: leave metrics out")
        else:
            errs += cmd_errs(p["cmd"], where)
        errs += at_errs(p.get("at", 0), where, True)
        ev = p.get("every")
        if ev is not None and (not _num(ev) or not 0.5 <= ev <= secs):
            errs.append(f"{where}: every is seconds between runs, 0.5 to {secs}")
        elif ev is not None and secs / ev > MAX_SAMPLES:
            errs.append(f"{where}: every {ev} s gives more than {MAX_SAMPLES} runs in {secs} s")
        c = p.get("count")
        if c is not None and (not isinstance(c, int) or isinstance(c, bool) or not 1 <= c <= MAX_SAMPLES):
            errs.append(f"{where}: count is a whole number from 1 to {MAX_SAMPLES}")
        if p.get("until") not in (None, "fail", "ok"):
            errs.append(f"{where}: until is fail or ok")
        to = p.get("timeout")
        if to is not None and (not _num(to) or not 1 <= to <= 600):
            errs.append(f"{where}: timeout is seconds, 1 to 600")
        ok = p.get("ok")
        if ok is not None:
            if not isinstance(ok, dict) or len(ok) != 1 or next(iter(ok)) not in ("rc", "match", "nomatch"):
                errs.append(f"{where}: ok is one of {{rc: N}}, {{match: regex}}, {{nomatch: regex}}")
            elif "rc" in ok:
                if not isinstance(ok["rc"], int) or isinstance(ok["rc"], bool):
                    errs.append(f"{where}: ok rc is a whole number")
            else:
                errs += _regex_errs(next(iter(ok.values())), f"{where}: ok")
        names = set(BUILTIN)
        ms = p.get("metrics") or {}
        if not isinstance(ms, dict):
            errs.append(f"{where}: metrics maps a name to how to read it")
            ms = {}
        for name, spec in ms.items():
            mw = f"{where} metric {name!r}"
            if not isinstance(name, str) or not METRIC.fullmatch(name) or name in BUILTIN:
                errs.append(f"{mw}: a name of letters, digits and _ . / @ : - (not {', '.join(BUILTIN)})")
                continue
            names.add(name)
            kinds = [k for k in ("regex", "count", "json") if isinstance(spec, dict) and k in spec]
            if len(kinds) != 1:
                errs.append(f"{mw}: one of regex, count or json")
                continue
            if kinds[0] in ("regex", "count"):
                bad = _regex_errs(spec[kinds[0]], f"{mw}: {kinds[0]}")
                errs += bad
                if kinds[0] == "regex" and not bad:
                    rx, g = re.compile(spec["regex"]), spec.get("group", 1)
                    if isinstance(g, str) and g not in rx.groupindex or \
                            isinstance(g, int) and not isinstance(g, bool) and rx.groups and not 0 <= g <= rx.groups:
                        errs.append(f"{mw}: the regex has no group {g!r}")
            else:
                try:
                    if not isinstance(spec["json"], str) or not spec["json"]:
                        raise ValueError("a JSON path")
                    json_path({}, spec["json"])
                except ValueError as e:
                    errs.append(f"{mw}: json is {e}")
                if spec.get("reduce") is not None and spec["reduce"] not in REDUCE:
                    errs.append(f"{mw}: reduce is one of {', '.join(REDUCE)}")
            if "scale" in spec and not _num(spec["scale"]):
                errs.append(f"{mw}: scale is a number")
        if "state" in p:   # a state probe's names come from its sources
            st_errs = hoststate.validate(p["state"], where)
            names |= hoststate.names(p["state"]) if not st_errs else set()
            metrics.setdefault(pid, names if not st_errs else None)
        else:
            metrics.setdefault(pid, names)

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
        if t.get("ratio_of") is not None:
            ro = t["ratio_of"]
            if not (isinstance(ro, list) and len(ro) == 2 and all(isinstance(k, str) for k in ro)) or tid in ro:
                errs.append(f"{where}: ratio_of is [numerator tile, denominator tile]")
            if t.get("unit", "") not in UNITS:
                errs.append(f"{where}: unit is one of {', '.join(repr(u) for u in UNITS)}")
            if "scale" in t and not _num(t["scale"]):
                errs.append(f"{where}: scale is a number")
            continue
        if t.get("value") == "lever":
            lv = next((l for l in s.get("levers") or [] if l.get("id") == t.get("lever")), None)
            if not lv or "range" not in lv:
                errs.append(f"{where}: value lever needs lever: a lever with a range")
        elif t.get("probe") not in pids:
            errs.append(f"{where}: probe must name one of the probes")
        if t.get("value") not in VALUES:
            errs.append(f"{where}: value is one of {', '.join(VALUES)}")
        elif t["value"] in NEEDS_METRIC:
            names = metrics.get(t.get("probe"), set())
            if not t.get("metric"):
                errs.append(f"{where}: value {t['value']} needs metric")
            elif names is not None and t["metric"] not in names:
                errs.append(f"{where}: probe {t.get('probe')!r} has no metric {t['metric']!r}")
        if t.get("since") is not None and t["since"] not in step_ids:
            errs.append(f"{where}: since must name a step's id")
        if t.get("unit", "") not in UNITS:
            errs.append(f"{where}: unit is one of {', '.join(repr(u) for u in UNITS)}")
        if t.get("show") not in (None, True, False):
            errs.append(f"{where}: show is true or false")
        if t.get("better") not in (None, "lower", "higher"):
            errs.append(f"{where}: better is lower or higher")
        sk = t.get("skip")
        if sk is not None and (not isinstance(sk, int) or isinstance(sk, bool) or sk < 0):
            errs.append(f"{where}: skip is a whole number")
        if "scale" in t and not _num(t["scale"]):
            errs.append(f"{where}: scale is a number")
    for t in s.get("tiles") or []:
        ro = t.get("ratio_of") if isinstance(t, dict) else None
        if isinstance(ro, list) and any(k not in tile_ids for k in ro):
            errs.append(f"views: runs tile {t.get('id')!r}: ratio_of names a tile that isn't there")
        elif isinstance(ro, list) and any(next((x for x in s.get("tiles") if isinstance(x, dict) and x.get("id") == k), {}).get("ratio_of") for k in ro):
            errs.append(f"views: runs tile {t.get('id')!r}: ratio_of names another ratio tile")
    for t in s.get("tiles") or []:
        if isinstance(t, dict) and t.get("share_of") is not None:
            so = t["share_of"]
            if not isinstance(so, list) or not so or any(k not in tile_ids for k in so):
                errs.append(f"views: runs tile {t.get('id')!r}: share_of is a list of tile ids")
    if not tile_ids:
        errs.append("views: runs workload probes needs tiles: what a run shows")

    ch = s.get("chart")
    if ch is not None:
        if not isinstance(ch, dict) or ch.get("kind") not in CHARTS:
            errs.append(f"views: runs chart needs kind: {', '.join(CHARTS)}")
        elif ch["kind"] == "bars":
            if not isinstance(ch.get("tiles"), list) or not ch["tiles"] or any(k not in tile_ids for k in ch["tiles"]):
                errs.append("views: runs chart bars needs tiles: a list of tile ids")
        else:
            if ch.get("probe") not in pids:
                errs.append(f"views: runs chart {ch['kind']} needs probe: one of the probes")
            ms_ = ch.get("metrics")
            names = metrics.get(ch.get("probe"), set())
            if not isinstance(ms_, list) or not ms_ or not all(isinstance(m, str) for m in ms_):
                errs.append(f"views: runs chart {ch['kind']} needs metrics: a list of the probe's metrics")
            elif names is not None and any(m not in names for m in ms_):
                errs.append(f"views: runs chart: probe {ch.get('probe')!r} has no metric {next(m for m in ms_ if m not in names)!r}")
            if ch.get("rate") not in (None, True, False):
                errs.append("views: runs chart rate is true or false (per second differences of a counter)")
            if ch.get("labels") is not None and not (isinstance(ch["labels"], list) and len(ch["labels"]) == len(ms_ or [])):
                errs.append("views: runs chart labels is one label per metric")
        if isinstance(ch, dict) and ch.get("unit", "") not in UNITS:
            errs.append(f"views: runs chart unit is one of {', '.join(repr(u) for u in UNITS)}")

    errs += verdict_errors(s, tile_ids, lever_ids)
    return errs


def _when_errs(s: dict, w, where) -> list[str]:
    if w is None:
        return []
    if not isinstance(w, dict) or not w:
        return [f"{where}: when maps a lever id to a list of its values"]
    out, by = [], {l.get("id"): l for l in s.get("levers") or [] if isinstance(l, dict)}
    for k, vals in w.items():
        l = by.get(k)
        if l is None:
            out.append(f"{where}: when names {k!r}, which is no lever")
            continue
        if not isinstance(vals, list) or not vals:
            out.append(f"{where}: when {k}: a list of the lever's values")
            continue
        for v in vals:
            try:
                levers.check(l, v)
            except (ValueError, KeyError, TypeError):
                out.append(f"{where}: when {k}: {v!r} is not one of the lever's values")
    return out


def _setup_errs(lab, s: dict, cmd_errs) -> list[str]:
    """setup, settle and restore (#1847)."""
    errs = []
    st = s.get("settle", 0)
    if st is not None and (not _num(st) or not 0 <= st <= MAX_SETTLE):
        errs.append(f"views: runs settle is seconds, 0 to {MAX_SETTLE}")
    for key in ("setup", "restore"):
        items = s.get(key)
        if items is None:
            continue
        if not isinstance(items, list):
            errs.append(f"views: runs {key} is a list")
            continue
        for i, it in enumerate(items):
            where = f"views: runs {key} item {i + 1}"
            if not isinstance(it, dict):
                errs.append(f"{where}: a mapping of node and cmd")
                continue
            if it.get("node") not in lab.nodes:
                errs.append(f"{where}: needs node (in the topology)")
            errs += cmd_errs(it.get("cmd"), where)
            to = it.get("timeout")
            if to is not None and (not _num(to) or not 1 <= to <= 600):
                errs.append(f"{where}: timeout is seconds, 1 to 600")
            rd = it.get("ready")
            if rd is not None and (key != "setup" or not _num(rd) or not 1 <= rd <= MAX_SETTLE):
                errs.append(f"{where}: ready is seconds to keep trying, 1 to {MAX_SETTLE} (setup only)")
            errs += _when_errs(s, it.get("when"), where)
            extra = set(it) - {"node", "cmd", "label", "timeout", "ready", "when"}
            if extra:
                errs.append(f"{where}: unknown keys {', '.join(sorted(extra))}")
    return errs


# ---------------------------------------------------------------- running one
def applies(item: dict, values: dict) -> bool:
    """An item's `when:` holds for these lever values (no `when`: always)."""
    w = item.get("when") or {}
    return all(any(values.get(k) == v or isinstance(v, (int, float)) and values.get(k) == float(v) for v in vals)
               for k, vals in w.items())


def cap_start_cmd(c: dict, vals: dict, secs: int) -> str:
    """Start tcpdump in the background (at most the window plus two minutes), and wait until it listens."""
    f = "/tmp/pyite-cap-" + c["id"]
    filt = render(c.get("filter") or "", vals)
    q = f" '{filt}'" if filt else ""
    return (f"rm -f {f}.pcap {f}.pid; (timeout {int(secs) + 120} tcpdump -i {c['iface']} -nn -U -w {f}.pcap{q} "
            f">{f}.log 2>&1 & echo $! > {f}.pid); "
            f"for i in 1 2 3 4 5 6 7 8 9 10; do grep -q listening {f}.log 2>/dev/null && break; sleep 0.3; done; cat {f}.log")


def cap_stop_cmd(c: dict) -> str:
    f = "/tmp/pyite-cap-" + c["id"]
    return (f"kill $(cat {f}.pid) 2>/dev/null; sleep 1; "
            f"tcpdump -r {f}.pcap -nn -e 2>/dev/null | awk '"
            "{ if (match($0, /length [0-9]+/)) { n++; b += substr($0, RSTART + 7, RLENGTH - 7) } } "
            "END { printf \"packets %d\\nbytes %d\\n\", n, b }'")


def _do_items(lab, items, vals, values, job, label, fatal: bool) -> list[dict]:
    from . import core
    done = []
    for it in items or []:
        if not applies(it, values):
            continue
        cmd = render(str(it["cmd"]), vals)
        to = int(it.get("timeout") or 120)
        deadline = time.time() + float(it.get("ready") or 0)
        job["note"] = f"{label}: {it.get('label') or cmd[:60]}"
        while True:
            r = core.run(lab, it["node"], cmd, via="sh", timeout=to)
            if r.returncode == 0 or not it.get("ready") or time.time() + READY_EVERY > deadline:
                break
            time.sleep(READY_EVERY)
        out = ((r.stdout or "") + (r.stderr or ""))[-OUT_TAIL:]
        done.append({"node": it["node"], "cmd": cmd, "rc": r.returncode, "out": out})
        if r.returncode and fatal:
            why = f" after {it['ready']} s" if it.get("ready") else ""
            raise core.LabError(f"{label} on {it['node']} failed{why}: {cmd[:120]}: {out.strip()[-300:]}")
    return done


def live_probes(s: dict) -> list[dict]:
    """The probes the Live panel polls: those reading host state (and not `live: false`)."""
    return [p for p in s.get("probes") or [] if p.get("state") and p.get("live", True)]


def render(cmd: str, vals: dict) -> str:
    """levers.render, leaving `%{name}` (curl's -w variables) as written."""
    parts = re.split(r"(%\{[a-z][a-z0-9_]*\})", cmd)
    return "".join(x if x.startswith("%{") else levers.render(x, vals) for x in parts)


def probe_cmd(p: dict, vals: dict) -> str:
    if p.get("state"):
        return hoststate.command(p["state"])
    return render(str(p["cmd"]), vals)


def live(lab) -> dict:
    """One sample of each live probe now (the Live panel polls this every few seconds)."""
    from . import core
    s = levers.spec(lab)
    if s is None or s.get("workload") != "probes":
        raise core.LabError("this lab has no live host state")
    if core.is_troubleshooting(lab):
        raise core.LabError("troubleshooting labs have no runs")
    if not core.topo_up(lab):
        return {"probes": [], "up": False, "now": time.time()}
    out, threads = [], []

    def one(p):
        t = time.time()
        r = core.run(lab, p["node"], hoststate.command(p["state"]), via="sh", timeout=10)
        x = sample(p, 0, r.returncode, r.stdout, (time.time() - t) * 1000)
        out.append({"id": p["id"], "label": p.get("label", p["id"]), "node": p["node"], "state": p["state"], "v": x["v"], "ok": x["ok"]})

    for p in live_probes(s):
        threads.append(threading.Thread(target=one, args=(p,), daemon=True))
        threads[-1].start()
    for t in threads:
        t.join(timeout=15)
    order = [p["id"] for p in live_probes(s)]
    out.sort(key=lambda x: order.index(x["id"]))
    return {"probes": out, "up": True, "now": time.time()}


def run(lab, s: dict, values: dict, job: dict) -> dict:
    """Setup (and its settle wait), the window, then restore, which runs even when setup or the window failed."""
    secs = int(s.get("seconds") or 10)
    vals = {**values, "seconds": secs}
    setup_out, restore_out = [], []
    try:
        setup_out = _do_items(lab, s.get("setup"), vals, values, job, "setup", fatal=True)
        settle = float(s.get("settle") or 0)
        if settle:
            job["note"] = f"settling for {settle:g} s"
            time.sleep(settle)
        job.pop("note", None)
        res = _window(lab, s, values, job, secs, vals)
    finally:
        try:
            restore_out = _do_items(lab, s.get("restore"), vals, values, job, "restore", fatal=False)
        except Exception as e:   # never hide the run's own result or error behind a restore's
            restore_out = [{"node": "?", "cmd": "restore", "rc": -1, "out": str(e)[:300]}]
    res.update(setup=setup_out, restore=restore_out)
    return res


def _stop_captures(lab, caps: list) -> list[tuple[dict, object, float]]:
    from . import core
    out = []
    for c in caps:
        start = time.time()
        try:
            r = core.run(lab, c["node"], cap_stop_cmd(c), via="sh", timeout=60)
        except Exception as e:   # the node is gone: the capture has no numbers
            r = types.SimpleNamespace(returncode=1, stdout="", stderr=str(e))
        out.append((c, r, start))
    return out


def _window(lab, s: dict, values: dict, job: dict, secs: int, vals: dict) -> dict:
    """The window: steps at their times, probes again and again, then the `at: end` probes; the result."""
    from . import core
    job.update(seconds=secs)
    caps = s.get("captures") or []
    for c in caps:   # each capture listens before the window opens
        r = core.run(lab, c["node"], cap_start_cmd(c, vals, secs), via="sh", timeout=30)
        if "listening" not in (r.stdout or "") + (r.stderr or ""):
            _stop_captures(lab, caps)
            raise core.LabError(f"capture {c['id']} on {c['node']} {c['iface']} did not start: "
                                f"{((r.stdout or '') + (r.stderr or '')).strip()[-300:]}")
    t0 = time.time()
    steps_out = [{"id": st.get("id"), "label": st.get("label") or st.get("id") or st["cmd"][:60], "node": st["node"],
                  "at": st.get("at", 0), "t": None} for st in s.get("steps") or []]
    probes_out = [{"id": p["id"], "label": p.get("label", p["id"]), "node": p["node"], "samples": [], "out": ""}
                  for p in (s.get("probes") or [])]
    by = {p["id"]: o for p, o in zip((s.get("probes") or []), probes_out)}

    def wait_until(at):
        d = t0 + at - time.time()
        if d > 0:
            time.sleep(d)

    def do_step(st, o):
        wait_until(float(st.get("at", 0)))
        o["t"] = round(time.time() - t0, 3)
        r = core.run(lab, st["node"], render(str(st["cmd"]), vals), via="sh", timeout=max(30, secs))
        o.update(rc=r.returncode, out=(r.stdout + r.stderr)[-OUT_TAIL:])

    def do_probe(p, end=False):
        o = by[p["id"]]
        cmd = probe_cmd(p, vals)
        if not end:
            wait_until(float(p.get("at", 0)))
        n, limit, every = 0, p.get("count") or (1 if not p.get("every") else MAX_SAMPLES), p.get("every")
        while n < limit:
            start = time.time()
            room = (t0 + secs + 30 - start) if not end else 60
            to = int(max(1, min(p.get("timeout") or 30, room)))
            r = core.run(lab, p["node"], cmd, via="sh", timeout=to)
            text = (r.stdout or "") + ("\n" + r.stderr if r.stderr else "")
            x = sample(p, start - t0, r.returncode, text, (time.time() - start) * 1000)
            o["samples"].append(x)
            o["out"] = text[-OUT_TAIL:]
            n += 1
            if p.get("until") == "fail" and not x["ok"] or p.get("until") == "ok" and x["ok"] or not every:
                break
            nxt = start + every
            if not end and nxt - t0 > secs:
                break
            d = nxt - time.time()
            if d > 0:
                time.sleep(d)

    threads = [threading.Thread(target=do_step, args=(st, o), daemon=True) for st, o in zip(s.get("steps") or [], steps_out)]
    threads += [threading.Thread(target=do_probe, args=(p,), daemon=True) for p in (s.get("probes") or []) if p.get("at", 0) != "end"]
    for t in threads:
        t.start()
    while time.time() - t0 < secs or any(t.is_alive() for t in threads):
        job["elapsed"] = round(time.time() - t0, 1)
        if time.time() - t0 > secs + 60:
            break
        time.sleep(0.25)
    cap_t = time.time() - t0
    for c, r, start in _stop_captures(lab, caps):
        text = (r.stdout or "") + ("\n" + r.stderr if r.stderr else "")
        x = sample({"metrics": CAP_METRICS}, cap_t, r.returncode, text, (time.time() - start) * 1000)
        probes_out.append({"id": c["id"], "label": c.get("label", f"capture on {c['node']} {c['iface']}"), "node": c["node"],
                           "samples": [x], "out": text[-OUT_TAIL:]})
    ends = [p for p in (s.get("probes") or []) if p.get("at", 0) == "end"]
    if ends:
        job["note"] = "reading the results"
        for p in ends:
            do_probe(p, end=True)
    tl = tiles(s, probes_out, steps_out, values)
    return {"seconds": secs, "ended": time.time(), "measured_on": s.get("measured_on"),
            "steps": steps_out, "probes": probes_out, "tiles": tl,
            "chart": s.get("chart"), "verdict": s.get("verdict") or []}

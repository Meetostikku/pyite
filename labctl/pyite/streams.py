"""One-way bulk streams as counters and charts (#1482): syslog messages and NetFlow/IPFIX export, from the
flow-history recorder's bulk rings (history.BULK_FILTER), with no ladder (they have no replies).

GET /api/labs/<id>/streams?proto=syslog (or ipfix) returns, for the last 5 minutes:
  tiles:   the protocol's counters (its descriptor's Stream.tiles: messages, senders, err or worse; records,
           templates, lost)
  series:  {bucket: seconds, start, lines: {sender: [count per bucket]}} for a chart, one line per sender
  senders: [{sender, node, count, last}] and recent: the newest records, newest first
Each record is kept once, at its first sighting: the same datagram crosses several links.

Pure functions (rows_of, build) are tested without a lab: labctl/tests/test_decoders_new.py. The viewer's
Streams pane (`views: [streams: syslog]`, viewer-streams.js) draws them.
"""
from __future__ import annotations

import subprocess
import threading
import time
from pathlib import Path

from . import decoders

WINDOW = 300            # seconds, as history.WINDOW
BUCKET = 5              # seconds per chart point
RECENT = 40             # newest records returned
SAME = 1.0              # seconds within which one datagram on another link is the same datagram
COMMON = ["frame.time_epoch", "frame.number"]

_cache: dict[tuple, tuple] = {}
_lock = threading.Lock()


def protos() -> list[str]:
    return list(decoders.streams())


def _vals(v: str, agg: str) -> list[str]:
    return [x for x in v.split(agg) if x != ""] if v else []


def rows_of(text: str, proto: str) -> list[dict]:
    s = decoders.streams()[proto]
    names = COMMON + s.fields
    out = []
    for line in text.split("\n"):     # not splitlines(): it also breaks at \x1e, the aggregator
        vals = line.rstrip("\r").split("\x1f")
        if len(vals) == len(names):
            out.append({k: _vals(v, s.aggregator) for k, v in zip(names, vals)})
    return out


def _tshark(path: Path, proto: str) -> list[dict]:
    st = path.stat()
    key = (str(path), proto)
    with _lock:
        hit = _cache.get(key)
        if hit and hit[0] == (st.st_mtime, st.st_size):
            return hit[1]
    s = decoders.streams()[proto]
    argv = ["tshark", "-r", str(path), "-n", "-Y", s.filter, "-T", "fields", "-E", "separator=\x1f", "-E", "occurrence=a",
            "-E", f"aggregator={s.aggregator}"]
    for d in s.decode_as:
        argv += ["-d", d]
    for f in COMMON + s.fields:
        argv += ["-e", f]
    try:
        rows = rows_of(subprocess.run(argv, capture_output=True, text=True, timeout=60).stdout, proto)
    except (OSError, subprocess.TimeoutExpired):
        rows = []
    with _lock:
        _cache[key] = ((st.st_mtime, st.st_size), rows)
    return rows


def build(proto: str, per_link: dict[str, list[dict]], now: float, window: float = WINDOW, names: dict | None = None) -> dict:
    """The stream's counters, chart and newest records from each link's tshark rows ({link id: [row]})."""
    s = decoders.streams()[proto]
    names = names or {}
    raw = []
    for link, rows in per_link.items():
        for r in rows:
            try:
                t = float(r["frame.time_epoch"][0])
            except (KeyError, IndexError, ValueError):
                continue
            if t < now - window:
                continue
            for i, rec in enumerate(s.record(r)):
                raw.append((t, link, i, rec))
    raw.sort(key=lambda x: x[0])
    recs, first = [], {}
    for t, link, i, rec in raw:
        k = (i, *(str(rec.get(f)) for f in ("sender", "sequence", "msg", "records", "severity", "size")))
        prev = first.get(k)
        if prev is not None and t - prev["t"] <= SAME:
            if link not in prev["seen_on"]:
                prev["seen_on"].append(link)
            continue
        rec = {**rec, "t": round(t, 6), "link": link, "seen_on": [link], "node": names.get(rec.get("sender"))}
        first[k] = rec
        recs.append(rec)
    start = now - window
    n = max(1, int(window // BUCKET))
    lines: dict[str, list[int]] = {}
    key = s.series
    for r in recs:
        b = min(n - 1, max(0, int((r["t"] - start) // BUCKET)))
        who = str(names.get(r.get(key)) or r.get(key))
        lines.setdefault(who, [0] * n)[b] += r.get("records", 1) if proto != "syslog" else 1
    senders = {}
    for r in recs:
        x = senders.setdefault(r["sender"], {"sender": r["sender"], "node": names.get(r["sender"]), "count": 0, "last": 0})
        x["count"] += 1
        x["last"] = r["t"]
    span = min(window, max(1.0, now - recs[0]["t"])) if recs else window
    return {"proto": proto, "name": s.name, "how": s.how, "columns": [list(c) for c in s.columns], "tiles": s.tiles(recs, span),
            "series": {"bucket": BUCKET, "start": start, "lines": lines},
            "senders": sorted(senders.values(), key=lambda x: -x["count"]),
            "recent": list(reversed(recs[-RECENT:])), "total": len(recs)}


def streams(lab, proto: str, window: int = WINDOW) -> dict:
    """GET /api/labs/<id>/streams?proto=…: a bulk stream's counters and chart from the last `window` seconds."""
    from . import core, history
    if proto not in decoders.streams():
        return {"enabled": False, "protos": protos(), "error": f"no stream {proto!r} (one of {', '.join(protos())})"}
    now = time.time()
    per_link = {}
    for link in lab.links:
        d = history._dir(lab) / history._safe(link)
        per_link[link.id] = [r for p in (sorted(d.glob("bulk.pcap*")) if d.is_dir() else []) for r in _tshark(p, proto)]
    try:
        names = {ip: v["node"] for ip, v in core.address_map(lab).items()}
    except core.LabError:
        names = {}
    return {"now": now, "window": window, "enabled": True, "protos": protos(),
            "names": {p: s.name for p, s in decoders.streams().items()}, **build(proto, per_link, now, window, names)}

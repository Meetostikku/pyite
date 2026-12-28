"""A protocol's exchanges as a ladder, from the flow-history
recorder's control-plane rings (history.CP_FILTER). Each protocol's rules (its fields, how its rows become
messages, how they group, the words for each) are in its descriptor (labctl/pyite/decoders/<proto>.py);
this module is the machinery they share.

Labs ask for it with `views: [timeline: arp]` or `timeline: [dhcp, dns]`; `timeline: tcp` stays the TCP
ladder (conversations.py). GET /api/labs/<id>/exchanges?proto=arp returns the exchanges of the last
5 minutes, each with its lanes (the nodes taking part), its messages in order and plain words for each.

The same packet is recorded on every link it crosses: each message is kept once, at its first sighting
(the link nearest its source), with the list of links it was seen on. Packets get their node by MAC for
ARP and DHCP (so a duplicate IP address shows as two nodes) and by IP address otherwise.

Pure functions (rows_of, build) are tested without a lab: labctl/tests/test_exchanges.py.
"""
from __future__ import annotations

import subprocess
import threading
import time
from pathlib import Path

from . import decoders
from .decoders._ladder import MAX_MESSAGES, Names, _1, _Msg, _X  # noqa: F401 - the ladders' shared pieces

WINDOW = 300             # seconds, as history.WINDOW
MAX_EXCHANGES = 60       # newest returned
SAME = 1.0               # seconds within which one packet on another link is the same packet

COMMON = ["frame.time_epoch", "frame.number", "eth.src", "eth.dst", "ip.src", "ip.dst", "ip.ttl",
          "ipv6.src", "ipv6.dst", "ipv6.hlim", "udp.srcport", "udp.dstport"]

# Each protocol's ladder lives in its descriptor (labctl/pyite/decoders/<proto>.py, `ladder=`). These views
# of them keep the names the rest of the platform and the tests use.
LADDERS = decoders.ladders()
PROTOS = tuple(LADDERS)
GAP = {p: l.gap for p, l in LADDERS.items()}
FIELDS = {p: l.fields for p, l in LADDERS.items()}
FILTER = {p: l.filter for p, l in LADDERS.items()}
PARSE = {p: l.parse for p, l in LADDERS.items()}


def __getattr__(name: str):
    """exchanges._dns and the like: a protocol's row parser, by its old name."""
    if name.startswith("_") and name[1:] in PARSE:
        return PARSE[name[1:]]
    raise AttributeError(name)


_cache: dict[tuple, list] = {}
_names: dict[str, tuple] = {}
_lock = threading.Lock()


# ------------------------------------------------------------------ reading the rings
def _vals(v: str, agg: str = ",") -> list[str]:
    return [x for x in v.split(agg) if x != ""] if v else []


def rows_of(text: str, proto: str) -> list[dict]:
    """tshark -T fields output (separator \\x1f, every occurrence comma-separated) as dicts of lists."""
    names = COMMON + FIELDS[proto]
    agg = LADDERS[proto].aggregator
    out = []
    for line in text.split("\n"):     # not splitlines(): it also breaks at \x1e, the aggregator
        vals = line.rstrip("\r").split("\x1f")
        if len(vals) == len(names):
            out.append({k: _vals(v, agg) for k, v in zip(names, vals)})
    return out


def _tshark(path: Path, proto: str) -> list[dict]:
    st = path.stat()
    key = (str(path), proto)
    with _lock:
        hit = _cache.get(key)
        if hit and hit[0] == (st.st_mtime, st.st_size):
            return hit[1]
    argv = ["tshark", "-r", str(path), "-n", "-Y", FILTER[proto], "-T", "fields", "-E", "separator=\x1f", "-E", "occurrence=a"]
    if LADDERS[proto].aggregator != ",":
        argv += ["-E", f"aggregator={LADDERS[proto].aggregator}"]
    for f in COMMON + FIELDS[proto]:
        argv += ["-e", f]
    try:
        r = subprocess.run(argv, capture_output=True, text=True, timeout=60)
        rows = rows_of(r.stdout, proto)
    except (OSError, subprocess.TimeoutExpired):
        rows = []
    with _lock:
        _cache[key] = ((st.st_mtime, st.st_size), rows)
    return rows


# ------------------------------------------------------------------ messages
def messages(proto: str, per_link: dict[str, list[dict]]) -> list[_Msg]:
    """Each packet once, at its first sighting, with every link it was seen on, oldest first."""
    raw = []
    for link, rows in per_link.items():
        for r in rows:
            try:
                t = float(_1(r, "frame.time_epoch"))
            except (TypeError, ValueError):
                continue
            for m in PARSE[proto](r):
                raw.append((t, link, r.get("_pk"), m))
    raw.sort(key=lambda x: x[0])
    out, first = [], {}
    for t, link, pk, m in raw:
        prev = first.get(m["dkey"])
        if prev and t - prev.t <= SAME:
            if link not in prev.seen:
                prev.seen.append(link)
            prev.last = t
            continue
        msg = _Msg(t=t, last=t, link=link, pk=pk, proto=proto, src=None, dst=None, **m)
        msg.seen.append(link)
        first[m["dkey"]] = msg
        out.append(msg)
    return out


def build(proto: str, per_link: dict[str, list[dict]], names: Names | None = None) -> list[dict]:
    """The exchanges of one protocol, oldest first, from each link's tshark rows ({link id: [row]})."""
    names = names or Names()
    lad = LADDERS[proto]
    xs = lad.group(messages(proto, per_link), names)
    out = []
    for x in xs:
        if not x.msgs:
            continue
        t0 = x.msgs[0].t
        states = {}
        for i, lane, s in x.states:
            states.setdefault(i, []).append({"lane": lane, "state": s})
        msgs = []
        for i, m in enumerate(x.msgs):
            msgs.append({"t": round((m.t - t0) * 1000, 3), "at": m.t, "src": m.src, "dst": m.dst, "label": m.label, "kind": m.kind,
                         "fields": [[k, str(v)] for k, v in m.fields if v not in (None, "")], "what": lad.words(x, m, names),
                         "seen_on": m.seen, "link": m.link, "pk": m.pk, "states": states.get(i, []),
                         "bcast": bool(m.data.get("bcast"))})
        out.append({"id": f"{proto}:{'|'.join(map(str, x.key if isinstance(x.key, tuple) else (x.key,)))}@{t0:.6f}",
                    "proto": proto, "kind": getattr(x, "kind", proto), "title": lad.title(x), "start": t0, "end": x.end,
                    "duration_ms": round((x.end - t0) * 1000, 3),
                    "lanes": [{"id": n, "sub": x.sub.get(n)} for n in x.lanes], "messages": msgs,
                    "total": x.total, "pills": lad.pills(x)})
    out.sort(key=lambda e: e["start"])
    return out


# ------------------------------------------------------------------ a running lab
def protos_of(lab) -> list[str]:
    """The protocols a lab's `views:` asks a ladder for (`timeline: arp` or `timeline: [arp, dhcp]`)."""
    out = []
    for v in lab.data.get("views") or []:
        if isinstance(v, dict) and "timeline" in v:
            w = v["timeline"]
            for p in (w if isinstance(w, list) else [w]):
                if p in PROTOS and p not in out:
                    out.append(p)
    return out


def _names_of(lab) -> Names:
    from . import core, flows
    t, n = _names.get(lab.id, (0.0, None))
    if n is None or time.time() - t > 30:
        try:
            ips = {ip: v["node"] for ip, v in core.address_map(lab).items()}
        except core.LabError:
            ips = {}
        macs = {}
        try:
            for (node, _i), ms in flows.endpoint_macs(lab).items():
                for m in ms:
                    macs.setdefault(m, node)
        except core.LabError:
            pass
        n = Names(ips, macs, {k: s.get("kind") for k, s in lab.nodes.items()})
        _names[lab.id] = (time.time(), n)
    return n


def _ladder_names(protos) -> dict:
    """The viewer's tab name and traffic hint for each ladder the lab has, from the descriptors."""
    return {p: {"name": LADDERS[p].name, "how": LADDERS[p].how} for p in protos if p in LADDERS}


def exchanges(lab, proto: str, window: int = WINDOW) -> dict:
    """GET /api/labs/<id>/exchanges?proto=…: the protocol's exchanges from the last `window` seconds."""
    from . import history
    protos = protos_of(lab)
    if proto not in protos:
        return {"enabled": False, "protos": protos, "exchanges": [], "ladders": _ladder_names(protos)}
    now = time.time()
    per_link = {}
    for link in lab.links:
        d = history._dir(lab) / history._safe(link)
        rows = []
        for path in sorted(d.glob("cp.pcap*")) if d.is_dir() else []:
            for r in _tshark(path, proto):
                try:
                    if float(_1(r, "frame.time_epoch")) < now - window:
                        continue
                except (TypeError, ValueError):
                    continue
                rows.append({**r, "_pk": f"{history._safe(link)}/{path.name}#{_1(r, 'frame.number')}"})
        per_link[link.id] = rows
    xs = build(proto, per_link, _names_of(lab))
    return {"now": now, "window": window, "enabled": True, "proto": proto, "protos": protos,
            "exchanges": xs[-MAX_EXCHANGES:], "truncated": len(xs) > MAX_EXCHANGES,
            "ladders": _ladder_names(protos)}

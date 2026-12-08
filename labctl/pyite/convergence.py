"""Convergence runs for the viewer's Runs tab (docs/VISUALIZATION_PLAN.md §6b D-06/07 and C8; user, 2026-12-06).

A lab declares one in `views: - runs:` with `workload: convergence` (levers.py has the levers):

    runs:
      workload: convergence
      protocol: ospf                       # ospf or isis: which floods and logs to read
      probe: {node: h1, dst: 192.168.2.10} # the Faults probe: 100 pings a second, source h1
      seconds: 50                          # the longest a run waits for traffic to come back after the fault
      settle: 6                            # seconds to wait after the levers changed, before the fault
      levers: [ {kind: fault, ...}, {id: bfd, ...}, ... ]

A run: the levers are applied (measure.py does that), the network is checked to be settled (the
adjacency on the faulted link is up, its BFD sessions too, the probe gets answers), then the probe starts,
the fault goes in a second later and stays until traffic is back (plus TAIL seconds, to see the rest of the
flooding) or `seconds` have passed; then the fault is repaired.

What a run measures, and where each number comes from:

- downtime and probes lost: the probe (faults.measure: the longest run of probes with no answer);
- detection: the first BFD packet with State Down that a router sent (the recorder's control-plane ring),
  and FRR's own log line for the adjacency going down (`log-adjacency-changes`; the run turns on a log file
  with microsecond timestamps for its length and turns it off again);
- floods: the recorder's captures of LS Updates (OSPF) and LSPs (IS-IS) on every link, decoded with tshark:
  the first LSA or LSP instance (type, ID, advertising router, sequence number) that appeared after the
  fault, and when each router first received a copy of it (the link's far end, from the sender's MAC);
- SPF: FRR's own counters (`show ip ospf json`, `show isis summary json`): how many SPF runs during the run
  and when the last one ran;
- route changes: `ip -ts monitor route` in each FRR router's namespace: the first change to the route
  toward the probe's destination or back toward its source;
- traffic back: the probe again.

SR Linux keeps its routes and logs out of reach of these readers, so its routers show detection (its BFD
packets) and flood receipts only. Anything not measured is left out of the strip, never estimated.
"""
from __future__ import annotations

import ipaddress
import json
import re
import subprocess
import threading
import time
from datetime import datetime, timedelta, timezone

from . import levers

PRE = 1.0             # seconds probed before the fault
TAIL = 2.0            # seconds kept after traffic is back: the rest of the flooding, SPF, routes
READY_WAIT = 90       # the longest a run waits for the network to settle before the fault
LOG = "/tmp/pyite-convergence.log"
PROTOCOLS = ("ospf", "isis")
PROBE_PID = "/tmp/pyite-convergence-probe.pid"
OSPF_LSA = {"1": "Router-LSA", "2": "Network-LSA", "3": "Summary-LSA", "4": "ASBR-Summary-LSA", "5": "External-LSA",
            "7": "NSSA-LSA", "9": "Opaque-LSA", "10": "Opaque-LSA", "11": "Opaque-LSA"}
TSHARK_FIELDS = ["frame.time_epoch", "eth.src", "ip.src", "bfd.sta", "bfd.diag", "ospf.msg", "ospf.lsa", "ospf.lsa.id",
                 "ospf.advrouter", "ospf.lsa.seqnum", "isis.lsp.lsp_id", "isis.lsp.sequence_number"]


# ---------------------------------------------------------------- the declaration (labctl validate)
def validate(lab, s: dict) -> list[str]:
    errs = []
    if s.get("protocol") not in PROTOCOLS:
        errs.append(f"views: runs protocol must be one of {', '.join(PROTOCOLS)} for a convergence run")
    pr = s.get("probe")
    ok = isinstance(pr, dict) and pr.get("node") in lab.nodes
    try:
        ipaddress.ip_address(str((pr or {}).get("dst")))
    except ValueError:
        ok = False
    if not ok:
        errs.append("views: runs probe needs node (in the topology) and dst (an address)")
    secs = s.get("seconds", 45)
    if not isinstance(secs, int) or isinstance(secs, bool) or not 5 <= secs <= 90:
        errs.append("views: runs seconds must be a whole number from 5 to 90 for a convergence run")
    st = s.get("settle", 5)
    if not isinstance(st, int) or isinstance(st, bool) or not 0 <= st <= 60:
        errs.append("views: runs settle must be a whole number of seconds from 0 to 60")
    if not any(l.get("kind") == "fault" for l in s["levers"]):
        errs.append("views: runs a convergence run needs a lever of kind fault")
    if s["classes"]:
        errs.append("views: runs a convergence run has no classes")
    return errs


# ---------------------------------------------------------------- readers (pure, tested on their own)
FRR_TIME = re.compile(r"^(\d{4})/(\d\d)/(\d\d) (\d\d):(\d\d):(\d\d)(?:\.(\d{1,6}))?\s+(\w+): (?:\[[\w-]+\] )?(.*)$")
OSPF_ADJ = re.compile(r"AdjChg: Nbr (\S+?),? (?:NbrIP (\S+) )?\(\S+\) on (\S+?)(?::\S+)?: (\S+) -> (\S+) \((\w+)\)")
ISIS_ADJ = re.compile(r"%ADJCHANGE: Adjacency to (\S+) \((\S+)\) for (\S+) changed from (\w+) to (\w+)(?:, (.*))?")


def _offset(tz: str) -> int:
    """'+0100' -> 3600 seconds east of UTC."""
    m = re.fullmatch(r"([+-])(\d\d)(\d\d)", (tz or "").strip())
    if not m:
        return 0
    s = int(m.group(2)) * 3600 + int(m.group(3)) * 60
    return s if m.group(1) == "+" else -s


def parse_frr_log(text: str, tz: str = "+0000") -> list[dict]:
    """Adjacency changes in an FRR log file (`log timestamp precision 6`), as epoch times."""
    out = []
    off = _offset(tz)
    for line in (text or "").splitlines():
        m = FRR_TIME.match(line.strip())
        if not m:
            continue
        y, mo, d, h, mi, se, us, daemon, msg = m.groups()
        t = datetime(int(y), int(mo), int(d), int(h), int(mi), int(se), tzinfo=timezone.utc).timestamp()
        t += int((us or "0").ljust(6, "0")) / 1e6 - off
        a = OSPF_ADJ.search(msg)
        if a:
            nbr, nbr_ip, ifc, old, new, why = a.groups()
            out.append({"t": t, "proto": "ospf", "neighbor": nbr, "neighbor_ip": nbr_ip, "iface": ifc,
                        "old": old, "new": new, "reason": why, "down": new in ("Deleted", "Down", "Init")})
            continue
        a = ISIS_ADJ.search(msg)
        if a:
            nbr, ifc, level, old, new, why = a.groups()
            out.append({"t": t, "proto": "isis", "neighbor": nbr, "iface": ifc, "level": level,
                        "old": old, "new": new, "reason": (why or "").strip(), "down": new.lower() == "down"})
    return out


MON = re.compile(r"^\[(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?)\]\s+(Deleted\s+)?(.*)$")


def parse_monitor(text: str) -> list[dict]:
    """`ip -ts monitor route` (run with TZ=UTC): each route change, its time, prefix, next hop and device."""
    out = []
    for line in (text or "").splitlines():
        m = MON.match(line.strip())
        if not m:
            continue
        ts, deleted, rest = m.groups()
        w = rest.split()
        if not w or w[0] in ("id", "nexthop") or w[0] in ("local", "broadcast", "multicast", "unreachable"):
            continue
        try:
            net = ipaddress.ip_network(w[0] if w[0] != "default" else "0.0.0.0/0", strict=False)
        except ValueError:
            continue
        t = datetime.fromisoformat(ts).replace(tzinfo=timezone.utc).timestamp()
        via = w[w.index("via") + 1] if "via" in w and w.index("via") + 1 < len(w) else None
        dev = w[w.index("dev") + 1] if "dev" in w and w.index("dev") + 1 < len(w) else None
        out.append({"t": t, "prefix": str(net), "via": via, "dev": dev, "deleted": bool(deleted)})
    return out


def parse_tshark(text: str) -> list[dict]:
    """Rows of TSHARK_FIELDS (separator \\x1f, occurrences joined by ,): BFD packets and LSAs/LSPs."""
    rows = []
    for line in (text or "").splitlines():
        v = line.split("\x1f")
        if len(v) != len(TSHARK_FIELDS):
            continue
        f = dict(zip(TSHARK_FIELDS, v))
        try:
            t = float(f["frame.time_epoch"])
        except ValueError:
            continue
        row = {"t": t, "mac": f["eth.src"].split(",")[0].lower(), "ip": f["ip.src"].split(",")[0]}
        if f["bfd.sta"]:
            row["bfd"] = int(f["bfd.sta"].split(",")[0], 0)
            row["diag"] = int(f["bfd.diag"].split(",")[0] or "0", 0)
        lsas = []
        if "4" in f["ospf.msg"].split(","):
            ty, ids, adv, seq = (f[k].split(",") for k in ("ospf.lsa", "ospf.lsa.id", "ospf.advrouter", "ospf.lsa.seqnum"))
            for i in range(min(len(ids), len(adv), len(seq))):
                lsas.append({"key": f"{ty[i] if i < len(ty) else '?'}/{ids[i]}/{adv[i]}", "seq": int(seq[i], 16) if seq[i] else 0,
                             "type": ty[i] if i < len(ty) else "", "id": ids[i], "adv": adv[i]})
        if f["isis.lsp.lsp_id"]:
            for lid, seq in zip(f["isis.lsp.lsp_id"].split(","), f["isis.lsp.sequence_number"].split(",")):
                lsas.append({"key": f"lsp/{lid}", "seq": int(seq, 16) if seq else 0, "id": lid})
        if lsas:
            row["lsas"] = lsas
        if "bfd" in row or lsas:
            rows.append(row)
    return rows


def sender(link: dict, mac: str, macs: dict) -> str | None:
    """Which end of the link sent a frame with this source MAC (None: neither end's)."""
    if mac in macs.get((link["a"], link["a_if"]), ()):
        return "a"
    if mac in macs.get((link["b"], link["b_if"]), ()):
        return "b"
    return None


def floods(captured: dict, links: dict, macs: dict, t_fault: float, routers: list[str], hung=()) -> list[dict]:
    """The LSAs (or LSPs) that appeared after the fault, oldest first: each one's originator (the sender of
    its first copy), when, and when each other router first received a copy of that instance or a newer
    one. `captured` is {link id: rows}; routers that are frozen receive nothing."""
    before: dict[str, int] = {}
    sightings: list[tuple] = []
    for lid, rows in captured.items():
        ln = links[lid]
        for r in rows:
            for x in r.get("lsas") or []:
                if r["t"] < t_fault:
                    before[x["key"]] = max(before.get(x["key"], 0), x["seq"])
                    continue
                end = sender(ln, r["mac"], macs)
                if end is None:
                    continue
                frm, to = (ln["a"], ln["b"]) if end == "a" else (ln["b"], ln["a"])
                sightings.append((r["t"], x, frm, to))
    sightings.sort(key=lambda s: s[0])
    out, by = [], {}
    for t, x, frm, to in sightings:
        if x["seq"] <= before.get(x["key"], 0):
            continue                      # an older instance, flooded again
        ident = (x["key"], x["seq"])
        if ident not in by:               # a new instance: its first copy's sender is where it began
            by[ident] = {"key": x["key"], "seq": x["seq"], "type": x.get("type"), "id": x["id"], "adv": x.get("adv"),
                         "origin": frm, "t": t, "receipts": {frm: t}}
            out.append(by[ident])
        if to in routers and to not in hung:
            for f in out:                 # a copy of this instance, or a newer one, counts for each older one
                if f["key"] == x["key"] and f["seq"] <= x["seq"] and to not in f["receipts"]:
                    f["receipts"][to] = t
    for f in out:
        f["missing"] = [n for n in routers if n not in f["receipts"] and n not in hung]
    return out


def bfd_downs(captured: dict, links: dict, macs: dict, t_fault: float) -> list[dict]:
    """The first BFD packet with State Down (or AdminDown) each router sent after the fault."""
    seen = {}
    for lid, rows in captured.items():
        ln = links[lid]
        for r in rows:
            if "bfd" not in r or r["t"] < t_fault or r["bfd"] not in (0, 1):
                continue
            end = sender(ln, r["mac"], macs)
            if end is None:
                continue
            node = ln[end]
            if node not in seen or r["t"] < seen[node]["t"]:
                seen[node] = {"t": r["t"], "node": node, "link": lid, "diag": r.get("diag", 0)}
    return sorted(seen.values(), key=lambda e: e["t"])


def bfd_running(captured: dict, link_id: str | None, t_fault: float) -> bool:
    """Whether BFD was up on the faulted link before the fault (its packets said Up)."""
    return any("bfd" in r and r["bfd"] == 3 and r["t"] < t_fault for r in captured.get(link_id or "", []))


BFD_DIAG = {1: "control detection time expired", 2: "echo failed", 3: "the neighbour signalled down", 4: "forwarding plane reset",
            5: "path down", 7: "administratively down"}


def build(lab_links: dict, fault: dict, t_fault: float, t_restore: float, probe: dict, logs: dict, captured: dict, macs: dict,
          monitors: dict, spf: dict, timers: dict, routers: list[str], probe_src: str | None, probe_dst: str, protocol: str) -> dict:
    """Everything a run shows: tiles, the detection, the event strip and its sources. Times in the strip are
    milliseconds after the fault. Pure (all the reading is done by the caller)."""
    ms = lambda t: round((t - t_fault) * 1000, 1)
    events = [{"t_ms": 0.0, "kind": "fault", "text": fault.get("label", "the fault"),
               "src": "the run's own clock: when the fault went in"}]
    flink = fault.get("link_id")
    hung = [fault["node"]] if fault.get("fault") == "hang" else []
    bfd_on = bfd_running(captured, flink, t_fault)
    ad = []
    for node, evs in logs.items():
        for e in evs:
            if e["t"] >= t_fault - 0.05 and e["down"] and e["t"] <= t_restore:
                ad.append({**e, "node": node})
    ad.sort(key=lambda e: e["t"])
    first_ad: dict[str, dict] = {}
    for e in ad:
        first_ad.setdefault(e["node"], e)
    downs = bfd_downs(captured, lab_links, macs, t_fault)
    downs = [d for d in downs if d["t"] <= t_restore]
    # detection: who noticed first, and how
    det = None
    for d in downs:
        events.append({"t_ms": ms(d["t"]), "kind": "bfd", "node": d["node"],
                       "text": f"BFD down on {d['node']}" + (f" ({BFD_DIAG[d['diag']]})" if d["diag"] in BFD_DIAG else ""),
                       "src": f"recorder: {d['node']}'s first BFD packet with State Down, on {d['link']}"})
    proto = "OSPF" if protocol == "ospf" else "IS-IS"
    for node, e in first_ad.items():
        dead = (timers.get(node) or {}).get("dead_s")
        how = _how(e, fault, bfd_on, e["t"] - t_fault, dead)
        e["how"] = how
        nbr = e.get("neighbor")
        said = {"bfd": "BFD told it", "timer": "dead interval" if protocol == "ospf" else "hold time",
                "carrier": "interface down"}.get(how, e.get("reason") or "")
        events.append({"t_ms": ms(e["t"]), "kind": "adj", "node": node, "how": how,
                       "text": f"{proto} neighbor {nbr} down on {node} ({said})",
                       "src": f"{node}'s FRR log (log-adjacency-changes): {e.get('old')} -> {e.get('new')} ({e.get('reason')})"})
    cands = [(d["t"], "bfd", d["node"]) for d in downs] + [(e["t"], e["how"], e["node"]) for e in first_ad.values()]
    # floods
    fl = floods(captured, lab_links, macs, t_fault, routers, hung)
    fl = [f for f in fl if f["t"] <= t_restore]
    flood_out, shown = [], {}
    for f in fl:                           # the first new instance of each LSA; later ones only as "again"
        if f["key"] in shown:
            shown[f["key"]].setdefault("again", []).append(hex(f["seq"]))
            continue
        if len(shown) >= 4:
            continue
        shown[f["key"]] = f
    for f in shown.values():
        label = (f"{f['origin']}'s {OSPF_LSA.get(str(f.get('type')), 'LSA')}" if protocol == "ospf" else f"{f['origin']}'s LSP {f['id']}")
        rec = sorted(((n, t) for n, t in f["receipts"].items() if n != f["origin"]), key=lambda x: x[1])
        flood_out.append({"label": label, "seq": hex(f["seq"]), "origin": f["origin"], "t_ms": ms(f["t"]),
                          "receipts": [{"node": n, "t_ms": ms(t)} for n, t in rec], "missing": f["missing"],
                          **({"again": f["again"]} if f.get("again") else {})})
        again = f" (then again: {', '.join(f['again'])})" if f.get("again") else ""
        events.append({"t_ms": ms(f["t"]), "kind": "flood", "node": f["origin"],
                       "text": f"{f['origin']} floods {label.split(' ', 1)[1] if protocol == 'ospf' else 'its LSP'} seq {hex(f['seq'])}{again}",
                       "src": "recorder: the first copy of this LSA/LSP instance on any link (decoded sequence number)"})
        for n, t in rec:
            events.append({"t_ms": ms(t), "kind": "receipt", "node": n, "of": f["origin"],
                           "text": f"{n} has it", "src": f"recorder: the first {'LS Update' if protocol == 'ospf' else 'LSP'} carrying it whose destination was {n}"})
    # a router at the failure that sent a new LSA had noticed by then, whether or not it logs (SR Linux)
    if flink in lab_links:
        ends = {lab_links[flink]["a"], lab_links[flink]["b"]}
    else:
        ends = {x[e] for x in lab_links.values() for e in ("a", "b") if fault.get("node") in (x["a"], x["b"])} - set(hung)
    dead = next((x.get("dead_s") for x in timers.values() if x.get("dead_s")), None)
    for f in fl:
        o = f["origin"]
        if o in ends and o not in first_ad and o not in {d["node"] for d in downs}:
            how = _how({}, fault, bfd_on, f["t"] - t_fault, dead)
            cands.append((f["t"], how, o, "lsa"))
    if cands:
        c = min(cands)
        det = {"t_ms": ms(c[0]), "by": c[1], "node": c[2], **({"seen": "lsa"} if len(c) > 3 else {})}
    flooded = None
    if flood_out:
        f0 = flood_out[0]
        if not f0["missing"] and f0["receipts"]:
            flooded = {"ms": round(f0["receipts"][-1]["t_ms"] - f0["t_ms"], 1), "of": f0["label"], "all": True}
        elif f0["receipts"]:
            flooded = {"ms": round(f0["receipts"][-1]["t_ms"] - f0["t_ms"], 1), "of": f0["label"], "all": False,
                       "missing": f0["missing"]}
    # SPF (FRR's own counters)
    for node, sp in spf.items():
        if sp.get("runs") and sp.get("last_t") and t_fault <= sp["last_t"] <= t_restore + 0.5:
            events.append({"t_ms": ms(sp["last_t"]), "kind": "spf", "node": node,
                           "text": f"SPF on {node}" + (f" (the last of {sp['runs']})" if sp["runs"] > 1 else ""),
                           "src": f"{node}: show {'ip ospf' if protocol == 'ospf' else 'isis summary'} json (SPF runs and when the last one ran)"})
    # route changes toward the probe's destination, or back toward its source
    want = [ipaddress.ip_address(a) for a in (probe_dst, probe_src) if a]
    for node, lines in monitors.items():
        for r in lines:
            if not t_fault <= r["t"] <= t_restore:
                continue
            net = ipaddress.ip_network(r["prefix"])
            hit = [a for a in want if a.version == net.version and a in net and net.prefixlen > 0]
            if hit:
                dirn = "destination" if str(hit[0]) == probe_dst else "source"
                events.append({"t_ms": ms(r["t"]), "kind": "route", "node": node,
                               "text": f"{node}: route {r['prefix']} " + ("removed" if r["deleted"] else f"via {r['via'] or r['dev']}"),
                               "src": f"ip monitor route on {node} (the route toward the probe's {dirn} address)"})
                break
    back = probe.get("back_at")
    if back and back <= t_restore + 0.5:
        events.append({"t_ms": ms(back), "kind": "back", "text": "traffic back",
                       "src": "the probe: the first answer after the longest run of unanswered probes"})
    events.append({"t_ms": ms(t_restore), "kind": "restore", "text": "fault repaired", "src": "the run's own clock"})
    events.sort(key=lambda e: (e["t_ms"], e["kind"] != "fault"))
    tiles = {"downtime_s": probe.get("down_s"), "lost": probe.get("lost"), "sent": probe.get("sent"),
             "back": bool(back) or probe.get("down_s") == 0, "detected_ms": det["t_ms"] if det else None,
             "flooded_ms": flooded["ms"] if flooded else None}
    return {"events": events, "detection": det, "floods": flood_out, "flooded": flooded, "tiles": tiles,
            "bfd_on_link": bfd_on, "fault_ms": ms(t_restore)}


def downtime(m: dict):
    """How long the probe got no answers, from the answers' own times: the last one before the gap to the
    first one after it. faults.measure counts lost probes times 10 ms, which comes out short whenever ping
    cannot keep up 100 a second (in the lab about 92 a second: 29.3 s for a 32 s outage)."""
    if m.get("back_at") and m.get("stopped_at"):
        return round(m["back_at"] - m["stopped_at"], 3)
    return m.get("down_s")


def _how(e: dict, fault: dict, bfd_on: bool, after: float, dead: float | None) -> str:
    """How a router noticed: the interface went down, BFD told it, or the dead interval / hold time ran out."""
    r = (e.get("reason") or "").lower()
    if fault.get("fault") == "cut" or "interfacedown" in r or "interface down" in r or "killnbr" in r:
        return "carrier"
    if "bfd" in r:
        return "bfd"
    if bfd_on and (dead is None or after < 0.8 * dead):
        return "bfd"
    return "timer"


# ---------------------------------------------------------------- reading the lab (around a run)
def _frr(lab) -> list[str]:
    return [n for n, sp in lab.nodes.items() if sp.get("kind") == "frr"]


def _json(lab, node, cmd):
    from . import core
    r = core.run(lab, node, cmd, timeout=20)
    try:
        return json.loads(r.stdout or "null")
    except ValueError:
        return None


def spf_state(lab, node: str, protocol: str) -> dict:
    """SPF runs so far and how long ago the last one ran, from FRR's own counters."""
    now = time.time()
    if protocol == "ospf":
        j = _json(lab, node, "show ip ospf json") or {}
        runs = sum(int(a.get("spfExecutedCounter") or 0) for a in (j.get("areas") or {}).values())
        ago = j.get("spfLastExecutedMsecs")
        return {"runs": runs, "last_t": now - ago / 1000 if isinstance(ago, (int, float)) else None,
                "delay_ms": j.get("spfScheduleDelayMsecs"), "hold_min_ms": j.get("holdtimeMinMsecs"),
                "hold_max_ms": j.get("holdtimeMaxMsecs"), "lsa_min_ms": j.get("lsaMinIntervalMsecs")}
    j = _json(lab, node, "show isis summary json") or {}
    return {"runs": isis_spf_runs(j), "last_t": None}   # FRR gives the last run's time in whole seconds: not drawn


def isis_spf_runs(j: dict) -> int:
    """SPF runs so far, from `show isis summary json` (FRR 10: vrfs > areas > levels > last-run-count)."""
    return sum(int(lv.get("last-run-count") or 0) for v in (j.get("vrfs") or [j]) for a in v.get("areas") or []
               for lv in a.get("levels") or [] if isinstance(lv, dict))


def dead_interval(lab, node: str, ifc: str, protocol: str) -> float | None:
    if protocol == "ospf":
        j = _json(lab, node, f"show ip ospf interface {ifc} json") or {}
        return ((j.get("interfaces") or {}).get(ifc) or {}).get("timerDeadSecs")
    return None


def _ready(lab, fault: dict, protocol: str) -> str | None:
    """None if the faulted link's adjacency (and its BFD sessions) are up on its FRR end(s), else what isn't."""
    from . import core
    if fault["fault"] == "hang":
        node = fault["node"]
        return None if node not in _paused(lab) else f"{node} is still frozen"
    l = core.find_link(lab, fault["link"])
    for node, ifc in ((l.a, l.a_if), (l.b, l.b_if)):
        if lab.nodes[node].get("kind") != "frr":
            continue
        if protocol == "ospf":
            j = _json(lab, node, "show ip ospf neighbor json") or {}
            ok = any(str(n.get("ifaceName", "")).split(":")[0] == ifc and str(n.get("nbrState", "")).startswith("Full")
                     for lst in (j.get("neighbors") or {}).values() for n in lst)
        else:
            r = core.run(lab, node, "show isis neighbor", timeout=20)
            ok = any(ifc in ln.split() and " Up " in f" {ln} " for ln in r.stdout.splitlines())
        if not ok:
            return f"the {protocol.upper().replace('ISIS', 'IS-IS')} adjacency on {node}:{ifc} is not up yet"
        peers = _json(lab, node, "show bfd peers json") or []
        if any(p.get("interface") == ifc and p.get("status") != "up" for p in peers if isinstance(p, dict)):
            return f"the BFD session on {node}:{ifc} is not up yet"
    return None


def _paused(lab) -> set:
    from . import faults
    return faults._paused(lab)


def _ping_ok(lab, node: str, dst: str) -> bool:
    from . import core
    r = core.run(lab, node, f"ping -c 3 -i 0.2 -W 1 {dst}", via="sh", timeout=15)
    return r.returncode == 0


def _probe_src(lab, node: str, dst: str) -> str | None:
    from . import core
    m = re.search(r"\bsrc (\S+)", core.run(lab, node, f"ip route get {dst}", via="sh", timeout=10).stdout)
    return m.group(1) if m else None


class Probe:
    """ping -D at 100 a second in the probe's node, read while it runs (faults._run_probe's way). A count,
    not a deadline (-w): with -w, iputils ping exits at the first ICMP error, such as a router's
    "Destination Net Unreachable" while it has no route."""
    def __init__(self, lab, node: str, dst: str, secs: float):
        from . import core, faults
        self.lab, self.node, self.lines = lab, node, []
        argv = ["docker", "exec", lab.container(node), "sh", "-c",
                f"echo $$ > {PROBE_PID}; exec ping -D -n -i {faults.INTERVAL} -W 1 -c {int((secs + 1) / faults.INTERVAL)} {dst}"]
        self.p = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.reader = threading.Thread(target=lambda: self.lines.extend(self.p.stdout), daemon=True)
        self.reader.start()
        self.core = core

    def stop(self):
        self.core.sh(["docker", "exec", self.lab.container(self.node), "sh", "-c", f"kill -INT $(cat {PROBE_PID}) 2>/dev/null"], timeout=10)
        try:
            self.p.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.p.kill()
        self.reader.join(timeout=5)


class Logs:
    """FRR log files with microsecond timestamps on every FRR router, for the run's length only."""
    def __init__(self, lab, nodes):
        from . import core
        self.lab, self.nodes, self.added, self.tz = lab, nodes, {}, {}
        for n in nodes:
            had = [ln for ln in core.run(lab, n, "show running-config", timeout=20).stdout.splitlines() if ln.startswith("log ")]
            self.added[n] = {"file": not any(ln.startswith("log file") for ln in had),
                             "precision": not any(ln.startswith("log timestamp precision") for ln in had)}
            core.run(lab, n, f"rm -f {LOG}", via="sh")   # the daemons create it: a file root made, they cannot open
            lines = ["configure terminal", f"log file {LOG} informational"]
            if self.added[n]["precision"]:
                lines.append("log timestamp precision 6")
            lines.append("end")
            core.run_lines(lab, n, lines)
            self.tz[n] = core.run(lab, n, "date +%z", via="sh").stdout.strip()

    def read(self) -> dict:
        from . import core
        return {n: parse_frr_log(core.run(self.lab, n, f"cat {LOG} 2>/dev/null", via="sh").stdout, self.tz.get(n, "+0000"))
                for n in self.nodes}

    def close(self):
        from . import core
        for n in self.nodes:
            lines = ["configure terminal"]
            if self.added[n]["file"]:
                lines.append("no log file")
            if self.added[n]["precision"]:
                lines.append("no log timestamp precision")
            lines.append("end")
            core.run_lines(self.lab, n, lines)
            core.run(self.lab, n, f"rm -f {LOG}", via="sh")


class Monitors:
    """`ip -ts monitor route` in each FRR router's namespace (the host's ip, TZ=UTC)."""
    def __init__(self, lab, nodes):
        from . import core
        self.procs, self.out = {}, {}
        for n in nodes:
            try:
                pid = core.pid(lab, n)
            except core.LabError:
                continue
            buf = self.out[n] = []
            p = subprocess.Popen(["nsenter", "-t", str(pid), "-n", "ip", "-ts", "monitor", "route"], stdout=subprocess.PIPE,
                                 stderr=subprocess.DEVNULL, text=True, env={"TZ": "UTC", "PATH": "/usr/sbin:/usr/bin:/sbin:/bin"})
            t = threading.Thread(target=lambda p=p, buf=buf: buf.extend(p.stdout), daemon=True)
            t.start()
            self.procs[n] = (p, t)

    def stop(self) -> dict:
        for n, (p, t) in self.procs.items():
            p.terminate()
            try:
                p.wait(timeout=3)
            except subprocess.TimeoutExpired:
                p.kill()
            t.join(timeout=3)
        return {n: parse_monitor("".join(b)) for n, b in self.out.items()}


def captured_rows(lab, t_from: float) -> dict:
    """BFD packets and LS Updates / LSPs on every link since t_from, from the recorder's control-plane ring."""
    from . import history
    out = {}
    flt = f"frame.time_epoch >= {t_from:.3f} && (bfd || ospf.msg == 4 || isis.lsp.lsp_id)"
    for link in lab.links:
        d = history._dir(lab) / history._safe(link)
        rows = []
        for path in sorted(d.glob("cp.pcap*")) if d.is_dir() else []:
            argv = ["tshark", "-r", str(path), "-n", "-Y", flt, "-T", "fields", "-E", "separator=\x1f", "-E", "occurrence=a"]
            for f in TSHARK_FIELDS:
                argv += ["-e", f]
            try:
                rows += parse_tshark(subprocess.run(argv, capture_output=True, text=True, timeout=60).stdout)
            except subprocess.TimeoutExpired:
                pass
        out[link.id] = sorted(rows, key=lambda r: r["t"])
    return out


_macs: dict[str, tuple[float, dict]] = {}


def macs_of(lab) -> dict:
    """Each link end's MAC (flows.endpoint_macs), kept for ten minutes: SR Linux answers slowly."""
    from . import flows
    t, m = _macs.get(lab.id, (0.0, {}))
    if time.time() - t > 600 or not m:
        m = flows.endpoint_macs(lab)
        _macs[lab.id] = (time.time(), m)
    return m


# ---------------------------------------------------------------- one run
def run(lab, s: dict, values: dict, job: dict) -> dict:
    from . import core, faults, history, measure
    protocol = s.get("protocol", "ospf")
    pr = s["probe"]
    dst = str(ipaddress.ip_address(str(pr["dst"])))
    fault = levers.fault_of(s, values)
    if not fault:
        raise core.LabError("no fault chosen")
    if fault.get("link"):
        fault["link_id"] = core.find_link(lab, fault["link"]).id
    secs = int(s.get("seconds") or 45)
    history.ensure(lab)
    for fid in faults.restore_all(lab):    # a fault left over (a run cut short, the Faults card): repair it first
        job.setdefault("notes", []).append(f"repaired {fid} first")
    prev = [r for r in measure.results(lab) if r.get("kind") == "convergence"]
    if not prev or prev[-1].get("values") != values:
        job.update(state="running", note="waiting for the protocols to settle after the change")
        time.sleep(int(s.get("settle", 5)))
    t_wait, why, waited = time.time(), None, False
    while time.time() - t_wait < READY_WAIT:
        why = _ready(lab, fault, protocol) or (None if _ping_ok(lab, pr["node"], dst) else f"{pr['node']} gets no answer from {dst}")
        if not why:
            break
        waited = True
        job.update(state="running", note=f"waiting: {why}")
        time.sleep(2)
    if why:
        raise core.LabError(f"the network did not settle in {READY_WAIT} s: {why}")
    if waited:
        time.sleep(3)                      # the adjacency is up; let SPF and the routes follow it
    routers = [n for n, sp in lab.nodes.items() if sp.get("kind") != "host"]
    frr = _frr(lab)
    macs = macs_of(lab)
    src = _probe_src(lab, pr["node"], dst)
    timers = {}
    if fault.get("link"):
        l = core.find_link(lab, fault["link"])
        for node, ifc in ((l.a, l.a_if), (l.b, l.b_if)):
            if node in frr:
                timers[node] = {"dead_s": dead_interval(lab, node, ifc, protocol)}
                p = next((p for p in _json(lab, node, "show bfd peers json") or [] if isinstance(p, dict)
                          and p.get("interface") == ifc and p.get("status") == "up"), None)
                if p:   # this end declares the session down after the peer's interval times the peer's multiplier
                    timers[node]["bfd"] = {"tx_ms": p.get("transmit-interval"), "remote_tx_ms": p.get("remote-transmit-interval"),
                                           "mult": p.get("detect-multiplier"), "remote_mult": p.get("remote-detect-multiplier"),
                                           "detect_ms": max(p.get("remote-transmit-interval") or 0, p.get("receive-interval") or 0) * (p.get("remote-detect-multiplier") or 0)}
    spf0 = {n: spf_state(lab, n, protocol) for n in frr}
    logs = Logs(lab, frr)
    mons = Monitors(lab, frr)
    probe = None
    t_fault = t_restore = None
    try:
        probe = Probe(lab, pr["node"], dst, PRE + secs + TAIL + 2)
        time.sleep(PRE)
        job.update(state="running", t0=time.time(), seconds=secs, note=f"{fault['label']}: waiting for traffic to come back")
        t_fault = time.time()
        faults.apply(lab, "node" if fault["fault"] == "hang" else "link", fault.get("node") or fault["link"],
                     {"cut": "cut", "silent": "silent", "hang": "hang"}[fault["fault"]])
        t_fault = (t_fault + time.time()) / 2
        while True:
            time.sleep(0.25)
            now = time.time()
            job["elapsed"] = round(now - t_fault, 1)
            m = faults.measure(list(probe.lines), t_fault, now)
            if m.get("back_at") and now - m["back_at"] >= TAIL:
                break
            if now - t_fault >= secs:
                break
    finally:
        t_restore = time.time()
        spf1 = {n: spf_state(lab, n, protocol) for n in frr}   # before the repair: its own SPF runs are not the failure's
        for fid in faults.restore_all(lab):
            pass
        if probe:
            probe.stop()
        monitors = mons.stop()
        log_events = logs.read()
        logs.close()
    spf = {n: {"runs": max(0, (spf1[n].get("runs") or 0) - (spf0[n].get("runs") or 0)), "last_t": spf1[n].get("last_t"),
               **{k: v for k, v in spf1[n].items() if k not in ("runs", "last_t")}} for n in frr}
    pm = faults.measure(probe.lines, t_fault, t_restore)
    pm["down_s"] = downtime(pm)
    captured = captured_rows(lab, t_fault - 3)
    links = {l.id: {"a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in lab.links}
    out = build(links, fault, t_fault, t_restore, pm, log_events, captured, macs, monitors, spf, timers, routers, src, dst, protocol)
    out.update(protocol=protocol, fault=fault, probe={"node": pr["node"], "dst": dst, "src": src, "interval_ms": 10,
                                                      "sent": pm.get("sent"), "lost": pm.get("lost"), "down_s": pm.get("down_s"),
                                                      "back": bool(pm.get("back_at")) or pm.get("down_s") == 0},
               spf={n: {k: v for k, v in x.items() if k != "last_t"} for n, x in spf.items()}, timers=timers,
               seconds=secs, measured_on=s.get("measured_on"), ended=time.time())
    return out

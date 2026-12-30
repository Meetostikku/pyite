"""Convergence runs for the viewer's Runs tab.

A lab declares one in `views: - runs:` with `workload: convergence` (levers.py has the levers):

    runs:
      workload: convergence
      protocol: ospf                       # ospf or isis: which floods and logs to read
      probe: {node: h1, dst: 192.168.2.10} # the Faults probe: 100 pings a second, source h1
      seconds: 50                          # the longest a run waits for traffic to come back after the fault
      settle: 6                            # seconds to wait after the levers changed, before the fault
      after_repair: 40                     # optional: keep probing up to this long after the repair (#275)
      levers: [ {kind: fault, ...}, {id: bfd, ...}, ... ]

A run: the levers are applied (measure.py does that), then it waits for the network to settle, at most
READY_WAIT seconds, saying so in the viewer (#274): the adjacency on the faulted link is up, its BFD sessions
too; every VRRP group has one master and no backup about to pre-empt it; every adjacency and session the
last run saw just before its fault (OSPF, IS-IS, BGP, LDP, on every FRR router) is up again and, with the
same levers, every route toward the probe's two ends and every VRRP master are back as they were; the
probe gets answers; and (OSPF, IS-IS) no new LSA or LSP has been flooded for FLOOD_QUIET seconds, so one
held back while the network settled can't be taken for the failure's (#340). Then the probe starts,
the fault goes in a second later and stays until traffic is back (plus TAIL seconds, to see the rest of the
flooding) or `seconds` have passed; then the fault is repaired. A short loss (a probe or two, which
faults.measure does not count as an outage) also ends the run, SHORT_TAIL seconds after the answers came
back, but never before the routers can have noticed the fault (min_run: BFD's detection time, the dead
interval or VRRP's master down interval, plus TAIL; at least MIN_RUN) and never later than `seconds` (#246).
A run that lost nothing at all ends once that minimum has passed (#272). Without BFD, the dead interval
(OSPF) or hold time (IS-IS: the one the neighbour advertises) comes from the last Hellos the recorder kept
on the faulted link, so SR Linux ends count too (#273).

With `after_repair: N` the run keeps probing after the repair, for the failures that hurt when a link comes
BACK (LDP-IGP synchronization, D-12): up to N seconds, ending early once every adjacency, session and route
the run saw before its fault is back as it was and the probe has answered for SETTLED_HOLD seconds since.
What the probe lost after the repair (restore_loss), the adjacency and route changes and when the network
was back as before go into the result's `restore` and its event strip (kinds radj, rroute, rlost, rback,
settled); the tiles and the fault's verdict stay the fault's own.

A choice with `before_fault: {seconds: N, cmd: ...}` (levers.py) has its lines typed N seconds before the fault,
after the settle: the probe starts PRE seconds before them, the strip gets a `pre` event at minus N, and right
after the repair the choice's own `cmd` is typed again so the next run starts from it.

`watch_routes:` (optional, #316) adds core routes to "back as before", for what the probe's ends don't show
(LDP-IGP synchronization keeps the repaired link at its maximum metric until LDP is ready):

      watch_routes:
        - {node: pe1, dst: 10.255.0.4}     # an FRR router, and an address or prefix it routes toward

Each is read with `show ip route <dst> json` (the selected route's protocol, metric, next hops and whether
they carry a label) into the snapshot before the fault, once more just before the repair, and every poll
after it. A run waits for them as for the routes toward the probe's ends (same levers only); after the
repair it is not back as before until each is as it was, and the result's `restore.watch` says what each
was, what it became and when it was back (polled, so to the poll's precision; the kernel's own changes to
those prefixes go into the strip from ip monitor route). Labs without it run as before.

What a run measures, and where each number comes from:

- downtime and probes lost: the probe (faults.measure: the longest run of probes with no answer);
- detection: the first BFD packet with State Down that a router sent (the recorder's control-plane ring),
  and FRR's own log line for the adjacency going down (`log-adjacency-changes`; the run turns on a log file
  with microsecond timestamps for its length and turns it off again);
  a router at the failure seen only by its new LSA/LSP, long before its dead interval or hold time could
  have run out, while its LDP-IGP synchronization held the faulted interface (`show isis|ip ospf mpls
  ldp-sync interface`, read just before the repair: "Sync not achieved") was told by LDP, not the IGP's
  timer: detection by "ldpsync", with LDP's Hello hold time from `show mpls ldp discovery detail` (#329);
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
SHORT_TAIL = 3.0      # seconds kept after a short loss (a probe or two) is over, before the run ends (#246)
MIN_RUN = 8.0         # a run that saw only a short loss lasts at least this long after the fault: room for
                      # SR Linux's 5 s wait before a new LSA and 1 s before SPF (measured on ospf-convergence-bfd,
                      # Dec 8: r1 flooded its new Router-LSA 4.0 s after a pulled cable)
READY_WAIT = 90       # the longest a run waits for the network to settle before the fault
FLOOD_QUIET = 6.0     # before the fault: seconds with no new LSA/LSP flooded (#340). A router waits MinLSInterval
                      # (5 s, RFC 2328 Appendix B) before it originates an LSA again, so an LSA held back while the
                      # network settled after a lever change went out up to 5 s after the last one, and a run that
                      # started inside that gap counted it as the failure's detection
FLOOD_LOOK = 30.0     # how far back the recorder is read for that: an instance first seen earlier is old news
SETTLED_HOLD = 5.0    # after the repair: seconds of answers, with the network back as before, that end the probing
BASE_TTL = 900        # how long the network as the last run saw it counts as what to wait for (#274)
LOG = "/tmp/pyite-convergence.log"
PROTOCOLS = ("ospf", "isis", "vrrp")   # vrrp: a gateway's failover (no adjacency, no flooding)
PROBE_PID = "/tmp/pyite-convergence-probe.pid"
OSPF_LSA = {"1": "Router-LSA", "2": "Network-LSA", "3": "Summary-LSA", "4": "ASBR-Summary-LSA", "5": "External-LSA",
            "7": "NSSA-LSA", "9": "Opaque-LSA", "10": "Opaque-LSA", "11": "Opaque-LSA"}
TSHARK_FIELDS = ["frame.time_epoch", "eth.src", "ip.src", "bfd.sta", "bfd.diag", "ospf.msg", "ospf.lsa", "ospf.lsa.id",
                 "ospf.advrouter", "ospf.lsa.seqnum", "isis.lsp.lsp_id", "isis.lsp.sequence_number", "vrrp.virt_rtr_id", "vrrp.prio"]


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
    ar = s.get("after_repair", 0)
    if not isinstance(ar, int) or isinstance(ar, bool) or not 0 <= ar <= 90:
        errs.append("views: runs after_repair must be a whole number of seconds from 0 to 90")
    if not any(l.get("kind") == "fault" for l in s["levers"]):
        errs.append("views: runs a convergence run needs a lever of kind fault")
    if s["classes"]:
        errs.append("views: runs a convergence run has no classes")
    wr = s.get("watch_routes") or []
    if not isinstance(wr, list) or len(wr) > 8:
        errs.append("views: runs watch_routes must be a list of at most 8 {node, dst}")
        wr = []
    for i, w in enumerate(wr):
        where = f"views: runs watch_routes #{i + 1}"
        if not isinstance(w, dict) or set(w) - {"node", "dst"}:
            errs.append(f"{where}: must be {{node, dst}}")
            continue
        from . import core
        if not core.is_frr((lab.nodes.get(w.get("node")) or {}).get("kind")):
            errs.append(f"{where}: node must be an FRR router in the topology (its routes are read with vtysh)")
        try:
            ipaddress.ip_network(str(w.get("dst")), strict=False)
        except ValueError:
            errs.append(f"{where}: dst must be an address or a prefix")
    return errs


def watch_of(s: dict) -> dict[str, list[str]]:
    """watch_routes as {node: [dst, ...]} (validated declarations only). Pure."""
    out: dict[str, list[str]] = {}
    for w in s.get("watch_routes") or []:
        out.setdefault(str(w["node"]), []).append(str(ipaddress.ip_network(str(w["dst"]), strict=False))
                                                  if "/" in str(w["dst"]) else str(ipaddress.ip_address(str(w["dst"]))))
    return out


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
        if f.get("vrrp.prio"):
            row["vrrp"] = {"vrid": int(f["vrrp.virt_rtr_id"].split(",")[0] or "0", 0), "prio": int(f["vrrp.prio"].split(",")[0], 0)}
        if "bfd" in row or lsas or "vrrp" in row:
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


def vrrp_changes(captured: dict, ips: dict, t_fault: float) -> list[dict]:
    """VRRP around the fault, from the advertisements the recorder kept (every one is flooded on the LAN; its
    source MAC is the virtual router's, so the sender is found by its source address): per virtual router,
    who advertised before the fault (the master), a priority-0 advertisement after it (the master resigning),
    and the first advertisement from another router after it (the new master)."""
    seen = sorted(((r["t"], r["ip"], r["vrrp"]) for rows in captured.values() for r in rows if "vrrp" in r), key=lambda x: x[0])
    out, before, done = [], {}, set()
    for t, ip, v in seen:
        node = ips.get(ip, ip)
        if t < t_fault:
            before[v["vrid"]] = node
            continue
        old = before.get(v["vrid"])
        if v["prio"] == 0 and node == old and ("resign", v["vrid"]) not in done:
            done.add(("resign", v["vrid"]))
            out.append({"t": t, "node": node, "vrid": v["vrid"], "kind": "resign", "prio": 0})
        elif old and node != old and v["prio"] and ("master", v["vrid"]) not in done:
            done.add(("master", v["vrid"]))
            out.append({"t": t, "node": node, "vrid": v["vrid"], "kind": "master", "prio": v["prio"], "old": old})
    return out


BFD_DIAG = {1: "control detection time expired", 2: "echo failed", 3: "the neighbor signaled down", 4: "forwarding plane reset",
            5: "path down", 7: "administratively down"}


def build(lab_links: dict, fault: dict, t_fault: float, t_restore: float, probe: dict, logs: dict, captured: dict, macs: dict,
          monitors: dict, spf: dict, timers: dict, routers: list[str], probe_src: str | None, probe_dst: str, protocol: str,
          ips: dict | None = None) -> dict:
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
    # a gateway's failover (VRRP): the master resigning, and the first advertisement of the new master
    for v in vrrp_changes(captured, ips or {}, t_fault) if protocol == "vrrp" else []:
        if v["t"] > t_restore:
            continue
        if v["kind"] == "resign":
            events.append({"t_ms": ms(v["t"]), "kind": "vrrp", "node": v["node"],
                           "text": f"{v['node']} resigns as master of VRRP {v['vrid']} (priority 0)",
                           "src": "recorder: its advertisement with priority 0, on the LAN"})
        else:
            events.append({"t_ms": ms(v["t"]), "kind": "vrrp", "node": v["node"],
                           "text": f"{v['node']} is the new master of VRRP {v['vrid']} (its first advertisement, priority {v['prio']})",
                           "src": "recorder: the first advertisement from it after the fault, on the LAN"})
            resigned = any(x["kind"] == "resign" and x["vrid"] == v["vrid"] for x in vrrp_changes(captured, ips or {}, t_fault))
            how = "resign" if resigned else "masterdown"   # a backup cannot see the master's carrier: only its adverts
            cands_v = (v["t"], how, v["node"])
            first_ad.setdefault("_vrrp", {"t": v["t"], "vrrp": cands_v})
    for node, e in first_ad.items():
        if node == "_vrrp":
            continue
        dead = (timers.get(node) or {}).get("dead_s")
        how = _how(e, fault, bfd_on, e["t"] - t_fault, dead)
        e["how"] = how
        nbr = e.get("neighbor")
        said = {"bfd": "BFD told it", "timer": "dead interval" if protocol == "ospf" else "hold time",
                "carrier": "interface down"}.get(how, e.get("reason") or "")
        events.append({"t_ms": ms(e["t"]), "kind": "adj", "node": node, "how": how,
                       "text": f"{proto} neighbor {nbr} down on {node} ({said})",
                       "src": f"{node}'s FRR log (log-adjacency-changes): {e.get('old')} -> {e.get('new')} ({e.get('reason')})"})
    cands = [(d["t"], "bfd", d["node"]) for d in downs] + [(e["t"], e["how"], e["node"]) for n, e in first_ad.items() if n != "_vrrp"]
    if "_vrrp" in first_ad:     # a gateway's failover: the detection is the takeover, whatever the IGP saw
        cands = [first_ad["_vrrp"]["vrrp"]] if protocol == "vrrp" else cands + [first_ad["_vrrp"]["vrrp"]]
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
        ospf = f.get("type") is not None     # an OSPF LSA or an IS-IS LSP (a VRRP lab floods its IGP's)
        label = (f"{f['origin']}'s {OSPF_LSA.get(str(f.get('type')), 'LSA')}" if ospf else f"{f['origin']}'s LSP {f['id']}")
        rec = sorted(((n, t) for n, t in f["receipts"].items() if n != f["origin"]), key=lambda x: x[1])
        flood_out.append({"label": label, "seq": hex(f["seq"]), "origin": f["origin"], "t_ms": ms(f["t"]),
                          "receipts": [{"node": n, "t_ms": ms(t)} for n, t in rec], "missing": f["missing"],
                          **({"again": f["again"]} if f.get("again") else {})})
        again = f" (then again: {', '.join(f['again'])})" if f.get("again") else ""
        events.append({"t_ms": ms(f["t"]), "kind": "flood", "node": f["origin"],
                       "text": f"{f['origin']} floods {label.split(' ', 1)[1] if ospf else 'its LSP'} seq {hex(f['seq'])}{again}",
                       "src": "recorder: the first copy of this LSA/LSP instance on any link (decoded sequence number)"})
        for n, t in rec:
            events.append({"t_ms": ms(t), "kind": "receipt", "node": n, "of": f["origin"],
                           "text": f"{n} has it", "src": f"recorder: the first {'LS Update' if ospf else 'LSP'} carrying it whose destination was {n}"})
    # a router at the failure that sent a new LSA had noticed by then, whether or not it logs (SR Linux)
    if flink in lab_links:
        ends = {lab_links[flink]["a"], lab_links[flink]["b"]}
    else:
        ends = {x[e] for x in lab_links.values() for e in ("a", "b") if fault.get("node") in (x["a"], x["b"])} - set(hung)
    dead = next((x.get("dead_s") for x in timers.values() if x.get("dead_s")), None)
    for f in fl:
        o = f["origin"]
        if protocol != "vrrp" and o in ends and o not in first_ad and o not in {d["node"] for d in downs}:
            how = _how({}, fault, bfd_on, f["t"] - t_fault, dead)
            how = _ldpsync_how(how, timers.get(o) or {}, f["t"] - t_fault, (timers.get(o) or {}).get("dead_s") or dead)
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
             "back": bool(back or probe.get("brief_back")) or probe.get("down_s") == 0, "detected_ms": det["t_ms"] if det else None,
             "flooded_ms": flooded["ms"] if flooded else None}
    return {"events": events, "detection": det, "floods": flood_out, "flooded": flooded, "tiles": tiles,
            "bfd_on_link": bfd_on, "fault_ms": ms(t_restore)}


def detect_s(fault: dict, protocol: str, timers: dict, ends: list[tuple[str, float | None]]) -> float | None:
    """The longest the routers can take to notice the fault, in seconds, or None if unknown. `ends` is
    (router, its detection time) for each router end of the faulted link, or each neighbour of a hung node
    (detect_of); VRRP waits for the backups' master down interval. Pure."""
    if protocol == "vrrp":
        downs = [t["vrrp"]["master_down_ms"] for t in timers.values() if (t.get("vrrp") or {}).get("master_down_ms")]
        return max(downs) / 1000 if downs else None
    if fault.get("fault") == "cut":
        return 0.0                                     # both ends lose carrier at once
    if not ends or any(d is None for _, d in ends):
        return None
    return max(d for _, d in ends)


def min_run(secs: float, detect: float | None) -> float:
    """The shortest a run with only a short loss may last: until the routers have noticed (plus TAIL),
    at least MIN_RUN; the whole window when the detection time is unknown. Pure."""
    if detect is None:
        return float(secs)
    return min(float(secs), max(MIN_RUN, detect + TAIL))


def finished(m: dict, now: float, t_fault: float, secs: float, floor: float) -> bool:
    """Whether a run can end now, from the probe's measurement so far (faults.measure). Pure."""
    if now - t_fault >= secs:
        return True
    if m.get("back_at") and now - m["back_at"] >= TAIL:               # an outage, and traffic is back
        return True
    answering = bool(m.get("last_at") and now - m["last_at"] < 0.5)   # no new loss under way
    if no_loss(m, now) and now - t_fault >= floor:                   # nothing lost at all (#272)
        return True
    br = m.get("brief")
    return bool(br and br.get("back_at") and now - br["back_at"] >= SHORT_TAIL and now - t_fault >= floor and answering)


def no_loss(m: dict, now: float) -> bool:
    """Whether the probe has lost nothing since the fault (faults.measure) and is still answering: while a
    loss is under way, measure() counts none yet (no answer after it to close the gap). Pure."""
    return bool(m.get("back") and not m.get("lost") and not m.get("brief") and not m.get("down_s")
                and m.get("last_at") and now - m["last_at"] < 0.5)


def _replies(lines: list[str]) -> tuple[dict, int | None]:
    from .faults import REPLY, SENT
    replies, sent = {}, None
    for ln in lines:
        m = REPLY.match(ln.strip())
        if m:
            replies.setdefault(int(m.group(2)), float(m.group(1)))
        m = SENT.search(ln)
        if m:
            sent = int(m.group(1))
    return replies, sent


def seq_at(replies: dict, t: float, last: tuple | None = None) -> float:
    """The probe's sequence number at time t, from its answers' (seq, time) on either side, interpolated
    (ping sends at a steady pace; answers missing in between don't matter). `last`: (seq, time) of the
    probe's end, for a t after the last answer. Pure."""
    pts = sorted(replies.items())
    if last:
        pts.append(last)
    before = [(q, x) for q, x in pts if x <= t]
    after = [(q, x) for q, x in pts if x > t]
    if not before:
        return 0.0
    if not after:
        return float(before[-1][0])
    (q0, t0), (q1, t1) = before[-1], after[0]
    return q0 + (q1 - q0) * (t - t0) / max(t1 - t0, 1e-6)


def restore_loss(lines: list[str], t_restore: float, t_end: float) -> dict:
    """What the probe lost after the repair: the probes sent after t_restore that got no answer, the longest
    run of them (from the answers' own times on either side), and the first answer after the repair. The
    last few probes still in flight when the probe stopped don't count. Pure."""
    replies, sent = _replies(lines)
    sent = sent or max(replies, default=0)
    q0 = round(seq_at(replies, t_restore, (sent, t_end)))
    first = min((x for x in replies.values() if x > t_restore), default=None)
    runs, start = [], None
    for q in range(int(q0) + 1, sent + 1):
        if q not in replies:
            start = q if start is None else start
        elif start is not None:
            runs.append([start, q - 1])
            start = None
    if start is not None and sent - start >= 20:
        runs.append([start, sent])          # still lost when the probe stopped
    out = {"lost": sum(b - a + 1 for a, b in runs), "sent": max(0, sent - int(q0)), "first_answer": first, "runs": runs[:20]}
    big = max(runs, key=lambda r: r[1] - r[0], default=None)
    if big and big[1] - big[0] + 1 >= 3:   # a probe or two is not an outage (faults.measure's rule)
        a, b = big
        stop = replies.get(a - 1) or max((x for q, x in replies.items() if q < a), default=t_restore)
        back = replies.get(b + 1) or min((x for q, x in replies.items() if q > b), default=None)
        out.update(stopped_at=stop, back_at=back, down_s=round((back or t_end) - stop, 3))
    else:
        out.update(stopped_at=None, back_at=None, down_s=0.0)
    return out


def cut_lines(lines: list[str], t_cut: float) -> list[str]:
    """The probe's lines up to t_cut, with a summary line as if it had stopped then, so faults.measure
    reads the fault's part of a probe that kept going after the repair as before #275. Pure."""
    from .faults import REPLY
    replies, sent = _replies(lines)
    last = max(replies.items(), key=lambda x: x[1], default=None)
    end = (sent, max(last[1] if last else t_cut, t_cut) + 1) if sent else None
    n = round(seq_at(replies, t_cut, end))
    keep = [ln for ln in lines if not (m := REPLY.match(ln.strip())) or float(m.group(1)) <= t_cut]
    keep = [ln for ln in keep if "packets transmitted" not in ln]
    rec = sum(1 for q, x in replies.items() if x <= t_cut)
    return keep + [f"{n} packets transmitted, {rec} received"]


def restore_events(t_fault: float, t_restore: float, logs: dict, monitors: dict, rl: dict, settled_at: float | None,
                   probe_dst: str, probe_src: str | None, watched: list[dict] | None = None) -> list[dict]:
    """The strip's events after the repair: adjacency changes (FRR logs), route changes toward the probe's
    ends (and, on each watching router, toward what it watches), the probe's loss and its answers coming
    back, each watched route's changes (watch_track) and when the network was back as before. Pure."""
    ms = lambda t: round((t - t_fault) * 1000, 1)
    ev = []
    for node, evs in logs.items():
        for e in evs:
            if e["t"] > t_restore:
                proto = "OSPF" if e["proto"] == "ospf" else "IS-IS"
                ev.append({"t_ms": ms(e["t"]), "kind": "radj", "node": node,
                           "text": f"{proto} neighbor {e['neighbor']} {e['old']} -> {e['new']} on {node}",
                           "src": f"{node}'s FRR log (log-adjacency-changes), after the repair"})
    want = [ipaddress.ip_address(a) for a in (probe_dst, probe_src) if a]
    wnet = {}
    for w in watched or []:
        wnet.setdefault(w["node"], []).append(ipaddress.ip_network(w["dst"], strict=False))
    for node, lines in monitors.items():
        for r in lines:
            if r["t"] <= t_restore:
                continue
            net = ipaddress.ip_network(r["prefix"])
            ends = any(a.version == net.version and a in net and net.prefixlen > 0 for a in want)
            mine = any(x.version == net.version and x.subnet_of(net) and net.prefixlen > 0 for x in wnet.get(node, []))
            if ends or mine:
                ev.append({"t_ms": ms(r["t"]), "kind": "rroute", "node": node,
                           "text": f"{node}: route {r['prefix']} " + ("removed" if r["deleted"] else f"via {r['via'] or r['dev']}"),
                           "src": f"ip monitor route on {node}, after the repair (the route toward "
                                  + ("one of the probe's ends)" if ends else "a route it watches)")})
    for w in watched or []:
        for c in w.get("changes") or []:
            ev.append({"t_ms": c["t_ms"], "kind": "wroute", "node": w["node"],
                       "text": f"{w['node']}: route toward {w['dst']}: {c['text'] or 'none'}"
                               + (" (as before the fault)" if c["text"] == w["before"] else ""),
                       "src": f"show ip route {w['dst']} json on {w['node']}, polled after the repair (watch_routes)"})
    if rl.get("stopped_at") and rl["stopped_at"] >= t_restore - 0.05:
        ev.append({"t_ms": ms(rl["stopped_at"]), "kind": "rlost", "text": "traffic lost again after the repair",
                   "src": "the probe: the last answer before the longest run of unanswered probes sent after the repair"})
        if rl.get("back_at"):
            ev.append({"t_ms": ms(rl["back_at"]), "kind": "rback", "text": "traffic back after the repair",
                       "src": "the probe: the first answer after that run"})
    elif rl.get("first_answer"):
        ev.append({"t_ms": ms(rl["first_answer"]), "kind": "rback", "text": "the probe's first answer after the repair",
                   "src": "the probe"})
    if settled_at:
        ev.append({"t_ms": ms(settled_at), "kind": "settled", "text": "the network is back as it was before the fault",
                   "src": "every adjacency, session and route toward the probe's ends that the run saw before the fault (FRR routers)"
                          + (", and every route it watches" if watched else "")})
    return sorted(ev, key=lambda e: e["t_ms"])


def watch_track(polls: list[tuple[float, dict]], base: dict, at_repair: dict | None, t_fault: float) -> list[dict]:
    """Each watched route over the polls after the repair: [{node, dst, before, at_repair, changes: [{t_ms,
    text}], back_ms}]. `polls` is [(time, snapshot)], `base` the snapshot before the fault, `at_repair` the
    one just before the repair. back_ms: the first poll from which the route stayed as before the fault, None
    if it was not so at the last poll. Pure."""
    ms = lambda t: round((t - t_fault) * 1000, 1)
    out = []
    for node in sorted(base):
        for dst, was in ((base[node] or {}).get("watch") or {}).items():
            fault = ((at_repair or {}).get(node) or {}).get("watch", {}).get(dst) if at_repair else None
            last, changes, back = fault, [], None
            for t, snap in polls:
                cur = ((snap.get(node) or {}).get("watch") or {}).get(dst)
                if cur is None:
                    continue                      # this poll did not read it
                if cur != last:
                    changes.append({"t_ms": ms(t), "text": cur})
                    last = cur
                    back = None
                if cur == was and back is None:
                    back = ms(t)
            out.append({"node": node, "dst": dst, "before": was, "at_repair": fault, "changes": changes,
                        "back_ms": back if last == was else None})
    return out


def downtime(m: dict):
    """How long the probe got no answers, from the answers' own times: the last one before the gap to the
    first one after it (as faults.measure times an outage, #88), and also for a probe or two lost, which
    faults.measure doesn't count as an outage."""
    if m.get("back_at") and m.get("stopped_at"):
        return round(m["back_at"] - m["stopped_at"], 3)
    br = m.get("brief")
    if m.get("down_s") == 0 and br:   # a probe or two lost: not an outage to faults.measure, but not 0 ms either
        if br.get("back_at") and br.get("stopped_at"):
            return round(br["back_at"] - br["stopped_at"], 3)
        from .faults import INTERVAL
        return round(br["probes"] * INTERVAL, 3)   # at least one probe interval (10 ms) per lost probe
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


def _ldpsync_how(how: str, timer: dict, after: float, dead: float | None) -> str:
    """A router at a silent failure that sent a new LSA/LSP long before its IGP could have timed the
    neighbour out, with its LDP-IGP synchronization holding that interface ("Sync not achieved" just before
    the repair): LDP noticed (its Hello adjacency timed out) and synchronization raised the link's metric
    (RFC 5443), not the IGP's hold time (#329). Pure."""
    if how == "timer" and timer.get("ldpsync") == "held" and (dead is None or after < 0.8 * dead):
        return "ldpsync"
    return how


def parse_ldpsync(text: str) -> str | None:
    """An FRR interface's LDP-IGP synchronization state from `show isis mpls ldp-sync interface X` or
    `show ip ospf mpls ldp-sync interface X`: "held" (Sync not achieved: the IGP advertises the link at its
    maximum metric), "achieved", or None (not required, not configured, no answer). Pure."""
    t = text or ""
    if "Sync not achieved" in t:
        return "held"
    if "Sync achieved" in t:
        return "achieved"
    return None


def parse_ldp_hold(text: str, ifc: str) -> int | None:
    """The LDP Hello hold time on one interface, from `show mpls ldp discovery detail` (the hold time the
    neighbour's Link Hellos carry: its Hello adjacency times out after it). Pure."""
    inside = False
    for line in (text or "").splitlines():
        m = re.match(r"^\s+(\S+):\s*$", line)
        if m and not line.strip().startswith(("LSR Id", "Source", "Transport", "Hello", "Dual")):
            inside = m.group(1) == ifc
            continue
        if inside:
            h = re.search(r"Hello hold time: (\d+) secs", line)
            if h:
                return int(h.group(1))
    return None


def ldpsync_cmd(protocol: str, ifc: str) -> str:
    return f"show {'ip ospf' if protocol == 'ospf' else 'isis'} mpls ldp-sync interface {ifc}"


# ---------------------------------------------------------------- reading the lab (around a run)
def _frr(lab) -> list[str]:
    from . import core
    return [n for n, sp in lab.nodes.items() if core.is_frr(sp.get("kind"))]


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
    if protocol not in ("ospf", "isis"):
        return {"runs": 0, "last_t": None}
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
    """OSPF's dead interval on an FRR interface (`show ip ospf interface json`)."""
    if protocol == "ospf":
        j = _json(lab, node, f"show ip ospf interface {ifc} json") or {}
        return ((j.get("interfaces") or {}).get(ifc) or {}).get("timerDeadSecs")
    return None


HELLO_FIELDS = ["frame.time_epoch", "eth.src", "isis.hello.holding_timer", "ospf.hello.router_dead_interval"]


def parse_holds(text: str, link: dict, macs: dict) -> dict:
    """The hold time each end of a link last advertised in its Hellos (IS-IS: the Holding Time of its IIH,
    OSPF: the RouterDeadInterval), from tshark rows of HELLO_FIELDS: {"a"|"b": {"isis"|"ospf": seconds}}.
    A router declares its neighbour down when the hold time the NEIGHBOUR advertised runs out (ISO 10589
    8.2.2, RFC 2328 10.5): see hold_of. Pure."""
    out: dict = {}
    rows = []
    for line in (text or "").splitlines():
        v = line.split("\x1f")
        if len(v) != len(HELLO_FIELDS):
            continue
        try:
            rows.append((float(v[0]), v))
        except ValueError:
            continue
    for _, v in sorted(rows, key=lambda r: r[0]):
        end = sender(link, v[1].split(",")[0].lower(), macs)
        if end is None:
            continue
        for proto, val in (("isis", v[2]), ("ospf", v[3])):
            val = val.split(",")[0]
            if val.isdigit() and int(val):
                out.setdefault(end, {})[proto] = int(val)
    return out


def hold_of(holds: dict, end: str, protocol: str) -> int | None:
    """How long the router at `end` ("a"/"b") waits without Hellos before it declares the neighbour down:
    the hold time the other end advertised (OSPF's must match on both ends, so either will do)."""
    other = "b" if end == "a" else "a"
    if protocol == "ospf":
        return (holds.get(other) or {}).get("ospf") or (holds.get(end) or {}).get("ospf")
    return (holds.get(other) or {}).get(protocol)


def link_holds(lab, link, macs: dict, t_to: float, window: float = 90.0) -> dict:
    """parse_holds on the recorder's captures of one link, from the Hellos of the last `window` seconds."""
    from . import history
    d = history._dir(lab) / history._safe(link)
    flt = f"frame.time_epoch >= {t_to - window:.3f} && (isis.hello.holding_timer || ospf.hello.router_dead_interval)"
    text = ""
    for path in sorted(d.glob("cp.pcap*")) if d.is_dir() else []:
        argv = ["tshark", "-r", str(path), "-n", "-Y", flt, "-T", "fields", "-E", "separator=\x1f", "-E", "occurrence=a"]
        for f in HELLO_FIELDS:
            argv += ["-e", f]
        try:
            text += subprocess.run(argv, capture_output=True, text=True, timeout=60).stdout
        except subprocess.TimeoutExpired:
            pass
    return parse_holds(text, {"a": link.a, "a_if": link.a_if, "b": link.b, "b_if": link.b_if}, macs)


def fault_ports(lab, fault: dict) -> list[tuple]:
    """(router, its interface, the link, its end "a"/"b") at the fault: both ends of the faulted link, or every
    neighbour of a hung node. Hosts left out."""
    from . import core
    if fault.get("link"):
        l = core.find_link(lab, fault["link"])
        ports = [(l.a, l.a_if, l, "a"), (l.b, l.b_if, l, "b")]
    else:
        n = fault.get("node")
        ports = [(l.b, l.b_if, l, "b") if l.a == n else (l.a, l.a_if, l, "a") for l in lab.links if n in (l.a, l.b)]
    return [p for p in ports if lab.nodes.get(p[0], {}).get("kind") != "host"]


def bfd_peer(lab, node: str, ifc: str) -> dict | None:
    """The BFD session that is up on an FRR router's interface, if any."""
    return next((p for p in _json(lab, node, "show bfd peers json") or [] if isinstance(p, dict)
                 and p.get("interface") == ifc and p.get("status") == "up"), None)


def detect_of(lab, fault: dict, protocol: str, frr: list[str], holds: dict | None = None) -> list[tuple[str, float | None]]:
    """(router, seconds it takes to notice) for each router end of the faulted link, or each router next to
    a hung node: its BFD detection time when an FRR session is up on that port, else the hold time it waits
    for Hellos (OSPF's dead interval, IS-IS's hold time the neighbour advertised; read from the Hellos the
    recorder kept, `holds` = {link id: parse_holds}, so SR Linux too, #273), else None."""
    out = []
    for node, ifc, link, end in fault_ports(lab, fault):
        hold = hold_of((holds or {}).get(link.id) or {}, end, protocol)
        if node not in frr:
            out.append((node, hold))       # a BFD session there can't be read: the hold time is the longest it takes
            continue
        p = bfd_peer(lab, node, ifc)
        if p:
            ms = max(p.get("remote-transmit-interval") or 0, p.get("receive-interval") or 0) * (p.get("remote-detect-multiplier") or 0)
            out.append((node, ms / 1000 if ms else hold))
        else:
            out.append((node, hold or dead_interval(lab, node, ifc, protocol)))
    return out


def _ready(lab, fault: dict, protocol: str) -> str | None:
    """None if the faulted link's adjacency (and its BFD sessions) are up on its FRR end(s), else what isn't.
    (VRRP, the rest of the network and the routes: snapshot and not_back, #274.)"""
    from . import core
    if fault["fault"] == "hang":
        node = fault["node"]
        return None if node not in _paused(lab) else f"{node} is still frozen"
    l = core.find_link(lab, fault["link"])
    for node, ifc in ((l.a, l.a_if), (l.b, l.b_if)):
        if not core.is_frr(lab.nodes[node].get("kind")):
            continue
        if protocol == "vrrp":
            ok = True                       # no adjacency on the link: only its BFD sessions, below
        elif protocol == "ospf":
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


def still_flooding(fl: list[dict], now: float, quiet: float = FLOOD_QUIET) -> str | None:
    """None when no LSA/LSP instance in `fl` (floods() over the last FLOOD_LOOK seconds) first appeared in the
    last `quiet` seconds, else which one did (#340). Pure."""
    recent = [f for f in fl if now - f["t"] < quiet]
    if not recent:
        return None
    f = max(recent, key=lambda x: x["t"])
    what = f"{OSPF_LSA.get(str(f.get('type')), 'LSA')}" if f.get("type") is not None else f"LSP {f['id']}"
    return f"{f['origin']} flooded a new {what} {max(0, round(now - f['t']))} s ago (waiting {round(quiet)} s with none)"


def flooding(lab, macs: dict, routers: list[str]) -> str | None:
    """Whether the network is still flooding LSAs/LSPs, from the recorder's captures (still_flooding)."""
    now = time.time()
    links = {l.id: {"a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in lab.links}
    return still_flooding(floods(captured_rows(lab, now - FLOOD_LOOK), links, macs, now - FLOOD_LOOK, routers), now)


def vrrp_states(j) -> dict:
    """`show vrrp json` (FRR vrrpd): {(vrid, family): state} for every virtual router a node runs."""
    return {k: v["status"] for k, v in vrrp_groups(j).items()}


def vrrp_groups(j) -> dict:
    """`show vrrp json`: {(vrid, family): {status, priority (the effective one), preempt}}."""
    out = {}
    for v in j if isinstance(j, list) else []:
        for fam in ("v4", "v6"):
            g = v.get(fam) or {}
            if g.get("status") and g.get("addresses"):
                out[(v.get("vrid"), fam)] = {"status": g["status"], "priority": g.get("effectivePriority", v.get("priority")),
                                             "preempt": v.get("preemptMode", True)}
    return out


def vrrp_unsettled(by_node: dict) -> str | None:
    """None once every virtual router has exactly one master and no backup with a higher priority that will
    pre-empt it (a tracked uplink just came back: the backup takes over a master down interval later, #274),
    else what is still settling. by_node is {node: {"vrid/family": vrrp_groups' entry}} (parse_snap's). Pure."""
    groups: dict = {}
    for n, gs in sorted(by_node.items()):
        for k, g in (gs or {}).items():
            vrid, _, fam = k.partition("/")
            groups.setdefault((vrid, fam), []).append((n, g))
    for (vrid, fam), gs in sorted(groups.items()):
        masters = [(n, g) for n, g in gs if g["status"] == "Master"]
        if len(masters) != 1:
            return f"VRRP {vrid} ({fam}) has {len(masters)} masters, not one"
        m, mg = masters[0]
        for n, g in gs:
            if n != m and g["preempt"] and (g["priority"] or 0) > (mg["priority"] or 0):
                return f"VRRP {vrid} ({fam}): {n} (priority {g['priority']}) is about to take over from {m} ({mg['priority']})"
    return None


# ---------------------------------------------------------------- is the network as it was? (#274)
SNAP_CMDS = ("show ip ospf neighbor json", "show isis neighbor", "show bgp vrf all summary json",
             "show mpls ldp neighbor json", "show vrrp json")
SNAP_SEP = "@@pyite@@"


def snap_script(addrs: list[str], watch: list[str] = ()) -> str:
    """One shell command for an FRR router: its adjacencies and sessions, its VRRP groups, its routes
    toward the probe's two ends and the routes it watches (parse_snap reads the output)."""
    parts = [f"vtysh -c '{c}' 2>/dev/null; echo {SNAP_SEP}" for c in SNAP_CMDS]
    parts += [f"ip route get {ipaddress.ip_address(a)} 2>&1 | head -1; echo {SNAP_SEP}" for a in addrs]
    parts += [f"vtysh -c 'show ip route {ipaddress.ip_network(w, strict=False) if '/' in w else ipaddress.ip_address(w)} json' "
              f"2>/dev/null; echo {SNAP_SEP}" for w in watch]
    return "; ".join(parts)


def route_text(j) -> str:
    """One route from `show ip route <dst> json` (FRR 10), as "isis metric 20 via 10.0.1.1 eth1, labeled":
    the selected entry's protocol, metric and active next hops, and whether every one carries a label
    (LDP's, on an LSR). "" when there is none. Pure."""
    entries = [e for v in (j.values() if isinstance(j, dict) else []) if isinstance(v, list) for e in v if isinstance(e, dict)]
    e = next((e for e in entries if e.get("selected")), None)
    if not e:
        return ""
    nhs = [n for n in e.get("nexthops") or [] if isinstance(n, dict) and n.get("active", True)]
    hops = ", ".join(sorted(" ".join(x for x in (f"via {n['ip']}" if n.get("ip") else "", n.get("interfaceName") or "") if x)
                            or ("directly connected" if n.get("directlyConnected") else "?") for n in nhs))
    lab = " labeled" if nhs and all(n.get("labels") for n in nhs) else " unlabeled" if nhs else ""
    metric = f" metric {e['metric']}" if e.get("metric") is not None else ""
    return f"{e.get('protocol', '?')}{metric} {hops}{',' if hops and lab else ''}{lab}".strip()


def _loads(text: str):
    try:
        return json.loads(text or "null")
    except ValueError:
        return None


def parse_snap(text: str, addrs: list[str], watch: list[str] = ()) -> dict:
    """{"adj": sorted adjacencies and sessions that are up, "vrrp": {vrid/family: state},
    "routes": {address: the route toward it}, and with watch "watch": {dst: route_text}} from snap_script's
    output. Pure."""
    parts = (text or "").split(SNAP_SEP)
    parts += [""] * (len(SNAP_CMDS) + len(addrs) + len(watch) - len(parts))
    ospf, isis, bgp, ldp, vrrp = (p.strip() for p in parts[:5])
    adj = set()
    for rid, lst in ((_loads(ospf) or {}).get("neighbors") or {}).items():
        for n in lst if isinstance(lst, list) else []:
            st = str(n.get("nbrState", ""))
            if st.startswith("Full") or st.startswith("2-Way"):
                adj.add(f"OSPF neighbor {rid} on {str(n.get('ifaceName', '')).split(':')[0]}")
    for ln in isis.splitlines():          # System Id  Interface  L  State  Holdtime  SNPA
        w = ln.split()
        if len(w) >= 4 and w[3] == "Up":
            adj.add(f"IS-IS neighbor {w[0]} on {w[1]} (L{w[2]})")
    for vrf, afs in (_loads(bgp) or {}).items():
        for af, v in (afs or {}).items() if isinstance(afs, dict) else []:
            for peer, p in ((v or {}).get("peers") or {}).items() if isinstance(v, dict) else []:
                if isinstance(p, dict) and p.get("state") == "Established":
                    adj.add(f"BGP session to {peer} ({af}{'' if vrf == 'default' else ', vrf ' + vrf})")
    lj = _loads(ldp)
    for n in (lj.get("neighbors") if isinstance(lj, dict) else lj) or []:
        if isinstance(n, dict) and str(n.get("state", "")).upper() == "OPERATIONAL":
            adj.add(f"LDP session to {n.get('neighborId')}")
    routes = {}
    for a, p in zip(addrs, parts[5:]):
        w = p.split()
        drop = {"src": 2, "uid": 2, "cache": 1}
        keep, i = [], 1
        while i < len(w):
            if w[i] in drop:
                i += drop[w[i]]
                continue
            keep.append(w[i])
            i += 1
        routes[a] = " ".join(keep)
    out = {"adj": sorted(adj), "vrrp": {f"{k[0]}/{k[1]}": v for k, v in vrrp_groups(_loads(vrrp)).items()},
           "routes": routes}
    if watch:
        wp = parts[5 + len(addrs):]
        out["watch"] = {w: route_text(_loads(p.strip())) for w, p in zip(watch, wp)}
    return out


def snapshot(lab, nodes: list[str], addrs: list[str], watch: dict | None = None) -> dict:
    """parse_snap on every FRR router, read in parallel (a docker exec each)."""
    from . import core
    out, watch = {}, watch or {}

    def one(n):
        w = watch.get(n) or []
        out[n] = parse_snap(core.run(lab, n, snap_script(addrs, w), via="sh", timeout=20).stdout, addrs, w)
    ts = [threading.Thread(target=one, args=(n,), daemon=True) for n in nodes]
    for t in ts:
        t.start()
    for t in ts:
        t.join(timeout=25)
    return out


def not_back(now: dict, base: dict, same: bool) -> str | None:
    """None when the network is back to how it was just before the last run's fault (`base`): every
    adjacency and session up again and, when the levers other than the fault are the same (`same`), every
    route toward the probe's ends and every VRRP master as they were. Else the first thing that isn't. Pure."""
    for node in sorted(base):
        b, n = base[node], now.get(node)
        if n is None:
            continue
        miss = [a for a in b.get("adj") or [] if a not in n.get("adj") or []]
        if miss:
            return f"{miss[0]} on {node} is not up again yet"
        if not same:
            continue
        for a, r in (b.get("routes") or {}).items():
            if r and n.get("routes", {}).get(a) != r:
                return f"{node}'s route toward {a} is not back yet ({n.get('routes', {}).get(a) or 'none'}, was {r})"
        for a, r in (b.get("watch") or {}).items():
            if r and (n.get("watch") or {}).get(a) != r:
                return f"{node}'s route toward {a} is not back yet ({(n.get('watch') or {}).get(a) or 'none'}, was {r})"
        for k, st in (b.get("vrrp") or {}).items():
            if st.get("status") == "Master" and (n.get("vrrp", {}).get(k) or {}).get("status") != "Master":
                return f"{node} is not the VRRP {k} master again yet"
    return None


def _base_file(lab):
    from . import core
    return core.RUN_DIR / "measure" / f"{lab.clab_name}.ready.json"


def _base_load(lab) -> dict:
    """The network as the last run saw it before its fault, if that was under BASE_TTL ago (a lab restarted
    since has none: core.destroy removes it)."""
    try:
        d = json.loads(_base_file(lab).read_text())
    except (OSError, ValueError):
        return {}
    return d if isinstance(d, dict) and time.time() - (d.get("t") or 0) < BASE_TTL else {}


def _base_save(lab, d: dict | None):
    f = _base_file(lab)
    try:
        if d is None:
            f.unlink(missing_ok=True)
        else:
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(json.dumps(d))
    except OSError:
        pass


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
    flt = f"frame.time_epoch >= {t_from:.3f} && (bfd || ospf.msg == 4 || isis.lsp.lsp_id || vrrp)"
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
def _secs(n: float) -> str:
    return f"{n:g} s"


def send_before_fault(lab, pre: list[dict], lead: float) -> list[dict]:
    """Type each before_fault block into its node's CLI at (fault - its seconds), the fault being `lead` seconds
    from now; each in its own thread, so a slow CLI doesn't move the fault. Returns when the fault is due:
    one entry per block and node, {t (when it was sent), node, block, thread, result}."""
    from . import core
    t0, sent = time.time(), []
    for b in pre:
        time.sleep(max(0.0, t0 + lead - b["seconds"] - time.time()))
        for node, lines in b["blocks"]:
            x = {"t": time.time(), "node": node, "block": b, "result": None}

            def go(x=x, node=node, lines=lines):
                try:
                    r = core.run_lines(lab, node, lines, timeout=30)
                    x["result"] = (r.stdout or "") + (r.stderr or "")
                except Exception as e:   # noqa: BLE001 - reported on the strip, the run goes on
                    x["result"] = f"Error: {e}"
            x["thread"] = threading.Thread(target=go, daemon=True)
            x["thread"].start()
            sent.append(x)
    time.sleep(max(0.0, t0 + lead - time.time()))
    return sent


def before_fault_events(sent: list[dict], t_fault: float) -> list[dict]:
    """Strip events for the commands sent before the fault (negative times: before it)."""
    out = []
    for x in sent:
        b, bad = x["block"], levers.CLI_ERROR.search(x.get("result") or "")
        text = f"{b['lever']}: {b['label']} — typed on {x['node']} {_secs(b['seconds'])} before the fault"
        if bad:
            line = next((ln for ln in (x["result"] or "").splitlines() if levers.CLI_ERROR.search(ln)), "")
            text += f" (the CLI refused it: {line.strip()[:120]})"
        out.append({"t_ms": round((x["t"] - t_fault) * 1000, 1), "kind": "pre", "node": x["node"], "text": text,
                    "src": "the run's own clock: when the lines were sent to the CLI"})
    return out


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
    after = int(s.get("after_repair") or 0)
    history.ensure(lab)
    for fid in faults.restore_all(lab):    # a fault left over (a run cut short, the Faults card): repair it first
        job.setdefault("notes", []).append(f"repaired {fid} first")
    prev = [r for r in measure.results(lab) if r.get("kind") == "convergence"]
    if not prev or prev[-1].get("values") != values:
        job.update(state="running", note="waiting for the protocols to settle after the change")
        time.sleep(int(s.get("settle", 5)))
    frr = _frr(lab)
    src = _probe_src(lab, pr["node"], dst)
    addrs = [a for a in (dst, src) if a]
    watch = watch_of(s)
    nofault = {k: v for k, v in values.items() if k not in {l["id"] for l in s["levers"] if l.get("kind") == "fault"}}
    base = _base_load(lab)
    same = base.get("levers") == nofault
    routers = [n for n, sp in lab.nodes.items() if sp.get("kind") != "host"]
    macs = macs_of(lab)
    t_wait, why, waited = time.time(), None, False
    while True:
        snap = snapshot(lab, frr, addrs, watch)
        why = (_ready(lab, fault, protocol) or vrrp_unsettled({n: x.get("vrrp") for n, x in snap.items()})
               or not_back(snap, base.get("snap") or {}, same)
               or (None if _ping_ok(lab, pr["node"], dst) else f"{pr['node']} gets no answer from {dst}")
               or (flooding(lab, macs, routers) if protocol in ("ospf", "isis") else None))
        if not why or time.time() - t_wait >= READY_WAIT:
            break
        waited = True
        job.update(state="running", settling=round(time.time() - t_wait), settle_max=READY_WAIT,
                   note=f"waiting for the network to settle: {why}")
        time.sleep(2)
    job.pop("settling", None)
    if why:
        _base_save(lab, None)              # what the last run saw is gone (changed by hand?): the next run won't wait for it
        raise core.LabError(f"the network did not settle in {READY_WAIT} s, so the run did not start: {why}. "
                            "Run again to start from the network as it is now.")
    if waited:
        time.sleep(3)                      # the adjacency is up; let SPF and the routes follow it
        snap = snapshot(lab, frr, addrs, watch)
    _base_save(lab, {"levers": nofault, "snap": snap, "t": time.time()})
    timers = {}
    holds = {l.id: link_holds(lab, l, macs, time.time()) for l in {p[2].id: p[2] for p in fault_ports(lab, fault)}.values()} \
        if protocol in ("ospf", "isis") else {}
    if fault.get("link"):
        for node, ifc, link, end in fault_ports(lab, fault):
            hold = hold_of(holds.get(link.id) or {}, end, protocol)
            if node not in frr:
                if hold:
                    timers[node] = {"dead_s": hold, "dead_from": "hello"}
                continue
            dead = dead_interval(lab, node, ifc, protocol)
            timers[node] = {"dead_s": dead or hold, **({"dead_from": "hello"} if not dead and hold else {})}
            lh = parse_ldp_hold(core.run(lab, node, "show mpls ldp discovery detail", timeout=20).stdout, ifc) \
                if protocol in ("isis", "ospf") else None
            if lh:
                timers[node]["ldp_hold_s"] = lh
            p = bfd_peer(lab, node, ifc)
            if p:   # this end declares the session down after the peer's interval times the peer's multiplier
                timers[node]["bfd"] = {"tx_ms": p.get("transmit-interval"), "remote_tx_ms": p.get("remote-transmit-interval"),
                                       "mult": p.get("detect-multiplier"), "remote_mult": p.get("remote-detect-multiplier"),
                                       "detect_ms": max(p.get("remote-transmit-interval") or 0, p.get("receive-interval") or 0) * (p.get("remote-detect-multiplier") or 0)}
    if protocol == "vrrp":
        for n in frr:
            for v in _json(lab, n, "show vrrp json") or []:
                if isinstance(v, dict) and (v.get("v4") or {}).get("status") == "Backup":
                    timers.setdefault(n, {})["vrrp"] = {"vrid": v.get("vrid"), "priority": v.get("priority"),
                                                        "adver_ms": (v.get("v4") or {}).get("masterAdverInterval") or v.get("advertisementInterval"),
                                                        "master_down_ms": (v.get("v4") or {}).get("masterDownInterval"),
                                                        "skew_ms": (v.get("v4") or {}).get("skewTime")}
    floor = min_run(secs, detect_s(fault, protocol, timers, detect_of(lab, fault, protocol, frr, holds) if protocol != "vrrp" else []))
    spf0 = {n: spf_state(lab, n, protocol) for n in frr}
    logs = Logs(lab, frr)
    mons = Monitors(lab, frr)
    probe = None
    t_fault = t_restore = None
    noted = None
    pre = levers.before_fault(s, values)   # a choice's commands that start N s before the fault (after the settle)
    lead = pre[0]["seconds"] if pre else 0.0
    sent = []
    try:
        probe = Probe(lab, pr["node"], dst, PRE + lead + secs + TAIL + 2 + after)
        time.sleep(PRE)
        if pre:
            job.update(state="running", note=f"{pre[0]['label']}: started {_secs(lead)} before the fault")
            sent = send_before_fault(lab, pre, lead)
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
            if finished(m, now, t_fault, secs, floor):
                break
            waiting = f"{fault['label']}: waiting for traffic to come back"
            if m.get("brief") and m["brief"].get("back_at") and noted != "brief":
                noted = "brief"
                waiting = (f"{fault['label']}: a probe or two lost, traffic is back; the run ends "
                           f"once the routers have had time to notice (about {round(max(floor, now - t_fault + SHORT_TAIL))} s)")
            elif noted == "brief":
                waiting = job.get("note")
            elif no_loss(m, now) and now - t_fault >= 2.0 and floor < secs:   # the fault can take a second to bite
                waiting = (f"{fault['label']}: no probe lost so far; the run ends once the routers "
                           f"have had time to notice (about {round(floor)} s)")
            if waiting != job.get("note"):
                job.update(note=waiting)
    finally:
        at_repair = snapshot(lab, frr, addrs, watch) if watch and after and t_fault else None   # what the watched routes became
        if t_fault and fault.get("link") and protocol in ("isis", "ospf"):   # LDP-IGP sync holding the faulted link? (#329)
            for node, ifc, _l, _e in fault_ports(lab, fault):
                if node in frr:
                    st = parse_ldpsync(core.run(lab, node, ldpsync_cmd(protocol, ifc), timeout=20).stdout)
                    if st:
                        timers.setdefault(node, {})["ldpsync"] = st
        t_restore = time.time()
        spf1 = {n: spf_state(lab, n, protocol) for n in frr}   # before the repair: its own SPF runs are not the failure's
        for fid in faults.restore_all(lab):
            pass
        for x in sent:
            x["thread"].join(timeout=60)
        for b in pre:   # the choice's own state again, so the next run starts from it, not from the late change
            for node, lines in b["restore"]:
                core.run_lines(lab, node, lines, timeout=30)
        t_cut = time.time()               # where the fault's part of the probe ends (it used to stop here)
        settled_at, still, polls = None, None, []
        if after and probe and t_fault:    # after_repair (#275): keep probing until the network is back as before
            job.update(note=f"the fault is repaired: probing on for up to {after} s, until the network is back as it was")
            while time.time() - t_restore < after:
                time.sleep(0.5)
                job["elapsed"] = round(time.time() - t_fault, 1)
                t_poll = time.time()
                cur = snapshot(lab, frr, addrs, watch)
                if watch:
                    polls.append(((t_poll + time.time()) / 2, {n: {"watch": x.get("watch")} for n, x in cur.items()}))
                still = not_back(cur, snap, True)
                now = time.time()
                if still:
                    settled_at = None
                    job.update(note=f"the fault is repaired: probing on for up to {after} s; not back yet: {still}")
                    continue
                if not settled_at:
                    settled_at = now
                    job.update(note="the fault is repaired and the network is back as it was: probing a few seconds more")
                m = faults.measure(list(probe.lines), now - SETTLED_HOLD, now)
                if now - settled_at >= SETTLED_HOLD and m.get("last_at") and now - m["last_at"] < 0.5:
                    break
        t_end = time.time()
        if probe:
            probe.stop()
        monitors = mons.stop()
        log_events = logs.read()
        logs.close()
    spf = {n: {"runs": max(0, (spf1[n].get("runs") or 0) - (spf0[n].get("runs") or 0)), "last_t": spf1[n].get("last_t"),
               **{k: v for k, v in spf1[n].items() if k not in ("runs", "last_t")}} for n in frr}
    pm = faults.measure(cut_lines(probe.lines, t_cut) if after else probe.lines, t_fault, t_restore)
    pm["down_s"] = downtime(pm)
    if pm.get("brief") and pm["down_s"] and not pm.get("back_at"):   # a short gap counted: traffic was back after it
        pm["back_at"] = pm["brief"].get("back_at")
        pm["brief_back"] = True
    captured = captured_rows(lab, t_fault - 3)
    links = {l.id: {"a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in lab.links}
    ips = {}
    if protocol == "vrrp":
        try:
            ips = {ip: v["node"] for ip, v in core.address_map(lab).items()}
        except core.LabError:
            pass
    out = build(links, fault, t_fault, t_restore, pm, log_events, captured, macs, monitors, spf, timers, routers, src, dst, protocol, ips)
    if sent:
        out["events"] = sorted(out["events"] + before_fault_events(sent, t_fault), key=lambda e: (e["t_ms"], e["kind"] != "fault"))
    out.update(protocol=protocol, fault=fault, probe={"node": pr["node"], "dst": dst, "src": src, "interval_ms": 10,
                                                      "sent": pm.get("sent"), "lost": pm.get("lost"), "down_s": pm.get("down_s"),
                                                      "back": bool(pm.get("back_at") or pm.get("brief_back")) or pm.get("down_s") == 0},
               spf={n: {k: v for k, v in x.items() if k != "last_t"} for n, x in spf.items()}, timers=timers,
               seconds=secs, min_s=floor, measured_on=s.get("measured_on"), ended=time.time())
    if after:
        rl = restore_loss(probe.lines, t_restore, t_end)
        ms = lambda t: round((t - t_fault) * 1000, 1) if t else None
        out["restore"] = {"after_s": after, "probed_s": round(t_end - t_restore, 2), "lost": rl["lost"], "sent": rl["sent"],
                          "down_s": rl["down_s"], "stopped_ms": ms(rl.get("stopped_at")), "back_ms": ms(rl.get("back_at")),
                          "first_answer_ms": ms(rl.get("first_answer")), "settled_ms": ms(settled_at),
                          "not_back": None if settled_at else still}
        watched = watch_track(polls, {n: {"watch": x.get("watch")} for n, x in snap.items() if x.get("watch")},
                              at_repair, t_fault) if watch else None
        if watched is not None:
            out["restore"]["watch"] = watched
        out["events"] = sorted(out["events"] + restore_events(t_fault, t_restore, log_events, monitors, rl, settled_at, dst, src, watched),
                               key=lambda e: (e["t_ms"], e["kind"] != "fault"))
    return out

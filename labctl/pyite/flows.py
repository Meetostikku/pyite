"""Per-flow traffic accounting for the UI overlay.

One thread reads every link (a raw socket on endpoint a; pktparse gives tshark's fields for each
frame, without tshark's ~150 MB per process). Each packet is classified into a
flow (innermost src/dst, protocol, service port) and tagged with the direction it crossed the
link and the encapsulation seen there (IPv4, MPLS labels, SRv6 SID + segments-left, VXLAN...).
Collectors start when the UI asks for flows and stop after a period without requests.
"""
from __future__ import annotations

import errno
import json
import select
import threading
import time
from collections import deque

from . import core, decoders, pktparse, tgen
from .capture import open_capture, read_frame
from .pktparse import FIELDS, fields as parse_frame

# what counts as control plane: each protocol descriptor's `control` names and `control_ports` (labctl/pyite/decoders/)
CONTROL = decoders.control_names()
CONTROL_PORTS = decoders.control_ports()
ND_TYPES = {"133", "134", "135", "136", "137", "143"}
FLOOD_GAP = 0.15  # seconds: copies of one flooded frame leave a switch's ports within this
WINDOW = 3.0      # seconds of history used for rates
IDLE_STOP = 20.0  # stop collectors this long after the last request
FRAME_KEEP = 256  # bytes kept of each frame: its headers, not its payload
FRAME_RING = 24   # recent frames kept per flow and link, to find one packet on every link it crossed
SEQ_KEEP = 4096   # crafted packets' sequence numbers kept per flow and link (ADR-0015)
LOSS_WINDOW = 10.0   # seconds of sequence numbers that loss and reordering are counted over
IN_FLIGHT = 0.5      # the newest packets may not have reached every link yet: leave them out

_collectors: dict[str, "LabFlows"] = {}
_lock = threading.Lock()


def _last(v: str) -> str:
    return v.split(",")[-1] if v else ""


def _first(v: str) -> str:
    return v.split(",")[0] if v else ""


def _service_port(sp: str, dp: str) -> str:
    try:
        s, d = int(_first(sp)), int(_first(dp))
    except ValueError:
        return ""
    return str(min(s, d) if min(s, d) < 1024 or max(s, d) >= 32768 else d)


def classify(f: dict) -> tuple[tuple, str, bool]:
    """Return (flow key, encapsulation label, is_control_plane) for one packet's fields."""
    protos = f["frame.protocols"].split(":")
    col = f["_ws.col.Protocol"]
    ports = {_first(f[k]) for k in ("tcp.srcport", "tcp.dstport", "udp.srcport", "udp.dstport")}
    cp = bool(CONTROL & set(protos)) or bool(ports & CONTROL_PORTS) \
        or bool(f["icmpv6.type"] and _first(f["icmpv6.type"]) in ND_TYPES)
    v4 = bool(f["ip.src"])
    src = _last(f["ip.src"]) if v4 else _last(f["ipv6.src"])
    dst = _last(f["ip.dst"]) if v4 else _last(f["ipv6.dst"])
    if f["tcp.srcport"]:
        proto = f"TCP/{_service_port(f['tcp.srcport'], f['tcp.dstport'])}"
    elif f["udp.srcport"] and len(f["udp.srcport"].split(",")) > protos.count("vxlan"):
        # UDP of its own, not only VXLAN's: its innermost ports (Gitea #49)
        proto = f"UDP/{_service_port(_last(f['udp.srcport']), _last(f['udp.dstport']))}"
    elif "icmp" in protos or "icmpv6" in protos:
        proto = "ICMP" if "icmp" in protos else "ICMPv6"
    else:
        proto = col
    if cp and col:
        proto = col
    if not src:  # non-IP control traffic (LLDP, IS-IS, ARP...)
        src, dst = f["eth.src"], ""

    # encapsulation as seen on this link
    l3 = [p for p in protos if p in ("ip", "ipv6")]
    if "mpls" in protos:
        encap = f"MPLS [{f['mpls.label'].replace(',', '/')}]"
    elif "vxlan" in protos:
        encap = f"VXLAN vni {f['vxlan.vni']}"
    elif len(l3) > 1 and l3[0] == "ipv6":
        sl = f["ipv6.routing.segleft"]
        encap = f"SRv6 → {_first(f['ipv6.dst'])}" + (f" SL={_first(sl)}" if sl else " (no SRH)")
    elif "ipv6.routing" in protos or "ipv6.routing.srh" in protos:
        encap = f"IPv6+SRH SL={_first(f['ipv6.routing.segleft'])}"
    else:
        encap = "IPv4" if v4 else ("IPv6" if f["ipv6.src"] else col or "L2")
    return (src, dst, proto), encap, bool(cp)


def endpoint_macs(lab: core.Lab) -> dict:
    """Data-plane MAC of every link endpoint (SR Linux uses its own MAC, not the veth's)."""
    out = {}
    for node, spec in lab.nodes.items():
        ifs = [(l.a_if if l.a == node else l.b_if) for l in lab.links if node in (l.a, l.b)]
        if spec["kind"] == "srl":
            for i in ifs:
                name = "ethernet-" + i[1:].replace("-", "/")
                r = core.run(lab, node, f"info from state interface {name} ethernet hw-mac-address | as json")
                try:
                    out[(node, i)] = {json.loads(r.stdout)["hw-mac-address"].lower()}
                except (ValueError, KeyError):
                    out[(node, i)] = set()
        else:
            try:
                r = core.sh(["nsenter", "-t", str(core.pid(lab, node)), "-n", "ip", "-j", "link"], timeout=10)
                macs = {x["ifname"]: x.get("address", "") for x in json.loads(r.stdout or "[]")}
            except (core.LabError, ValueError):
                macs = {}
            for i in ifs:
                out[(node, i)] = {macs.get(i, "").lower()} - {""}
            # every other MAC the node owns (bridges, SVIs, the L3 VNI, VRFs): routed frames leave with
            # one of these, not the link interface's own MAC (#46). Keyed (node, "*"): not a link end.
            out[(node, "*")] = {m.lower() for m in macs.values() if m and m != "00:00:00:00:00:00"}
    return out


class Direction:
    """Which end of a link sent a frame.

    A frame whose source MAC is one of the link's own ends is easy. Through a switch, the source MAC
    belongs to some other node (the host that sent it), so the sender is the end nearer that node.
    """
    def __init__(self, lab: core.Lab, macs: dict, blocked: set | None = None):
        self.blocked = blocked or set()   # (node, iface) of STP-blocking switch ports: they never send
        owners: dict = {}
        for (node, _), ms in macs.items():
            for m in ms:
                owners.setdefault(m, set()).add(node)
        # a MAC on several nodes (an EVPN anycast gateway, a VRRP virtual MAC) says nothing about who sent
        self.owner = {m: next(iter(ns)) for m, ns in owners.items() if len(ns) == 1}
        adj: dict = {}
        for l in lab.links:
            adj.setdefault(l.a, set()).add(l.b)
            adj.setdefault(l.b, set()).add(l.a)
        self.dist = {}
        for start in lab.nodes:
            seen, frontier, d = {start: 0}, [start], 0
            while frontier:
                d += 1
                nxt = []
                for n in frontier:
                    for m in adj.get(n, ()):
                        if m not in seen:
                            seen[m] = d
                            nxt.append(m)
                frontier = nxt
            self.dist[start] = seen

    def __call__(self, link: core.Link, mac: str, mac_a: set, mac_b: set, dst: str = "") -> str:
        if mac in mac_a:
            return "ab"
        if mac in mac_b:
            return "ba"
        # a routed frame's source is the router's SVI / gateway / L3 VNI MAC, so look at who owns it,
        # and at who the frame is addressed to (#46)
        src = self.owner.get(mac)
        if src in (link.a, link.b) and link.a != link.b:
            return "ab" if src == link.a else "ba"
        to = self.owner.get(dst) if dst else None
        if dst and (dst in mac_b or to == link.b) and to != link.a:
            return "ab"
        if dst and (dst in mac_a or to == link.a) and to != link.b:
            return "ba"
        if (link.a, link.a_if) in self.blocked:
            return "ba"
        if (link.b, link.b_if) in self.blocked:
            return "ab"
        src = self.owner.get(mac)
        if src:
            da, db = self.dist[src].get(link.a, 1e9), self.dist[src].get(link.b, 1e9)
            if da != db:
                return "ab" if da < db else "ba"
        return "ba" if mac_a else "ab"


class LabCapture(threading.Thread):
    """Every link of a lab, read by one thread: a raw socket per link on endpoint a, each frame parsed
    by pktparse (the same fields tshark gives). Replaces a tshark per link, which cost ~150 MB each."""
    def __init__(self, owner: "LabFlows", links: list, macs: dict):
        super().__init__(daemon=True)
        self.owner, self.links, self.macs = owner, links, macs
        self.running = True

    def run(self):
        lab = self.owner.lab
        socks = {}
        for link in self.links:
            try:
                socks[open_capture(core.pid(lab, link.a), link.a_if)] = link
            except (OSError, core.LabError):
                continue   # node or interface gone: the overlay shows that link idle
        try:
            while self.running and socks:
                ready, _, _ = select.select(list(socks), [], [], 0.5)
                for s in ready:
                    link = socks[s]
                    try:
                        while True:
                            self.handle(link, read_frame(s)[0])
                    except BlockingIOError:
                        pass
                    except OSError as e:
                        if e.errno != errno.ENETDOWN:   # a link pulled down comes back up on the same socket
                            s.close()
                            del socks[s]
        finally:
            for s in socks:
                s.close()

    def handle(self, link, frame: bytes):
        f = parse_frame(frame)
        mac_a, mac_b = self.macs.get((link.a, link.a_if), set()), self.macs.get((link.b, link.b_if), set())
        d = self.owner.direction(link, _first(f["eth.src"]).lower(), mac_a, mac_b, _first(f.get("eth.dst") or "").lower())
        key, encap, cp = classify(f)
        if not key[1]:  # non-IP: attribute to the sending node
            key = (link.a if d == "ab" else link.b, link.b if d == "ab" else link.a, key[2])
        now = time.time()
        self.owner.add(now, link.id, d, key, encap, cp)
        if not cp:
            self.owner.keep_frame(now, link.id, d, key, frame)
            if tgen.MAGIC in frame[:FRAME_KEEP]:   # a crafted packet: follow it by its sequence number
                m = pktparse.marker(frame[:FRAME_KEEP])
                if m:
                    self.owner.add_seq(now, link.id, key, m[0], m[1])
        self.owner.add_l2(now, link, d, _first(f["eth.src"]).lower(), _first(f["eth.dst"]).lower(), _last(f["vlan.id"]), key[2])

    def stop(self):
        self.running = False


class LabFlows:
    def __init__(self, lab: core.Lab):
        self.lab = lab
        self.events: deque = deque(maxlen=200000)
        self.lock = threading.Lock()
        self.last_request = time.time()
        self.addr = {}
        self.addr_time = 0.0
        macs = self._macs()
        self.direction = Direction(lab, macs)
        self.l2: deque = deque(maxlen=20000)   # frames at switch ports, for flood detection
        # the last frame of each flow on each link (its headers), for the big-lab viewer's inspector
        self.frames: dict = {}                 # (flow key, link id) -> deque of (time, dir, first 256 bytes)
        self.seqs: dict = {}                   # crafted flows: (flow key, link id) -> deque of (time, seq)
        self.tags: dict = {}                   # crafted flows: flow key -> marker tag
        self.tag_names = {tgen.tag(f["id"]): f["id"] for f in lab.data.get("flows") or [] if f.get("id")}
        links = {}
        for l in lab.links:
            links.setdefault(l.a, []).append(l)
            links.setdefault(l.b, []).append(l)
        self.switches = {n for n, sp in lab.nodes.items() if sp["kind"] == "host" and len(links.get(n, [])) >= 2}
        self.own_macs = {}
        for (node, _), ms in macs.items():
            self.own_macs.setdefault(node, set()).update(ms)
        self.capture = LabCapture(self, list(lab.links), macs)
        self.capture.start()

    def _macs(self) -> dict:
        return endpoint_macs(self.lab)

    def add(self, ts, link_id, d, key, encap, cp):
        with self.lock:
            self.events.append((ts, link_id, d, key, encap, cp))

    def keep_frame(self, ts, link_id, d, key, frame: bytes):
        with self.lock:
            ring = self.frames.get((key, link_id))
            if ring is None:
                ring = self.frames[(key, link_id)] = deque(maxlen=FRAME_RING)
            ring.append((ts, d, frame[:FRAME_KEEP]))
            if len(self.frames) > 4000:   # forget flows not seen for a minute
                self.frames = {k: v for k, v in self.frames.items() if v[-1][0] > ts - 60}

    def add_seq(self, ts, link_id, key, tag, seq):
        with self.lock:
            self.tags[key] = tag
            ring = self.seqs.get((key, link_id))
            if ring is None:
                ring = self.seqs[(key, link_id)] = deque(maxlen=SEQ_KEEP)
            ring.append((ts, seq))

    def packets(self, flow_id: str) -> list[dict]:
        """One packet of this flow on each link it crosses, decoded layer by layer (pktparse.layers): the
        same packet everywhere it can be found (same_packet), so the viewer follows one packet hop by hop.
        A link where that packet wasn't kept gives its last one instead, with "same": False."""
        now = time.time()
        with self.lock:
            hits = [(link_id, list(v)) for (key, link_id), v in self.frames.items()
                    if f"{key[0]}>{key[1]}>{key[2]}" == flow_id and v[-1][0] > now - 60]
        per = {}
        for link_id, ring in hits:
            per[link_id] = [(ts, d, pktparse.layers(fr)) for ts, d, fr in ring]
        pick = same_packet({l: [(ts, ly) for ts, _, ly in fr] for l, fr in per.items()})
        out = []
        for link_id, frames in per.items():
            hit = next((f for f in reversed(frames) if pick and fingerprint(f[2]) == pick), None)
            ts, d, ly = hit or frames[-1]
            out.append({"link": link_id, "dir": d, "t": ts, "age": round(now - ts, 1), "layers": ly,
                        "same": hit is not None, "packet": describe(ly), "tg": self._tg_name(ly)})
        return out

    def _tg_name(self, layers: list[dict]):
        m = next((x for x in layers if x["proto"] == "pyite"), None)
        if not m:
            return None
        t = int(dict(m["fields"])["Flow tag"], 16)
        return self.tag_names.get(t, f"0x{t:08x}")

    def add_l2(self, ts, link, d, src, dst, vlan, proto):
        if link.a in self.switches or link.b in self.switches:
            with self.lock:
                self.l2.append((ts, link, d, src, dst, vlan, proto))

    def floods(self, since: float) -> list[dict]:
        """Frames a switch flooded: every broadcast or multicast frame it forwards (out of every other port
        in the VLAN, which may be just one), and a unicast frame it sends out of two or more ports at
        once within FLOOD_GAP (unknown unicast; a known one leaves by one port). Frames the switch sends itself (STP)
        don't count."""
        self.last_request = now = time.time()
        with self.lock:
            evs = [e for e in self.l2 if e[0] > max(since, now - 10)]
        groups: dict = {}
        for ts, link, d, src, dst, vlan, proto in evs:
            sender, receiver = (link.a, link.b) if d == "ab" else (link.b, link.a)
            for sw, role, peer in ((sender, "out", receiver), (receiver, "in", sender)):
                if sw not in self.switches or src in self.own_macs.get(sw, ()):
                    continue
                g = groups.setdefault((sw, src, dst), [])
                g.append((ts, role, peer, vlan, proto))
        out = []
        for (sw, src, dst), items in groups.items():
            items.sort()
            burst = []
            for it in items + [(1e18, "", "", "", "")]:
                if burst and it[0] - burst[-1][0] > FLOOD_GAP:
                    outs = sorted({x[2] for x in burst if x[1] == "out"})
                    ins = [x[2] for x in burst if x[1] == "in"]
                    group = bool(dst) and int(dst[:2], 16) & 1      # broadcast or multicast address
                    if len(outs) >= 2 or (outs and group):           # a known unicast leaves by one port only
                        kind = "broadcast" if dst == "ff:ff:ff:ff:ff:ff" else "multicast" if group else "unknown unicast"
                        vl = next((x[3] for x in burst if x[3]), "")
                        out.append({"ts": burst[0][0], "node": sw, "kind": kind, "src": src, "dst": dst, "vlan": vl,
                                    "proto": burst[0][4], "from": ins[0] if ins else None, "to": [o for o in outs if o not in ins[:1]]})
                    burst = []
                burst.append(it)
        return sorted(out, key=lambda x: x["ts"])

    def name(self, ip: str) -> str:
        if time.time() - self.addr_time > 30:
            self.addr, self.addr_time = core.address_map(self.lab), time.time()
        n = self.addr.get(ip)
        return n["node"] if n else ip

    def snapshot(self, since: float | None = None, until: float | None = None) -> list[dict]:
        """Flows seen in the last WINDOW seconds, or between `since` and `until` (within the last minute:
        the viewer's faults ask for the path before a fault and the path after it)."""
        self.last_request = now = time.time()
        lo = max(since, now - 60) if since else now - WINDOW
        hi = min(until, now) if until else now
        span = max(hi - lo, 0.5)
        with self.lock:
            while self.events and self.events[0][0] < now - 60:
                self.events.popleft()
            recent = [e for e in self.events if lo <= e[0] <= hi]
            seqs = {k: list(v) for k, v in self.seqs.items() if v[-1][0] >= now - LOSS_WINDOW - 2}
            tags = dict(self.tags)
        flows: dict = {}
        for ts, link_id, d, key, encap, cp in recent:
            fl = flows.setdefault(key, {"hops": {}, "cp": cp})
            h = fl["hops"].setdefault((link_id, d), {"link": link_id, "dir": d, "pkts": 0, "encap": {}})
            h["pkts"] += 1
            h["encap"][encap] = h["encap"].get(encap, 0) + 1
        out = []
        for (src, dst, proto), fl in flows.items():
            hops = []
            for h in fl["hops"].values():
                hops.append({"link": h["link"], "dir": h["dir"], "pps": round(h["pkts"] / span, 1),
                             "encap": max(h["encap"], key=h["encap"].get)})
            pps = max(h["pps"] for h in hops)
            s, t = self.name(src), (self.name(dst) if dst else "")
            item = {"id": f"{src}>{dst}>{proto}", "src": src, "dst": dst, "proto": proto,
                    "label": f"{s} → {t} {proto}" if t else f"{s} {proto}",
                    "control": fl["cp"], "pps": pps, "hops": hops}
            key = (src, dst, proto)
            if key in tags:   # crafted: its flow id, and per link what was lost and reordered
                item["tg"] = self.tag_names.get(tags[key], f"0x{tags[key]:08x}")
                stats = seq_stats({l: v for (k, l), v in seqs.items() if k == key}, now)
                for h in hops:
                    if h["link"] in stats:
                        h["seq"] = stats[h["link"]]
            out.append(item)
        return sorted(out, key=lambda x: -x["pps"])

    def stop(self):
        self.capture.stop()


    def crafted_loss(self, src: str, dst: str, src_node: str, dst_node: str, t0: float, t1: float) -> dict | None:
        """A crafted flow (ADR-0015) between two addresses, over a time window: the sequence numbers that
        left the source host between t0 and t1 against those delivered on the destination host's link.
        Exact loss for the viewer's faults: the flow's own packets, numbered, not a probe beside it."""
        with self.lock:
            keys = {k for k in self.tags if k[0] == src and k[1] == dst}
            rings = {(k, l): list(v) for (k, l), v in self.seqs.items() if k in keys}
        if not rings:
            return None
        ends = {}
        for l in self.lab.links:
            for n in (src_node, dst_node):
                if n in (l.a, l.b):
                    ends.setdefault(n, set()).add(l.id)
        sent, got = {}, set()
        for (k, link), frames in rings.items():
            for ts, seq in frames:
                if link in ends.get(src_node, ()) and t0 <= ts <= t1:
                    sent.setdefault(seq, ts)
                if link in ends.get(dst_node, ()):
                    got.add(seq)
        if not sent:
            return None
        order = sorted(sent)
        runs, start, prev = [], None, None
        for q in order:
            if q not in got:
                start = q if start is None else start
            elif start is not None:
                runs.append([start, prev])
                start = None
            prev = q
        if start is not None:
            runs.append([start, order[-1]])
        lost = sum(1 for q in order if q not in got)
        span = max(sent[order[-1]] - sent[order[0]], 0.001)
        pps = (len(order) - 1) / span if len(order) > 1 else 0
        longest = max((b - a + 1 for a, b in runs), default=0)
        return {"sent": len(order), "delivered": len(order) - lost, "lost": lost, "runs": runs[:20],
                "pps": round(pps, 1), "down_s": round(longest / pps, 2) if pps and longest else 0.0,
                "back": not runs or runs[-1][1] != order[-1]}


def crafted_loss(lab: core.Lab, *args) -> dict | None:
    lf = _collector(lab)
    return lf.crafted_loss(*args) if lf else None


def _collector(lab: core.Lab) -> "LabFlows | None":
    """The lab's collector, started on first use; None while its topology is down, so a poll that
    races a Stop doesn't start captures on nodes that are going away."""
    with _lock:
        lf = _collectors.get(lab.id)
    if lf is not None:
        return lf
    if not core.topo_up(lab):
        return None
    with _lock:
        lf = _collectors.get(lab.id)
        if lf is None:
            lf = _collectors[lab.id] = LabFlows(lab)
    return lf


def snapshot(lab: core.Lab, since: float | None = None, until: float | None = None) -> list[dict]:
    lf = _collector(lab)
    return lf.snapshot(since, until) if lf else []


def _innermost(layers: list[dict]):
    ip = max((i for i, x in enumerate(layers) if x["proto"] in ("ipv4", "ipv6")), default=None)
    if ip is None:
        return None, None
    l4 = next((x for x in layers[ip + 1:] if x["proto"] in ("tcp", "udp", "icmp", "icmpv6")), None)
    return layers[ip], l4


def seq_stats(per_link: dict, now: float) -> dict:
    """per_link: {link: [(time, seq), ...]} of one crafted flow -> {link: {first, last, expected, seen,
    lost, reordered}}. Every link is counted over the same sequence range: the packets first seen
    anywhere between LOSS_WINDOW + IN_FLIGHT and IN_FLIGHT seconds ago, so the first link that
    reports loss is where it happened."""
    first: dict = {}
    for frames in per_link.values():
        for ts, seq in frames:
            if seq not in first or ts < first[seq]:
                first[seq] = ts
    window = [q for q, ts in first.items() if now - LOSS_WINDOW - IN_FLIGHT <= ts <= now - IN_FLIGHT]
    if not window:
        return {}
    lo, hi = min(window), max(window)
    out = {}
    for link, frames in per_link.items():
        seen, top, reord = set(), -1, 0
        for _, seq in sorted(frames, key=lambda x: x[0]):
            if lo <= seq <= hi:
                if seq < top and seq not in seen:
                    reord += 1
                seen.add(seq)
                top = max(top, seq)
        exp = hi - lo + 1
        out[link] = {"first": lo, "last": hi, "expected": exp, "seen": len(seen), "lost": exp - len(seen),
                     "reordered": reord}
    return out


def fingerprint(layers: list[dict]):
    """What stays the same for one packet on every link: the innermost IP header's addresses and ID, and
    its TCP sequence and acknowledgment (or UDP ports and length). TTLs, labels and tunnels change.
    A crafted packet (ADR-0015) is simply its marker's flow tag and sequence number."""
    m = next((x for x in layers if x["proto"] == "pyite"), None)
    if m:
        f = dict(m["fields"])
        return f"pyite|{f['Flow tag']}|{f['Sequence']}"
    ip, l4 = _innermost(layers)
    if not ip:
        return None
    f = dict(ip["fields"])
    keep = [ip["title"], f.get("Identification", "")]
    if l4:
        g = dict(l4["fields"])
        keep += [l4["proto"]] + [g.get(k, "") for k in ("Source port", "Destination port", "Sequence",
                                                        "Acknowledgment", "Length", "Identifier")]
    return "|".join(map(str, keep))


def same_packet(per_link: dict):
    """per_link: {link: [(time, layers), ...]} -> the fingerprint of the packet seen on the most links
    (the newest of those), or None."""
    seen: dict = {}
    for link, frames in per_link.items():
        for ts, ly in frames:
            fp = fingerprint(ly)
            if fp:
                links, newest = seen.get(fp, (set(), 0))
                links.add(link)
                seen[fp] = (links, max(newest, ts))
    if not seen:
        return None
    return max(seen, key=lambda fp: (len(seen[fp][0]), seen[fp][1]))


def describe(layers: list[dict]) -> str:
    """The packet's name for the learner: 'IPv4 id 0x1a2b · TCP seq 12345'."""
    ip, l4 = _innermost(layers)
    if not ip:
        return ""
    m = next((x for x in layers if x["proto"] == "pyite"), None)
    if m:
        return f"seq {dict(m['fields'])['Sequence']}"
    f = dict(ip["fields"])
    s = {"ipv4": "IPv4", "ipv6": "IPv6"}[ip["proto"]]
    if "Identification" in f:
        s += f" id {f['Identification']}"
    if l4 and l4["proto"] == "tcp":
        s += f" · TCP seq {dict(l4['fields']).get('Sequence', '')}"
    return s


def packets(lab: core.Lab, flow_id: str) -> list[dict]:
    lf = _collector(lab)
    return lf.packets(flow_id) if lf else []


def floods(lab: core.Lab, since: float) -> dict:
    lf = _collector(lab)
    return {"now": time.time(), "floods": lf.floods(since) if lf else []}


_REAPER_STOP = threading.Event()


def _reaper():
    # an Event wait, not time.sleep: a test that patches time.sleep to a no-op must not turn this into a
    # busy loop that holds _lock and the GIL in every later test of the process (Gitea #2819)
    while not _REAPER_STOP.wait(5):
        with _lock:
            for lab_id, lf in list(_collectors.items()):
                if time.time() - lf.last_request > IDLE_STOP:
                    lf.stop()
                    del _collectors[lab_id]


def stop(lab_id: str):
    with _lock:
        lf = _collectors.pop(lab_id, None)
    if lf:
        lf.stop()


threading.Thread(target=_reaper, daemon=True).start()

"""Cloud path (ADR-0020; the Cloud area plan's V1): one flow, source to destination, as the lab's own nodes decide it.

Pick a source (a VM or another endpoint node), a destination (a node, or an address typed in) and a protocol and
port, then Trace. The tab lists each cloud construct the flow meets, in the order the nodes ran them: route table,
network ACL, security group, transit gateway route table, gateway and appliance, each with the one entry that
matched (never the whole table) and pass or drop. The hop that dropped it is marked "decided here".

How (all from the lab's own nodes, tiny traffic):
  1. `ip route get <destination>` on the source, then, across each link (lab.links, through plain bridges such as a
     zone host), on the next node `ip route get <destination> from <source> iif <port>`. That lookup honors the
     node's ip rules, so it names the route table the subnet's rule picked (a VPC router), or the VRF's table (a
     transit gateway hub). The same command prints the node's ip rules and the routes that cover the destination
     (`ip route show table all match <destination>`): the matched entry is the longest of them in that table.
  2. A trace table of its own, `table inet pyite_trace_<token>`, on every node the lookups reached: a prerouting
     chain at priority -350 (before raw) that sets `meta nftrace set 1` for this flow's first packet only (a TCP
     SYN, an ICMP echo request, or the UDP datagram to the port) and an empty postrouting chain at 500 (after the
     source NAT), which shows the packet's way out and its addresses after any NAT. `nft monitor trace` runs in the
     background for at most 15 s into /tmp/pyite-trace-<token>.txt.
  3. ONE probe sent by the source: a TCP connect with a 1 s timeout (bash /dev/tcp: one SYN), one ping, or one UDP
     datagram. The same trace tables also mark the reply's first packet (see the reply, below).
  4. Each node's trace is read and the trace table deleted at once (also on errors: a cleanup command per node, and
     the background monitor deletes its own table when it stops).
  A flow whose destination a gateway translates (an elastic IP address) can't be followed by lookups alone: the
  trace shows where the gateway sent it and to which address, and a second round (one more probe) traces the nodes
  past it. At most three rounds.
The trace's rule comments name the AWS objects: cloudsync writes them in AWS words (sg.py: "<group> inbound: TCP
80, source sg-…"; nacl.py: "rule 100 deny: …", and the nacl chain's jumps "leaves <subnet> (<cidr>): <acl>
outbound"). With cloudsync, `cloudsync export` (_cloud.cloud_map) also says which chain is which security group or
network ACL, which kernel table is which route table, which VRF is which transit gateway route table and which
router port is which VM's network interface. A lab built by hand (cloud-foundations' troubleshooting lab) has no
export: names come from the rule comments, the chain names (sg_app_in: sg-app) and /etc/iproute2/rt_tables.

Roles: with the export, VPC routers and transit gateway hubs are the export's; a VM the flow crosses is an appliance;
other nodes it crosses are gateways (internet, NAT, load balancer). Without it, a node is a router if the `routers`
option lists it, else if it has a subnet-style ip rule (`iif <port> lookup <table>`) or its label says router or VPC.

The reply (destination back to source) is traced in the same round: each trace table has a second pair of rules
for the reply's first packet (a SYN-ACK or a refused port's RST, an echo reply), on the nodes the reply's own
lookups reach (from `ip route get <source>` on the destination). Its hops are listed on their own, also with only the
entry that matched: a stateful security group passes a reply by connection tracking (`ct state
established,related accept`: "reply of an allowed connection"); a stateless network ACL needs a rule of its own for
it (the ephemeral ports), the classic fault. The verdict covers both ways ("The request arrives; the reply is
dropped by …"). UDP: one datagram, no reply.

IPv6: pick IP IPv6 (or type an IPv6 address). A node's IPv6 address is asked of the node (`ip -o -6 addr show scope
global`: cloudsync's export and the address plan list IPv4), the lookups are `ip -6 route get`, `ip -6 rule show`,
`ip -6 route show table all match`, the probe TCP or ICMPv6 over IPv6, the trace rules `ip6 daddr …`.

FRR: on a node that runs FRR (core.is_frr) where the route that decides is FRR's (its kernel route has a routing
protocol of FRR's: bgp, or 196 for FRR's static routes; cloudsync's transit gateway routes are plain kernel routes and
stay the kernel's), the hop shows FRR's entry: `vtysh -c 'show ip route [vrf <vrf>] <dst> json'` (`show ipv6 route`)
and, for BGP, `show bgp [vrf <vrf>] ipv4 unicast <dst> json` for the peer it came from.

IPsec tunnels (XFRM interfaces, as cloudsync builds a site-to-site VPN on a hub and the data center's router builds
its side): a route out of one leads to the node holding the tunnel's far outside address (`ip xfrm policy` on both
ends, the address plan), into its tunnel interface with the same if_id; the trace follows the inner packet.

Options: `api` (the node running cloudsync, default api), `routers` (nodes to treat as VPC routers in a lab without
cloudsync, when the rule above can't tell).

Troubleshooting labs: the answer is evidence (tabs.answer drops the verdict; the renderer draws no red marks).
"""
from __future__ import annotations

import ipaddress
import json
import re
import secrets
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field

from .. import core
from . import Provider, TabError
from . import _cloud

TRACE = "pyite_trace"
MONITOR_S = 60          # the background `nft monitor trace` stops by itself after this (the collect removes the table sooner)
MAX_HOPS = 16
MAX_ROUNDS = 3
PROTOS = ("tcp", "udp", "icmp")
_locks: dict[str, threading.Lock] = {}
_locks_lock = threading.Lock()


# ---------------------------------------------------------------- the commands (the capture script runs these too)

def is6(addr: str) -> bool:
    return ":" in addr


def norm(addr: str) -> str:
    """An address as the kernel and nft print it (IPv6 compressed); anything else unchanged."""
    try:
        return str(ipaddress.ip_address(addr))
    except ValueError:
        return addr


def _set(addrs) -> str:
    a = sorted(set(addrs))
    return a[0] if len(a) == 1 else "{ " + ", ".join(a) + " }"


def match_words(proto: str, dsts, port) -> str:
    """The nft words that pick this flow's first packet. Matched on the destination only: a NAT gateway on the way
    changes the source (the trace is filtered by source when it is read)."""
    ds = sorted(set(dsts))
    f, d = ("ip6" if is6(ds[0]) else "ip"), _set(ds)
    if proto == "tcp":
        return f"{f} daddr {d} tcp dport {port} tcp flags & (syn | ack) == syn"
    if proto == "udp":
        return f"{f} daddr {d} udp dport {port}"
    return f"{f} daddr {d} icmpv6 type echo-request" if f == "ip6" else f"{f} daddr {d} icmp type echo-request"


def reply_words(proto: str, dsts, srcs, port) -> list[str]:
    """The nft words that pick the reply's first packet (a SYN-ACK, or the RST of a refused port; an echo reply):
    one rule by the destination's address as the reply's source, one by the source's address as the reply's
    destination, so a gateway that translated either side still leaves one of them to match. UDP: no reply (the
    probe is one datagram)."""
    if proto == "udp":
        return []
    f = "ip6" if is6(sorted(dsts)[0]) else "ip"
    l4 = f"tcp sport {port} tcp flags & (syn | rst) != 0" if proto == "tcp" else \
        ("icmpv6 type echo-reply" if f == "ip6" else "icmp type echo-reply")
    return [f"{f} saddr {_set(dsts)} {l4}", f"{f} daddr {_set(srcs)} {l4}"]


def trace_start_cmd(match, token: str) -> str:
    """The trace table: one prerouting rule per match (the request's, and the reply's), each `meta nftrace set 1`."""
    t, f = f"{TRACE}_{token}", f"/tmp/pyite-trace-{token}.txt"
    rules = "".join(f"nft 'add rule inet {t} pre {m} meta nftrace set 1' && "
                    for m in ([match] if isinstance(match, str) else match))
    return (f"nft add table inet {t} && "
            f"nft 'add chain inet {t} pre {{ type filter hook prerouting priority -350; policy accept; }}' && "
            f"nft 'add chain inet {t} post {{ type filter hook postrouting priority 500; policy accept; }}' && "
            f"{rules}"
            f"{{ setsid sh -c 'timeout {MONITOR_S} nft monitor trace > {f} 2>&1; nft delete table inet {t} 2>/dev/null'"
            f" </dev/null >/dev/null 2>&1 & }} && sleep 0.5 && echo trace-on")


def collect_cmd(token: str) -> str:
    t, f = f"{TRACE}_{token}", f"/tmp/pyite-trace-{token}.txt"
    return f"sleep 0.2; cat {f} 2>/dev/null; rm -f {f}; nft delete table inet {t} 2>/dev/null; true"


def cleanup_cmd(token: str) -> str:
    return f"nft delete table inet {TRACE}_{token} 2>/dev/null; rm -f /tmp/pyite-trace-{token}.txt; true"


def probe_cmd(proto: str, dst: str, port) -> str:
    if proto == "tcp":
        return f"timeout 1 bash -c 'exec 3<>/dev/tcp/{dst}/{port}' 2>&1; echo \"rc=$?\""
    if proto == "udp":
        return f"bash -c 'echo pyite > /dev/udp/{dst}/{port}' 2>&1; echo \"rc=$?\""
    return f"ping {'-6 ' if is6(dst) else ''}-c 1 -W 1 {dst} 2>&1; echo \"rc=$?\""


def _ip(addr: str) -> str:
    return "ip -6" if is6(addr) else "ip"


def source_cmd(dst: str) -> str:
    return f"{_ip(dst)} route get {dst} 2>&1; echo \"rc=$?\""


def hop_cmd(dst: str, src: str, iif: str) -> str:
    ip = _ip(dst)
    return (f"ip -o -d link show 2>&1; echo ---; {ip} route get {dst} from {src} iif {iif} 2>&1; echo \"rc=$?\"; "
            f"echo ---; {ip} rule show 2>&1; echo ---; {ip} route show table all match {dst} 2>&1")


def addr6_cmd() -> str:
    """A node's global IPv6 addresses (cloudsync's export and the lab's address plan list IPv4 only)."""
    return "ip -o -6 addr show scope global 2>&1"


def links_cmd() -> str:
    """A node's interfaces alone: where a VLAN subinterface's tagged frames come out on the link's far end."""
    return "ip -o -d link show 2>&1"


def tunnel_cmd() -> str:
    """A node's IPsec tunnel interfaces (XFRM) and policies: which tunnel goes to which outside address."""
    return "ip -o -d link show type xfrm 2>&1; echo ---; ip xfrm policy 2>&1"


def frr_cmd(vrf: str, dst: str) -> str:
    """FRR's route for the destination, and BGP's paths for it (the peer it came from)."""
    v = f" vrf {vrf}" if vrf else ""
    af, rib = ("ipv6", "ipv6") if is6(dst) else ("ipv4", "ip")
    return f"vtysh -c 'show {rib} route{v} {dst} json' -c 'show bgp{v} {af} unicast {dst} json' 2>&1"


# ---------------------------------------------------------------- parsing (pure)

def _rc(text: str) -> int | None:
    m = re.search(r"^rc=(\d+)\s*$", text, re.M)
    return int(m.group(1)) if m else None


ROUTE_TYPES = ("unicast", "local", "broadcast", "blackhole", "unreachable", "prohibit", "throw", "multicast",
               "anycast", "nat")


def parse_route_get(text: str) -> dict:
    """`ip route get …` (+ rc=N): {ok, type, dst, via, dev, src, table, error}."""
    body = "\n".join(l for l in text.splitlines() if not l.startswith("rc=")).strip()
    rc = _rc(text)
    first = body.splitlines()[0] if body else ""
    if rc not in (0, None) or first.startswith(("RTNETLINK", "Error")) or not first:
        err = re.sub(r"^RTNETLINK answers:\s*", "", first).strip() or "no answer"
        return {"ok": False, "type": "", "error": err}
    w = first.split()
    typ = w[0] if w[0] in ROUTE_TYPES else "unicast"
    words = w[1:] if typ != "unicast" or w[0] == "unicast" else w
    out = {"ok": typ in ("unicast", "local"), "type": typ, "dst": words[0] if words else "", "line": first}
    for k in ("via", "dev", "src", "table", "iif", "from"):
        if k in w:
            out[k] = w[w.index(k) + 1]
    if not out["ok"]:
        out["error"] = typ
    return out


def parse_links(text: str) -> dict:
    """`ip -o -d link show`: {ifname: {master, slave: bridge|vrf|"", kind: bridge|vrf|xfrm|vlan|"", table, parent,
    if_id, vlan}} (an XFRM interface is an IPsec tunnel: its parent is the port its outer packets use; an 802.1Q
    subinterface carries its tag on its parent's link)."""
    out = {}
    for line in text.splitlines():
        m = re.match(r"^\d+:\s+([^:@\s]+)(?:@\S+)?:\s", line)
        if not m:
            continue
        d = {"master": "", "slave": "", "kind": "", "table": ""}
        mp = re.match(r"^\d+:\s+[^:@\s]+@([^:\s]+):", line)
        if mp and mp.group(1) != "NONE":
            d["parent"] = mp.group(1)
        mx = re.search(r"\sxfrm if_id (\S+)", line)
        if mx:
            try:
                d["kind"], d["if_id"] = "xfrm", int(mx.group(1), 0)
            except ValueError:
                d["kind"] = "xfrm"
        mv = re.search(r"\svlan protocol \S+ id (\d+)", line)
        if mv:
            d["kind"], d["vlan"] = "vlan", int(mv.group(1))
        mm = re.search(r"\smaster (\S+)", line)
        if mm:
            d["master"] = mm.group(1)
        if re.search(r"\bbridge_slave\b", line):
            d["slave"] = "bridge"
        elif re.search(r"\bvrf_slave\b", line):
            d["slave"] = "vrf"
        if d["kind"] in ("xfrm", "vlan"):
            pass
        elif re.search(r"\svrf table (\d+)", line):
            d["kind"], d["table"] = "vrf", re.search(r"\svrf table (\d+)", line).group(1)
        elif re.search(r"\sbridge forward_delay\b|\sbridge\s", line) and not d["slave"]:
            d["kind"] = "bridge"
        out[m.group(1)] = d
    return out


def parse_rules(text: str) -> list[dict]:
    """`ip rule show`: [{pref, from, to, iif, fwmark, action, table}] in order."""
    out = []
    for line in text.splitlines():
        m = re.match(r"^(\d+):\s+(.*)$", line.strip())
        if not m:
            continue
        w = m.group(2).split()
        r = {"pref": int(m.group(1)), "from": "all", "to": "", "iif": "", "fwmark": "", "action": "", "table": "",
             "line": line.strip()}
        i = 0
        while i < len(w):
            k = w[i]
            if k == "not":
                r["not"] = True
                i += 1
                continue
            if k in ("from", "to", "iif", "fwmark", "oif", "ipproto", "dport", "sport", "l3mdev", "priority"):
                if k == "l3mdev":
                    r["l3mdev"] = True
                    i += 1
                    continue
                r[k] = w[i + 1] if i + 1 < len(w) else ""
                i += 2
                continue
            if k == "lookup":
                r["action"], r["table"] = "lookup", w[i + 1] if i + 1 < len(w) else ""
                if r["table"] == "[l3mdev-table]":   # a VRF's ports look up the VRF's own table
                    r["l3mdev"] = True
                i += 2
                continue
            if k in ("blackhole", "unreachable", "prohibit"):
                r["action"] = k
            i += 1
        out.append(r)
    return out


def parse_routes(text: str, v6: bool | None = None) -> list[dict]:
    """`ip route show table all match D` (or `ip -6 …`): [{type, prefix, table, via, dev, proto, line}]. A
    multipath route's `nexthop` lines are left out (FRR's answer lists its next hops)."""
    out = []
    for line in text.splitlines():
        w = line.split()
        if not w or line.startswith(("RTNETLINK", "Error")):
            continue
        typ = w[0] if w[0] in ROUTE_TYPES else "unicast"
        rest = w[1:] if w[0] in ROUTE_TYPES else w
        if not rest:
            continue
        six = v6 if v6 is not None else ":" in line
        if rest[0] == "default":
            p = "::/0" if six else "0.0.0.0/0"
        else:
            p = rest[0] if "/" in rest[0] else rest[0] + ("/128" if ":" in rest[0] else "/32")
        try:
            ipaddress.ip_network(p, strict=False)
        except ValueError:
            continue
        r = {"type": typ, "prefix": str(ipaddress.ip_network(p, strict=False)), "table": "main", "via": "", "dev": "",
             "proto": "", "line": line.strip()}
        for k in ("table", "via", "dev", "proto"):
            if k in w:
                r[k] = w[w.index(k) + 1]
        out.append(r)
    return out


def parse_hop(text: str, v6: bool | None = None) -> dict:
    """hop_cmd's four parts."""
    parts = (text.split("\n---\n") + ["", "", "", ""])[:4]
    return {"links": parse_links(parts[0]), "route": parse_route_get(parts[1]), "rules": parse_rules(parts[2]),
            "routes": parse_routes(parts[3], v6)}


TRACE_RX = re.compile(r"^trace id (\S+) (\S+) (\S+) (\S+) (.*)$")


def _fields(pkt: str) -> dict:
    d = {}
    for k, rx in (("iif", r'\biif "?([^"\s]+)"?'), ("oif", r'\boif "?([^"\s]+)"?'),
                  ("saddr", r"\bip6? saddr (\S+)"), ("daddr", r"\bip6? daddr (\S+)")):
        m = re.search(rx, pkt)
        if m:
            d[k] = norm(m.group(1)) if k in ("saddr", "daddr") else m.group(1)
    return d


def parse_trace(text: str) -> list[dict]:
    """`nft monitor trace` lines: [{id, family, table, chain, ev: packet|rule|verdict|policy, ...}] in order.
    A rule event has `rule` (its text, comment removed), `comment` and `verdict` (accept, drop, continue, jump X,
    return); a verdict/policy event has `verdict`; a packet event has iif, oif, saddr, daddr."""
    out = []
    for line in text.splitlines():
        m = TRACE_RX.match(line.strip())
        if not m:
            continue
        tid, fam, table, chain, rest = m.groups()
        e = {"id": tid, "family": fam, "table": table, "chain": chain}
        if rest.startswith("packet:"):
            e.update(ev="packet", **_fields(rest))
        elif rest.startswith("rule "):
            mm = re.match(r"^rule (.*?)\s*\(verdict ([^)]*)\)\s*$", rest)
            body, verdict = (mm.group(1), mm.group(2)) if mm else (rest[5:], "")
            cm = re.search(r'\bcomment "((?:[^"\\]|\\.)*)"', body)
            e.update(ev="rule", verdict=verdict.strip(), comment=cm.group(1) if cm else "",
                     rule=re.sub(r'\s*\bcomment "(?:[^"\\]|\\.)*"', "", body).strip())
        elif rest.startswith("verdict "):
            e.update(ev="verdict", verdict=rest[8:].strip())
        elif rest.startswith("policy "):
            e.update(ev="policy", verdict=rest[7:].strip())
        else:
            continue
        out.append(e)
    return out


def passes(events: list[dict]) -> list[list[dict]]:
    """The trace split into one list per packet pass (trace id), in the order the passes started."""
    by: dict[str, list[dict]] = {}
    for e in events:
        by.setdefault(e["id"], []).append(e)
    return list(by.values())


def entry(evs: list[dict]) -> dict:
    """A pass's arrival (the trace table's pre packet) and departure (its post packet)."""
    pre = next((e for e in evs if e["ev"] == "packet" and e["table"].startswith(TRACE) and e["chain"] == "pre"), {})
    post = next((e for e in evs if e["ev"] == "packet" and e["table"].startswith(TRACE) and e["chain"] == "post"), {})
    return {"pre": pre, "post": post}


def dropped(evs: list[dict]) -> dict | None:
    """The event that dropped the packet: a rule with verdict drop, or a chain's policy drop."""
    for e in evs:
        if e["ev"] in ("rule", "policy", "verdict") and e.get("verdict", "").split()[:1] == ["drop"]:
            return e
    return None


def probe_result(proto: str, text: str) -> dict:
    """{reached: True|False|None, words}: what the source saw."""
    rc = _rc(text)
    if proto == "tcp":
        if rc == 0:
            return {"reached": True, "words": "the connection opened"}
        if "refused" in text.lower():
            return {"reached": True, "words": "refused: the destination answered, but nothing listens on that port"}
        if rc in (124, 143):
            return {"reached": None, "words": "no answer in 1 s"}
        return {"reached": None, "words": (text.strip().splitlines() or ["no answer"])[0][:120]}
    if proto == "icmp":
        return {"reached": True, "words": "it answered the ping"} if rc == 0 else \
            {"reached": None, "words": "no answer to the ping in 1 s"}
    return {"reached": None, "words": "one datagram sent (UDP sends no answer to wait for)"} if rc == 0 else \
        {"reached": None, "words": (text.strip().splitlines() or ["not sent"])[0][:120]}


def parse_addr6(text: str) -> list[tuple[str, str]]:
    """`ip -o -6 addr show scope global`: [(interface, address)] in order."""
    out = []
    for line in text.splitlines():
        m = re.match(r"^\d+:\s+(\S+)\s+inet6\s+([0-9a-fA-F:]+)/\d+", line)
        if m:
            out.append((m.group(1).split("@")[0], norm(m.group(2))))
    return out


def parse_xfrm(text: str) -> dict:
    """tunnel_cmd: {links: {ifname: {...}}, policies: [{dir, src, dst, if_id}]} (src and dst: the tunnel's outside
    addresses, from the policy's template)."""
    a, _, b = text.partition("\n---\n")
    pols, cur = [], None
    for line in b.splitlines():
        if line and not line[0].isspace():
            cur = {"dir": "", "src": "", "dst": "", "if_id": None}
            pols.append(cur)
            continue
        if cur is None:
            continue
        m = re.search(r"\bdir (\S+)", line)
        if m:
            cur["dir"] = m.group(1)
        m = re.search(r"\btmpl src (\S+) dst (\S+)", line)
        if m:
            cur["src"], cur["dst"] = norm(m.group(1)), norm(m.group(2))
        m = re.search(r"\bif_id (\S+)", line)
        if m:
            try:
                cur["if_id"] = int(m.group(1), 0)
            except ValueError:
                pass
    return {"links": parse_links(a), "policies": [p for p in pols if p["dst"]]}


def _json_docs(text: str) -> list:
    dec, out, i = json.JSONDecoder(), [], 0
    while True:
        j = text.find("{", i)
        if j < 0:
            return out
        try:
            doc, i = dec.raw_decode(text, j)
            out.append(doc)
        except ValueError:
            i = j + 1


def parse_frr(text: str) -> dict | None:
    """frr_cmd: FRR's selected route for the destination {prefix, protocol, nexthops: [{ip, dev}], vrf, distance,
    metric} and, for a BGP route, {paths: [{peer, hostname, aspath, best, multipath}]}; None if FRR has none."""
    route, bgp = None, None
    for doc in _json_docs(text):
        if not isinstance(doc, dict):
            continue
        if "paths" in doc:
            bgp = doc
            continue
        for prefix, rs in doc.items():
            if isinstance(rs, list) and "/" in prefix:
                sel = next((r for r in rs if r.get("selected")), None)
                if sel and route is None:
                    route = dict(sel, prefix=prefix)
    if not route:
        return None
    hops = [{"ip": h.get("ip", ""), "dev": h.get("interfaceName", ""),
             "blackhole": bool(h.get("blackhole") or h.get("unreachable"))}
            for h in route.get("nexthops", []) if h.get("active", True)]
    out = {"prefix": route["prefix"], "protocol": route.get("protocol", ""), "nexthops": hops,
           "vrf": route.get("vrfName", ""), "distance": route.get("distance"), "metric": route.get("metric"),
           "paths": []}
    paths = (bgp or {}).get("paths") or []
    if isinstance(paths, dict):
        paths = list(paths.values())
    for p in paths:
        if not isinstance(p, dict):
            continue
        peer = p.get("peer") or {}
        out["paths"].append({"peer": peer.get("peerId", ""), "hostname": peer.get("hostname", ""),
                             "aspath": (p.get("aspath") or {}).get("string", ""),
                             "best": bool((p.get("bestpath") or {}).get("overall")),
                             "multipath": bool(p.get("multipath"))})
    return out


FRR_WORDS = {"bgp": "BGP", "static": "static route", "ospf": "OSPF", "ospf6": "OSPFv3", "isis": "IS-IS",
             "rip": "RIP", "ripng": "RIPng", "babel": "Babel", "eigrp": "EIGRP", "openfabric": "OpenFabric"}
KERNEL_PROTOS = ("", "kernel", "boot", "redirect", "ra", "dhcp")


def frr_entry(fr: dict) -> tuple[str, str]:
    """(entry, detail) for FRR's route: its prefix and next hops, and what put it there (BGP: from which peer)."""
    hops = ", ".join("blackhole" if h["blackhole"] else
                     " ".join(x for x in (f"via {h['ip']}" if h["ip"] else "", f"dev {h['dev']}" if h["dev"] else "")
                              if x) for h in fr["nexthops"]) or "?"
    entry = f"{fr['prefix']} {hops}"
    what = FRR_WORDS.get(fr["protocol"], fr["protocol"])
    used = [p for p in fr["paths"] if p["best"] or p["multipath"]]
    if fr["protocol"] == "bgp" and used:
        peers = ", ".join(f"{p['peer']}" + (f" ({p['hostname']}" + (f", AS path {p['aspath']}" if p["aspath"] else "")
                                            + ")" if p["hostname"] else f" (AS path {p['aspath']})" if p["aspath"]
                                            else "") for p in used)
        return entry, f"FRR's route: BGP, peer{'s' if len(used) > 1 else ''} {peers}"
    return entry, f"FRR's route: {what}"


# ---------------------------------------------------------------- the lab: roles, names, addresses

def _in(addr: str, net: str) -> bool:
    try:
        return ipaddress.ip_address(addr) in ipaddress.ip_network(net, strict=False)
    except ValueError:
        return False


@dataclass
class Ctx:
    """What the tab knows about the lab: the export (or None), address book, roles, link peers."""
    lab: object
    opts: dict
    cmap: dict | None
    peers: dict = field(default_factory=dict)      # (node, port) -> (node, port)
    addrs: dict = field(default_factory=dict)      # address -> node
    node_addr: dict = field(default_factory=dict)  # node -> its data address
    vms: set = field(default_factory=set)
    ends: dict = field(default_factory=dict)       # address -> node, loopbacks too (a tunnel's outside address)

    def label(self, node: str) -> str:
        return (self.lab.nodes.get(node) or {}).get("label") or node

    def role(self, node: str, hop: dict | None = None) -> str:
        """router | hub | appliance | gateway."""
        m = self.cmap
        if m:
            if node in {t.get("hub") for t in m.get("transit_gateways", [])}:
                return "hub"
            if node in {v.get("router") for v in m.get("vpcs", [])}:
                return "router"
            return "appliance" if node in self.vms else "gateway"
        if node in (self.opts.get("routers") or []):
            return "router"
        if hop and any(r["iif"] and r["action"] == "lookup" and r["table"] not in ("main", "local", "default")
                       for r in hop["rules"]):
            return "router"
        return "router" if re.search(r"\brouter\b|\bVPC\b", self.label(node)) else "gateway"


def context(lab, opts: dict) -> Ctx:
    cmap = _cloud.cloud_map(lab, opts)
    c = Ctx(lab, opts, cmap)
    for l in lab.links:
        c.peers[(l.a, l.a_if)] = (l.b, l.b_if)
        c.peers[(l.b, l.b_if)] = (l.a, l.a_if)
    api = _cloud.api_node(lab, opts)
    ipam = (getattr(lab, "data", None) or {}).get("ipam") or []
    control = [p.get("prefix", "") for p in ipam if api and any(h.get("node") == api for h in p.get("hosts") or [])]
    per: dict[str, list[str]] = {}
    for p in ipam:
        if p.get("prefix") in control:
            continue
        for h in p.get("hosts") or []:
            if h.get("ip") and h.get("node") in lab.nodes:
                c.ends.setdefault(norm(h["ip"]), h["node"])
            if h.get("ip") and h.get("node") in lab.nodes and h.get("iface") != "lo":
                c.addrs.setdefault(norm(h["ip"]), h["node"])
                per.setdefault(h["node"], []).append((norm(h["ip"]), h.get("iface", "")))
    for e in (cmap or {}).get("enis", []):
        if e.get("node") in lab.nodes and e.get("ips"):
            c.vms.add(e["node"])
            for ip in e["ips"]:
                c.addrs[norm(ip)] = e["node"]
            c.node_addr.setdefault(e["node"], norm(e["ips"][0]))
    for n, ips in per.items():   # one interface (a host with secondary addresses too): its first address
        if n not in c.node_addr and len({i for _, i in ips}) == 1:
            c.node_addr[n] = ips[0][0]
    return c


def endpoints(c: Ctx) -> list[dict]:
    """The picker's nodes: VMs first (with the export), then the other single-address nodes."""
    out = []
    for n in c.lab.nodes:
        if n in c.node_addr and (n in c.vms or n not in _cloud_nodes(c)):
            out.append({"value": n, "label": f"{n} ({c.node_addr[n]})",
                        **({"group": "VMs" if n in c.vms else "other nodes"} if c.vms else {})})
    out.sort(key=lambda o: (o.get("group") != "VMs", list(c.lab.nodes).index(o["value"])))
    return out


def _cloud_nodes(c: Ctx) -> set:
    m = c.cmap or {}
    return {v.get("router") for v in m.get("vpcs", [])} | {t.get("hub") for t in m.get("transit_gateways", [])}


# ---------------------------------------------------------------- naming the constructs

def _chains(c: Ctx, node: str) -> dict:
    """chain name -> (kind, name, dir, key) for the cloud constructs on this node (the export's names)."""
    out = {}
    m = c.cmap or {}
    for g in m.get("security_groups", []):
        for d in ("in", "out"):
            ch = (g.get("chains") or {}).get(d)
            if ch:
                out[ch] = ("security group", f"{g.get('name') or g['id']} ({g['id']})", d, ch[:-len(d) - 1])
    for a in m.get("network_acls", []):
        for d in ("in", "out"):
            ch = (a.get("chains") or {}).get(d)
            if ch:
                out[ch] = ("network ACL", a["id"] + (" (the VPC's default network ACL)" if a.get("default") else ""), d,
                           ch[:-len(d) - 1])
    sg = {g["id"]: g.get("name") or g["id"] for g in m.get("security_groups", [])}
    for e in m.get("enis", []):
        if e.get("router") == node and e.get("router_port"):
            names = ", ".join(f"{sg.get(g, g)} ({g})" for g in e.get("groups", [])) or "no group"
            for d in ("in", "out"):
                out[f"{e['router_port']}_{d}"] = ("security group", names, d, f"port:{e['router_port']}:{d}")
    return out


def classify(c: Ctx, node: str, e: dict, chains: dict) -> tuple | None:
    """(kind, name, dir, key) for a trace event's chain, or None for plumbing (base-chain jumps, the trace table)."""
    ch = e["chain"]
    if e["table"].startswith(TRACE):
        return None
    if ch in chains:
        k = chains[ch]
        if k[0] == "security group" and k[3].startswith("port:"):
            return k
        return k
    m = re.match(r"^(sg|nacl|acl)_([A-Za-z0-9_]+?)_(in|out)$", ch)
    if m:   # a lab built by hand: sg_app_in is sg-app's inbound rules
        kind = "security group" if m.group(1) == "sg" else "network ACL"
        nm = f"{m.group(1)}-{m.group(2)}".replace("_", "-")
        return (kind, nm, m.group(3), f"{m.group(1)}_{m.group(2)}")
    if e["ev"] == "rule" and re.match(r"^(leaves|enters) ", e.get("comment", "")):
        mm = re.search(r":\s*(\S+) (inbound|outbound)\s*$", e["comment"])
        if mm:
            aid = mm.group(1)
            return ("network ACL", aid, "out" if mm.group(2) == "outbound" else "in", aid.replace("-", "_"))
    return ("rule", f"{e['family']} {e['table']} {ch}", "", f"{e['table']}/{ch}")


def _groups(c: Ctx, node: str, evs: list[dict]) -> list[dict]:
    """The pass's events grouped into constructs, in order: [{kind, name, dir, events, pre}]."""
    chains = _chains(c, node)
    out: list[dict] = []
    pre = True
    for e in evs:
        if e["ev"] == "packet":
            if e.get("oif") and not e["table"].startswith(TRACE):
                pre = False
            if e["table"].startswith(TRACE) and e["chain"] == "post":
                pre = False
            continue
        k = classify(c, node, e, chains)
        if not k:
            continue
        if e["ev"] in ("verdict", "policy") and e.get("verdict", "").split()[:1] != ["drop"]:
            continue   # a chain's end that passed: noise
        if k[0] == "rule" and e["ev"] == "rule" and not e.get("comment") and \
                e.get("verdict", "").split()[:1] in (["jump"], ["goto"], ["continue"], ["return"]):
            continue   # a base chain's jump into a construct's chain
        key = (k[0], k[3] if not k[3].startswith("port:") else "port", k[2])
        if out and out[-1]["key"] == key or (out and out[-1]["kind"] == k[0] == "security group"
                                              and out[-1]["dir"] == k[2]):
            g = out[-1]
            if k[3].startswith("port:"):
                g["name"] = k[1]
        else:
            g = {"key": key, "kind": k[0], "name": k[1], "dir": k[2], "events": [], "pre": pre}
            out.append(g)
        g["events"].append(e)
    return out


def _pick(evs: list[dict]) -> dict | None:
    """A construct's deciding entry: its drop, else its last rule with a comment, else its last rule."""
    d = dropped(evs)
    if d:
        return d
    rs = [e for e in evs if e["ev"] == "rule" and e.get("comment")]
    if rs:
        return rs[-1]
    rs = [e for e in evs if e["ev"] == "rule"]
    return rs[-1] if rs else None


def _entry_words(e: dict | None) -> str:
    if not e:
        return ""
    if e["ev"] == "rule":
        return e.get("comment") or e.get("rule", "")
    return f"chain {e['chain']}: policy {e.get('verdict', '')}"


CT_RX = re.compile(r"^ct state (established,related|related,established|established)\b.*\baccept$")


def _sg_entry(g: dict) -> str:
    """A security group's entry without the group's name in front (sg.py writes '<group> inbound: TCP 80, …'). A
    stateful group lets a reply through by connection tracking, before any of its rules."""
    e = _pick(g["events"])
    ct = next((x for x in g["events"] if x["ev"] == "rule" and CT_RX.match(x.get("rule", ""))), None)
    if ct and not dropped(g["events"]):
        return f"reply of an allowed connection ({ct['rule']})"
    w = _entry_words(e)
    m = re.search(r"\b(inbound|outbound): (.*)$", w)
    if m and e.get("ev") == "rule" and e.get("verdict", "").split()[:1] != ["drop"]:
        return f"{m.group(1)} rule: {m.group(2)}"
    return w


def _nacl_entry(g: dict) -> tuple[str, str]:
    e = _pick([x for x in g["events"] if not re.match(r"^(leaves|enters) ", x.get("comment", ""))])
    detail = next((x["comment"] for x in g["events"] if re.match(r"^(leaves|enters) ", x.get("comment", ""))), "")
    return _entry_words(e), detail


# ---------------------------------------------------------------- the route decision

def _rule_matches(r: dict, iif: str, src: str, dst: str, links: dict) -> bool:
    if r.get("fwmark") or r.get("not") or r.get("ipproto") or r.get("dport") or r.get("sport") or r.get("oif"):
        return False
    if r.get("l3mdev"):
        return (links.get(iif) or {}).get("slave") == "vrf"
    if r["iif"] and r["iif"] != iif:
        return False
    if r["to"] and r["to"] != "all" and not _in(dst, r["to"]):
        return False
    if r["from"] and r["from"] != "all" and not _in(src, r["from"]):
        return False
    return True


def route_decision(hop: dict, iif: str, src: str, dst: str) -> dict:
    """Which table decided and which entry in it: {ok, table, route (the longest covering route), rule, why}.
    Walks the ip rules as the kernel does (a lookup whose table has no route falls through to the next rule)."""
    links, routes, r = hop["links"], hop["routes"], hop["route"]
    vrf_table = ""
    if (links.get(iif) or {}).get("slave") == "vrf":
        vrf_table = (links.get((links.get(iif) or {}).get("master", "")) or {}).get("table", "")
    for rule in hop["rules"]:
        if not _rule_matches(rule, iif, src, dst, links):
            continue
        if rule["action"] in ("blackhole", "unreachable", "prohibit"):
            return {"ok": False, "table": "", "route": None, "rule": rule,
                    "why": f"no route: ip rule {rule['pref']} ({rule['action']}) ends the lookup"}
        if rule["action"] != "lookup":
            continue
        t = vrf_table if rule.get("l3mdev") else rule["table"]
        cover = [x for x in routes if x["table"] == t or (t == "main" and x["table"] == "main")]
        cover = [x for x in cover if x["type"] not in ("broadcast", "throw")]
        if not cover:
            continue
        best = max(cover, key=lambda x: ipaddress.ip_network(x["prefix"], strict=False).prefixlen)
        ok = best["type"] in ("unicast", "local") and r.get("ok", True)
        return {"ok": ok, "table": t, "route": best, "rule": rule,
                "why": "" if ok else (r.get("error") or best["type"])}
    return {"ok": bool(r.get("ok")), "table": r.get("table", "main"), "route": None, "rule": None,
            "why": "" if r.get("ok") else f"no route for {dst}" + (f" ({r['error']})" if r.get("error") else "")}


def _tables_tried(hop: dict, iif: str, src: str, dst: str) -> list[str]:
    out = []
    for rule in hop["rules"]:
        if _rule_matches(rule, iif, src, dst, hop["links"]) and rule["action"] == "lookup" and not rule.get("l3mdev") \
                and rule["table"] not in ("local", "default") and rule["table"] not in out:
            out.append(rule["table"])
        if _rule_matches(rule, iif, src, dst, hop["links"]) and rule["action"] in ("blackhole", "unreachable",
                                                                                    "prohibit"):
            break
    return out


def _rt_name(rt: dict) -> str:
    label = rt.get("name") or ("the VPC's main route table" if rt.get("main") else "")
    return f"{label} ({rt['id']})" if label else rt["id"]


def frr_owned(c: Ctx, node: str, hop: dict, iif: str, src: str, dst: str) -> bool:
    """FRR put the route that decides here (a BGP route, FRR's static route), so FRR's table says more than the
    kernel's: the node runs FRR and the kernel route's protocol is no kernel's or cloudsync's own."""
    if not core.is_frr((c.lab.nodes.get(node) or {}).get("kind")):
        return False
    best = route_decision(hop, iif, src, dst)["route"]
    return bool(best) and best["type"] == "unicast" and best.get("proto", "") not in KERNEL_PROTOS


def route_vrf(hop: dict, iif: str) -> str:
    li = hop["links"].get(iif) or {}
    return li.get("master", "") if li.get("slave") == "vrf" else ""


def route_hop(c: Ctx, node: str, iif: str, src: str, dst: str, hop: dict, role: str, nexthop: str,
              frr: dict | None = None) -> dict:
    d = route_decision(hop, iif, src, dst)
    m = c.cmap or {}
    t, best = d["table"], d["route"]
    kind = "transit gateway route table" if role == "hub" else "route table"
    name, entry, detail = t or "main", "", ""
    if role == "hub":
        vrf = (hop["links"].get(iif) or {}).get("master", "")
        tr = next((x for x in m.get("tgw_route_tables", []) if x.get("hub") == node and
                   (x.get("vrf") == vrf or str(x.get("table")) == str(t))), None)
        if tr:
            name = f"{tr['name']} ({tr['id']})" if tr.get("name") else tr["id"]
            if best:
                rt = next((x for x in tr.get("routes", []) if x.get("dst") == best["prefix"]), None)
                if rt:
                    entry = f"{rt['dst']} → {rt.get('attachment') or 'blackhole'}" + \
                        (f" ({rt['resource']}, {rt['origin']})" if rt.get("resource") else f" ({rt.get('origin', '')})")
        else:
            name = f"VRF {vrf or t}"
    else:
        rt = next((x for x in m.get("route_tables", []) if x.get("router") == node and
                   (str(x.get("table")) == str(t) or x.get("kernel_name") == t)), None)
        if rt:
            name = _rt_name(rt)
            if best:
                r2 = next((x for x in rt.get("routes", []) if x.get("dst") == best["prefix"]), None)
                if r2:
                    entry = f"{r2['dst']} → {r2['target'] or r2['target_type']}"
        elif not m and t == "main" and d["rule"] and d["rule"]["to"] and d["rule"]["to"] != "all" and best:
            name, entry = "local route", f"{d['rule']['to']} → local"   # the VPC's own range, before any table
        elif m and t == "main" and best:
            vpc = next((v for v in m.get("vpcs", []) if v.get("router") == node and
                        any(_in(dst, x) for x in v.get("cidrs", []))), None)
            if vpc:
                cidr = next(x for x in vpc["cidrs"] if _in(dst, x))
                name, entry = f"local route of {vpc.get('name') or vpc['id']}", f"{cidr} → local"
            elif best["type"] == "unicast" and not best["via"] and best["dev"] and \
                    ipaddress.ip_network(best["prefix"]).prefixlen == (128 if is6(dst) else 32):
                # a VM address behind its port (the export lists the VPC's IPv4 ranges only): the VPC's local route
                v = next((v for v in m.get("vpcs", []) if v.get("router") == node), None)
                name = f"local route of {v.get('name') or v['id']}" if v else "local route"
    if best and frr and frr["protocol"] not in ("kernel", "connected", "local"):
        entry, detail = frr_entry(frr)       # FRR's own route: its next hops and where it came from
    if best and not entry:
        p = "default" if best["prefix"] in ("0.0.0.0/0", "::/0") else best["prefix"]
        tgt = f"via {best['via']}" if best["via"] else f"dev {best['dev']}" if best["dev"] else best["type"]
        entry = f"{p} {tgt}" if best["type"] == "unicast" else f"{best['type']} {p}"
    if best and nexthop and best["type"] == "unicast":
        detail = (detail + "; " if detail else "") + f"next: {nexthop}"
    if not d["ok"]:
        tried = _tables_tried(hop, iif, src, dst)
        if not best:
            entry = f"no route for {dst}"
            if tried:
                name = tried[0] if not m else name
                detail = f"looked up: {', '.join(tried)}"
        if d["rule"] and d["rule"]["action"] != "lookup":
            detail = (detail + "; " if detail else "") + f"ip rule {d['rule']['pref']}: {d['rule']['action']}"
        if best and best["type"] not in ("unicast", "local"):
            entry = f"{best['type']} {best['prefix']}"
        if not best and tried and m:
            name = next((_rt_name(x) for x in m.get("route_tables", [])
                         if x.get("router") == node and (str(x.get("table")) == tried[0]
                                                         or x.get("kernel_name") == tried[0])), tried[0])
    return {"kind": kind, "name": name, "node": node, "ok": d["ok"], "entry": entry, "decided": False,
            "detail": detail}


# ---------------------------------------------------------------- one pass through one node, as hops

def node_hops(c: Ctx, node: str, iif: str, src: str, dst: str, hop: dict | None, evs: list[dict] | None,
              nexthop: str = "", reply: bool = False, frr: dict | None = None) -> list[dict]:
    """The hops one pass through `node` makes: its constructs in the order the node ran them, the route decision
    between prerouting and forwarding (a router or hub), or one hop for a gateway or appliance."""
    role = c.role(node, hop)
    evs = evs or []
    drop = dropped(evs)
    groups = _groups(c, node, evs)
    out: list[dict] = []

    def add(kind, name, ok, ent, detail=""):
        out.append({"kind": kind, "name": name, "node": node, "ok": ok, "entry": ent, "decided": False,
                    "detail": detail})

    if role in ("gateway", "appliance"):
        cloud = [g for g in groups if g["kind"] in ("security group", "network ACL")]
        rest = [e for g in groups if g not in cloud for e in g["events"]]
        for g in cloud:
            _construct_hop(c, g, drop, add, reply)
        e = _pick(rest) if rest else None
        io = entry(evs)
        nat = ""
        if io["pre"] and io["post"]:
            a, b = io["pre"], io["post"]
            if a.get("daddr") != b.get("daddr"):
                nat = f"translates the destination {a.get('daddr')} → {b.get('daddr')}"
            elif a.get("saddr") != b.get("saddr"):
                nat = f"translates the source {a.get('saddr')} → {b.get('saddr')}"
        ok = not (drop and drop in rest)
        if not ok:
            words = _entry_words(drop)
            if drop["ev"] != "rule" and e and e is not drop:
                words = f"{_entry_words(e)} (then the chain's policy: drop)"
        else:
            words = _entry_words(e) or nat
        fd = ""
        if ok and not nat and frr and frr["protocol"] not in ("kernel", "connected", "local"):
            words, fd = frr_entry(frr)      # FRR's route decides where it goes (a rule that only passed it doesn't)
        if not words:
            r = (hop or {}).get("route") or {}
            words = "forwarded" if io["post"] else "" if not hop else \
                (f"routes it via {r['via']}" if r.get("via") else f"routes it out {r.get('dev', '')}".strip())
        detail = fd or (nat if nat and nat != words else "")
        if hop and not drop and not io["post"] and evs:
            r = route_decision(hop, iif, src, dst)
            if not r["ok"]:
                ok, words = False, r["why"] or f"no route for {dst}"
        kind = "appliance" if role == "appliance" else "gateway"
        lbl = c.label(node)
        add(kind, lbl if node in lbl.split() else f"{node} · {lbl}", ok, words,
            (detail + ("; " if detail and nexthop else "") + (f"next: {nexthop}" if nexthop else "")))
        return _mark(out)
    pre = [g for g in groups if g["pre"]]
    post = [g for g in groups if not g["pre"]]
    for g in pre:
        _construct_hop(c, g, drop, add, reply)
    if not (drop and any(drop in g["events"] for g in pre)):
        # the order a cloud meets them: the source's security group and subnet ACL, the route table, the
        # destination's subnet ACL and security group (the lab's nodes run the route lookup first)
        rank = {("security group", "out"): 0, ("network ACL", "out"): 1, ("network ACL", "in"): 3,
                ("security group", "in"): 4}
        post.sort(key=lambda g: rank.get((g["kind"], g["dir"]), 5))
        for g in [g for g in post if rank.get((g["kind"], g["dir"]), 5) < 2]:
            _construct_hop(c, g, drop, add, reply)
        if hop:
            out.append(route_hop(c, node, iif, src, dst, hop, role, nexthop, frr))
            if evs and not drop and not entry(evs)["post"] and out[-1]["ok"] and not post:
                out[-1]["ok"] = False
                out[-1]["detail"] = (out[-1]["detail"] + "; " if out[-1]["detail"] else "") + \
                    "the trace shows the packet stopped here"
        for g in [g for g in post if rank.get((g["kind"], g["dir"]), 5) >= 2]:
            _construct_hop(c, g, drop, add, reply)
    return _mark(out)


NACL_RX = re.compile(r"^(leaves|enters) (\S+) \(([^)]*)\): (\S+) (inbound|outbound)$")


def _subnet_name(c: Ctx, sid: str) -> str:
    s = next((x for x in (c.cmap or {}).get("subnets", []) if x.get("id") == sid), None)
    return f"{s['name']} ({sid})" if s and s.get("name") else sid


def _construct_hop(c: Ctx, g: dict, drop: dict | None, add, reply: bool = False) -> None:
    bad = bool(drop and drop in g["events"])
    if g["kind"] == "security group":
        # the reply's way: it leaves the destination's interface (outbound) and enters the source's (inbound)
        add("security group", g["name"], not bad, _sg_entry(g),
            ({"in": "inbound, at the source's network interface",
              "out": "outbound, at the destination's network interface"} if reply else
             {"in": "inbound, at the destination's network interface",
              "out": "outbound, at the source's network interface"}).get(g["dir"], ""))
    elif g["kind"] == "network ACL":
        ent, how = _nacl_entry(g)
        m = NACL_RX.match(how)
        who = "reply" if reply else "flow"
        detail = f"{m.group(5)}, as the {who} {m.group(1)} subnet {_subnet_name(c, m.group(2))}, {m.group(3)}" if m \
            else how or {"in": "inbound", "out": "outbound"}.get(g["dir"], "")
        if reply:
            detail += "; stateless: the reply needs a rule of its own"
        add("network ACL", g["name"], not bad, ent, detail)
    elif bad:      # another nftables rule of the node's (a flow log, say): shown only when it drops the flow
        add("rule", g["name"], False, _entry_words(drop))


def _mark(hops: list[dict]) -> list[dict]:
    """The first drop decides; what a cloud would have checked after it never sees the flow."""
    for i, h in enumerate(hops):
        if h["ok"] is False:
            h["decided"] = True
            return hops[:i + 1]
    return hops


def drop_phrase(h: dict) -> str:
    """'dropped by …': what decided, in the words the verdict uses."""
    k, e, n = h["kind"], h["entry"], h["name"]
    if k == "network ACL":
        m = re.match(r"^rule (\S+?):? ", e)
        side = "egress" if h["detail"].startswith("outbound") else "ingress"
        sub = re.search(r" subnet (\S+)", h["detail"])
        return f"dropped by NACL rule {m.group(1) if m else e} on subnet {side}" + \
            (f" ({n}, subnet {sub.group(1)})" if sub else f" ({n})")
    if k == "security group":
        return f"dropped by security group {n}: {e}"
    if k in ("route table", "transit gateway route table"):
        if h.get("detail") == "the destination itself":
            return f"dropped at {n}: {e}"
        if n.startswith(("the ", "local route")) or "'s own" in n:
            return f"dropped at {n}: {e}"
        # a kernel table's own name (a lab built by hand): say whose it is
        return f"dropped at {k} {n}" + ("" if "(" in n else f" on {h['node']}") + f": {e}"
    if k == "appliance":
        return f"dropped by {n}: {e}" if n.startswith("appliance ") else f"dropped by appliance {n}: {e}"
    if k == "gateway":
        return f"dropped at {n}: {e}"
    return f"dropped on {h['node']} by {n}: {e}"


def verdict_text(h: dict) -> str:
    p = drop_phrase(h)
    return p[0].upper() + p[1:]


# ---------------------------------------------------------------- the trace

def _lock(lab) -> threading.Lock:
    with _locks_lock:
        return _locks.setdefault(lab.id, threading.Lock())


def _token() -> str:
    return secrets.token_hex(3)


def _out(lab, node: str, cmd: str, timeout: int = 20) -> str:
    r = core.run(lab, node, cmd, via="sh", timeout=timeout)
    return (r.stdout or "") + (r.stderr or "")


def _peer(c: Ctx, node: str, port: str) -> tuple[str, str] | None:
    return c.peers.get((node, port))


class Flow:
    """One trace: the lookups (cached by command), the trace rounds, the stitched request and reply."""

    def __init__(self, c: Ctx, src: str, dst: str, dst_node: str | None, proto: str, port: str):
        self.c, self.src_node, self.dst, self.dst_node, self.proto, self.port = c, src, dst, dst_node, proto, port
        self.cache: dict[tuple, str] = {}
        self.traces: dict[str, list[dict]] = {}     # node -> its trace events (the last round traces every node)
        self.want: dict[str, set] = {}              # node -> the request's destination addresses it will see
        self.rwant: set = set()                     # nodes the reply's lookups reach
        self.dsts, self.srcs = {dst}, set()         # the reply's source and destination addresses (any NAT seen)
        self.tunnels: dict[tuple, dict | None] = {}
        self.ran: list[str] = []
        self.probes: list[str] = []

    def run(self, node, cmd, timeout=20):
        k = (node, cmd)
        if k not in self.cache:
            self.cache[k] = _out(self.c.lab, node, cmd, timeout)
        return self.cache[k]

    def hop(self, node, dst, src, iif):
        return parse_hop(self.run(node, hop_cmd(dst, src, iif)), is6(dst))

    def holds(self, node: str, addr: str) -> bool:
        return self.c.addrs.get(addr) == node or (node == self.dst_node and addr == self.dst)

    def _bridge_through(self, node: str, iif: str, h: dict) -> tuple[str, str] | None:
        li = h["links"].get(iif) or {}
        if li.get("slave") != "bridge":
            return None
        others = [n for n, d in h["links"].items() if d.get("master") == li["master"] and n != iif]
        return _peer(self.c, node, others[0]) if len(others) == 1 else None

    def tunnel(self, node: str, dev: str, links: dict) -> dict | None:
        """An IPsec tunnel interface (XFRM): where its packets come out, from both ends' policies (the outside
        addresses) and the lab's address plan (which node holds the far one)."""
        k = (node, dev)
        if k in self.tunnels:
            return self.tunnels[k]
        self.tunnels[k] = None
        li = links.get(dev) or {}
        if li.get("kind") != "xfrm" or li.get("if_id") is None:
            return None
        mine = parse_xfrm(self.run(node, tunnel_cmd()))
        out = next((p for p in mine["policies"] if p["dir"] == "out" and p["if_id"] == li["if_id"]), None)
        far = self.c.ends.get(out["dst"]) if out else None
        if not far or far == node:
            return None
        theirs = parse_xfrm(self.run(far, tunnel_cmd()))
        pin = next((p for p in theirs["policies"] if p["dir"] in ("in", "fwd") and p["src"] == out["src"]
                    and p["dst"] == out["dst"] and p["if_id"] is not None), None)
        fdev = next((n for n, d in theirs["links"].items() if d.get("kind") == "xfrm" and pin
                     and d.get("if_id") == pin["if_id"]), None)
        if not fdev:
            return None
        self.tunnels[k] = {"node": node, "dev": dev, "far": far, "far_dev": fdev, "src": out["src"],
                           "dst": out["dst"], "port": li.get("parent", "")}
        return self.tunnels[k]

    def vlan_peer(self, node: str, dev: str, links: dict) -> tuple[str, str] | None:
        """Where a VLAN subinterface's tagged frames arrive: the far end of its parent's link (each port of the
        parent, when the parent is a bridge), on the subinterface with the same tag there: one on that port, or on
        the bridge that port belongs to."""
        li = links.get(dev) or {}
        vid, parent = li.get("vlan"), li.get("parent", "")
        if vid is None or not parent:
            return None
        ports = [parent]
        if (links.get(parent) or {}).get("kind") == "bridge":
            ports = [n for n, d in links.items() if d.get("master") == parent and d.get("slave") == "bridge"]
        found = []
        for port in ports:
            p = _peer(self.c, node, port)
            if not p:
                continue
            far = parse_links(self.run(p[0], links_cmd()))
            on = {p[1]} | ({far[p[1]]["master"]} if (far.get(p[1]) or {}).get("slave") == "bridge" else set())
            found += [(p[0], n) for n, d in far.items() if d.get("vlan") == vid and d.get("parent") in on]
        return found[0] if len(found) == 1 else None

    def next_of(self, node: str, dev: str, links: dict) -> tuple[str, str] | None:
        """Where a packet sent out `dev` arrives: the link's other end, a VLAN subinterface's peer on the same tag,
        or an IPsec tunnel's far end."""
        p = _peer(self.c, node, dev)
        if p:
            return p
        v = self.vlan_peer(node, dev, links)
        if v:
            return v
        t = self.tunnel(node, dev, links)
        return (t["far"], t["far_dev"]) if t else None

    def walk(self, start: tuple[str, str], src: str, dst: str) -> tuple[list[tuple[str, str]], tuple | None]:
        """Nodes the lookups reach from `start` (node, port), not counting bridges and the destination, and where it
        arrives: (node, destination address, source address), or None."""
        out, cur, seen = [], start, set()
        while cur and len(seen) < MAX_HOPS:
            node, iif = cur
            if self.holds(node, dst):
                return out, (node, dst, src)
            if node == self.src_node or (node, iif) in seen:
                break
            seen.add(cur)
            h = self.hop(node, dst, src, iif)
            nxt = self._bridge_through(node, iif, h)
            if nxt:
                cur = nxt
                continue
            r = h["route"]
            if r.get("type") == "local":       # an address the lab's plan doesn't list: this node holds it
                self.c.addrs.setdefault(dst, node)
                return out, (node, dst, src)
            out.append((node, dst))
            if not r.get("ok") or not r.get("dev"):
                break
            cur = self.next_of(node, r["dev"], h["links"])
        return out, None

    def reply_start(self, node: str, rd: str) -> tuple[tuple[str, str] | None, dict]:
        """The reply's first step: the destination's own route back to the source."""
        r = parse_route_get(self.run(node, source_cmd(rd)))
        return (_peer(self.c, node, r["dev"]) if r.get("ok") and r.get("dev") else None), r

    def add(self, nodes: list[tuple[str, str]], arrived: tuple | None) -> None:
        """Watch these nodes for the request and, once its arrival is known, the reply's nodes too."""
        for n, d in nodes:
            self.want.setdefault(n, set()).add(d)
            self.dsts.add(d)
        if arrived and self.proto != "udp":
            node, d, s = arrived
            self.dsts.add(d)
            self.srcs.add(s)
            start, _ = self.reply_start(node, s)
            if start:
                self.rwant |= {n for n, _ in self.walk(start, d, s)[0]}

    def trace_round(self) -> None:
        """One probe with trace tables on every node watched so far (the request's and the reply's)."""
        nodes = {n: set(ds) for n, ds in self.want.items()}
        for n in self.rwant:
            nodes.setdefault(n, set())
        if not nodes:
            return
        rep = reply_words(self.proto, self.dsts, self.srcs, self.port) if self.srcs else []
        matches = {n: ([match_words(self.proto, ds, self.port)] if ds else []) + rep for n, ds in nodes.items()}
        nodes = {n: ds for n, ds in nodes.items() if matches[n]}
        tok = _token()
        started, outs = [], {}
        try:
            with ThreadPoolExecutor(max_workers=min(8, len(nodes) or 1)) as ex:
                res = {n: ex.submit(_out, self.c.lab, n, trace_start_cmd(matches[n], tok)) for n in nodes}
                for n, f in res.items():
                    o = f.result()
                    if "trace-on" in o:
                        started.append(n)
            self.probes.append(_out(self.c.lab, self.src_node, probe_cmd(self.proto, self.dst, self.port), 10))
            with ThreadPoolExecutor(max_workers=min(8, len(started) or 1)) as ex:
                res = {n: ex.submit(_out, self.c.lab, n, collect_cmd(tok)) for n in started}
                for n, f in res.items():
                    outs[n] = f.result()
        finally:
            for n in nodes:
                if n not in outs:
                    try:
                        _out(self.c.lab, n, cleanup_cmd(tok), 10)
                    except Exception:
                        pass
        self.traces = {n: parse_trace(outs.get(n, "")) for n in nodes}
        self.ran.append(f"nft monitor trace on {', '.join(nodes)} (table inet {TRACE}_{tok}, removed after)")

    def _pass(self, node: str, iif: str, s: str, d: str, used: dict[str, set]) -> list[dict] | None:
        """The first trace pass on node not yet used that entered on iif with this source and destination."""
        for i, p in enumerate(passes(self.traces[node])):
            pre = entry(p)["pre"]
            if i in used.get(node, set()) or not pre:
                continue
            if pre.get("iif") == iif and pre.get("daddr") == d and pre.get("saddr") == s:
                used.setdefault(node, set()).add(i)
                return p
        return None

    def stitch(self, start: tuple[str, str], s: str, d: str) -> tuple[list[dict], dict]:
        """Follow the probe (or its reply) through the traced nodes: [{node, iif, src, dst, evs, hop, next,
        tunnel}], and how it ended: {how: arrived|dropped|untraced|stopped|left, at, dst, src}."""
        path, cur = [], start
        used: dict[str, set] = {}
        while cur and len(path) < MAX_HOPS:
            node, iif = cur
            if path:
                path[-1]["next"] = node      # past any bridge: the next node that decides something
            if self.holds(node, d):
                return path, {"how": "arrived", "at": node, "dst": d, "src": s}
            h = self.hop(node, d, s, iif)
            nxt = self._bridge_through(node, iif, h)
            if nxt:
                cur = nxt
                continue
            if h["route"].get("type") == "local":
                self.c.addrs.setdefault(d, node)
                return path, {"how": "arrived", "at": node, "dst": d, "src": s}
            if node not in self.traces:
                return path, {"how": "untraced", "at": (node, iif), "dst": d, "src": s}
            evs = self._pass(node, iif, s, d, used)
            vrf = (h.get("links", {}).get(iif) or {})
            if evs is not None and not entry(evs)["post"] and not dropped(evs) and vrf.get("slave") == "vrf":
                # a VRF port: the kernel hands the packet to the VRF device, which the trace shows as a second
                # pass entering on that device (with its own trace id); the two are one hop
                again = self._pass(node, vrf.get("master", ""), s, d, used)
                if again is not None:
                    evs = evs + again
            step = {"node": node, "iif": iif, "src": s, "dst": d, "evs": evs, "hop": h, "next": "", "tunnel": None}
            path.append(step)
            if evs is None:
                return path, {"how": "stopped", "at": node, "why": "never seen"}
            if dropped(evs):
                return path, {"how": "dropped", "at": node}
            post = entry(evs)["post"]
            if not post:
                return path, {"how": "stopped", "at": node}
            oif = post.get("oif", "")
            nx = self.next_of(node, oif, h["links"])
            if not nx:
                return path, {"how": "left", "at": node, "oif": oif}
            step["tunnel"] = self.tunnels.get((node, oif))
            s, d = post.get("saddr", s), post.get("daddr", d)
            cur = nx
        return path, {"how": "stopped", "at": cur[0] if cur else ""}


def _hops(c: Ctx, f: Flow, path: list[dict], sources: list[str], reply: bool = False) -> list[dict]:
    """The stitched steps as hops, FRR's route where FRR put the one that decides, tunnels between."""
    out: list[dict] = []
    for st in path:
        sources.append(f"{st['node']}: {_ip(st['dst'])} route get {st['dst']} from {st['src']} iif {st['iif']}")
        frr = None
        if frr_owned(c, st["node"], st["hop"], st["iif"], st["src"], st["dst"]):
            vrf = route_vrf(st["hop"], st["iif"])
            frr = parse_frr(f.run(st["node"], frr_cmd(vrf, st["dst"])))
            sources.append(f"{st['node']}: " + frr_cmd(vrf, st["dst"]).split(" 2>&1")[0])
        hs = node_hops(c, st["node"], st["iif"], st["src"], st["dst"], st["hop"], st["evs"], st["next"], reply, frr)
        out += hs
        t = st.get("tunnel")
        if t and not any(h["ok"] is False for h in hs):
            out.append({"kind": "tunnel", "name": f"{t['dev']} → {t['far']} {t['far_dev']}", "node": st["node"],
                        "ok": True, "entry": f"IPsec (ESP) {t['src']} → {t['dst']}"
                                            + (f", out {t['port']}" if t["port"] else ""),
                        "decided": False, "detail": "the trace follows the packet inside the tunnel"})
    return out


def _first_decided(hops: list[dict]) -> dict | None:
    d = next((h for h in hops if h.get("decided")), None)
    for h in hops:      # only the first drop decides
        if h is not d:
            h["decided"] = False
    return d


def trace(c: Ctx, src: str, dst: str, dst_node: str | None, proto: str, port: str) -> dict:
    f = Flow(c, src, dst, dst_node, proto, port)
    r = parse_route_get(f.run(src, source_cmd(dst)))
    sources = [f"{src}: {_ip(dst)} route get {dst}"]
    if not r.get("ok") or not r.get("dev"):
        h = {"kind": "route table", "name": f"{src}'s own routes", "node": src, "ok": False,
             "entry": f"no route for {dst}" + (f" ({r.get('error')})" if r.get("error") else ""),
             "decided": True, "detail": "the source itself"}
        return {"hops": [h], "verdict": {"ok": False, "text": f"{src} has no route for {dst}"}, "source": sources}
    s_addr = norm(r.get("src") or c.node_addr.get(src, ""))
    c.addrs.setdefault(s_addr, src)
    start = _peer(c, src, r["dev"])
    if not start:
        return {"hops": [], "error": f"{src} sends it out {r['dev']}, which is no link in this lab"}
    f.srcs.add(s_addr)
    f.add(*f.walk(start, s_addr, dst))
    path, end = [], {"how": "stopped"}
    for _ in range(MAX_ROUNDS):
        f.trace_round()
        path, end = f.stitch(start, s_addr, dst)
        if end["how"] != "untraced":
            break
        (node, iif), d, s = end["at"], end["dst"], end["src"]
        f.srcs.add(s)
        more, arrived = f.walk((node, iif), s, d)
        f.add(more or [(node, d)], arrived)
    hops = _hops(c, f, path, sources)
    probe = probe_result(proto, f.probes[-1] if f.probes else "")
    what = f"{proto.upper()} {port}" if proto != "icmp" else "ping"
    dname = dst_node or dst
    notes = []
    if end["how"] == "arrived":
        hops.append({"kind": "destination", "name": f"{end['at']} ({end['dst']})", "node": end["at"],
                     "ok": probe["reached"], "entry": probe["words"], "decided": False, "detail": ""})
    # the reply: the destination back to the source, traced in the same round (its own trace rules)
    reply, rend = [], None
    if end["how"] == "arrived" and proto != "udp":
        at, rs, rd = end["at"], end["dst"], end["src"]
        rstart, rr = f.reply_start(at, rd)
        sources.append(f"{at}: {_ip(rd)} route get {rd}")
        if not rr.get("ok") or not rr.get("dev"):
            reply = [{"kind": "route table", "name": f"{at}'s own routes", "node": at, "ok": False,
                      "entry": f"no route for {rd}" + (f" ({rr.get('error')})" if rr.get("error") else ""),
                      "decided": True, "detail": "the destination itself"}]
            rend = {"how": "dropped", "at": at}
        elif not rstart:
            rend = {"how": "left", "at": at, "oif": rr["dev"]}
        else:
            rpath, rend = f.stitch(rstart, rs, rd)
            reply = _hops(c, f, rpath, sources, reply=True)
            if rpath and rpath[0]["evs"] is not None and not probe["reached"]:
                # the destination did answer: the source just never got it
                hops[-1].update(ok=True, entry="it sent a reply; the source got none (the reply's hops show why)")
            if rend["how"] == "arrived":
                reply.append({"kind": "source", "name": f"{rend['at']} ({rend['dst']})", "node": rend["at"],
                              "ok": True, "entry": "the reply arrived", "decided": False, "detail": ""})
    sources += f.ran + [f"{src}: " + probe_cmd(proto, dst, port).split(" 2>&1")[0]]
    decided, rdecided = _first_decided(hops), _first_decided(reply)
    if decided:
        v = {"ok": False, "text": verdict_text(decided)}
    elif end["how"] == "arrived":
        if rdecided:
            v = {"ok": False, "text": f"The request arrives; the reply is {drop_phrase(rdecided)}"}
        elif probe["reached"]:
            v = {"ok": True, "text": f"Reached {dname} on {what}: {probe['words']}"}
        elif proto == "udp":
            v = {"ok": True, "text": f"The datagram passed every hop to {dname}"}
            notes.append("UDP: one datagram, no reply to trace.")
        elif rend and rend["how"] == "stopped" and rend.get("why") == "never seen" and len(reply) <= 1:
            v = {"ok": None, "text": f"The request arrives at {dname}, but no reply was seen: {dname} sent none, "
                                     "or it took a way this trace didn't watch"}
        elif rend and rend["how"] == "untraced":
            v = {"ok": None, "text": f"The request arrives; the reply went on past what this trace watched "
                                     f"({rend['at'][0]})"}
        elif rend and rend["how"] == "arrived":
            v = {"ok": None, "text": f"The request arrives and a reply comes back, but {probe['words']}"}
        else:
            at = (rend or {}).get("at", "")
            v = {"ok": None, "text": f"The request passed every hop to {dname}, but {probe['words']}"
                                     + (f" (the trace lost the reply on {at})" if at else "")}
    elif end["how"] == "untraced":
        v = {"ok": None, "text": f"The flow went on to {end['at'][0]}, past what this trace watched"}
    elif end["how"] == "left":
        v = {"ok": None, "text": f"The flow left the lab's nodes out of {end['at']} {end.get('oif', '')}"}
    else:
        at = end.get("at", "")
        if probe["reached"]:
            v = {"ok": True, "text": f"Reached {dname} on {what}: {probe['words']} (the trace missed the hops "
                                     f"from {at} on)"}
        else:
            v = {"ok": None, "text": f"The trace lost the packet on {at}" if at else "The trace saw nothing"}
    quiet = [n for n, evs in f.traces.items() if not evs]
    if quiet and end["how"] != "dropped" and not (rend and rend["how"] == "dropped"):
        # after a drop the nodes further on rightly see nothing
        notes.append(f"No trace came back from {', '.join(quiet)}: its monitor may have stopped before the probe "
                     "(a busy machine). Trace again.")
    if len(f.probes) > 1:
        notes.append(f"A gateway translated the destination: the trace took {len(f.probes)} probes, "
                     "one per round of nodes.")
    if any(h["kind"] == "security group" and h["entry"].startswith("reply of an allowed connection") for h in reply):
        notes.append("Security groups are stateful: the reply of a connection they allowed passes without a rule "
                     "of its own. Network ACLs are stateless: the reply needs its own rule, usually for the "
                     "ephemeral ports.")
    notes.append(f"One probe ({what}) sent by {src}; a temporary nftables trace table on each node it and its reply "
                 "cross, removed right after.")
    return {"hops": hops, "reply": reply, "verdict": v, "notes": notes, "source": sources,
            "flow": {"source": src, "src": s_addr, "destination": dname, "dst": dst, "proto": proto, "port": port,
                     "ip": "IPv6" if is6(dst) else "IPv4"}}


# ---------------------------------------------------------------- the provider

IPS = ("IPv4", "IPv6")


def has_ipv6(c: Ctx) -> bool:
    """The lab plans IPv6: an IPv6 address in the address plan or on a network interface, or an IPv6 range in a VPC
    route table (cloudsync's export lists the interfaces' IPv4 addresses only, and the VPC's IPv6 routes)."""
    ipam = (getattr(c.lab, "data", None) or {}).get("ipam") or []
    if any(is6(h.get("ip") or "") for p in ipam for h in p.get("hosts") or []) or \
            any(is6((p.get("prefix") or "").split("/")[0]) for p in ipam):
        return True
    m = c.cmap or {}
    return any(is6(ip) for e in m.get("enis", []) for ip in e.get("ips") or []) or \
        any(is6((r.get("dst") or "").split("/")[0]) for t in m.get("route_tables", []) for r in t.get("routes", []))


def form(lab, opts: dict) -> list[dict]:
    c = context(lab, opts)
    eps = endpoints(c)
    if not eps:
        raise TabError("no VM or endpoint with an address yet: create the network interfaces first")
    return [
        {"id": "src", "label": "Source", "kind": "select", "choices": eps, "default": eps[0]["value"]},
        {"id": "dst", "label": "Destination", "kind": "select",
         "choices": eps + [{"value": "addr", "label": "the address below"}],
         "default": eps[1]["value"] if len(eps) > 1 else "addr"},
        {"id": "addr", "label": "Address", "kind": "text", "placeholder": "e.g. 203.0.113.10", "size": 14},
        *([{"id": "ip", "label": "IP", "kind": "select", "choices": list(IPS), "default": "IPv4"}]
          if has_ipv6(c) else []),
        {"id": "proto", "label": "Protocol", "kind": "select", "choices": list(PROTOS), "default": "tcp"},
        {"id": "port", "label": "Port", "kind": "text", "default": "80", "size": 5},
    ]


def node_addr6(c: Ctx, node: str) -> str:
    """A node's IPv6 address for the flow: its first global one on a port of the lab's data links (not the
    management interface, not the provider's control network)."""
    api = _cloud.api_node(c.lab, c.opts)
    control = {c.peers[k][0] for k in c.peers if k[0] == api} if api else set()
    for dev, a in parse_addr6(_out(c.lab, node, addr6_cmd())):
        peer = c.peers.get((node, dev))
        if peer and peer[0] not in control:
            return a
    return ""


def query(lab, opts: dict, params: dict) -> dict:
    c = context(lab, opts)
    src = params.get("src", "")
    if src not in lab.nodes:
        raise TabError("pick a source")
    dsel, typed = params.get("dst", ""), (params.get("addr") or "").strip()
    six = params.get("ip") == "IPv6"
    if params.get("ip", "IPv4") not in IPS:
        raise TabError("IP: IPv4 or IPv6")
    if dsel and dsel != "addr":
        if dsel not in c.node_addr and not six:
            raise TabError(f"{dsel} has no address yet")
        dst, dst_node = (c.node_addr.get(dsel, ""), dsel)
    else:
        try:
            dst = str(ipaddress.ip_address(typed))
        except ValueError:
            raise TabError("type a destination address (IPv4 or IPv6), or pick a node")
        dst_node = c.addrs.get(dst)
    proto = params.get("proto", "tcp")
    if proto not in PROTOS:
        raise TabError("protocol: tcp, udp or icmp")
    port = (params.get("port") or "").strip()
    if proto != "icmp" and not (port.isdigit() and 1 <= int(port) <= 65535):
        raise TabError("a port from 1 to 65535")
    if dst_node == src:
        raise TabError("the source and the destination are the same node")
    lk = _lock(lab)
    if not lk.acquire(blocking=False):
        raise TabError("a trace is already running in this lab: try again in a few seconds")
    try:
        if six and dst_node and not is6(dst):     # a node picked for IPv6: its IPv6 address, asked of the node
            dst = node_addr6(c, dst_node)
            if not dst:
                raise TabError(f"{dst_node} has no IPv6 address on the lab's links")
            c.addrs[dst] = dst_node
        return trace(c, src, dst, dst_node, proto, port if proto != "icmp" else "")
    finally:
        lk.release()


def validate(lab, opts: dict) -> list[str]:
    errs = []
    r = opts.get("routers")
    if r is not None and not (isinstance(r, list) and all(isinstance(x, str) for x in r)):
        return ["routers: a list of node names"]
    for n in r or []:
        if isinstance(n, str) and n not in lab.nodes:
            errs.append(f"routers: no node {n}")
    return errs


PROVIDER = Provider(
    id="cloud-path", title="Cloud path", render="hops", query=query, form=form, validate=validate, poll=0,
    button="Trace", troubleshooting=True,
    about="One probe sent by the source, traced on the nodes it and its reply cross (nft monitor trace) with each "
          "node's route lookup (ip route get … iif, FRR's route where FRR put it): each hop of the request and of "
          "the reply shows only the entry that matched.",
    options={"api": "the node running cloudsync (default: api)",
             "routers": "nodes to treat as VPC routers in a lab without cloudsync (default: found from ip rules and "
                        "node labels)"})

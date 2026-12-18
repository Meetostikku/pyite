"""A protocol's exchanges as a ladder (VISUALIZATION_PLAN.md §6b, D-ladder): ARP, DHCP, DNS, ICMP
(ping and traceroute) and BGP, from the flow-history recorder's control-plane rings (history.CP_FILTER).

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

WINDOW = 300             # seconds, as history.WINDOW
MAX_MESSAGES = 400       # per exchange; the counts cover all of them
MAX_EXCHANGES = 60       # newest returned
SAME = 1.0               # seconds within which one packet on another link is the same packet
GAP = {"arp": 5.0, "dhcp": 60.0, "dns": 10.0, "icmp": 5.0, "bgp": 1e9}   # a pause this long starts a new exchange
PROTOS = ("arp", "dhcp", "dns", "icmp", "bgp")
BCAST_MAC = "ff:ff:ff:ff:ff:ff"

COMMON = ["frame.time_epoch", "frame.number", "eth.src", "eth.dst", "ip.src", "ip.dst", "ip.ttl",
          "ipv6.src", "ipv6.dst", "ipv6.hlim", "udp.srcport", "udp.dstport"]
FIELDS = {
    "arp": ["arp.opcode", "arp.src.hw_mac", "arp.src.proto_ipv4", "arp.dst.hw_mac", "arp.dst.proto_ipv4"],
    "dhcp": ["dhcp.id", "dhcp.option.dhcp", "dhcp.hw.mac_addr", "dhcp.ip.client", "dhcp.ip.your", "dhcp.ip.relay",
             "dhcp.flags.bc", "dhcp.option.requested_ip_address", "dhcp.option.dhcp_server_id",
             "dhcp.option.ip_address_lease_time", "dhcp.option.subnet_mask", "dhcp.option.router",
             "dhcp.option.domain_name_server", "dhcp.option.hostname"],
    "dns": ["dns.id", "dns.flags.response", "dns.qry.name", "dns.qry.type", "dns.flags.recdesired",
            "dns.flags.recavail", "dns.flags.authoritative", "dns.flags.rcode", "dns.count.answers",
            "dns.count.auth_rr", "dns.resp.name", "dns.resp.type", "dns.resp.ttl", "dns.a", "dns.aaaa",
            "dns.cname", "dns.ns", "dns.mx.preference", "dns.mx.mail_exchange", "dns.ptr.domain_name"],
    "icmp": ["icmp.type", "icmp.code", "icmp.ident", "icmp.seq", "icmpv6.type", "icmpv6.code",
             "icmpv6.echo.identifier", "icmpv6.echo.sequence_number", "icmp.mtu"],
    "bgp": ["tcp.srcport", "tcp.dstport", "tcp.seq_raw", "tcp.flags.syn", "tcp.flags.ack", "tcp.flags.fin",
            "tcp.flags.reset", "tcp.len", "bgp.type", "bgp.open.myas", "bgp.open.holdtime", "bgp.open.identifier",
            "bgp.nlri_prefix", "bgp.prefix_length", "bgp.withdrawn_prefix", "bgp.mp_reach_nlri_ipv4_prefix",
            "bgp.update.path_attribute.as_path_segment.as4", "bgp.update.path_attribute.as_path_segment.as2",
            "bgp.update.path_attribute.next_hop", "bgp.notify.major_error", "bgp.notify.minor_error_cease"],
}
# display filters: a cp ring holds every control protocol; read only this one's packets.
# Traceroute's UDP probes (ports 33434 and up) are in the ring too (history.CP_FILTER).
FILTER = {"arp": "arp", "dhcp": "dhcp", "dns": "dns", "bgp": "tcp.port == 179",
          "icmp": "icmp or icmpv6.type in {1, 3, 128, 129} or (udp.dstport >= 33434 and udp.dstport <= 33534 and not icmp)"}

DHCP_TYPES = {1: "DHCPDISCOVER", 2: "DHCPOFFER", 3: "DHCPREQUEST", 4: "DHCPDECLINE", 5: "DHCPACK", 6: "DHCPNAK",
              7: "DHCPRELEASE", 8: "DHCPINFORM"}
DNS_TYPES = {1: "A", 2: "NS", 5: "CNAME", 6: "SOA", 12: "PTR", 15: "MX", 16: "TXT", 28: "AAAA", 33: "SRV",
             43: "DS", 46: "RRSIG", 48: "DNSKEY", 65: "HTTPS"}
DNS_RCODES = {0: "NOERROR", 1: "FORMERR", 2: "SERVFAIL", 3: "NXDOMAIN", 4: "NOTIMP", 5: "REFUSED"}
BGP_TYPES = {1: "OPEN", 2: "UPDATE", 3: "NOTIFICATION", 4: "KEEPALIVE", 5: "ROUTE-REFRESH"}
BGP_ERRORS = {1: "Message header error", 2: "OPEN message error", 3: "UPDATE message error", 4: "Hold timer expired",
              5: "Finite state machine error", 6: "Cease"}
CEASE = {1: "maximum prefixes reached", 2: "administrative shutdown", 3: "peer de-configured", 4: "administrative reset",
         5: "connection rejected", 6: "other configuration change", 7: "connection collision resolution",
         8: "out of resources", 9: "hard reset"}
UNREACH = {0: "network unreachable", 1: "host unreachable", 2: "protocol unreachable", 3: "port unreachable",
           4: "fragmentation needed and DF set", 9: "network administratively prohibited",
           10: "host administratively prohibited", 13: "communication administratively prohibited"}

_cache: dict[tuple, list] = {}
_names: dict[str, tuple] = {}
_lock = threading.Lock()


# ------------------------------------------------------------------ reading the rings
def _vals(v: str) -> list[str]:
    return [x for x in v.split(",") if x != ""] if v else []


def rows_of(text: str, proto: str) -> list[dict]:
    """tshark -T fields output (separator \\x1f, every occurrence comma-separated) as dicts of lists."""
    names = COMMON + FIELDS[proto]
    out = []
    for line in text.splitlines():
        vals = line.split("\x1f")
        if len(vals) == len(names):
            out.append({k: _vals(v) for k, v in zip(names, vals)})
    return out


def _tshark(path: Path, proto: str) -> list[dict]:
    st = path.stat()
    key = (str(path), proto)
    with _lock:
        hit = _cache.get(key)
        if hit and hit[0] == (st.st_mtime, st.st_size):
            return hit[1]
    argv = ["tshark", "-r", str(path), "-n", "-Y", FILTER[proto], "-T", "fields", "-E", "separator=\x1f", "-E", "occurrence=a"]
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


# ------------------------------------------------------------------ helpers
def _1(r: dict, k: str, i: int = 0, default=None):
    v = r.get(k) or []
    return v[i] if len(v) > i else default


def _int(v, default=None):
    try:
        return int(str(v), 0)
    except (TypeError, ValueError):
        return default


def _ms(v: float) -> str:
    return f"{v / 1000:.2f} s" if v >= 1000 else f"{v * 1000:.0f} µs" if v < 1 else f"{v:.1f} ms" if v < 10 else f"{v:.0f} ms"


class Names:
    """Which node an address or a MAC belongs to: {ip: node}, {mac: node}, {node: kind}."""
    def __init__(self, ips: dict | None = None, macs: dict | None = None, kinds: dict | None = None):
        self.ips, self.macs, self.kinds = ips or {}, {k.lower(): v for k, v in (macs or {}).items()}, kinds or {}

    def ip(self, a):
        return self.ips.get(a) if a else None

    def mac(self, m):
        return self.macs.get((m or "").lower())


class _Msg:
    __slots__ = ("t", "last", "link", "pk", "seen", "proto", "dkey", "xkey", "src", "dst", "label", "kind",
                 "fields", "data", "ttl")

    def __init__(self, **kw):
        self.seen = []
        self.ttl = None
        for k, v in kw.items():
            setattr(self, k, v)


# ------------------------------------------------------------------ one row -> messages, per protocol
def _arp(r):
    op = _int(_1(r, "arp.opcode"))
    sha, spa, tha, tpa = (_1(r, k) for k in ("arp.src.hw_mac", "arp.src.proto_ipv4", "arp.dst.hw_mac", "arp.dst.proto_ipv4"))
    dst_mac = (_1(r, "eth.dst") or "").lower()
    if op not in (1, 2) or not spa:
        return []
    grat = spa == tpa
    probe = op == 1 and spa == "0.0.0.0"
    if probe:
        label, xkey = f"ARP probe · is anyone using {tpa}?", ("probe", tpa)
    elif op == 1:
        label = f"Gratuitous ARP · {spa} is at {sha}" if grat else f"ARP request · who has {tpa}? tell {spa}"
        xkey = ("grat", spa) if grat else (spa, tpa)
    else:
        label = f"ARP reply · {spa} is at {sha}"
        xkey = ("grat", spa) if grat else (tpa, spa)
    fields = [("Operation", "request (1)" if op == 1 else "reply (2)"), ("Sender MAC", sha), ("Sender IP", spa),
              ("Target MAC", tha), ("Target IP", tpa), ("Ethernet destination", dst_mac + (" (broadcast)" if dst_mac == BCAST_MAC else ""))]
    return [dict(dkey=(op, sha, spa, tpa, dst_mac), xkey=xkey, label=label, kind="req" if op == 1 else "rep",
                 fields=fields, data={"op": op, "sha": (sha or "").lower(), "spa": spa, "tha": (tha or "").lower(), "tpa": tpa,
                                      "bcast": dst_mac == BCAST_MAC, "grat": grat, "probe": probe, "src_mac": (sha or "").lower(),
                                      "dst_mac": dst_mac})]


def _dhcp(r):
    mt = _int(_1(r, "dhcp.option.dhcp"))
    xid = _1(r, "dhcp.id")
    if mt is None or not xid:
        return []
    name = DHCP_TYPES.get(mt, f"DHCP type {mt}")
    yi, ci, gi = _1(r, "dhcp.ip.your"), _1(r, "dhcp.ip.client"), _1(r, "dhcp.ip.relay")
    req, sid = _1(r, "dhcp.option.requested_ip_address"), _1(r, "dhcp.option.dhcp_server_id")
    lease = _int(_1(r, "dhcp.option.ip_address_lease_time"))
    addr = yi if yi and yi != "0.0.0.0" else req or (ci if ci and ci != "0.0.0.0" else None)
    label = f"{name}{' ' + addr if addr else ''}{f' · lease {lease} s' if lease and mt == 5 else ''}"
    z = lambda v: None if not v or v == "0.0.0.0" else v
    fields = [("Message type", f"{name} ({mt})"), ("Transaction ID", xid), ("Client MAC (chaddr)", _1(r, "dhcp.hw.mac_addr")),
              ("Client address (ciaddr)", z(ci)), ("Your address (yiaddr)", z(yi)), ("Relay agent (giaddr)", z(gi)),
              ("Broadcast flag", "set" if _1(r, "dhcp.flags.bc") in ("1", "True", "true") else None),
              ("Requested address (option 50)", req), ("Server identifier (option 54)", sid),
              ("Lease time (option 51)", f"{lease} s" if lease else None), ("Subnet mask (option 1)", _1(r, "dhcp.option.subnet_mask")),
              ("Router (option 3)", ", ".join(r.get("dhcp.option.router") or []) or None),
              ("DNS servers (option 6)", ", ".join(r.get("dhcp.option.domain_name_server") or []) or None),
              ("Host name (option 12)", _1(r, "dhcp.option.hostname"))]
    src, dst = _1(r, "ip.src"), _1(r, "ip.dst")
    return [dict(dkey=(xid, mt, src, dst), xkey=xid, label=label, kind={1: "req", 3: "req", 2: "rep", 5: "rep", 6: "err"}.get(mt, "ctl"),
                 fields=fields, data={"mt": mt, "chaddr": (_1(r, "dhcp.hw.mac_addr") or "").lower(), "yi": z(yi), "ci": z(ci),
                                      "gi": z(gi), "sid": sid, "req": req, "lease": lease, "src_ip": src, "dst_ip": dst,
                                      "src_mac": (_1(r, "eth.src") or "").lower(), "bcast": dst == "255.255.255.255"})]


def _dns(r):
    qid = _1(r, "dns.id")
    if qid is None:
        return []
    resp = _1(r, "dns.flags.response") in ("1", "True", "true")
    qn, qt = _1(r, "dns.qry.name") or "<root>", _int(_1(r, "dns.qry.type"))
    tname = DNS_TYPES.get(qt, f"type {qt}")
    rd = _1(r, "dns.flags.recdesired") in ("1", "True", "true")
    aa = _1(r, "dns.flags.authoritative") in ("1", "True", "true")
    rcode = _int(_1(r, "dns.flags.rcode"), 0)
    nans, nauth = _int(_1(r, "dns.count.answers"), 0), _int(_1(r, "dns.count.auth_rr"), 0)
    names, types = r.get("dns.resp.name") or [], [_int(x) for x in r.get("dns.resp.type") or []]
    # dns.a, dns.ns ... list every section's records in order: the answer section's come first, and
    # how many of each type it holds is counted from its first nans types (the rest is authority/glue)
    inans = types[:nans]
    a_all, aaaa_all, cn_all, ns_all = (r.get(f) or [] for f in ("dns.a", "dns.aaaa", "dns.cname", "dns.ns"))
    n_ns = inans.count(2)
    mx = [f"{p} {x}" for p, x in zip(r.get("dns.mx.preference") or [], r.get("dns.mx.mail_exchange") or [])][:inans.count(15)]
    ptr = (r.get("dns.ptr.domain_name") or [])[:inans.count(12)]
    ans = a_all[:inans.count(1)] + aaaa_all[:inans.count(28)] + ns_all[:n_ns] + mx + ptr
    cname = cn_all[:inans.count(5)]
    ns = ns_all[n_ns:]
    zone = next((names[k] for k in range(nans, min(nans + nauth, len(names))) if k < len(types) and types[k] == 2), None)
    src, dst = _1(r, "ip.src") or _1(r, "ipv6.src"), _1(r, "ip.dst") or _1(r, "ipv6.dst")
    sport, dport = _1(r, "udp.srcport"), _1(r, "udp.dstport")
    if not resp:
        label = f"Query {tname} {qn}{'' if rd else ' · no recursion'}"
        kind = "req"
    elif rcode:
        label = f"Response {DNS_RCODES.get(rcode, rcode)} {qn}"
        kind = "err"
    elif nans:
        label = f"Response {tname} {qn} → {', '.join(cname[:1] + ans[:2])}{' …' if len(ans) > 2 else ''}{' · authoritative' if aa else ''}"
        kind = "rep"
    elif zone:
        label = f"Referral · ask the servers for {zone}"
        kind = "ctl"
    else:
        label = f"Response {tname} {qn} · no answer"
        kind = "rep"
    fields = [("ID", qid), ("Question", f"{qn} {tname}"), ("Recursion desired (RD)", "yes" if rd else "no")]
    if resp:
        fields += [("Recursion available (RA)", "yes" if _1(r, "dns.flags.recavail") in ("1", "True", "true") else "no"),
                   ("Authoritative answer (AA)", "yes" if aa else "no"), ("Response code", f"{DNS_RCODES.get(rcode, rcode)} ({rcode})"),
                   ("Answers", ", ".join(cname + ans) or str(nans)), ("Authority: name servers", f"{zone}: {', '.join(ns[:4])}" if zone else None),
                   ("TTL of the first answer", f"{_1(r, 'dns.resp.ttl')} s" if nans and _1(r, "dns.resp.ttl") else None)]
    fields.append(("UDP ports", f"source {sport}, destination {dport}" if sport else None))
    key = (qid, resp, src, dst, sport, dport)
    return [dict(dkey=key, xkey=None, label=label, kind=kind, fields=fields,
                 data={"id": qid, "resp": resp, "rd": rd, "aa": aa, "rcode": rcode, "nans": nans, "zone": zone, "ns": ns,
                       "qn": qn, "qt": tname, "src_ip": src, "dst_ip": dst, "sport": sport, "dport": dport,
                       "ans": cname + ans})]


def _icmp(r):
    src, dst = _1(r, "ip.src") or _1(r, "ipv6.src"), _1(r, "ip.dst") or _1(r, "ipv6.dst")
    v6 = not _1(r, "ip.src")
    ttl = _int(_1(r, "ipv6.hlim" if v6 else "ip.ttl"))
    types = [_int(x) for x in r.get("icmpv6.type" if v6 else "icmp.type") or []]
    codes = [_int(x) for x in r.get("icmpv6.code" if v6 else "icmp.code") or []]
    ident = _1(r, "icmpv6.echo.identifier" if v6 else "icmp.ident")
    seq = _int(_1(r, "icmpv6.echo.sequence_number" if v6 else "icmp.seq"))
    if not types:                                          # a traceroute probe (UDP)
        dport = _int(_1(r, "udp.dstport"))
        if dport is None:
            return []
        return [dict(dkey=("probe", src, dst, _1(r, "udp.srcport"), dport), xkey=("trace", src, dst),
                     label=f"Probe · TTL {ttl} · UDP port {dport}", kind="req",
                     fields=[("Protocol", "UDP (traceroute's probe)"),
                             ("TTL" if not v6 else "Hop limit", ttl), ("UDP ports", f"source {_1(r, 'udp.srcport')}, destination {dport}")],
                     data={"t": "probe", "src_ip": src, "dst_ip": dst, "ttl": ttl, "dport": dport, "sport": _1(r, "udp.srcport")})]
    ty, code = types[0], codes[0] if codes else 0
    echo_req, echo_rep = (128, 129) if v6 else (8, 0)
    exceeded, unreach = (3, 1) if v6 else (11, 3)
    if ty in (echo_req, echo_rep):
        req = ty == echo_req
        return [dict(dkey=("echo", ty, src, dst, ident, seq), xkey=("ping", src, dst, ident) if req else ("ping", dst, src, ident),
                     label=f"Echo {'request' if req else 'reply'} · seq {seq} · TTL {ttl}", kind="req" if req else "rep",
                     fields=[("Type", f"Echo {'request' if req else 'reply'} ({ty})"),
                             ("Identifier", ident), ("Sequence number", seq), ("TTL" if not v6 else "Hop limit", f"{ttl} (as seen on this link)")],
                     data={"t": "echo", "req": req, "src_ip": src, "dst_ip": dst, "seq": seq, "ident": ident, "ttl": ttl})]
    if ty not in (exceeded, unreach):
        return []
    # an error quotes the packet that caused it: its addresses are the second ip.src/ip.dst
    isrc, idst = _1(r, "ipv6.src" if v6 else "ip.src", 1), _1(r, "ipv6.dst" if v6 else "ip.dst", 1)
    ittl = _int(_1(r, "ipv6.hlim" if v6 else "ip.ttl", 1))
    idport = _int(_1(r, "udp.dstport"))
    inner_echo = len(types) > 1 and types[1] == echo_req
    inner_reply = len(types) > 1 and types[1] == echo_rep     # a router could not deliver a ping's answer
    what = (f"TTL exceeded in transit" if ty == exceeded and code == 0 else f"Time exceeded (code {code})") if ty == exceeded \
        else (UNREACH.get(code, f"unreachable (code {code})") if not v6 else {4: "port unreachable", 0: "no route", 1: "administratively prohibited", 3: "address unreachable"}.get(code, f"unreachable (code {code})"))
    xkey = ("ping", isrc, idst, ident) if inner_echo else ("ping", idst, isrc, ident) if inner_reply else ("trace", isrc, idst)
    mtu = _1(r, "icmp.mtu")
    return [dict(dkey=("err", ty, code, src, isrc, idst, ident, seq, idport), xkey=xkey,
                 label=f"{'Time exceeded' if ty == exceeded else 'Destination unreachable'} · {what}{f' · for port {idport}' if idport else f' · for seq {seq}' if seq is not None else ''}",
                 kind="err" if ty == unreach and code != (4 if v6 else 3) else "rep",
                 fields=[("Type", f"{'Time exceeded' if ty == exceeded else 'Destination unreachable'} ({ty}), code {code}: {what}"),
                         ("Next-hop MTU", mtu),
                         ("Quoted packet", f"source {isrc}, destination {idst}, TTL {ittl}" + (f", UDP destination port {idport}" if idport else f", echo seq {seq}" if seq is not None else ""))],
                 data={"t": "error", "exceeded": ty == exceeded, "code": code, "src_ip": src, "dst_ip": dst, "isrc": isrc,
                       "idst": idst, "dport": idport, "seq": seq, "ident": ident, "v6": v6, "mtu": mtu, "of_reply": inner_reply})]


def _bgp(r):
    src, dst = _1(r, "ip.src") or _1(r, "ipv6.src"), _1(r, "ip.dst") or _1(r, "ipv6.dst")
    sp, dp = _1(r, "tcp.srcport"), _1(r, "tcp.dstport")
    tb = lambda k: _1(r, k) in ("1", "True", "true")
    conn = (src, sp, dst, dp) if (src, sp) < (dst, dp) else (dst, dp, src, sp)
    base = {"src_ip": src, "dst_ip": dst, "sport": sp, "dport": dp}
    seqr = _1(r, "tcp.seq_raw")
    out, ctl = [], None
    if tb("tcp.flags.syn") or tb("tcp.flags.fin") or tb("tcp.flags.reset"):
        name = "SYN-ACK" if tb("tcp.flags.syn") and tb("tcp.flags.ack") else "SYN" if tb("tcp.flags.syn") else "RST" if tb("tcp.flags.reset") else "FIN"
        ctl = dict(dkey=(conn, src, seqr, name), xkey=conn, label=f"TCP {name}", kind="ctl",
                   fields=[("TCP", name), ("Ports", f"source {sp}, destination {dp}")], data={**base, "tcp": name})
        if name.startswith("SYN"):
            out.append(ctl)
            ctl = None
    types = [_int(x) for x in r.get("bgp.type") or []]
    pref = r.get("bgp.nlri_prefix") or r.get("bgp.mp_reach_nlri_ipv4_prefix") or []
    plen = r.get("bgp.prefix_length") or []
    wd = r.get("bgp.withdrawn_prefix") or []
    asp = r.get("bgp.update.path_attribute.as_path_segment.as4") or r.get("bgp.update.path_attribute.as_path_segment.as2") or []
    nupd = types.count(2)
    for i, ty in enumerate(types):
        name = BGP_TYPES.get(ty, f"type {ty}")
        data, fields = {**base, "bgp": name}, [("Message", f"{name} ({ty})")]
        if ty == 1:
            k = sum(1 for x in types[:i] if x == 1)
            asn, hold, rid = _1(r, "bgp.open.myas", k), _int(_1(r, "bgp.open.holdtime", k)), _1(r, "bgp.open.identifier", k)
            label = f"OPEN · AS {asn} · hold {hold} s · ID {rid}"
            fields += [("My AS", asn), ("Hold time", f"{hold} s"), ("BGP identifier", rid)]
            data.update(asn=asn, hold=hold, rid=rid)
        elif ty == 2:
            # prefixes are listed for the whole segment: with one UPDATE in it they are this one's
            ps = [f"{p}/{plen[k]}" if k < len(plen) and "/" not in p else p for k, p in enumerate(pref)] if nupd == 1 else []
            ws = wd if nupd == 1 else []
            label = "UPDATE" + (f" · +{len(ps)} prefix{'es' if len(ps) != 1 else ''}" if ps else "") + (f" · −{len(ws)} withdrawn" if ws else "") \
                + (" · End-of-RIB" if nupd == 1 and not ps and not ws and not asp else "")
            fields += [("Announced", ", ".join(ps[:12]) + (" …" if len(ps) > 12 else "") if ps else None),
                       ("Withdrawn", ", ".join(ws[:12]) if ws else None),
                       ("AS_PATH", " ".join(asp) if nupd == 1 and asp else None),
                       ("NEXT_HOP", _1(r, "bgp.update.path_attribute.next_hop") if nupd == 1 else None)]
            data.update(announced=len(ps), withdrawn=len(ws), eor=nupd == 1 and not ps and not ws and not asp)
        elif ty == 3:
            maj, mnr = _int(_1(r, "bgp.notify.major_error")), _int(_1(r, "bgp.notify.minor_error_cease"))
            err = BGP_ERRORS.get(maj, f"error {maj}") + (f": {CEASE.get(mnr, mnr)}" if maj == 6 and mnr else "")
            label = f"NOTIFICATION · {err}"
            fields.append(("Error", err))
            data.update(error=err, major=maj)
        else:
            label = name
        out.append(dict(dkey=(conn, src, seqr, name, i), xkey=conn, label=label,
                        kind={1: "ctl", 2: "rep", 3: "err", 4: "ack"}.get(ty, "ctl"), fields=fields, data=data))
    if ctl:
        out.append(ctl)        # a FIN or RST in a segment that also carries messages comes after them
    return out


PARSE = {"arp": _arp, "dhcp": _dhcp, "dns": _dns, "icmp": _icmp, "bgp": _bgp}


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


# ------------------------------------------------------------------ grouping and words, per protocol
class _X:
    def __init__(self, proto, key, t):
        self.proto, self.key, self.t0, self.end = proto, key, t, t
        self.msgs: list[_Msg] = []
        self.total = 0
        self.lanes: list[str] = []
        self.sub = {}            # lane -> address shown under its name
        self.states = []         # (message index, lane, state)
        self.res = None          # DNS: the resolver's address

    def add(self, m):
        self.total += 1
        self.end = max(self.end, m.t)
        if len(self.msgs) < MAX_MESSAGES:
            self.msgs.append(m)


def _group(msgs, proto, keyf):
    xs, open_ = [], {}
    for m in msgs:
        k = keyf(m)
        x = open_.get(k)
        if x is None or m.t - x.end > GAP[proto]:
            x = open_[k] = _X(proto, k, m.t)
            xs.append(x)
        x.add(m)
    return xs


def _node(names: Names, ip=None, mac=None, prefer_mac=False):
    a, b = names.mac(mac), names.ip(ip)
    return (a or b) if prefer_mac else (b or a)


def _lane(x: _X, node, addr=None):
    if node is None:
        return None
    if node not in x.lanes:
        x.lanes.append(node)
    if addr and node not in x.sub:
        x.sub[node] = addr
    return node


def _arp_x(msgs, names: Names):
    xs, open_ = [], {}
    for m in msgs:
        x = open_.get(m.xkey)
        answered = x is not None and any(o.data["op"] == 2 for o in x.msgs) and m.data["op"] == 1 and not m.data["grat"]
        if x is None or m.t - x.end > GAP["arp"] or answered:
            x = open_[m.xkey] = _X("arp", m.xkey, m.t)
            xs.append(x)
        x.add(m)
    for x in xs:
        answer = next((m for m in x.msgs if m.data["op"] == 2), None)
        for m in x.msgs:
            d = m.data
            m.src = _lane(x, _node(names, None if d["probe"] else d["spa"], d["sha"], True) or d["sha"], None if d["probe"] else d["spa"])
            if d["op"] == 1 and d["bcast"]:
                to = answer and (_node(names, answer.data["spa"], answer.data["sha"], True) or answer.data["spa"])
                m.dst = _lane(x, to, answer.data["spa"] if answer else None) if to else _lane(x, "(every host on the LAN)")
            else:
                to = _node(names, d["tpa"], d["dst_mac"] if d["op"] == 1 else d["tha"], True) or d["tpa"]
                m.dst = _lane(x, to, d["tpa"])
        req = next((m for m in x.msgs if m.data["op"] == 1), None)
        if req and names.kinds.get(req.src) == "host" and not req.data["grat"] and not req.data["probe"]:
            x.states.append((x.msgs.index(req), req.src, "INCOMPLETE" if req.data["bcast"] else "PROBE"))
            if answer:
                x.states.append((x.msgs.index(answer), req.src, "REACHABLE"))
    return xs


def _arp_words(x: _X, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    if d["probe"]:
        out.append(f"An ARP probe (RFC 5227): {m.src} is about to use {d['tpa']} and first asks whether anyone else already does. "
                   "The sender IP is 0.0.0.0, so no host's cache learns anything from it. If an answer came back, the address "
                   "would be in use: a conflict.")
    elif d["grat"]:
        out.append(f"A gratuitous ARP: {m.src} announces its own address. Sender and target IP are both {d['spa']}, so nobody "
                   "needs to answer. Hosts that already have this address in their ARP cache update it with the sender MAC; "
                   "a host that uses the same address itself now knows there is a conflict.")
    elif d["op"] == 1 and d["bcast"]:
        out.append(f"{m.src} has a packet for {d['tpa']} but no MAC address for it, so it asks. The frame's destination is the "
                   "broadcast MAC ff:ff:ff:ff:ff:ff: a switch floods it out of every port, and every host on the LAN receives it.")
        out.append(f"Only the host that owns {d['tpa']} answers; the others drop it. While it waits, the asker's ARP cache "
                   "entry for the address is INCOMPLETE.")
    elif d["op"] == 1:
        out.append(f"A unicast request: the destination is the MAC {d['dst_mac']} already in the asker's cache, not the "
                   f"broadcast address. Linux re-checks an entry that has gone stale this way (state PROBE) before it asks "
                   "the whole LAN again: only that one host receives it.")
    else:
        out.append(f"{m.src} owns {d['spa']} and answers: its MAC is {d['sha']}. The reply's destination is the asker's "
                   "MAC, so it is a unicast frame: the switch sends it out of one port only, toward the asker.")
        out.append(f"The asker stores {d['spa']} → {d['sha']} in its ARP cache (state REACHABLE) and sends the waiting packets.")
        macs = {mm.data["sha"] for mm in x.msgs if mm.data["op"] == 2}
        if len(macs) > 1:
            out.append(f"<b>More than one MAC answered for {d['spa']}</b> ({', '.join(sorted(macs))}): two hosts use the same "
                       "address. The asker keeps whichever answer it processed last.")
    n = len(m.seen)
    out.append(f"Recorded on {n} link{'s' if n != 1 else ''}: {', '.join(m.seen)}.")
    return out


def _arp_pills(x: _X):
    req = next((m for m in x.msgs if m.data["op"] == 1), None)
    reps = [m for m in x.msgs if m.data["op"] == 2]
    p = []
    if req and reps:
        p.append({"text": f"answered in {_ms((reps[0].last - req.t) * 1000)}", "tip": "Request to reply, on the asker's link"})
    elif req and req.data["probe"]:
        p.append({"text": "no answer: the address is free", "tone": "ok"})
    elif req and not req.data["grat"]:
        p.append({"text": "no reply", "tone": "warn"})
    if req:
        p.append({"text": f"request on {len(req.seen)} link{'s' if len(req.seen) != 1 else ''}", "tip": ", ".join(req.seen)})
    if reps:
        p.append({"text": f"reply on {len(reps[0].seen)} link{'s' if len(reps[0].seen) != 1 else ''}", "tip": ", ".join(reps[0].seen)})
    if len({m.data["sha"] for m in reps}) > 1:
        p.append({"text": f"{len({m.data['sha'] for m in reps})} different MACs answered", "tone": "bad"})
    return p


def _dhcp_x(msgs, names: Names):
    xs = _group(msgs, "dhcp", lambda m: m.xkey)
    for x in xs:
        client = None
        for m in x.msgs:
            if m.data["chaddr"]:
                client = names.mac(m.data["chaddr"]) or m.data["chaddr"]
                break
        _lane(x, client)
        state = None
        for i, m in enumerate(x.msgs):
            d = m.data
            from_client = d["src_mac"] == d["chaddr"] or d["src_ip"] in (None, "0.0.0.0")
            if from_client:
                m.src = client
                if d["src_ip"] and d["src_ip"] != "0.0.0.0":
                    x.sub.setdefault(client, d["src_ip"])
            else:
                m.src = _lane(x, _node(names, d["src_ip"], d["src_mac"]) or d["src_ip"], d["src_ip"])
            if d["bcast"] or not d["dst_ip"]:
                if from_client:   # who answers: the next message's source that isn't the client
                    nxt = next((n for n in x.msgs[i + 1:] if not (n.data["src_mac"] == n.data["chaddr"] or n.data["src_ip"] in (None, "0.0.0.0"))), None)
                    m.dst = _lane(x, _node(names, nxt.data["src_ip"], nxt.data["src_mac"]) or nxt.data["src_ip"], nxt.data["src_ip"]) if nxt else _lane(x, "(every host on the LAN)")
                else:
                    m.dst = client
            elif d["dst_ip"] == (d["yi"] or d["ci"]) and not from_client:
                m.dst = client
            else:
                m.dst = _lane(x, _node(names, d["dst_ip"]) or d["dst_ip"], d["dst_ip"])
            if from_client or m.dst == client:   # RFC 2131 Figure 5: the client's states
                new = state
                if d["mt"] == 1 and from_client:
                    new = "SELECTING"
                elif d["mt"] == 3 and from_client:
                    new = "RENEWING" if d["ci"] and not d["bcast"] else "REBINDING" if d["ci"] else "REQUESTING" if state == "SELECTING" else "REBOOTING"
                elif d["mt"] == 5 and m.dst == client:
                    new = "BOUND"
                elif d["mt"] == 6 and m.dst == client:
                    new = "INIT"
                elif d["mt"] == 7 and from_client:
                    new = "INIT"
                if new and new != state:
                    x.states.append((i, client, new))
                    state = new
    return xs


def _dhcp_words(x: _X, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    relayed = d["gi"] and m.src != x.lanes[0] and m.dst != x.lanes[0]
    mt = d["mt"]
    if mt == 1:
        out.append("The client has no address yet and doesn't know where a DHCP server is, so it sends a DISCOVER with "
                   "source address 0.0.0.0 and destination 255.255.255.255 (UDP port 68 to port 67). Every device on its "
                   "LAN receives it." if not relayed else
                   f"The relay agent {m.src} heard the client's broadcast and sends it on as a unicast packet, destination "
                   f"the DHCP server. It writes its own address on the client's LAN, {d['gi']}, in the giaddr field: the server "
                   "picks the address pool by it and sends its answer back to it (RFC 2131 §4.1).")
    elif mt == 2:
        out.append(f"The server offers {d['yi']} (yiaddr) for {d['lease']} seconds, with the options the client needs. It is only an offer: "
                   "nothing is reserved for good until the client asks for it." if not relayed else
                   f"The server answers the relay agent (giaddr {d['gi']}), offering {d['yi']}. The relay passes it on to the client on its LAN.")
        if m.dst == x.lanes[0] and d["gi"]:
            out[-1] = f"The relay agent passes the server's offer of {d['yi']} on to the client on its LAN."
    elif mt == 3:
        if d["ci"]:
            out.append(f"The client already uses {d['ci']} (ciaddr) and asks to keep it: a renewal. Half-way through the lease "
                       "(T1) it asks the server that granted it, by unicast; if that fails, at 87.5% (T2) it asks any server by broadcast (RFC 2131 §4.4.5).")
        else:
            out.append(f"The client asks for {d['req']} (option 50) from the server named in option 54 ({d['sid']}). It is still a "
                       "broadcast: every server that made an offer sees which one was chosen, and the others take theirs back." if not relayed else
                       f"The relay agent sends the client's REQUEST on to the server, again with giaddr {d['gi']}.")
    elif mt == 5:
        out.append(f"The server confirms: {d['yi'] or d['ci']} is the client's for {d['lease']} seconds. The client configures the "
                   "address, mask, gateway and DNS servers from the options and is BOUND." if m.dst == x.lanes[0] or not relayed else
                   f"The server's ACK for {d['yi']}, sent to the relay agent, which passes it on to the client.")
    elif mt == 6:
        out.append("A NAK: the server refuses the address the client asked for (wrong subnet, or the lease is gone). The client "
                   "goes back to INIT and starts again with a DISCOVER.")
    elif mt == 7:
        out.append("The client gives its address back before the lease ends (a RELEASE).")
    elif mt == 4:
        out.append("A DECLINE: the client found the offered address already in use (it checked with ARP) and refuses it.")
    else:
        out.append(f"{DHCP_TYPES.get(mt, 'DHCP')} message.")
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def _dhcp_pills(x: _X):
    p = []
    ack = next((m for m in reversed(x.msgs) if m.data["mt"] == 5), None)   # the last: a relay's copy is the one the client gets
    first = x.msgs[0]
    if ack:
        p.append({"text": f"{ack.data['yi'] or ack.data['ci']} bound in {_ms((ack.last - first.t) * 1000)}", "tip": "First message to the ACK, on the client's link"})
        if ack.data["lease"]:
            p.append({"text": f"lease {ack.data['lease']} s"})
    elif any(m.data["mt"] == 6 for m in x.msgs):
        p.append({"text": "refused (NAK)", "tone": "bad"})
    else:
        p.append({"text": "no ACK", "tone": "warn"})
    if any(m.data["gi"] for m in x.msgs):
        p.append({"text": f"through a relay ({next(m.data['gi'] for m in x.msgs if m.data['gi'])})"})
    return p


def _dns_x(msgs, names: Names):
    xs, open_, byq = [], [], {}
    for m in msgs:
        d = m.data
        if not d["resp"]:
            x = next((x for x in reversed(open_) if x.res == d["src_ip"]), None)   # the resolver working for a client
            if x is None:
                x = _X("dns", (d["src_ip"], d["sport"], d["id"]), m.t)
                x.res = d["dst_ip"]
                x.client_q = m
                xs.append(x)
                open_.append(x)
            byq[(d["id"], d["src_ip"], d["sport"], d["dst_ip"])] = x
            x.add(m)
        else:
            x = byq.get((d["id"], d["dst_ip"], d["dport"], d["src_ip"]))
            if x is None:
                continue          # its query is older than the window
            x.add(m)
            if x.client_q.data["src_ip"] == d["dst_ip"] and x.client_q.data["sport"] == d["dport"] and x.client_q.data["id"] == d["id"]:
                x.answer = m
                if x in open_:
                    open_.remove(x)
        for o in list(open_):
            if m.t - o.end > GAP["dns"]:
                open_.remove(o)
    for x in xs:
        for m in x.msgs:
            m.src = _lane(x, _node(names, m.data["src_ip"]) or m.data["src_ip"], m.data["src_ip"])
            m.dst = _lane(x, _node(names, m.data["dst_ip"]) or m.data["dst_ip"], m.data["dst_ip"])
    return xs


def _dns_words(x: _X, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    cq = x.client_q
    is_client = m is cq or (d["resp"] and d["dst_ip"] == cq.data["src_ip"] and d["id"] == cq.data["id"])
    if not d["resp"]:
        if m is cq and d["rd"]:
            out.append(f"{m.src} asks {m.dst if 'resolver' in m.dst else 'its resolver ' + m.dst} for the {d['qt']} record of {d['qn']}, with Recursion Desired set: "
                       "\"find the whole answer for me\". It is one UDP datagram to port 53.")
        elif m is cq:
            out.append(f"{m.src} asks {m.dst} directly, with Recursion Desired off: the server answers only from what it holds itself.")
        else:
            who = m.src if "resolver" in m.src else f"resolver {m.src}"
            if d["qn"] == "<root>" and d["qt"] == "NS":
                out.append(f"A priming query (RFC 8109): {who} knows the root servers only from its hints file, so before anything "
                           f"else it asks {m.dst} for the current list of root name servers.")
            else:
                out.append(f"The {who} doesn't have the answer cached, so it asks {m.dst} itself. Recursion Desired is "
                           f"{'on' if d['rd'] else 'off'}: {'it forwards the question to another resolver' if d['rd'] else 'an authoritative server answers only for its own zones, or says who to ask next'}.")
            if d["qn"].rstrip(".") != cq.data["qn"].rstrip(".") and cq.data["qn"].rstrip(".").endswith(d["qn"].rstrip(".")):
                out.append(f"It asks for {d['qn']}, not the whole name {cq.data['qn']}: QNAME minimisation (RFC 9156) tells each "
                           "server only as much of the name as it needs.")
    else:
        if d["rcode"]:
            out.append(f"The answer is {DNS_RCODES.get(d['rcode'], d['rcode'])}" + {3: ": the name does not exist.", 2: ": the server could not get an answer.",
                                                                                   5: ": the server refuses to answer this source."}.get(d["rcode"], "."))
        elif d["nans"]:
            out.append(f"The answer: {d['qn']} → {', '.join(d['ans'][:4])}." + (" The Authoritative Answer bit is set: this server owns the zone." if d["aa"] else ""))
        elif d["zone"]:
            out.append(f"A referral: this server does not have the answer, but it names the servers for {d['zone']} "
                       f"({', '.join(d['ns'][:3])}{' …' if len(d['ns']) > 3 else ''}). The resolver asks one of them next.")
        else:
            out.append("No records of that type for the name (NOERROR with an empty answer).")
        if is_client:
            subs = [mm for mm in x.msgs if not mm.data["resp"] and mm is not cq]
            took = (m.last - cq.t) * 1000
            out.append(f"Back at the client {_ms(took)} after its query." + (f" The resolver asked {len(subs)} other server question{'s' if len(subs) != 1 else ''} to find it." if subs
                       else " The resolver asked nobody else: the answer came from its cache."))
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def _dns_pills(x: _X):
    ans = getattr(x, "answer", None)
    subs = [m for m in x.msgs if not m.data["resp"] and m is not x.client_q]
    p = []
    if ans:
        p.append({"text": f"answered in {_ms((ans.last - x.client_q.t) * 1000)}", "tip": "Query to answer, on the client's link"})
        p.append({"text": "from the resolver's cache" if not subs else f"{len(subs)} quer{'y' if len(subs) == 1 else 'ies'} by the resolver",
                  "tone": "ok" if not subs else None})
        if ans.data["rcode"]:
            p.append({"text": DNS_RCODES.get(ans.data["rcode"], str(ans.data["rcode"])), "tone": "bad"})
    else:
        p.append({"text": "no answer yet", "tone": "warn"})
    return p


def _icmp_x(msgs, names: Names):
    xs = _group(msgs, "icmp", lambda m: m.xkey)
    for x in xs:
        trace = x.key[0] == "trace" or any(m.data["t"] == "error" and m.data["exceeded"] for m in x.msgs)
        x.kind = "traceroute" if trace else "ping"
        src_ip, dst_ip = x.key[1], x.key[2]
        src = _lane(x, _node(names, src_ip) or src_ip, src_ip)
        hops = {}
        for m in x.msgs:
            d = m.data
            if d["t"] == "error":
                m.src = _node(names, d["src_ip"]) or d["src_ip"]
                hops.setdefault(m.src, d["src_ip"])
        # routers in the order of the TTL they answered for; the destination last
        for m in x.msgs:
            d = m.data
            if d["t"] == "error":
                q = next((p for p in x.msgs if p.data["t"] in ("probe", "echo") and p.data.get("dport", "x") == d["dport"]
                          and (d["dport"] is not None or p.data.get("seq") == d["seq"]) and p.t <= m.t), None)
                m.ttl = q.data["ttl"] if q else None
        dst = x.dst = _node(names, dst_ip) or dst_ip
        # routers in the order of the TTL they answered for, then any other router that sent an error; the destination last
        order = sorted({m.src for m in x.msgs if m.data["t"] == "error" and m.src != dst},
                       key=lambda n: (not any(m.data["exceeded"] for m in x.msgs if m.src == n and m.data["t"] == "error"),
                                      min((m.ttl or 99) for m in x.msgs if m.src == n and m.data["t"] == "error")))
        for n in order:
            _lane(x, n, hops.get(n))
        _lane(x, dst, dst_ip)
        for m in x.msgs:
            d = m.data
            if d["t"] == "error":
                m.dst = _lane(x, _node(names, d["dst_ip"]) or d["dst_ip"], d["dst_ip"])
            elif d["t"] == "echo" and not d["req"]:
                m.src, m.dst = _lane(x, _node(names, d["src_ip"]) or d["src_ip"], d["src_ip"]), src
        arrived = [m.ttl for m in x.msgs if m.data["t"] == "error" and m.src == dst and m.ttl]
        arrived += [p.data["ttl"] for p in x.msgs if p.data["t"] == "echo" and p.data["req"] and p.data["ttl"]
                    and any(e.data["t"] == "echo" and not e.data["req"] and e.data["seq"] == p.data["seq"] for e in x.msgs)]
        x.reach = min(arrived) if arrived else None      # the smallest TTL that reached the destination
        for m in x.msgs:
            d = m.data
            if d["t"] in ("probe", "echo") and d.get("req", True):
                err = next((e for e in x.msgs if e.data["t"] == "error" and e.t >= m.t and not e.data["of_reply"]
                            and ((d["t"] == "probe" and e.data["dport"] == d["dport"]) or (d["t"] == "echo" and e.data["seq"] == d["seq"]))), None)
                rep = d["t"] == "echo" and next((e for e in x.msgs if e.data["t"] == "echo" and not e.data["req"] and e.data["seq"] == d["seq"]), None)
                m.src = src
                d["beyond"] = False
                if err:
                    m.dst = err.src
                elif rep or (d["t"] == "echo" and x.kind == "ping"):
                    m.dst = dst
                elif x.reach is not None and d["ttl"] is not None and d["ttl"] >= x.reach:
                    m.dst, d["beyond"] = dst, True     # it got there; its answer was not sent (rate limit)
                else:
                    m.dst = None        # no answer recorded: drawn as lost
    return xs


def _icmp_words(x: _X, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    if d["t"] == "probe":
        out.append(f"traceroute's probe with TTL {d['ttl']}: a UDP datagram to an unlikely port ({d['dport']}). Every router "
                   "subtracts one from the TTL before forwarding; the router where it reaches 0 drops the packet and sends an "
                   "ICMP Time exceeded back to the source (RFC 791, RFC 1812 §5.3.1). So TTL 1 makes the first router answer, "
                   "TTL 2 the second, and so on.")
        if d.get("beyond"):
            out.append(f"Its TTL is at least the destination's distance ({x.reach} hops), so it reached {m.dst}, but no answer was "
                       "recorded. traceroute sends many probes at once, so some go out before the first answer from the destination "
                       "comes back. Linux sends only a burst of ICMP errors to one destination, then about one a second "
                       "(sysctl icmp_ratelimit, 1000 ms by default): the later probes get none. traceroute has stopped by then.")
        elif m.dst:
            out.append("traceroute sends three probes per TTL, and many at once without waiting for the answers: where the "
                       "answers are slower than that, probes and answers cross on the ladder.")
        else:
            out.append("No answer was recorded for this probe: the router at that distance sent nothing back, so traceroute prints * for it.")
    elif d["t"] == "echo":
        out.append(f"An ICMP Echo {'request: ping asks the destination to answer' if d['req'] else 'reply: the destination answers the request with the same identifier and sequence number'} (RFC 792).")
        if d["req"]:
            rep = next((e for e in x.msgs if e.data["t"] == "echo" and not e.data["req"] and e.data["seq"] == d["seq"]), None)
            if rep and m.link in rep.seen:
                out.append(f"Its reply came back {_ms((rep.last - m.t) * 1000)} later, as recorded on {m.link}: that is the round trip ping prints.")
            elif rep:
                out.append(f"Its reply was recorded on {', '.join(rep.seen)} but never on {m.link}: it did not get back to the source, "
                           "so ping counts this request as lost.")
            elif m.dst:
                out.append("No reply was recorded for it.")
        else:
            out.append(f"Its TTL was {d['ttl']} where it was recorded first: it started at the sender's default (64 on Linux) and "
                       "lost one at each router it crossed.")
    else:
        if d["exceeded"]:
            out.append(f"{m.src} received a packet whose TTL reached 0 there, so it dropped it and sent this Time exceeded "
                       f"back to the source, {d['dst_ip']}. Its source address, {d['src_ip']}, is what traceroute prints for this hop. "
                       "Which of its addresses a router uses is its own choice: Linux takes the address of the interface the error "
                       "leaves by (sysctl icmp_errors_use_inbound_ifaddr, off by default).")
        elif d["dport"] is not None and d["code"] == (4 if d["v6"] else 3):
            out.append(f"Port unreachable from the destination {m.src} itself: no program listens on UDP port {d['dport']}. "
                       "This is how traceroute knows it has arrived, and it stops.")
        else:
            if d.get("of_reply"):
                out.append(f"The packet it quotes is the echo reply (seq {d['seq']}) from {d['isrc']} to {d['idst']}: the answer "
                           f"to the ping was dropped on its way back, and this error goes to the replier, {d['dst_ip']}.")
            out.append(f"{m.src} could not deliver the packet: {UNREACH.get(d['code'], 'code ' + str(d['code']))}." +
                       (f" Its next-hop MTU is {d['mtu']} bytes: the source must send smaller packets (path MTU discovery, RFC 1191)." if d["mtu"] else ""))
        out.append("An ICMP error carries the IP header and the first bytes of the packet that caused it, so the source can tell which of its packets it answers.")
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def _icmp_pills(x: _X):
    p = []
    if x.kind == "ping":
        reqs = [m for m in x.msgs if m.data["t"] == "echo" and m.data["req"]]
        reps = {m.data["seq"]: m for m in x.msgs if m.data["t"] == "echo" and not m.data["req"]}
        # answered: the reply was recorded on the request's first link, the source's own (a reply dropped on the way back is not)
        rtts = [(reps[q.data["seq"]].last - q.t) * 1000 for q in reqs if q.data["seq"] in reps and q.link in reps[q.data["seq"]].seen]
        p.append({"text": f"{len(reqs)} sent, {len(rtts)} answered", "tone": None if len(rtts) == len(reqs) else "warn"})
        if rtts:
            p.append({"text": f"round trip {_ms(min(rtts))}–{_ms(max(rtts))}" if max(rtts) - min(rtts) >= 1 else f"round trip {_ms(sum(rtts) / len(rtts))}",
                      "tip": "Request to reply, as recorded on the link nearest the source"})
        errs = [m for m in x.msgs if m.data["t"] == "error"]
        if errs:
            p.append({"text": f"{len(errs)} ICMP error{'s' if len(errs) != 1 else ''}", "tone": "bad"})
    else:
        hops = len(x.lanes) - 2
        done = any(m.data["t"] == "error" and not m.data["exceeded"] and m.src == x.dst for m in x.msgs) or any(m.data["t"] == "echo" and not m.data["req"] for m in x.msgs)
        p.append({"text": f"{max(0, hops)} router{'s' if hops != 1 else ''} answered"})
        p.append({"text": "destination reached" if done else "destination not reached", "tone": "ok" if done else "warn"})
        lost = sum(1 for m in x.msgs if m.data["t"] in ("probe", "echo") and m.data.get("req", True) and m.dst is None)
        if lost:
            p.append({"text": f"{lost} probe{'s' if lost != 1 else ''} without an answer (*)", "tone": "warn"})
        past = sum(1 for m in x.msgs if m.data.get("beyond"))
        if past:
            p.append({"text": f"{past} probe{'s' if past != 1 else ''} past the destination", "tip": "Sent before traceroute knew it had arrived; the destination's ICMP rate limit left them unanswered"})
    return p


def _bgp_x(msgs, names: Names):
    xs = _group(msgs, "bgp", lambda m: m.xkey)
    for x in xs:
        st, opened, kas = {}, {}, {}
        for i, m in enumerate(x.msgs):
            d = m.data
            m.src = _lane(x, _node(names, d["src_ip"]) or d["src_ip"], d["src_ip"])
            m.dst = _lane(x, _node(names, d["dst_ip"]) or d["dst_ip"], d["dst_ip"])
            new = []   # RFC 4271 §8.2.2, as the wire shows it
            b = d.get("bgp")
            if d.get("tcp") == "SYN":
                new.append((m.src, "Connect"))
            elif d.get("tcp") in ("FIN", "RST") and st.get(m.src) not in (None, "Idle"):
                new += [(m.src, "Idle"), (m.dst, "Idle")]
            elif b == "OPEN":
                opened[m.src] = d
                new.append((m.src, "OpenSent") if st.get(m.src) not in ("OpenSent", "OpenConfirm") else (m.src, st[m.src]))
            elif b == "KEEPALIVE":
                if st.get(m.src) in (None, "Connect", "OpenSent") and m.dst in opened:
                    new.append((m.src, "OpenConfirm"))
                    if kas.get(m.dst):      # the peer's KEEPALIVE came first: this side read it right after
                        new.append((m.src, "Established"))
                if st.get(m.dst) == "OpenConfirm":
                    new.append((m.dst, "Established"))
                if m.src in opened:
                    kas[m.src] = True
            elif b == "NOTIFICATION":
                new += [(m.src, "Idle"), (m.dst, "Idle")]
            if b == "OPEN":
                kas.pop(m.src, None)
            for lane, s in new:
                if st.get(lane) != s:
                    st[lane] = s
                    x.states.append((i, lane, s))
        x.final = st
        x.opened = opened
    return xs


def _bgp_words(x: _X, m: _Msg, names: Names) -> list[str]:
    d, out = m.data, []
    b, tcp = d.get("bgp"), d.get("tcp")
    if tcp == "SYN":
        out.append(f"{m.src} opens a TCP connection to port 179 on {m.dst}: BGP runs over TCP, which brings it ordered, "
                   "reliable delivery (RFC 4271 §2). Both peers may try at once; one connection is kept.")
    elif tcp == "SYN-ACK":
        out.append(f"{m.src} accepts the TCP connection.")
    elif tcp in ("FIN", "RST"):
        k = x.msgs.index(m)
        up = any(st == "Established" for i, _, st in x.states if i < k)
        if up:
            out.append(f"{m.src} closes the TCP connection ({tcp}). The BGP session over it is over: each side drops the routes it learnt over it.")
        elif any(mm.data.get("bgp") == "OPEN" for mm in x.msgs if mm.t <= m.t):
            out.append(f"{m.src} closes the TCP connection ({tcp}) before a session was established on it. When both peers open a "
                       "connection at once, the one opened by the router with the higher BGP identifier is kept and the other is "
                       "closed (RFC 4271 §6.8); look for a connection opened at the same moment in the list above.")
        else:
            out.append(f"{m.src} closes the TCP connection ({tcp}) before any BGP message was sent on it.")
    elif b == "OPEN":
        out.append(f"The first BGP message on the connection. {m.src} says who it is: AS {d['asn']}, BGP identifier {d['rid']}, "
                   f"and the hold time it proposes, {d['hold']} s. The peer checks the AS number against its configuration; "
                   "both sides use the smaller hold time (RFC 4271 §4.2).")
        other = x.opened.get(m.dst) if hasattr(x, "opened") else None
        if other and other.get("hold") is not None and d["hold"] is not None:
            out.append(f"{m.dst} proposed {other['hold']} s, so the session's hold time is {min(other['hold'], d['hold'])} s.")
    elif b == "KEEPALIVE":
        prev = [mm for mm in x.msgs if mm.src == m.src and mm.data.get("bgp") in ("KEEPALIVE", "UPDATE") and mm.t < m.t]
        out.append("A KEEPALIVE: 19 bytes that say only \"I am still here\". The first one answers an OPEN and accepts it; "
                   "after that each side sends one every keepalive interval (a third of the hold time by default). If no "
                   "KEEPALIVE or UPDATE arrives within the hold time, the peer closes the session (RFC 4271 §4.4).")
        if prev:
            out.append(f"{_ms((m.t - prev[-1].t) * 1000)} since {m.src}'s previous KEEPALIVE or UPDATE.")
    elif b == "UPDATE":
        if d.get("eor"):
            out.append("An empty UPDATE: End-of-RIB. The sender has sent everything it has for this address family (RFC 4724).")
        else:
            out.append(f"An UPDATE: {m.src} announces {d.get('announced', 0)} prefix{'es' if d.get('announced') != 1 else ''} with one set of "
                       f"path attributes (AS_PATH, NEXT_HOP, …), and withdraws {d.get('withdrawn', 0)}. The peer runs best-path "
                       "selection for each prefix it changes.")
    elif b == "NOTIFICATION":
        out.append(f"A NOTIFICATION: {d.get('error')}. It is the last message on the connection: the sender closes it and both "
                   "sides drop the session's routes.")
    else:
        out.append(f"A BGP {b} message.")
    out.append(f"Recorded on {len(m.seen)} link{'s' if len(m.seen) != 1 else ''}: {', '.join(m.seen)}.")
    return out


def _bgp_pills(x: _X):
    p = []
    est = [s for s in x.final.values()]
    if est and all(s == "Established" for s in est) and len(est) == 2:
        p.append({"text": "Established", "tone": "ok"})
    elif any(m.data.get("bgp") == "NOTIFICATION" for m in x.msgs):
        p.append({"text": "closed by a NOTIFICATION", "tone": "bad"})
    elif any(m.data.get("tcp") in ("FIN", "RST") for m in x.msgs):
        p.append({"text": "closed", "tone": "warn"})
    holds = [o["hold"] for o in x.opened.values() if o.get("hold") is not None]
    if len(holds) == 2:
        p.append({"text": f"hold time {min(holds)} s", "tip": "The smaller of the two OPENs' hold times"})
    elif not x.opened:
        p.append({"text": "OPEN not recorded", "tone": "warn", "tip": "The session came up more than 5 minutes ago: reset it to see its OPENs"})
    n = lambda k: sum(1 for m in x.msgs if m.data.get("bgp") == k)
    p.append({"text": f"{n('KEEPALIVE')} KEEPALIVE · {n('UPDATE')} UPDATE"})
    return p


GROUP = {"arp": _arp_x, "dhcp": _dhcp_x, "dns": _dns_x, "icmp": _icmp_x, "bgp": _bgp_x}
WORDS = {"arp": _arp_words, "dhcp": _dhcp_words, "dns": _dns_words, "icmp": _icmp_words, "bgp": _bgp_words}
PILLS = {"arp": _arp_pills, "dhcp": _dhcp_pills, "dns": _dns_pills, "icmp": _icmp_pills, "bgp": _bgp_pills}


def _title(x: _X) -> str:
    m = x.msgs[0]
    if x.proto == "arp":
        d = m.data
        if d["probe"]:
            return f"{m.src}: is anyone using {d['tpa']}?"
        return f"{m.src}: who has {d['tpa']}?" if d["op"] == 1 and not d["grat"] else f"{m.src}: {d['spa']} is at {d['sha']}"
    if x.proto == "dhcp":
        return f"{x.lanes[0]} · transaction {x.key}"
    if x.proto == "dns":
        q = x.client_q.data
        return f"{x.client_q.src}: {q['qt']} {q['qn']}"
    if x.proto == "icmp":
        return f"{x.kind} {x.lanes[0]} → {x.lanes[-1]}"
    if x.proto == "bgp":
        d0 = x.msgs[0].data          # the first message's source is lanes[0]: its ports in that order
        return f"{x.lanes[0]} ↔ {x.lanes[1] if len(x.lanes) > 1 else '?'} · TCP {d0['sport']}/{d0['dport']}"
    return x.proto


def build(proto: str, per_link: dict[str, list[dict]], names: Names | None = None) -> list[dict]:
    """The exchanges of one protocol, oldest first, from each link's tshark rows ({link id: [row]})."""
    names = names or Names()
    xs = GROUP[proto](messages(proto, per_link), names)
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
                         "fields": [[k, str(v)] for k, v in m.fields if v not in (None, "")], "what": WORDS[proto](x, m, names),
                         "seen_on": m.seen, "link": m.link, "pk": m.pk, "states": states.get(i, []),
                         "bcast": bool(m.data.get("bcast"))})
        out.append({"id": f"{proto}:{'|'.join(map(str, x.key if isinstance(x.key, tuple) else (x.key,)))}@{t0:.6f}",
                    "proto": proto, "kind": getattr(x, "kind", proto), "title": _title(x), "start": t0, "end": x.end,
                    "duration_ms": round((x.end - t0) * 1000, 3),
                    "lanes": [{"id": n, "sub": x.sub.get(n)} for n in x.lanes], "messages": msgs,
                    "total": x.total, "pills": PILLS[proto](x)})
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


def exchanges(lab, proto: str, window: int = WINDOW) -> dict:
    """GET /api/labs/<id>/exchanges?proto=…: the protocol's exchanges from the last `window` seconds."""
    from . import history
    protos = protos_of(lab)
    if proto not in protos:
        return {"enabled": False, "protos": protos, "exchanges": []}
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
            "exchanges": xs[-MAX_EXCHANGES:], "truncated": len(xs) > MAX_EXCHANGES}

"""Compact protocol fields of live packets, for show cards (WORKBOOK_ICD §6.1 "Protocol fields").

A live show card animates real packets on a link. With `detail=pdu` the capture endpoint runs tshark
with `-T ek` and a fixed list of fields (FIELDS), and this module turns each packet into one JSON line:

    {"src": "10.0.10.2", "dst": "224.0.0.5", "proto": "OSPF", "info": "Hello Packet", "egress": true,
     "pdu": {"proto": "OSPF Hello", "fields": [["Router ID", "10.255.0.2"], ...], "tag": ["Router ID", ...]}}

`src`, `dst`, `proto` and `info` are what the summary capture gave (tshark's columns), so a card's
`match:` works as before; `egress` says whether the captured interface sent the frame (its MAC is the
source MAC), which places packets that have no IP address (IS-IS, ARP). `pdu` is a handful of key
fields per message, the same compact form a card's simulated frames carry (`pdu:` in the YAML), not a
full dissection. Protocols without a decoder here get no `pdu` and animate as before.

tshark is already in the VM (the capture panel uses it); nothing new is installed in the lab images.
"""
from __future__ import annotations

import json
import re
import subprocess

# Every field any decoder below reads; tshark prints only those present in a packet.
FIELDS = [
    "frame.protocols", "eth.src", "ip.src", "ip.dst", "ipv6.src", "ipv6.dst", "_ws.col.Protocol", "_ws.col.Info",
    # OSPF (v2 and v3)
    "ospf.version", "ospf.msg", "ospf.srcrouter", "ospf.area_id", "ospf.hello.network_mask", "ospf.hello.hello_interval",
    "ospf.hello.router_dead_interval", "ospf.hello.router_priority", "ospf.hello.designated_router",
    "ospf.hello.backup_designated_router", "ospf.hello.active_neighbor", "ospf.db.interface_mtu", "ospf.db.dd_sequence",
    "ospf.dbd.i", "ospf.dbd.m", "ospf.dbd.ms", "ospf.ls.number_of_lsas", "ospf.lsa", "ospf.v3.lsa", "ospf.lsa.id",
    "ospf.advrouter", "ospf.lsa.seqnum", "ospf.lsa.age",
    # IS-IS
    "isis.type", "isis.hello.circuit_type", "isis.hello.source_id", "isis.hello.holding_timer", "isis.hello.priority",
    "isis.hello.lan_id", "isis.hello.adjacency_state", "isis.hello.neighbor_systemid", "isis.lsp.lsp_id",
    "isis.lsp.sequence_number", "isis.lsp.remaining_life", "isis.csnp.source_id", "isis.psnp.source_id",
    "isis.csnp.lsp_id", "isis.csnp.lsp_seq_num",
    # BGP
    "bgp.type", "bgp.open.version", "bgp.open.myas", "bgp.cap.4as", "bgp.open.holdtime", "bgp.open.identifier",
    "bgp.nlri_prefix", "bgp.mp_reach_nlri_ipv4_prefix", "bgp.prefix_length", "bgp.withdrawn_prefix",
    "bgp.update.path_attribute.as_path_segment.as4", "bgp.update.path_attribute.as_path_segment.as2",
    "bgp.update.path_attribute.next_hop", "bgp.update.path_attribute.mp_reach_nlri.next_hop.ipv4",
    "bgp.update.path_attribute.mp_reach_nlri.next_hop.ipv6", "bgp.update.path_attribute.origin",
    "bgp.notify.major_error", "bgp.notify.minor_error_cease", "bgp.notify.minor_error_open",
    "bgp.notify.minor_error_update", "bgp.notify.minor_error",
    # LDP
    "ldp.msg.type", "ldp.hdr.ldpid.lsr", "ldp.hdr.ldpid.lsid", "ldp.msg.tlv.hello.hold", "ldp.msg.tlv.hello.targeted",
    "ldp.msg.tlv.sess.ka", "ldp.msg.tlv.fec.pfval", "ldp.msg.tlv.generic.label",
    # ARP, ICMP, DHCP, DNS
    "arp.opcode", "arp.src.hw_mac", "arp.src.proto_ipv4", "arp.dst.proto_ipv4",
    "icmp.type", "icmp.code", "icmp.ident", "icmp.seq", "icmpv6.type", "icmpv6.nd.ns.target_address",
    "icmpv6.nd.na.target_address",
    "dhcp.option.dhcp", "dhcp.hw.mac_addr", "dhcp.ip.your", "dhcp.ip.relay", "dhcp.hops",
    "dhcp.option.requested_ip_address", "dhcp.option.dhcp_server_id", "dhcp.option.ip_address_lease_time",
    "dhcp.option.router",
    "dns.id", "dns.flags.response", "dns.flags.rcode", "dns.qry.name", "dns.qry.type", "dns.a", "dns.aaaa",
    # TCP
    "tcp.srcport", "tcp.dstport", "tcp.flags", "tcp.seq", "tcp.ack", "tcp.window_size", "tcp.len",
    "tcp.options.mss_val", "tcp.options.wscale.shift", "tcp.options.sack_perm",
    # BFD, VRRP, PIM
    "bfd.sta", "bfd.my_discriminator", "bfd.your_discriminator", "bfd.desired_min_tx_interval",
    "bfd.required_min_rx_interval", "bfd.detect_time_multiplier",
    "vrrp.version", "vrrp.type", "vrrp.virt_rtr_id", "vrrp.prio", "vrrp.adver_int", "vrrp.ip_addr",
    "pim.type", "pim.holdtime", "pim.dr_priority", "pim.upstream_neighbor", "pim.group", "pim.join_ip", "pim.prune_ip",
]

MAX_FIELDS = 8      # a compact table, not a dissection


def argv(nsenter_pid: int, iface: str, bpf: str = "", decode_as=()) -> list[str]:
    """tshark in the node's network namespace, one JSON document per packet with FIELDS only.
    `decode_as` are tshark -d rules (core.DECODE_AS), so the Info column matches the summary capture's."""
    out = ["nsenter", "-t", str(nsenter_pid), "-n", "tshark", "-l", "-n", "-Q", "-i", iface, "-T", "ek"]
    for d in decode_as:
        out += ["-d", d]
    for f in FIELDS:
        out += ["-e", f]
    if bpf:
        out += ["-f", bpf]
    return out


IFACE_RE = re.compile(r"^[A-Za-z0-9_.@-]{1,32}$")


def iface_mac(nsenter_pid: int, iface: str) -> str:
    """The captured interface's MAC, so each packet can say whether this interface sent it.
    Asked over netlink (`ip link`) inside the node's namespace: /sys stays the VM's own sysfs under
    `nsenter -n`, so reading /sys/class/net there never finds the node's interface (#337)."""
    if not IFACE_RE.match(iface):
        return ""
    try:
        r = subprocess.run(["nsenter", "-t", str(nsenter_pid), "-n", "ip", "-o", "link", "show", "dev", iface],
                           capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return link_mac(r.stdout) if r.returncode == 0 else ""


MAC_RE = re.compile(r"\blink/ether\s+([0-9a-fA-F]{2}(?::[0-9a-fA-F]{2}){5})\b")


def link_mac(ip_link: str) -> str:
    """The MAC in one `ip -o link show` line, lower case; "" when the line has none."""
    m = MAC_RE.search(ip_link)
    return m.group(1).lower() if m else ""


# ---------------------------------------------------------------- helpers

def _all(layers: dict, field: str) -> list[str]:
    v = layers.get(field.replace(".", "_").lower())
    if v is None:
        return []
    return [str(x) for x in (v if isinstance(v, list) else [v])]


def _one(layers: dict, field: str, default: str = "") -> str:
    v = _all(layers, field)
    return v[0] if v else default


def _int(s: str, default: int | None = None) -> int | None:
    try:
        return int(str(s), 0)
    except (TypeError, ValueError):
        return default


def _list(vals: list[str], n: int = 3) -> str:
    """At most n values, then "+k"."""
    if not vals:
        return "none"
    return ", ".join(vals[:n]) + (f" +{len(vals) - n}" if len(vals) > n else "")


def _bit(s: str) -> bool:
    return str(s).lower() in ("1", "true")


def _hex(s: str) -> str:
    n = _int(s)
    return f"0x{n:08x}" if n is not None else s


class _Pdu:
    def __init__(self, proto: str):
        self.proto, self.fields, self.tag = proto, [], []

    def add(self, key: str, value, tag: bool = False):
        if value is None or value == "":
            return self
        self.fields.append([key, str(value)])
        if tag:
            self.tag.append(key)
        return self

    def out(self) -> dict:
        return {"proto": self.proto, "fields": self.fields[:MAX_FIELDS], "tag": [t for t in self.tag if t in dict(self.fields[:MAX_FIELDS])]}


# ---------------------------------------------------------------- decoders, one per protocol

OSPF_MSG = {1: "Hello", 2: "DB Description", 3: "LS Request", 4: "LS Update", 5: "LS Ack"}
OSPF_LSA = {1: "Router", 2: "Network", 3: "Summary", 4: "ASBR-Summary", 5: "AS-External", 7: "NSSA",
            9: "Opaque-link", 10: "Opaque-area", 11: "Opaque-AS"}
OSPF3_LSA = {0x2001: "Router", 0x2002: "Network", 0x2003: "Inter-Area-Prefix", 0x2004: "Inter-Area-Router",
             0x4005: "AS-External", 0x2007: "NSSA", 0x0008: "Link", 0x2009: "Intra-Area-Prefix"}


def _ospf(L: dict) -> dict | None:
    msg = _int(_one(L, "ospf.msg"))
    v3 = _one(L, "ospf.version") == "3"
    p = _Pdu(f"OSPF{'v3' if v3 else ''} {OSPF_MSG.get(msg, f'type {msg}')}")
    p.add("Router ID", _one(L, "ospf.srcrouter"), tag=True)
    if msg == 1:
        hello, dead = _one(L, "ospf.hello.hello_interval"), _one(L, "ospf.hello.router_dead_interval")
        p.add("Area", _one(L, "ospf.area_id"))
        p.add("Hello/Dead", f"{hello}/{dead} s" if hello else "", tag=True)
        p.add("Priority", _one(L, "ospf.hello.router_priority"))
        p.add("DR", _one(L, "ospf.hello.designated_router"), tag=True)
        p.add("BDR", _one(L, "ospf.hello.backup_designated_router"))
        p.add("Neighbors", _list(_all(L, "ospf.hello.active_neighbor")))
        p.add("Mask", _one(L, "ospf.hello.network_mask"))
    elif msg == 2:
        flags = [n for f, n in (("ospf.dbd.i", "I"), ("ospf.dbd.m", "M"), ("ospf.dbd.ms", "MS")) if _bit(_one(L, f))]
        p.add("Flags", "|".join(flags) or "none", tag=True)
        p.add("MTU", _one(L, "ospf.db.interface_mtu"), tag=True)
        p.add("DD seq", _one(L, "ospf.db.dd_sequence"))
        n = len(_all(L, "ospf.lsa.id"))
        p.add("LSA headers", n)
    else:
        ids, advs = _all(L, "ospf.lsa.id"), _all(L, "ospf.advrouter")
        types = [OSPF3_LSA.get(_int(t), t) for t in _all(L, "ospf.v3.lsa")] if v3 else [OSPF_LSA.get(_int(t), t) for t in _all(L, "ospf.lsa")]
        if msg == 4:
            p.add("LSAs", _one(L, "ospf.ls.number_of_lsas") or len(ids), tag=True)
        elif ids:
            p.add("LSAs" if msg == 3 else "LSA headers", len(ids), tag=True)
        if types:
            p.add("First LSA", f"{types[0]} {ids[0] if ids else ''}".strip(), tag=True)
        if advs:
            p.add("Adv router", advs[0])
        seqs = _all(L, "ospf.lsa.seqnum")
        if seqs:
            p.add("Seq", _hex(seqs[0]))
    return p.out()


ISIS_TYPE = {15: "L1 LAN IIH", 16: "L2 LAN IIH", 17: "P2P IIH", 18: "L1 LSP", 20: "L2 LSP",
             24: "L1 CSNP", 25: "L2 CSNP", 26: "L1 PSNP", 27: "L2 PSNP"}
ISIS_CIRCUIT = {1: "L1", 2: "L2", 3: "L1L2"}
ISIS_ADJ = {0: "Up", 1: "Initializing", 2: "Down"}


def _isis(L: dict) -> dict | None:
    t = _int(_one(L, "isis.type"))
    p = _Pdu(f"IS-IS {ISIS_TYPE.get(t, f'type {t}')}")
    if t in (15, 16, 17):
        p.add("Source ID", _one(L, "isis.hello.source_id"), tag=True)
        ct = _int(_one(L, "isis.hello.circuit_type"))
        p.add("Circuit type", ISIS_CIRCUIT.get(ct, ct) if ct is not None else "")
        hold = _one(L, "isis.hello.holding_timer")
        p.add("Holding time", f"{hold} s" if hold else "", tag=True)
        if t == 17:
            st = _int(_one(L, "isis.hello.adjacency_state"))
            p.add("3-way state", ISIS_ADJ.get(st, st) if st is not None else "", tag=True)
            p.add("Neighbor", _one(L, "isis.hello.neighbor_systemid"))
        else:
            p.add("Priority", _one(L, "isis.hello.priority"))
            p.add("LAN ID", _one(L, "isis.hello.lan_id"), tag=True)
    elif t in (18, 20):
        p.add("LSP ID", _one(L, "isis.lsp.lsp_id"), tag=True)
        p.add("Seq", _hex(_one(L, "isis.lsp.sequence_number")), tag=True)
        life = _one(L, "isis.lsp.remaining_life")
        p.add("Lifetime", f"{life} s" if life else "", tag=True)
    elif t in (24, 25, 26, 27):
        src = _one(L, "isis.csnp.source_id") if t in (24, 25) else _one(L, "isis.psnp.source_id")
        p.add("Source ID", src, tag=True)
        ids = _all(L, "isis.csnp.lsp_id")
        p.add("LSP entries", len(ids), tag=True)
        if ids:
            p.add("First", ids[0])
    return p.out()


BGP_TYPE = {1: "OPEN", 2: "UPDATE", 3: "NOTIFICATION", 4: "KEEPALIVE", 5: "ROUTE-REFRESH"}
BGP_ERR = {1: "Message Header Error", 2: "OPEN Message Error", 3: "UPDATE Message Error", 4: "Hold Timer Expired",
           5: "FSM Error", 6: "Cease"}
BGP_ORIGIN = {0: "IGP", 1: "EGP", 2: "incomplete"}
BGP_CEASE = {1: "Max prefixes", 2: "Admin shutdown", 3: "Peer deconfigured", 4: "Admin reset", 5: "Connection rejected",
             6: "Config change", 7: "Collision", 8: "Out of resources", 9: "Hard reset", 10: "BFD down"}


def _bgp(L: dict) -> dict | None:
    types = [_int(x) for x in _all(L, "bgp.type")]
    t = types[0] if types else None
    p = _Pdu(f"BGP {BGP_TYPE.get(t, f'type {t}')}")
    if len(types) > 1:
        p.add("Messages", f"{len(types)} in this segment")
    if t == 1:
        asn = _one(L, "bgp.cap.4as") or _one(L, "bgp.open.myas")
        p.add("My AS", asn, tag=True)
        hold = _one(L, "bgp.open.holdtime")
        p.add("Hold time", f"{hold} s" if hold else "", tag=True)
        p.add("BGP ID", _one(L, "bgp.open.identifier"), tag=True)
        p.add("Version", _one(L, "bgp.open.version"))
    elif t == 2:
        pfx = _all(L, "bgp.nlri_prefix") + _all(L, "bgp.mp_reach_nlri_ipv4_prefix")
        lens = _all(L, "bgp.prefix_length")
        wd = _all(L, "bgp.withdrawn_prefix")
        # prefix lengths come in packet order: withdrawn first, then NLRI
        ok = len(lens) == len(wd) + len(pfx)
        shown = [f"{a}/{n}" for a, n in zip(pfx, lens[len(wd):])] if ok else pfx
        gone = [f"{a}/{n}" for a, n in zip(wd, lens)] if ok else wd
        if shown:
            p.add("NLRI", _list(shown, 2), tag=True)
        if gone:
            p.add("Withdrawn", _list(gone, 2), tag=True)
        path = _all(L, "bgp.update.path_attribute.as_path_segment.as4") or _all(L, "bgp.update.path_attribute.as_path_segment.as2")
        if shown or path:
            p.add("AS_PATH", " ".join(path) if path else "(empty)", tag=True)
        nh = (_one(L, "bgp.update.path_attribute.next_hop") or _one(L, "bgp.update.path_attribute.mp_reach_nlri.next_hop.ipv4")
              or _one(L, "bgp.update.path_attribute.mp_reach_nlri.next_hop.ipv6"))
        p.add("NEXT_HOP", nh, tag=True)
        o = _int(_one(L, "bgp.update.path_attribute.origin"))
        p.add("ORIGIN", BGP_ORIGIN.get(o, o) if o is not None else "")
        if not shown and not wd and not path:
            p.add("NLRI", "none (End-of-RIB)", tag=True)
    elif t == 3:
        code = _int(_one(L, "bgp.notify.major_error"))
        p.add("Error", f"{code} {BGP_ERR.get(code, '')}".strip() if code is not None else "", tag=True)
        cease = _int(_one(L, "bgp.notify.minor_error_cease"))
        sub = (f"{cease} {BGP_CEASE.get(cease, '')}".strip() if cease is not None else _one(L, "bgp.notify.minor_error_open")
               or _one(L, "bgp.notify.minor_error_update") or _one(L, "bgp.notify.minor_error"))
        p.add("Subcode", sub, tag=True)
    return p.out()


LDP_MSG = {0x0001: "Notification", 0x0100: "Hello", 0x0200: "Initialization", 0x0201: "KeepAlive", 0x0300: "Address",
           0x0301: "Address Withdraw", 0x0400: "Label Mapping", 0x0401: "Label Request", 0x0402: "Label Withdraw",
           0x0403: "Label Release", 0x0404: "Label Abort Request"}


def _ldp(L: dict) -> dict | None:
    types = [_int(x) for x in _all(L, "ldp.msg.type")]
    t = types[0] if types else None
    p = _Pdu(f"LDP {LDP_MSG.get(t, f'type {t}')}")
    lsr, sp = _one(L, "ldp.hdr.ldpid.lsr"), _one(L, "ldp.hdr.ldpid.lsid", "0")
    p.add("LDP ID", f"{lsr}:{sp}" if lsr else "", tag=True)
    if len(types) > 1:
        p.add("Messages", len(types))
    if t == 0x0100:
        hold = _one(L, "ldp.msg.tlv.hello.hold")
        p.add("Hold time", f"{hold} s" if hold else "", tag=True)
        p.add("Hello", "targeted" if _bit(_one(L, "ldp.msg.tlv.hello.targeted")) else "link")
    elif t == 0x0200:
        ka = _one(L, "ldp.msg.tlv.sess.ka")
        p.add("KeepAlive", f"{ka} s" if ka else "", tag=True)
    elif t in (0x0400, 0x0402, 0x0403):
        fec, lab = _all(L, "ldp.msg.tlv.fec.pfval"), _all(L, "ldp.msg.tlv.generic.label")
        if fec:
            p.add("FEC", _list(fec, 2), tag=True)
        if lab:
            p.add("Label", _list(lab, 2), tag=True)
    return p.out()


def _arp(L: dict) -> dict | None:
    op = _int(_one(L, "arp.opcode"))
    p = _Pdu(f"ARP {'request' if op == 1 else 'reply' if op == 2 else f'op {op}'}")
    p.add("Sender IP", _one(L, "arp.src.proto_ipv4"), tag=True)
    p.add("Sender MAC", _one(L, "arp.src.hw_mac"), tag=op == 2)
    p.add("Target IP", _one(L, "arp.dst.proto_ipv4"), tag=True)
    return p.out()


ICMP_TYPE = {0: "Echo reply", 3: "Destination unreachable", 5: "Redirect", 8: "Echo request", 11: "Time exceeded"}
ICMP6_TYPE = {1: "Destination unreachable", 2: "Packet too big", 3: "Time exceeded", 128: "Echo request",
              129: "Echo reply", 133: "Router Solicitation", 134: "Router Advertisement",
              135: "Neighbor Solicitation", 136: "Neighbor Advertisement", 137: "Redirect"}


def _icmp(L: dict) -> dict | None:
    t, c = _int(_one(L, "icmp.type")), _one(L, "icmp.code")
    p = _Pdu(f"ICMP {ICMP_TYPE.get(t, f'type {t}')}")
    if t in (0, 8):
        i = _int(_one(L, "icmp.ident"))
        p.add("ID", f"0x{i:04x}" if i is not None else "", tag=True)
        p.add("Seq", _one(L, "icmp.seq"), tag=True)
    else:
        p.add("Code", c, tag=True)
    return p.out()


def _icmp6(L: dict) -> dict | None:
    t = _int(_one(L, "icmpv6.type"))
    p = _Pdu(f"ICMPv6 {ICMP6_TYPE.get(t, f'type {t}')}")
    p.add("Target", _one(L, "icmpv6.nd.ns.target_address") or _one(L, "icmpv6.nd.na.target_address"), tag=True)
    return p.out()


DHCP_MSG = {1: "DISCOVER", 2: "OFFER", 3: "REQUEST", 4: "DECLINE", 5: "ACK", 6: "NAK", 7: "RELEASE", 8: "INFORM"}


def _dhcp(L: dict) -> dict | None:
    m = _int(_one(L, "dhcp.option.dhcp"))
    p = _Pdu(f"DHCP {DHCP_MSG.get(m, f'type {m}')}")
    p.add("Client MAC", _one(L, "dhcp.hw.mac_addr"))
    your = _one(L, "dhcp.ip.your")
    if your and your != "0.0.0.0":
        p.add("yiaddr", your, tag=True)
    p.add("giaddr", _one(L, "dhcp.ip.relay"), tag=True)
    p.add("Requested IP", _one(L, "dhcp.option.requested_ip_address"), tag=True)
    p.add("Server ID", _one(L, "dhcp.option.dhcp_server_id"))
    p.add("Router", _one(L, "dhcp.option.router"))
    lease = _one(L, "dhcp.option.ip_address_lease_time")
    p.add("Lease", f"{lease} s" if lease else "", tag=True)
    return p.out()


DNS_TYPE = {1: "A", 2: "NS", 5: "CNAME", 6: "SOA", 12: "PTR", 15: "MX", 16: "TXT", 28: "AAAA", 33: "SRV", 65: "HTTPS"}
DNS_RCODE = {0: "NOERROR", 1: "FORMERR", 2: "SERVFAIL", 3: "NXDOMAIN", 5: "REFUSED"}


def _dns(L: dict) -> dict | None:
    resp = _bit(_one(L, "dns.flags.response"))
    p = _Pdu(f"DNS {'response' if resp else 'query'}")
    p.add("Name", _one(L, "dns.qry.name"), tag=True)
    t = _int(_one(L, "dns.qry.type"))
    p.add("Type", DNS_TYPE.get(t, t) if t is not None else "", tag=True)
    i = _int(_one(L, "dns.id"))
    p.add("ID", f"0x{i:04x}" if i is not None else "")
    if resp:
        rc = _int(_one(L, "dns.flags.rcode"))
        p.add("Rcode", DNS_RCODE.get(rc, rc) if rc is not None else "")
        ans = _all(L, "dns.a") + _all(L, "dns.aaaa")
        p.add("Answers", _list(ans, 2), tag=True)
    return p.out()


TCP_FLAGS = [(0x002, "SYN"), (0x001, "FIN"), (0x004, "RST"), (0x008, "PSH"), (0x010, "ACK"), (0x040, "ECE"), (0x080, "CWR")]


def _tcp(L: dict) -> dict | None:
    fl = _int(_one(L, "tcp.flags"), 0) or 0
    names = [n for b, n in TCP_FLAGS if fl & b]
    # SYN, SYN-ACK, FIN-ACK, RST name the segment; anything else is a plain "segment" with its flags
    p = _Pdu("TCP " + "-".join(n for n in names if n in ("SYN", "FIN", "RST", "ACK")) if fl & 0x007 else "TCP segment")
    p.add("Flags", " ".join(names) or "none", tag=not fl & 0x007)
    p.add("Ports", f"{_one(L, 'tcp.srcport')} > {_one(L, 'tcp.dstport')}")
    p.add("Seq", _one(L, "tcp.seq"), tag=True)
    if fl & 0x010:
        p.add("Ack", _one(L, "tcp.ack"), tag=True)
    p.add("Window", _one(L, "tcp.window_size"), tag=True)
    ln = _one(L, "tcp.len")
    if ln not in ("", "0"):
        p.add("Length", ln)
    opts = []
    if _one(L, "tcp.options.mss_val"):
        opts.append(f"MSS {_one(L, 'tcp.options.mss_val')}")
    if _one(L, "tcp.options.wscale.shift"):
        opts.append(f"WS {_one(L, 'tcp.options.wscale.shift')}")
    if _all(L, "tcp.options.sack_perm"):
        opts.append("SACK")
    if opts:
        p.add("Options", " · ".join(opts))
    return p.out()


BFD_STATE = {0: "AdminDown", 1: "Down", 2: "Init", 3: "Up"}


def _bfd(L: dict) -> dict | None:
    st = _int(_one(L, "bfd.sta"))
    p = _Pdu(f"BFD Control · {BFD_STATE.get(st, st)}")
    p.add("State", BFD_STATE.get(st, st) if st is not None else "", tag=True)
    p.add("My disc", _one(L, "bfd.my_discriminator"))
    p.add("Your disc", _one(L, "bfd.your_discriminator"))
    tx, rx = _int(_one(L, "bfd.desired_min_tx_interval")), _int(_one(L, "bfd.required_min_rx_interval"))
    p.add("Min TX", f"{tx // 1000} ms" if tx is not None else "", tag=True)
    p.add("Min RX", f"{rx // 1000} ms" if rx is not None else "")
    p.add("Multiplier", _one(L, "bfd.detect_time_multiplier"), tag=True)
    return p.out()


def _vrrp(L: dict) -> dict | None:
    v = _one(L, "vrrp.version")
    p = _Pdu(f"VRRPv{v} Advertisement" if v else "VRRP Advertisement")
    p.add("VRID", _one(L, "vrrp.virt_rtr_id"), tag=True)
    p.add("Priority", _one(L, "vrrp.prio"), tag=True)
    adv = _int(_one(L, "vrrp.adver_int"))
    if adv is not None:
        p.add("Interval", f"{adv / 100:g} s" if v == "3" else f"{adv} s")
    p.add("Address", _list(_all(L, "vrrp.ip_addr"), 2), tag=True)
    return p.out()


PIM_TYPE = {0: "Hello", 1: "Register", 2: "Register-Stop", 3: "Join/Prune", 4: "Bootstrap", 5: "Assert",
            8: "C-RP-Advertisement"}


def _pim(L: dict) -> dict | None:
    t = _int(_one(L, "pim.type"))
    p = _Pdu(f"PIM {PIM_TYPE.get(t, f'type {t}')}")
    hold = _one(L, "pim.holdtime")
    if t == 0:
        p.add("Hold time", f"{hold} s" if hold else "", tag=True)
        p.add("DR priority", _one(L, "pim.dr_priority"), tag=True)
    elif t == 3:
        p.add("Upstream", _one(L, "pim.upstream_neighbor"), tag=True)
        p.add("Group", _list(_all(L, "pim.group"), 2), tag=True)
        j, pr = _all(L, "pim.join_ip"), _all(L, "pim.prune_ip")
        if j:
            p.add("Join", _list(j, 2), tag=True)
        if pr:
            p.add("Prune", _list(pr, 2), tag=True)
        p.add("Hold time", f"{hold} s" if hold else "")
    return p.out()


# frame.protocols names, most specific first: the first one present decodes the packet
DECODERS = [("bgp", _bgp), ("ldp", _ldp), ("ospf", _ospf), ("isis", _isis), ("bfd", _bfd), ("vrrp", _vrrp),
            ("pim", _pim), ("dhcp", _dhcp), ("dns", _dns), ("arp", _arp), ("icmpv6", _icmp6), ("icmp", _icmp),
            ("tcp", _tcp)]


def compact(layers: dict, mac: str = "") -> dict:
    """One packet's `layers` (tshark -T ek -e ...) as the line the browser reads."""
    protos = _one(layers, "frame.protocols").split(":")
    out = {"src": _one(layers, "ip.src") or _one(layers, "ipv6.src") or _one(layers, "eth.src"),
           "dst": _one(layers, "ip.dst") or _one(layers, "ipv6.dst"),
           "proto": _one(layers, "_ws.col.Protocol"), "info": _one(layers, "_ws.col.Info")}
    src_mac = _one(layers, "eth.src").lower()
    if mac and src_mac:
        out["egress"] = src_mac == mac.lower()
    for name, fn in DECODERS:
        if name in protos:
            try:
                pdu = fn(layers)
            except (TypeError, ValueError, KeyError):   # a malformed packet: animate it without fields
                pdu = None
            if pdu:
                out["pdu"] = pdu
            break
    return out


def line(raw: bytes | str, mac: str = "") -> str | None:
    """Turn one line of tshark's -T ek output into one JSON line, or None for the index lines and
    anything that isn't a packet (tshark's own messages)."""
    s = raw.decode("utf-8", "replace") if isinstance(raw, bytes) else raw
    s = s.strip()
    if not s.startswith("{"):
        return None
    try:
        doc = json.loads(s)
    except ValueError:
        return None
    layers = doc.get("layers") if isinstance(doc, dict) else None
    if not isinstance(layers, dict):
        return None
    return json.dumps(compact(layers, mac), separators=(",", ":"))

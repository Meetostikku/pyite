"""A small header parser for the live flow overlay (flows.py).

It returns the same fields `tshark -T fields -E occurrence=a` gives for flows.FIELDS, so
flows.classify() treats both alike. A tshark process costs about 150 MB just to load its dissectors,
and the overlay needs one capture per link, so live capture parses headers here instead. tshark
still decodes recorded history (history.py) and the capture panel, where it runs once, briefly.

Only what classify() reads is parsed: Ethernet, VLAN, MPLS, IPv4, IPv6 (extension headers, SRH),
TCP, UDP, VXLAN, GRE, ICMP (with the quoted packet of an error, as tshark shows it) and the
names of the control protocols. "_ws.col.Protocol" is the name tshark puts in its Protocol column.
"""
from __future__ import annotations

import ipaddress
import struct

from . import tgen

# the tshark fields flows.classify() reads (flows.FIELDS is this list)
FIELDS = ["eth.src", "frame.protocols", "ip.src", "ip.dst", "ipv6.src", "ipv6.dst", "tcp.srcport", "tcp.dstport",
          "udp.srcport", "udp.dstport", "mpls.label", "ipv6.routing.segleft", "vxlan.vni", "_ws.col.Protocol",
          "icmpv6.type", "eth.dst", "vlan.id"]

# UDP and TCP ports tshark decodes by default: port -> (protocols name, Protocol column)
UDP_PORTS = {
    53: ("dns", "DNS"), 67: ("dhcp", "DHCP"), 68: ("dhcp", "DHCP"), 123: ("ntp", "NTP"), 161: ("snmp", "SNMP"),
    162: ("snmp", "SNMP"), 514: ("syslog", "Syslog"), 520: ("rip", "RIPv2"), 546: ("dhcpv6", "DHCPv6"),
    547: ("dhcpv6", "DHCPv6"), 646: ("ldp", "LDP"), 1985: ("hsrp", "HSRP"), 3784: ("bfd", "BFD Control"),
    3785: ("bfd", "BFD Echo"), 4784: ("bfd", "BFD Control"), 1812: ("radius", "RADIUS"), 69: ("tftp", "TFTP"),
}
TCP_PORTS = {
    179: ("bgp", "BGP"), 646: ("ldp", "LDP"), 22: ("ssh", "SSH"), 23: ("telnet", "TELNET"), 80: ("http", "HTTP"),
    53: ("dns", "DNS"), 830: ("ssh", "SSH"), 5432: ("pgsql", "PGSQL"), 639: ("msdp", "MSDP"),
}
IP_PROTOS = {2: ("igmp", "IGMP"), 89: ("ospf", "OSPF"), 103: ("pim", "PIMv2"), 112: ("vrrp", "VRRP"),
             46: ("rsvp", "RSVP"), 50: ("esp", "ESP"), 132: ("sctp", "SCTP"), 51: ("ah", "AH")}
ISIS_PDU = {15: "ISIS HELLO", 16: "ISIS HELLO", 17: "ISIS HELLO", 18: "ISIS LSP", 20: "ISIS LSP",
            24: "ISIS CSNP", 25: "ISIS CSNP", 26: "ISIS PSNP", 27: "ISIS PSNP"}
ICMP_ERRORS = {3, 4, 5, 11, 12}
ICMP6_ERRORS = {1, 2, 3, 4}
V6_EXT = {0, 43, 44, 60}


def _mac(b: bytes) -> str:
    return ":".join(f"{x:02x}" for x in b)


class _F:
    def __init__(self):
        self.v: dict[str, list[str]] = {k: [] for k in FIELDS}
        self.protos: list[str] = []
        self.col = ""

    def add(self, k, val):
        self.v[k].append(str(val))

    def p(self, *names, col=None):
        self.protos.extend(names)
        if col:
            self.col = col

    def out(self) -> dict:
        f = {k: ",".join(v) for k, v in self.v.items()}
        f["frame.protocols"] = ":".join(self.protos)
        f["_ws.col.Protocol"] = self.col
        return f


def fields(frame: bytes) -> dict:
    """flows.FIELDS for one Ethernet frame, as tshark would print them."""
    f = _F()
    try:
        _eth(f, frame, 0)
    except (IndexError, struct.error, ValueError):
        pass  # truncated or odd frame: keep what was parsed
    return f.out()


def _eth(f: _F, b: bytes, o: int):
    f.add("eth.dst", _mac(b[o:o + 6]))
    f.add("eth.src", _mac(b[o + 6:o + 12]))
    f.p("eth", col="Ethernet")
    o += 12
    t = struct.unpack_from("!H", b, o)[0]
    o += 2
    if t <= 1500:
        return _llc(f, b, o)
    f.p("ethertype")
    while t in (0x8100, 0x88A8):
        f.add("vlan.id", struct.unpack_from("!H", b, o)[0] & 0x0FFF)
        f.p("vlan", "ethertype")
        t = struct.unpack_from("!H", b, o + 2)[0]
        o += 4
    _ethertype(f, b, o, t)


def _ethertype(f: _F, b: bytes, o: int, t: int):
    if t == 0x0800:
        _ip(f, b, o)
    elif t == 0x86DD:
        _ip6(f, b, o)
    elif t in (0x8847, 0x8848):
        _mpls(f, b, o)
    elif t == 0x0806:
        f.p("arp", col="ARP")
    elif t == 0x88CC:
        f.p("lldp", col="LLDP")
    elif t == 0x8809:
        sub = b[o]
        f.p("slow", "lacp" if sub == 1 else "marker", col="LACP" if sub == 1 else "MARKER")
    elif t == 0x22F3:
        f.p("trill", col="TRILL")
    elif t == 0x8902:
        f.p("cfm", col="CFM")
    else:
        f.col = f"0x{t:04x}"


def _llc(f: _F, b: bytes, o: int):
    dsap = b[o]
    f.p("llc", col="LLC")
    if dsap == 0x42:
        version = b[o + 3 + 2]   # LLC is 3 bytes; BPDU: protocol id (2), version (1)
        f.p("stp", col="STP" if version < 3 else "MSTP")
    elif dsap == 0xFE:
        f.p("osi")
        nlpid = b[o + 3]
        if nlpid == 0x83:
            f.p("isis", col=ISIS_PDU.get(b[o + 3 + 4] & 0x1F, "ISIS"))
        else:
            f.col = "OSI"
    elif dsap == 0xAA and b[o + 1] == 0xAA:
        oui, pid = b[o + 3:o + 6], struct.unpack_from("!H", b, o + 6)[0]
        if oui == b"\x00\x00\x0c" and pid == 0x2000:
            f.p("cdp", col="CDP")
        elif oui == b"\x00\x00\x0c" and pid == 0x010B:
            f.p("stp", col="STP")
        elif oui == b"\x00\x00\x00":
            f.p("ethertype")
            _ethertype(f, b, o + 8, pid)


def _mpls(f: _F, b: bytes, o: int):
    f.p("mpls", col="MPLS")
    while True:
        w = struct.unpack_from("!I", b, o)[0]
        f.add("mpls.label", w >> 12)
        o += 4
        if w & 0x100:
            break
    nib = b[o] >> 4
    if nib == 4:
        _ip(f, b, o)
    elif nib == 6:
        _ip6(f, b, o)
    elif nib == 0 and len(b) > o + 18:     # pseudowire with control word, then an Ethernet frame
        f.p("pwethheuristic", "pwethcw")
        _eth(f, b, o + 4)
    else:
        f.p("pwethheuristic")
        _eth(f, b, o)


def _ip(f: _F, b: bytes, o: int, quoted=False):
    ihl = (b[o] & 0x0F) * 4
    frag = struct.unpack_from("!H", b, o + 6)[0] & 0x1FFF
    proto = b[o + 9]
    f.add("ip.src", ipaddress.IPv4Address(b[o + 12:o + 16]))
    f.add("ip.dst", ipaddress.IPv4Address(b[o + 16:o + 20]))
    f.p("ip", col="IPv4")
    if frag:
        f.col = "IPv4"
        return
    _l4(f, b, o + ihl, proto, quoted, v6=False)


def _ip6(f: _F, b: bytes, o: int, quoted=False):
    nh = b[o + 6]
    f.add("ipv6.src", ipaddress.IPv6Address(b[o + 8:o + 24]).compressed)
    f.add("ipv6.dst", ipaddress.IPv6Address(b[o + 24:o + 40]).compressed)
    f.p("ipv6", col="IPv6")
    o += 40
    while nh in V6_EXT:
        if nh == 43:
            if b[o + 2] == 4:
                f.p("ipv6.routing", "ipv6.routing.srh")
            else:
                f.p("ipv6.routing")
            f.add("ipv6.routing.segleft", b[o + 3])
        elif nh == 44:
            f.p("ipv6.fraghdr")
            if struct.unpack_from("!H", b, o + 2)[0] & 0xFFF8:
                return
            nh2 = b[o]
            o += 8
            nh = nh2
            continue
        else:
            f.p("ipv6.hopopts" if nh == 0 else "ipv6.dstopts")
        nh, o = b[o], o + (b[o + 1] + 1) * 8
    _l4(f, b, o, nh, quoted, v6=True)


def _l4(f: _F, b: bytes, o: int, proto: int, quoted: bool, v6: bool):
    if proto == 6:
        sp, dp = struct.unpack_from("!HH", b, o)
        f.add("tcp.srcport", sp)
        f.add("tcp.dstport", dp)
        f.p("tcp", col="TCP")
        if quoted:
            return
        off = (b[o + 12] >> 4) * 4
        if len(b) > o + off:   # application payload
            app = TCP_PORTS.get(min(sp, dp)) or TCP_PORTS.get(sp) or TCP_PORTS.get(dp)
            # tshark names a BGP segment only when it starts a message (the 16-byte marker)
            if app and (app[0] != "bgp" or b[o + off:o + off + 16] == b"\xff" * 16):
                f.p(app[0], col=app[1])
    elif proto == 17:
        sp, dp = struct.unpack_from("!HH", b, o)
        f.add("udp.srcport", sp)
        f.add("udp.dstport", dp)
        f.p("udp", col="UDP")
        if quoted:
            return
        if dp == 4789 or sp == 4789:
            f.p("vxlan", col="VXLAN")
            f.add("vxlan.vni", int.from_bytes(b[o + 12:o + 15], "big"))
            return _eth(f, b, o + 16)
        app = UDP_PORTS.get(dp) or UDP_PORTS.get(sp)
        if app:
            f.p(app[0], col=app[1])
    elif proto == 1 and not v6:
        f.p("icmp", col="ICMP")
        if b[o] in ICMP_ERRORS and not quoted:
            _ip(f, b, o + 8, quoted=True)
            f.col = "ICMP"
    elif proto == 58:
        f.add("icmpv6.type", b[o])
        f.p("icmpv6", col="ICMPv6")
        if b[o] in ICMP6_ERRORS and not quoted:
            _ip6(f, b, o + 8, quoted=True)
            f.col = "ICMPv6"
        elif b[o] == 137 and not quoted:      # redirect: the Redirected Header option quotes the packet
            q = o + 40
            while q + 8 <= len(b) and b[q + 1]:
                if b[q] == 4:
                    _ip6(f, b, q + 8, quoted=True)
                    f.col = "ICMPv6"
                    break
                q += b[q + 1] * 8
    elif proto == 4:
        _ip(f, b, o, quoted)
    elif proto == 41:
        _ip6(f, b, o, quoted)
    elif proto == 143:
        _eth(f, b, o)
    elif proto == 47:
        flags, pt = struct.unpack_from("!HH", b, o)
        f.p("gre", col="GRE")
        o += 4 + 4 * (bool(flags & 0x8000) + bool(flags & 0x2000) + bool(flags & 0x1000))
        if pt == 0x6558:
            _eth(f, b, o)
        else:
            _ethertype(f, b, o, pt)
    elif proto in IP_PROTOS:
        name, col = IP_PROTOS[proto]
        if proto == 2:
            t = b[o]
            col = "IGMPv3" if t == 0x22 or (t == 0x11 and len(b) - o > 8) else "IGMPv2" if t in (0x16, 0x17) else "IGMPv1" if t == 0x12 else "IGMPv2"
        f.p(name, col=col)
        if proto == 103 and b[o] & 0x0F == 1 and not quoted:   # PIM Register: the multicast packet inside
            inner = o + 8
            if inner < len(b) and b[inner] >> 4 == 4:
                _ip(f, b, inner)
            elif inner < len(b) and b[inner] >> 4 == 6:
                _ip6(f, b, inner)
            f.col = col


# ---------------------------------------------------------------- every header field, layer by layer
# For the big-lab viewer's packet inspector: one captured frame, outer layer first, each layer's real
# values (no explanations). Only headers; the application payload is named and sized, not shown.
TCP_FLAGS = [(0x100, "NS"), (0x80, "CWR"), (0x40, "ECE"), (0x20, "URG"), (0x10, "ACK"), (0x08, "PSH"),
             (0x04, "RST"), (0x02, "SYN"), (0x01, "FIN")]
IP_PROTO = {1: "ICMP", 6: "TCP", 17: "UDP", 47: "GRE", 50: "ESP", 58: "ICMPv6", 89: "OSPF", 41: "IPv6", 4: "IPv4", 43: "Routing", 59: "none"}
ECN = {0: "Not-ECT", 1: "ECT(1)", 2: "ECT(0)", 3: "CE"}
ETHERTYPE = {0x0800: "IPv4", 0x86DD: "IPv6", 0x8847: "MPLS", 0x8848: "MPLS multicast", 0x0806: "ARP", 0x8100: "802.1Q", 0x88A8: "802.1ad", 0x88CC: "LLDP"}


def layers(frame: bytes) -> list[dict]:
    """[{proto, title, fields: [[name, value], ...]}, ...] for one Ethernet frame, outer first."""
    out: list[dict] = []
    try:
        _L_eth(out, frame, 0)
    except (IndexError, struct.error, ValueError):
        pass   # a truncated frame (we keep only its headers): what was parsed stays
    return out


def _L(out, proto, title, fields):
    out.append({"proto": proto, "title": title, "fields": [[k, str(v)] for k, v in fields]})


def _L_eth(out, b, o):
    dst, src = _mac(b[o:o + 6]), _mac(b[o + 6:o + 12])
    t = struct.unpack_from("!H", b, o + 12)[0]
    o += 14
    vlans = []
    while t in (0x8100, 0x88A8):
        tci = struct.unpack_from("!H", b, o)[0]
        vlans.append((tci & 0x0FFF, tci >> 13))
        t = struct.unpack_from("!H", b, o + 2)[0]
        o += 4
    f = [("Destination", dst), ("Source", src)]
    f += [("VLAN", f"{v} (priority {p})") for v, p in vlans]
    f.append(("Type", f"0x{t:04x} {ETHERTYPE.get(t, '')}".strip()))
    _L(out, "eth", f"Ethernet {src} → {dst}", f)
    if t == 0x0800:
        _L_ip(out, b, o)
    elif t == 0x86DD:
        _L_ip6(out, b, o)
    elif t in (0x8847, 0x8848):
        _L_mpls(out, b, o)
    elif t == 0x0806:
        op = struct.unpack_from("!H", b, o + 6)[0]
        _L(out, "arp", "ARP " + {1: "request", 2: "reply"}.get(op, str(op)), [
            ("Opcode", {1: "request (1)", 2: "reply (2)"}.get(op, op)), ("Sender MAC", _mac(b[o + 8:o + 14])),
            ("Sender IP", ipaddress.IPv4Address(b[o + 14:o + 18])), ("Target MAC", _mac(b[o + 18:o + 24])),
            ("Target IP", ipaddress.IPv4Address(b[o + 24:o + 28]))])


def _L_mpls(out, b, o):
    while True:
        w = struct.unpack_from("!I", b, o)[0]
        label, tc, s, ttl = w >> 12, (w >> 9) & 7, (w >> 8) & 1, w & 0xFF
        _L(out, "mpls", f"MPLS label {label}", [("Label", label), ("Traffic class", tc), ("Bottom of stack", s), ("TTL", ttl)])
        o += 4
        if s:
            break
    nib = b[o] >> 4
    if nib == 4:
        _L_ip(out, b, o)
    elif nib == 6:
        _L_ip6(out, b, o)
    else:
        _L_eth(out, b, o + (4 if nib == 0 else 0))


def _L_ip(out, b, o):
    ihl = (b[o] & 0x0F) * 4
    tos, total, ident, ff = b[o + 1], *struct.unpack_from("!HHH", b, o + 2)
    ttl, proto, csum = b[o + 8], b[o + 9], struct.unpack_from("!H", b, o + 10)[0]
    src, dst = ipaddress.IPv4Address(b[o + 12:o + 16]), ipaddress.IPv4Address(b[o + 16:o + 20])
    flags = [n for bit, n in ((0x4000, "DF"), (0x2000, "MF")) if ff & bit]
    _L(out, "ipv4", f"IPv4 {src} → {dst}", [
        ("Source", src), ("Destination", dst), ("TTL", ttl), ("Protocol", f"{proto} {IP_PROTO.get(proto, '')}".strip()),
        ("DSCP", tos >> 2), ("ECN", ECN[tos & 3]), ("Total length", total), ("Identification", f"0x{ident:04x}"),
        ("Flags", ", ".join(flags) or "none"), ("Fragment offset", ff & 0x1FFF), ("Header length", ihl),
        ("Header checksum", f"0x{csum:04x}")])
    if not ff & 0x1FFF:
        _L_l4(out, b, o + ihl, proto, o + total)


def _L_ip6(out, b, o):
    w = struct.unpack_from("!I", b, o)[0]
    plen, nh, hl = struct.unpack_from("!HBB", b, o + 4)
    src = ipaddress.IPv6Address(b[o + 8:o + 24]).compressed
    dst = ipaddress.IPv6Address(b[o + 24:o + 40]).compressed
    tc = (w >> 20) & 0xFF
    _L(out, "ipv6", f"IPv6 {src} → {dst}", [
        ("Source", src), ("Destination", dst), ("Hop limit", hl), ("Next header", f"{nh} {IP_PROTO.get(nh, '')}".strip()),
        ("DSCP", tc >> 2), ("ECN", ECN[tc & 3]), ("Flow label", f"0x{w & 0xFFFFF:05x}"), ("Payload length", plen)])
    end = o + 40 + plen
    o += 40
    while nh in V6_EXT:
        n2, hlen = b[o], (b[o + 1] + 1) * 8
        if nh == 43 and b[o + 2] == 4:
            segleft, last = b[o + 3], b[o + 4]
            sids = [ipaddress.IPv6Address(b[o + 8 + 16 * i:o + 24 + 16 * i]).compressed for i in range(last + 1)]
            _L(out, "srh", f"SRv6 SRH, segments left {segleft}", [("Segments left", segleft), ("Next header", n2)]
               + [(f"Segment [{i}]", s + ("  ← active" if i == segleft else "")) for i, s in enumerate(sids)])
        elif nh == 44:
            _L(out, "ipv6frag", "IPv6 fragment", [("Offset", struct.unpack_from("!H", b, o + 2)[0] >> 3)])
            hlen = 8
        nh, o = n2, o + hlen
    _L_l4(out, b, o, nh, end)


def _L_l4(out, b, o, proto, end):
    if proto == 6:
        sp, dp, seq, ack, offflags, win, csum = struct.unpack_from("!HHIIHHH", b, o)
        off = (offflags >> 12) * 4
        flags = [n for bit, n in TCP_FLAGS if offflags & bit]
        _L(out, "tcp", f"TCP {sp} → {dp} [{' '.join(flags)}]", [
            ("Source port", sp), ("Destination port", dp), ("Sequence", seq), ("Acknowledgment", ack),
            ("Flags", " ".join(flags)), ("Window", win), ("Header length", off), ("Checksum", f"0x{csum:04x}")])
        if not _L_marker(out, b, o + off, end):
            _L_app(out, TCP_PORTS.get(min(sp, dp)) or TCP_PORTS.get(sp) or TCP_PORTS.get(dp), end - o - off, sp, dp)
    elif proto == 17:
        sp, dp, ln, csum = struct.unpack_from("!HHHH", b, o)
        _L(out, "udp", f"UDP {sp} → {dp}", [("Source port", sp), ("Destination port", dp), ("Length", ln), ("Checksum", f"0x{csum:04x}")])
        if 4789 in (sp, dp):
            fl, vni = b[o + 8], int.from_bytes(b[o + 12:o + 15], "big")
            _L(out, "vxlan", f"VXLAN VNI {vni}", [("VNI", vni), ("Flags", f"0x{fl:02x}" + (" (I: VNI valid)" if fl & 8 else ""))])
            return _L_eth(out, b, o + 16)
        if not _L_marker(out, b, o + 8, o + ln):
            _L_app(out, UDP_PORTS.get(dp) or UDP_PORTS.get(sp), ln - 8, sp, dp)
    elif proto == 4:       # IP in IP (SRv6 H.Encaps of IPv4, tunnels)
        _L_ip(out, b, o)
    elif proto == 41:
        _L_ip6(out, b, o)
    elif proto == 47:
        fl, pt = struct.unpack_from("!HH", b, o)
        _L(out, "gre", "GRE", [("Flags", f"0x{fl:04x}"), ("Protocol", f"0x{pt:04x} {ETHERTYPE.get(pt, '')}".strip())])
        n = 4 + 4 * bin(fl & 0xB000).count("1")
        if pt == 0x0800:
            _L_ip(out, b, o + n)
        elif pt == 0x86DD:
            _L_ip6(out, b, o + n)
    elif proto == 50:
        spi, seq = struct.unpack_from("!II", b, o)
        _L(out, "esp", f"ESP SPI 0x{spi:08x}", [("SPI", f"0x{spi:08x}"), ("Sequence", seq), ("Payload", "encrypted")])
    elif proto in (1, 58):
        t, c, csum = struct.unpack_from("!BBH", b, o)
        _L(out, "icmp" if proto == 1 else "icmpv6", f"{'ICMP' if proto == 1 else 'ICMPv6'} type {t} code {c}",
           [("Type", t), ("Code", c), ("Checksum", f"0x{csum:04x}")])
        if t in (8, 0, 128, 129):   # echo: crafted traffic puts its marker in the echo data
            _L_marker(out, b, o + 8, end)


def _L_marker(out, b, o, end) -> bool:
    """PYITE's crafted-traffic marker at the start of a payload (tgen.py, ADR-0015): its own layer."""
    m = tgen.unmarker(b[o:o + tgen.MARKER_LEN])
    if not m:
        return False
    tg, seq, sent = m
    _L(out, "pyite", f"PYITE marker: flow 0x{tg:08x}, seq {seq}", [
        ("Flow tag", f"0x{tg:08x}"), ("Sequence", seq), ("Sent (ns since epoch)", sent), ("Payload length", end - o)])
    return True


def marker(frame: bytes):
    """(tag, seq, sent_ns) of a crafted packet's marker, from its innermost payload; None if it has none."""
    if tgen.MAGIC not in frame:
        return None
    for x in reversed(layers(frame)):
        if x["proto"] == "pyite":
            f = dict(x["fields"])
            return int(f["Flow tag"], 16), int(f["Sequence"]), int(f["Sent (ns since epoch)"])
    return None


def _L_app(out, app, size, sp, dp):
    if size > 0:
        name = app[1] if app else {5432: "PostgreSQL"}.get(min(sp, dp), "data")
        _L(out, "data", f"{name}, {size} bytes", [("Application", name), ("Length", size)])

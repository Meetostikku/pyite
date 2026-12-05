"""pktparse: the live flow overlay's header parser gives the fields tshark would, so flows.classify()
labels a frame the same either way. Frames are built here by hand, one encapsulation per test."""
import ipaddress
import struct

from pyite import flows, pktparse

MAC_A, MAC_B = bytes.fromhex("020000000001"), bytes.fromhex("020000000002")


def eth(payload: bytes, etype: int, vlan: int | None = None) -> bytes:
    tag = struct.pack("!HH", 0x8100, vlan) if vlan is not None else b""
    return MAC_B + MAC_A + tag + struct.pack("!H", etype) + payload


def ip4(src: str, dst: str, proto: int, payload: bytes) -> bytes:
    return (struct.pack("!BBHHHBBH", 0x45, 0, 20 + len(payload), 0, 0, 64, proto, 0)
            + ipaddress.IPv4Address(src).packed + ipaddress.IPv4Address(dst).packed + payload)


def ip6(src: str, dst: str, nh: int, payload: bytes) -> bytes:
    return (struct.pack("!IHBB", 0x60000000, len(payload), nh, 64)
            + ipaddress.IPv6Address(src).packed + ipaddress.IPv6Address(dst).packed + payload)


def tcp(sp: int, dp: int, data: bytes = b"") -> bytes:
    return struct.pack("!HHIIBBHHH", sp, dp, 1, 0, 5 << 4, 0x18, 1000, 0, 0) + data


def udp(sp: int, dp: int, data: bytes = b"") -> bytes:
    return struct.pack("!HHHH", sp, dp, 8 + len(data), 0) + data


def label(frame: bytes):
    return flows.classify(pktparse.fields(frame))


def test_plain_tcp_flow_is_named_by_service_port():
    key, encap, cp = label(eth(ip4("10.0.0.1", "10.0.0.2", 6, tcp(40000, 5432, b"x")), 0x0800))
    assert key == ("10.0.0.1", "10.0.0.2", "TCP/5432") and encap == "IPv4" and not cp


def test_bgp_message_is_control_plane_and_a_bare_ack_is_tcp():
    msg = b"\xff" * 16 + struct.pack("!HB", 19, 4)
    assert label(eth(ip4("10.0.0.1", "10.0.0.2", 6, tcp(179, 50000, msg)), 0x0800))[0][2] == "BGP"
    key, _, cp = label(eth(ip4("10.0.0.1", "10.0.0.2", 6, tcp(179, 50000)), 0x0800))
    assert key[2] == "TCP" and cp


def test_vxlan_gives_inner_addresses_and_the_vni():
    inner = eth(ip4("10.1.10.11", "10.1.10.12", 1, bytes([8, 0, 0, 0, 0, 1, 0, 1])), 0x0800)
    vx = struct.pack("!II", 0x08000000, 10010 << 8) + inner
    key, encap, _ = label(eth(ip4("10.101.255.1", "10.101.255.2", 17, udp(51000, 4789, vx)), 0x0800))
    assert key == ("10.1.10.11", "10.1.10.12", "ICMP") and encap == "VXLAN vni 10010"


def test_mpls_label_stack_is_listed_outer_first():
    stack = struct.pack("!II", (16001 << 12) | 64, (80 << 12) | 0x100 | 64)
    key, encap, _ = label(eth(stack + ip4("10.2.10.12", "10.1.10.12", 6, tcp(5432, 40000, b"x")), 0x8847))
    assert encap == "MPLS [16001/80]" and key == ("10.2.10.12", "10.1.10.12", "TCP/5432")


def test_vlan_tag_is_read():
    f = pktparse.fields(eth(ip4("10.0.0.1", "10.0.0.2", 1, bytes(8)), 0x0800, vlan=20))
    assert f["vlan.id"] == "20" and f["ip.src"] == "10.0.0.1"


def test_srv6_with_srh_gives_segments_left_and_inner_flow():
    inner = ip6("2001:db8:1::10", "2001:db8:2::10", 58, bytes([128, 0, 0, 0, 0, 1, 0, 1]))
    srh = bytes([41, 2, 4, 1, 1, 0, 0, 0]) + ipaddress.IPv6Address("fc00:0:2::1").packed
    outer = ip6("fc00:0:1::1", "fc00:0:3::1", 43, srh + inner)
    key, encap, _ = label(eth(outer, 0x86DD))
    assert key == ("2001:db8:1::10", "2001:db8:2::10", "ICMPv6") and encap == "SRv6 → fc00:0:3::1 SL=1"


def test_icmp_error_carries_the_quoted_packet_as_tshark_shows_it():
    quoted = ip4("10.0.0.1", "10.9.9.9", 17, udp(33434, 33435))
    key, _, _ = label(eth(ip4("10.0.0.254", "10.0.0.1", 1, bytes([11, 0, 0, 0, 0, 0, 0, 0]) + quoted), 0x0800))
    assert key[0] == "10.0.0.1" and key[2] == "UDP/33434"   # both ports high: the lower one names it


def test_isis_hello_over_llc_is_named_like_tshark():
    llc = bytes([0xFE, 0xFE, 0x03, 0x83, 0x1B, 0x01, 0x00, 0x0F])
    key, encap, cp = label(MAC_B + MAC_A + struct.pack("!H", len(llc)) + llc)
    assert key[2] == "ISIS HELLO" and cp and key[0] == "02:00:00:00:00:01"


def test_truncated_frame_keeps_what_was_parsed():
    f = pktparse.fields(eth(ip4("10.0.0.1", "10.0.0.2", 6, tcp(1, 2))[:14], 0x0800))
    assert f["eth.src"] == "02:00:00:00:00:01" and f["ip.src"] == ""


# ---- layers(): every header field, for the big-lab viewer's inspector
def mpls(lbl: int, ttl: int, payload: bytes, bos: bool = True) -> bytes:
    return struct.pack("!I", (lbl << 12) | (int(bos) << 8) | ttl) + payload


def vxlan(vni: int, inner: bytes) -> bytes:
    return struct.pack("!BxxxI", 0x08, vni << 8) + inner


def test_layers_vxlan_over_mpls_gives_each_layer_its_real_values():
    inner = eth(ip4("10.1.10.12", "10.2.10.12", 6, tcp(5432, 54026, b"data")), 0x0800)
    outer = ip4("10.101.255.1", "10.102.255.1", 17, udp(52630, 4789, vxlan(50001, inner)))
    ls = pktparse.layers(eth(mpls(80, 63, outer), 0x8847))
    assert [l["proto"] for l in ls] == ["eth", "mpls", "ipv4", "udp", "vxlan", "eth", "ipv4", "tcp", "data"]
    f = [dict(l["fields"]) for l in ls]
    assert f[1] == {"Label": "80", "Traffic class": "0", "Bottom of stack": "1", "TTL": "63"}
    assert f[2]["Source"] == "10.101.255.1" and f[2]["TTL"] == "64" and f[2]["Protocol"] == "17 UDP"
    assert f[3]["Destination port"] == "4789" and f[4]["VNI"] == "50001"
    assert f[6]["Destination"] == "10.2.10.12" and f[7]["Flags"] == "ACK PSH" and f[8] == {"Application": "PGSQL", "Length": "4"}


def test_layers_srv6_lists_the_segments_and_the_active_one():
    sids = [ipaddress.IPv6Address(a).packed for a in ("fc00:3::", "fc00:2::")]
    srh = struct.pack("!BBBBBBH", 41, 4, 4, 1, 1, 0, 0) + b"".join(sids)
    ls = pktparse.layers(eth(ip6("2001:db8::1", "fc00:2::", 43, srh + ip6("2001:db8::a", "2001:db8::b", 59, b"")), 0x86DD))
    assert [l["proto"] for l in ls] == ["eth", "ipv6", "srh", "ipv6"]
    s = dict(ls[2]["fields"])
    assert s["Segments left"] == "1" and s["Segment [1]"].endswith("← active")


def test_layers_a_truncated_frame_keeps_what_was_parsed():
    ls = pktparse.layers(eth(ip4("10.0.0.1", "10.0.0.2", 6, tcp(1, 2)), 0x0800)[:30])
    assert [l["proto"] for l in ls] == ["eth"]


def ip4id(ident: int, ttl: int, payload: bytes, src="10.1.10.12", dst="10.2.10.12", proto=6) -> bytes:
    return (struct.pack("!BBHHHBBH", 0x45, 0, 20 + len(payload), ident, 0, ttl, proto, 0)
            + ipaddress.IPv4Address(src).packed + ipaddress.IPv4Address(dst).packed + payload)


def test_packets_follow_one_packet_across_links_whatever_wraps_it():
    """The viewer follows one packet: the one found on the most links, matched by what no router changes
    (inner IP ID, TCP sequence), not by TTL, labels or tunnels."""
    import threading
    from collections import deque
    inner = lambda i, ttl: ip4id(i, ttl, tcp(40000, 5432, b"x"))
    plain = lambda i: eth(inner(i, 64), 0x0800)
    wrapped = lambda i: eth(ip4("10.101.255.7", "10.101.255.1", 17, udp(51000, 4789, vxlan(50001, eth(inner(i, 63), 0x0800)))), 0x0800)
    labelled = lambda i: eth(mpls(80, 62, inner(i, 62)), 0x8847)
    f = flows.LabFlows.__new__(flows.LabFlows)
    f.lock, f.frames = threading.Lock(), {}
    key = ("10.1.10.12", "10.2.10.12", "TCP/5432")
    t = __import__("time").time()
    for link, make, ids in (("a", plain, (1, 2, 3)), ("b", wrapped, (2, 3, 4)), ("c", labelled, (3, 4))):
        for i in ids:
            f.keep_frame(t + i, link, "ab", key, make(i))
    got = {p["link"]: p for p in f.packets("10.1.10.12>10.2.10.12>TCP/5432")}
    assert all(p["same"] for p in got.values())
    assert {p["packet"] for p in got.values()} == {"IPv4 id 0x0003 · TCP seq 1"}
    ttls = [dict(l["fields"])["TTL"] for l in got["c"]["layers"] if l["proto"] == "ipv4"]
    assert ttls == ["62"]
    # a link that never saw it still shows its last packet, marked as another one
    f.keep_frame(t + 9, "d", "ab", key, plain(7))
    assert f.packets("10.1.10.12>10.2.10.12>TCP/5432")[-1]["same"] is False

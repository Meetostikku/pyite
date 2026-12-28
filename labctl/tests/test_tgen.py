"""Crafted traffic (ADR-0015): packets the sender builds, the marker pktparse decodes, per-link loss."""
import socket
import struct
from types import SimpleNamespace

import pytest

from pyite import flows, pktparse, tgen, traffic

ETH = bytes.fromhex("020000000002020000000001")


def frame(pkt: bytes) -> bytes:
    return ETH + (b"\x86\xdd" if pkt[0] >> 4 == 6 else b"\x08\x00") + pkt


def flow(**kw):
    f = {"id": "probe", "tag": tgen.tag("probe"), "src": "10.1.10.12", "dst": "10.2.10.12",
         "proto": "udp", "port": 7001, "sport": 40001, "size": 120, "pps": 5}
    f.update(kw)
    return f


def test_marker_round_trip():
    m = tgen.marker(0xDEADBEEF, 42, 100, now_ns=123)
    assert len(m) == 100 and m[:4] == b"PYTG"
    assert tgen.unmarker(m) == (0xDEADBEEF, 42, 123)
    assert tgen.unmarker(b"PYTX" + m[4:]) is None
    assert tgen.unmarker(m[:10]) is None


@pytest.mark.parametrize("proto,src,dst,l4", [
    ("udp", "10.1.10.12", "10.2.10.12", "udp"), ("tcp", "10.1.10.12", "10.2.10.12", "tcp"),
    ("icmp", "10.1.10.12", "10.2.10.12", "icmp"), ("udp", "2001:db8::1", "2001:db8::2", "udp"),
    ("tcp", "2001:db8::1", "2001:db8::2", "tcp"), ("icmp", "2001:db8::1", "2001:db8::2", "icmpv6")])
def test_build_decodes(proto, src, dst, l4):
    f = flow(proto=proto, src=src, dst=dst)
    ly = pktparse.layers(frame(tgen.build(f, 7, now_ns=5)))
    names = [x["proto"] for x in ly]
    assert l4 in names and names[-1] == "pyite"
    assert dict(ly[-1]["fields"])["Sequence"] == "7"
    assert pktparse.marker(frame(tgen.build(f, 7, now_ns=5))) == (f["tag"], 7, 5)
    assert flows.fingerprint(ly) == f"pyite|0x{f['tag']:08x}|7"
    assert flows.describe(ly) == "seq 7"


def test_checksums_are_valid():
    pkt = tgen.build(flow(), 3)
    assert tgen._csum(pkt[:20]) == 0                       # IPv4 header
    pseudo = pkt[12:20] + struct.pack("!xBH", 17, len(pkt) - 20)
    assert tgen._csum(pseudo + pkt[20:]) == 0              # UDP over the pseudo-header
    ident = struct.unpack("!H", pkt[4:6])[0]
    assert ident == 3                                      # the IPv4 ID is the sequence number


def test_marker_under_vxlan_within_kept_bytes():
    inner = frame(tgen.build(flow(), 9))
    outer_ip = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + 8 + 8 + len(inner), 1, 0, 64, 17, 0,
                           socket.inet_aton("10.101.255.7"), socket.inet_aton("10.101.255.1"))
    udp = struct.pack("!HHHH", 51000, 4789, 8 + 8 + len(inner), 0)
    vx = bytes([8, 0, 0, 0]) + (10010).to_bytes(3, "big") + b"\0"
    fr = frame(outer_ip + udp + vx + inner)[:flows.FRAME_KEEP]
    assert pktparse.marker(fr)[1] == 9


def test_plain_payload_has_no_marker():
    pkt = tgen.build(flow(), 1)
    plain = pkt[:28] + bytes(len(pkt) - 28)
    assert pktparse.marker(frame(plain)) is None
    assert pktparse.layers(frame(plain))[-1]["proto"] == "data"


def test_rate_schedule_and_caps():
    assert tgen.rate({"pps": 5}, 0) == 5
    assert tgen.rate({"pps": 500}, 0) == tgen.MAX_FLOW_PPS
    f = {"schedule": [[0, 5], [30, 20], [60, 1]], "period": 90}
    assert [tgen.rate(f, t) for t in (0, 29, 30, 61, 95)] == [5, 5, 20, 1, 5]


def test_seq_stats_counts_loss_and_reordering():
    now = 98.0
    a = [(90 + i * 0.2, i) for i in range(40)]                     # every packet
    b = [(90 + i * 0.2 + 0.01, i) for i in range(40) if i not in (10, 11, 12)]   # three lost
    c = list(b)
    c[20], c[21] = (c[20][0], c[21][1]), (c[21][0], c[20][1])        # two swapped: one reordered
    st = flows.seq_stats({"l1": a, "l2": b, "l3": c}, now)
    assert st["l1"]["lost"] == 0 and st["l1"]["reordered"] == 0
    assert st["l2"]["lost"] == 3 and st["l2"]["expected"] == st["l1"]["expected"]
    assert st["l3"]["reordered"] == 1 and st["l3"]["lost"] == 3
    # the newest packets, still in flight, are left out
    assert st["l1"]["last"] < 39


def test_sink_counter():
    c = tgen.Counter()
    for s in (0, 1, 2, 5, 4, 4, 6):
        c.add(s, 0, 1_000_000)
    o = c.out()
    assert (o["received"], o["lost"], o["reordered"], o["dups"]) == (6, 1, 1, 1)
    assert o["delay_ms"] == 1.0


def test_sink_payload_offsets():
    for proto, n in (("udp", 17), ("tcp", 6), ("icmp", 1)):
        pkt = tgen.build(flow(proto=proto), 4)
        assert tgen.unmarker(tgen._payload_v4(pkt, n))[1] == 4
    pkt = tgen.build(flow(proto="udp", src="2001:db8::1", dst="2001:db8::2"), 4)
    assert tgen.unmarker(tgen._payload_v6(pkt[40:], 17))[1] == 4


def _lab(flows_):
    nodes = {"h1": {"kind": "host"}, "h2": {"kind": "host"}, "r1": {"kind": "frr"}}
    return SimpleNamespace(data={"flows": flows_}, nodes=nodes)


def _gen_flow(**g):
    t = {"proto": "udp", "port": 7001, "generator": {"pps": 5, **g}}
    return {"id": "p", "from": {"node": "h1", "ip": "10.0.0.1"}, "to": {"node": "h2", "ip": "10.0.0.2"}, "traffic": t}


def test_validate():
    assert traffic.validate(_lab([_gen_flow()])) == []
    assert traffic.validate(_lab([{"id": "real", "traffic": {"proto": "tcp", "running": True}}])) == []
    assert any("per flow" in e for e in traffic.validate(_lab([_gen_flow(pps=500)])))
    assert any("size" in e for e in traffic.validate(_lab([_gen_flow(size=9000)])))
    bad = _gen_flow()
    bad["from"]["node"] = "r1"
    assert any("host" in e for e in traffic.validate(_lab([bad])))
    many = [dict(_gen_flow(pps=100), id=f"p{i}") for i in range(4)]
    assert any("per host" in e for e in traffic.validate(_lab(many)))


def test_generated_config():
    (g,) = traffic.generated(_lab([_gen_flow(size=200)]))
    assert g["from"] == "h1" and g["to"] == "h2"
    assert g["cfg"]["tag"] == tgen.tag("p") and g["cfg"]["sport"] == 40000 and g["cfg"]["size"] == 200


def test_udp_inside_vxlan_keeps_its_port():   # Gitea #49
    inner = frame(tgen.build(flow(), 9))
    outer_ip = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + 8 + 8 + len(inner), 1, 0, 64, 17, 0,
                           socket.inet_aton("10.101.255.7"), socket.inet_aton("10.101.255.1"))
    udp = struct.pack("!HHHH", 51000, 4789, 8 + 8 + len(inner), 0)
    vx = bytes([8, 0, 0, 0]) + (10010).to_bytes(3, "big") + b"\0"
    key, encap, cp = flows.classify(pktparse.fields(frame(outer_ip + udp + vx + inner)))
    assert key == ("10.1.10.12", "10.2.10.12", "UDP/7001") and encap.startswith("VXLAN") and not cp
    assert flows.classify(pktparse.fields(inner))[0] == key

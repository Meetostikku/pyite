"""Protocol descriptors (labctl/pyite/decoders/, #1481): one module per protocol, read by the header
parser, the recorder's filters, flows.classify, the show-card decoder and the ladders."""
import shutil
import struct
import subprocess

import pytest

from pyite import decoders, exchanges, flows, history, pdu, pktparse, protocols


def test_names_unique_and_lower_case():
    names = [d.name for d in decoders.all()]
    assert len(names) == len(set(names))
    assert all(n == n.lower() for n in names)


def test_presets_named_exist_in_protocols_yaml():
    have = {p["name"] for p in protocols.presets()}
    for d in decoders.all():
        for p in d.presets:
            assert p in have, f"descriptor {d.name} names preset {p}, which labctl/ui/protocols.yaml lacks"


def test_every_ladder_is_complete():
    for name, lad in decoders.ladders().items():
        assert lad.name and lad.how and lad.fields and lad.filter and lad.gap > 0
        for fn in (lad.parse, lad.group, lad.words, lad.pills, lad.title):
            assert callable(fn), (name, fn)
        assert decoders.get(name).ring == "cp", "ladders read the control-plane ring"


def test_modules_read_the_descriptors():
    assert pktparse.UDP_PORTS == decoders.udp_ports() and pktparse.TCP_PORTS == decoders.tcp_ports()
    assert history.CP_FILTER == decoders.capture_filter("cp")
    assert flows.CONTROL == decoders.control_names() and flows.CONTROL_PORTS == decoders.control_ports()
    assert exchanges.PROTOS == tuple(decoders.ladders())
    assert [n for n, _ in pdu.DECODERS] == [n for n, _ in decoders.pdu_decoders()]
    assert set(decoders.pdu_fields()) <= set(pdu.FIELDS)


def test_pdu_decoders_before_tcp():
    names = [n for n, _ in pdu.DECODERS]
    assert names[-1] == "tcp", "TCP is the decoder of last resort: anything carried in TCP decodes first"


def test_no_secret_field_is_ever_read():
    """A descriptor's `secrets` (passwords, keys) are in no field list tshark is asked for."""
    asked = set(pdu.FIELDS) | {f for lad in decoders.ladders().values() for f in lad.fields}
    asked |= {f for s in decoders.streams().values() for f in s.fields}
    for d in decoders.all():
        assert not set(d.secrets) & asked, (d.name, set(d.secrets) & asked)


@pytest.mark.skipif(not shutil.which("tcpdump"), reason="tcpdump not installed")
def test_ring_filters_compile(tmp_path):
    empty = tmp_path / "empty.pcap"     # compiled against a pcap's link type: no interface, no root
    empty.write_bytes(struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1))
    for ring in ("cp", "bulk"):
        f = decoders.capture_filter(ring)
        if f:
            r = subprocess.run(["tcpdump", "-r", str(empty), "-d", f], capture_output=True, text=True)
            assert r.returncode == 0, (ring, r.stderr)

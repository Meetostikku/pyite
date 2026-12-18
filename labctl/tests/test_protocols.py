"""Capture presets (labctl/ui/protocols.yaml): every filter compiles, the file's own format, a preset's name
standing for its filter, and validate's warnings (ROADMAP "A capture filter for every protocol we teach")."""
import shutil
import struct
import subprocess
from types import SimpleNamespace

import pytest
import yaml

from pyite import core, protocols

DATA = protocols.load()
PRESETS = DATA["presets"]


@pytest.fixture(scope="module")
def empty_pcap(tmp_path_factory):
    """A pcap with only its header (Ethernet link type): `tcpdump -r` it compiles the filter without opening
    an interface, so no root and no capture permission is needed."""
    f = tmp_path_factory.mktemp("pcap") / "empty.pcap"
    f.write_bytes(struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1))
    return f


@pytest.mark.skipif(not shutil.which("tcpdump"), reason="tcpdump not installed")
@pytest.mark.parametrize("preset", PRESETS, ids=[p["name"] for p in PRESETS])
def test_every_preset_filter_compiles(preset, empty_pcap):
    """`tcpdump -d` once per filter, so a typo in protocols.yaml fails CI, not a learner's capture."""
    r = subprocess.run(["tcpdump", "-r", str(empty_pcap), "-d", preset["filter"]], capture_output=True, text=True)
    assert r.returncode == 0, f"{preset['name']}: {preset['filter']!r}: {r.stderr.strip()}"


def test_a_typo_would_fail(empty_pcap):
    if not shutil.which("tcpdump"):
        pytest.skip("tcpdump not installed")
    r = subprocess.run(["tcpdump", "-r", str(empty_pcap), "-d", "tcp prot 179"], capture_output=True, text=True)
    assert r.returncode != 0


def test_file_format():
    """Unique names, a known group, an explanation and a source for each, glossary terms that exist."""
    glossary = yaml.safe_load(core.GLOSSARY.read_text())
    names = [p["name"] for p in PRESETS]
    assert len(names) == len(set(names)), "preset names must be unique"
    known = {"name", "group", "filter", "decode", "explain", "glossary", "aliases", "tags", "source", "quiet"}
    for p in PRESETS:
        assert set(p) <= known, f"{p['name']}: unknown keys {set(p) - known}"
        assert p["group"] in DATA["groups"], p["name"]
        assert p.get("explain"), f"{p['name']} needs explain:"
        assert "filter" in p, p["name"]
        if p["group"] != "Everything":
            assert p.get("source"), f"{p['name']} needs source: (IANA registry or RFC)"
        if p.get("glossary"):
            assert p["glossary"] in glossary, f"{p['name']}: glossary term {p['glossary']} is not in glossary.yaml"
    # the roadmap's list, and the presets workbooks already name
    for n in ["ARP", "802.1Q", "STP", "LACP", "LLDP", "ICMP", "ND", "DHCP", "DHCPv6", "DNS", "OSPF", "IS-IS", "BGP",
              "BFD", "VRRP", "PIM", "IGMP", "MLD", "MSDP", "NTP", "PTP", "SSH", "SNMP", "Syslog", "RADIUS", "TACACS+",
              "TFTP", "MPLS", "LDP", "RSVP-TE", "SRv6", "VXLAN", "RPKI-RTR", "BMP", "DSCP EF", "ECN CE", "RoCEv2",
              "gNMI", "NETCONF", "SIP", "RTP", "Voice", "Everything"]:
        assert n in names, n


def test_a_preset_name_stands_for_its_filter():
    assert protocols.resolve("VRRP") == "proto 112"
    assert protocols.resolve("mpls") == "mpls"            # lower case: the BPF keyword, as typed
    assert protocols.resolve(" tcp port 179 ") == "tcp port 179"
    assert protocols.resolve("") == ""
    assert core.DECODE["proto 112"] == "vrrp"           # the preset's decode: feeds tshark -O
    assert core.DECODE["tcp port 179"] == "bgp"


def test_glossary_protocol_without_a_preset_warns():
    g = {"VRRP": {"expansion": "Virtual Router Redundancy Protocol"},
         "FOOP": {"expansion": "Foo Protocol"},
         "PDU": {"expansion": "Protocol Data Unit"},          # a part of a protocol, not one
         "CDP": {"expansion": "Cisco Discovery Protocol"}}     # listed under no_preset:
    assert protocols.glossary_protocols(g) == ["VRRP", "FOOP", "CDP"]
    out = protocols.lint_glossary(g, "| Topic | Where |\n| FOOP basics | 03-routing |\n")
    assert len(out) == 1 and "FOOP" in out[0] and "curriculum row" in out[0]


def test_the_shipped_glossary_has_a_preset_for_every_protocol():
    glossary = yaml.safe_load(core.GLOSSARY.read_text())
    assert protocols.lint_glossary(glossary) == []


def test_workbook_naming_a_missing_preset_warns(tmp_path):
    (tmp_path / "README.md").write_text("Use the **VRRP** preset, then the **Bogus** capture preset.\n")
    assert core.preset_lint(SimpleNamespace(path=tmp_path)) == [
        "workbook names the **Bogus** capture preset, which labctl/ui/protocols.yaml doesn't have"]


def test_live_card_filter_may_name_a_preset():
    ends = {"r1:e1-1"}
    card = {"title": "t", "live": {"link": "r1:e1-1", "filter": "VRRP"}}
    assert core.show_errors(card, {"r1"}, {}, ends) == []
    card["live"]["filter"] = "VRRPP"
    assert core.show_errors(card, {"r1"}, {}, ends) == [
        "show 't': live.filter 'VRRPP' is not a capture preset (labctl/ui/protocols.yaml)"]
    card["live"]["filter"] = "udp port 5060"
    assert core.show_errors(card, {"r1"}, {}, ends) == []

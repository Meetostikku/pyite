"""Protocol fields on show cards (WORKBOOK_ICD §6.1 "Protocol fields"): the live decoder (pdu.py) on
packets recorded from real labs, the `pdu:` checks in labctl validate (core.pdu_errors / pdu_lint), and
the card side in labctl/ui/pdu.js and sim.js, run under node (skipped where node isn't installed)."""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

from pyite import core, pdu

UI = Path(__file__).resolve().parents[1] / "ui"
FIXTURE = Path(__file__).parent / "fixtures" / "pdu-tshark-ek.jsonl"
PACKETS = [json.loads(l) for l in FIXTURE.read_text().splitlines() if l.strip()]


def decoded(proto: str, **want) -> list[dict]:
    """The compact pdus of the recorded packets whose pdu proto is `proto` and whose fields include `want`."""
    out = []
    for layers in PACKETS:
        p = pdu.compact(layers).get("pdu")
        if p and p["proto"] == proto and all(dict(p["fields"]).get(k) == v for k, v in want.items()):
            out.append(p)
    return out


# ---------------------------------------------------------------- live decode (recorded packets)

def test_ospf_hello_dbd_and_flooding():
    h = decoded("OSPF Hello", **{"Router ID": "10.255.0.2", "DR": "10.0.10.2"})
    assert h and dict(h[0]["fields"])["Hello/Dead"] == "10/40 s" and dict(h[0]["fields"])["Priority"] == "50"
    assert decoded("OSPF Hello", **{"Router ID": "10.255.0.4", "Hello/Dead": "5/20 s", "Neighbors": "none"})   # before the fix
    assert decoded("OSPF DB Description", Flags="I|M|MS", MTU="1500", **{"LSA headers": "0"})
    assert decoded("OSPF LS Update", LSAs="1", **{"First LSA": "Router 10.255.0.2", "Seq": "0x80000005"})
    assert decoded("OSPF LS Ack")


def test_isis_iih_and_csnp():
    iih = decoded("IS-IS P2P IIH", **{"Source ID": "0000.0000.0001"})[0]
    assert dict(iih["fields"]) == {"Source ID": "0000.0000.0001", "Circuit type": "L2", "Holding time": "30 s",
                                   "3-way state": "Up", "Neighbor": "0000.0000.0002"}
    assert iih["tag"] == ["Source ID", "Holding time", "3-way state"]
    assert decoded("IS-IS L2 CSNP", **{"LSP entries": "6", "First": "0000.0000.0001.00-00"})


def test_ldp_bgp_tcp_icmp_arp():
    assert decoded("LDP Hello", **{"LDP ID": "10.255.0.1:0", "Hold time": "15 s", "Hello": "link"})
    assert decoded("BGP OPEN", **{"My AS": "65001", "Hold time": "180 s", "BGP ID": "10.255.0.1"})
    assert decoded("BGP UPDATE", NLRI="192.168.2.0/24, 203.0.113.0/24", AS_PATH="65002", NEXT_HOP="10.0.12.1", ORIGIN="IGP")
    assert decoded("BGP UPDATE", Withdrawn="203.0.113.0/24")
    assert decoded("BGP UPDATE", NLRI="none (End-of-RIB)")
    assert decoded("BGP UPDATE", Messages="2 in this segment")
    assert decoded("BGP NOTIFICATION", Error="6 Cease", Subcode="9 Hard reset")
    assert decoded("BGP KEEPALIVE")[0]["fields"] == []
    syn_ack = decoded("TCP SYN-ACK", Ports="179 > 38608")[0]
    assert dict(syn_ack["fields"])["Options"] == "MSS 9460 · WS 7 · SACK" and dict(syn_ack["fields"])["Ack"] == "1"
    assert decoded("TCP FIN-ACK") and decoded("TCP RST")
    assert decoded("ICMP Echo request", ID="0x0179", Seq="1")
    assert decoded("ARP reply", **{"Sender IP": "10.0.12.1", "Sender MAC": "aa:c1:ab:87:9b:70"})


def test_columns_direction_and_undecoded_protocols():
    lldp = next(l for l in PACKETS if "lldp" in l["frame_protocols"][0])
    out = pdu.compact(lldp, mac=lldp["eth_src"][0].upper())
    assert out["proto"] == "LLDP" and out["egress"] is True and "pdu" not in out   # animates, without fields
    ospf = next(l for l in PACKETS if "ospf" in l["frame_protocols"][0])
    out = pdu.compact(ospf, mac="02:00:00:00:00:01")
    assert out["src"].startswith("10.0.10.") and out["egress"] is False and out["info"] == "Hello Packet"
    assert "egress" not in pdu.compact(ospf)   # no MAC known: the browser falls back to addresses


def test_every_pdu_is_compact():
    for layers in PACKETS:
        p = pdu.compact(layers).get("pdu")
        if p:
            assert len(p["fields"]) <= pdu.MAX_FIELDS and set(p["tag"]) <= {k for k, _ in p["fields"]}
            assert all(len(str(v)) <= 48 for _, v in p["fields"]), p


def test_hand_written_layers_for_protocols_not_recorded():
    # tshark -T ek field names, as pdu.argv asks for them (not recorded: no lab of these was running)
    dhcp = {"frame_protocols": ["eth:ethertype:ip:udp:dhcp"], "dhcp_option_dhcp": ["2"], "dhcp_ip_your": ["192.168.10.101"],
            "dhcp_ip_relay": ["192.168.10.1"], "dhcp_option_ip_address_lease_time": ["600"], "dhcp_option_dhcp_server_id": ["192.168.20.5"]}
    p = pdu.compact(dhcp)["pdu"]
    assert p["proto"] == "DHCP OFFER" and dict(p["fields"])["yiaddr"] == "192.168.10.101" and dict(p["fields"])["Lease"] == "600 s"
    bfd = {"frame_protocols": ["eth:ethertype:ip:udp:bfd"], "bfd_sta": ["3"], "bfd_desired_min_tx_interval": ["300000"],
           "bfd_detect_time_multiplier": ["3"], "bfd_my_discriminator": ["0x00000001"]}
    p = pdu.compact(bfd)["pdu"]
    assert p["proto"] == "BFD Control · Up" and dict(p["fields"])["Min TX"] == "300 ms"
    dns = {"frame_protocols": ["eth:ethertype:ip:udp:dns"], "dns_flags_response": ["True"], "dns_flags_rcode": ["0"],
           "dns_qry_name": ["www.lab"], "dns_qry_type": ["1"], "dns_a": ["10.0.0.80"], "dns_id": ["0x1a2b"]}
    p = pdu.compact(dns)["pdu"]
    assert p["proto"] == "DNS response" and dict(p["fields"]) == {"Name": "www.lab", "Type": "A", "ID": "0x1a2b", "Rcode": "NOERROR", "Answers": "10.0.0.80"}
    vrrp = {"frame_protocols": ["eth:ethertype:ip:vrrp"], "vrrp_version": ["3"], "vrrp_virt_rtr_id": ["10"], "vrrp_prio": ["120"],
            "vrrp_adver_int": ["100"], "vrrp_ip_addr": ["192.168.1.254"]}
    assert dict(pdu.compact(vrrp)["pdu"]["fields"])["Interval"] == "1 s"
    pim = {"frame_protocols": ["eth:ethertype:ip:pim"], "pim_type": ["3"], "pim_upstream_neighbor": ["10.0.1.1"],
           "pim_group": ["239.1.1.1"], "pim_join_ip": ["10.255.0.9"]}
    assert pdu.compact(pim)["pdu"]["proto"] == "PIM Join/Prune"


def test_line_skips_index_lines_and_tshark_messages():
    assert pdu.line('{"index":{"_index":"packets-2026-12-06","_type":"doc"}}') is None
    assert pdu.line(b"Running as user \"root\" and group \"root\". This could be dangerous.\n") is None
    assert pdu.line("{not json") is None
    out = json.loads(pdu.line(json.dumps({"timestamp": "1", "layers": PACKETS[0]}).encode()))
    assert out["pdu"]["proto"] == "IS-IS P2P IIH"


def test_argv_asks_tshark_for_ek_fields():
    a = pdu.argv(1234, "eth1", "proto 89", core.DECODE_AS)
    assert a[:5] == ["nsenter", "-t", "1234", "-n", "tshark"] and ["-T", "ek"] == a[a.index("-T"):a.index("-T") + 2]
    assert a[-2:] == ["-f", "proto 89"] and a.count("-e") == len(pdu.FIELDS) and "-d" in a
    assert pdu.iface_mac(1, "../../etc/passwd") == ""


def test_iface_mac_reads_ip_link_in_the_node_namespace(monkeypatch):
    # /sys under `nsenter -n` is the VM's sysfs, so the MAC must come from netlink (#337)
    seen = {}

    def run(argv, **kw):
        seen["argv"] = argv
        return subprocess.CompletedProcess(argv, 0, stdout="40539: eth1@if40538: <BROADCAST,MULTICAST,UP,LOWER_UP> "
                                           "mtu 1500 qdisc noqueue state UP mode DEFAULT group default \\    "
                                           "link/ether AA:c1:ab:9e:37:05 brd ff:ff:ff:ff:ff:ff link-netnsid 0\n", stderr="")
    monkeypatch.setattr(pdu.subprocess, "run", run)
    assert pdu.iface_mac(42, "eth1") == "aa:c1:ab:9e:37:05"
    assert seen["argv"][:5] == ["nsenter", "-t", "42", "-n", "ip"] and "/sys" not in " ".join(seen["argv"])
    assert pdu.link_mac("1: lo: <LOOPBACK,UP> mtu 65536 link/loopback 00:00:00:00:00:00") == ""


# ---------------------------------------------------------------- labctl validate

NODES, ADJ, ENDS = {"r1", "r2"}, {"r1": {"r2"}, "r2": {"r1"}}, {"r1:eth1", "r2:eth1"}


def frame(**kw):
    f = {"from": "r1", "to": "r2", "label": "Hello", "pdu": {"proto": "OSPF Hello", "Router ID": "10.255.0.1", "DR": "0.0.0.0"}}
    f.update(kw)
    return f


def test_good_pdus_pass_on_timed_entries_and_steps():
    timed = {"title": "t", "simulate": [frame(new=["DR"], tag=["Router ID"], bad=["DR"])]}
    steps = {"title": "t", "simulate": [{"caption": "a", "send": [frame()]}, {"caption": "b", "send": [frame(tag=["DR"])]}]}
    for sb in (timed, steps):
        assert core.show_errors(sb, NODES, ADJ, ENDS) == [] and core.pdu_errors(sb) == []


@pytest.mark.parametrize("f,want", [
    (frame(pdu=["x"]), "pdu must be a mapping"),
    (frame(pdu={"RID": 1}), "pdu needs proto"),
    (frame(pdu={"proto": "x" * 33}), "over 32 characters"),
    (frame(pdu={"proto": "P", **{f"f{i}": i for i in range(13)}}), "13 fields (at most 12)"),
    (frame(pdu={"proto": "P", "A very long field name": 1}), "field name 'A very long field name' is over 16"),
    (frame(pdu={"proto": "P", "Up": True}), "'Up' reads as true/false"),
    (frame(pdu={"proto": "P", "LSAs": {"a": 1}}), "must be a value or a list of values"),
    (frame(pdu={"proto": "P", "Prefixes": ["10.255.255.1/32"] * 4}), "over 40 characters"),
    (frame(new=["BDR"]), "new: BDR not a field of its pdu (Router ID, DR)"),
    (frame(tag="DR"), "tag: must be a list"),
    (frame(pdu={"proto": "P", **{c: 1 for c in "abcde"}}, tag=list("abcde")), "tag: 5 fields (at most 4)"),
    ({"from": "r1", "to": "r2", "tag": ["DR"]}, "tag: names fields of a pdu:, and this frame has none"),
    (frame(pdu={"proto": "P", "DR": 1, "new": ["DR"]}), "new: belongs on the frame, beside pdu:, not inside it"),   # #104
    (frame(pdu={"proto": "P", "DR": 1, "tag": ["DR"]}), "tag: belongs on the frame, beside pdu:, not inside it"),
    (frame(bad=["BDR"]), "bad: BDR not a field of its pdu (Router ID, DR)"),
    (frame(bad="DR"), "bad: must be a list"),
    ({"from": "r1", "to": "r2", "bad": ["DR"]}, "bad: names fields of a pdu:, and this frame has none"),
])
def test_bad_pdus(f, want):
    errs = [e for _, e in core.pdu_errors({"title": "t", "simulate": [{"caption": "c", "send": [f]}, {"caption": "d"}]})]
    assert any(want in e for e in errs), errs


def test_validate_points_at_the_readme_line_of_each_pdu():
    text = "\n".join([
        "# Lesson", "", "```show", "title: t", "simulate:",
        "  - caption: one",
        "    send:",
        "      - {from: r1, to: r2, pdu: {proto: OSPF Hello, DR: 0.0.0.0}}",   # line 8: fine
        "  - caption: two",
        "    send:",
        "      - from: r2",
        "        to: r1",
        "        pdu: {RID: 10.255.0.2}",                                        # line 13: no proto
        "        new: [DR]",
        "```", ""])
    errs = [e for e in core.show_lint(text, NODES, ADJ, ENDS) if "pdu" in e or "new:" in e]
    assert errs and all(e.startswith("README line 13: show 't' step 2 frame 1") for e in errs), errs


def test_js_and_python_limits_agree():
    assert run_js("PDU.LIMITS")["fields"] == core.PDU_LIMITS["fields"]
    lim = run_js("PDU.LIMITS")
    assert {k: lim[k] for k in core.PDU_LIMITS} == core.PDU_LIMITS


# ---------------------------------------------------------------- the card side (pdu.js, sim.js under node)

def run_js(expr: str):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    js = (f"const PDU = require({json.dumps(str(UI / 'pdu.js'))}); const S = require({json.dumps(str(UI / 'sim.js'))});"
          f" console.log(JSON.stringify({expr}))")
    out = subprocess.run([node, "-e", js], capture_output=True, text=True, timeout=20, check=True)
    return json.loads(out.stdout)


def test_norm_keeps_order_marks_new_and_picks_the_tag():
    f = {"pdu": {"proto": "OSPF Hello", "Router ID": "10.255.0.4", "Hello/Dead": "10/40 s", "Priority": 0,
                 "DR": "10.0.10.2", "Neighbors": ["10.255.0.2", "10.255.0.3"]}, "new": ["DR", "nope"], "tag": ["Hello/Dead", "DR"]}
    n = run_js(f"PDU.norm({json.dumps(f)})")
    assert n["proto"] == "OSPF Hello"
    assert n["fields"] == [["Router ID", "10.255.0.4"], ["Hello/Dead", "10/40 s"], ["Priority", "0"], ["DR", "10.0.10.2"],
                           ["Neighbors", "10.255.0.2, 10.255.0.3"]]
    assert n["fresh"] == ["DR"] and n["tag"] == ["Hello/Dead", "DR"]
    assert run_js(f"PDU.tagText(PDU.norm({json.dumps(f)}))") == "Hello/Dead 10/40 s · DR 10.0.10.2"
    del f["tag"]
    assert run_js(f"PDU.norm({json.dumps(f)}).tag") == ["Router ID", "Hello/Dead", "Priority"]   # default: the first three


def test_tag_text_is_cut_and_missing_pdus_are_null():
    f = {"pdu": {"proto": "BGP UPDATE", "NLRI": "203.0.113.0/24, 198.51.100.0/24", "AS_PATH": "65002 65010 65020", "NEXT_HOP": "192.0.2.2"}}
    t = run_js(f"PDU.tagText(PDU.norm({json.dumps(f)}))")
    assert len(t) <= 56 and t.endswith("…") and t.startswith("NLRI 203.0.113.0/24")
    assert run_js("[PDU.norm({}), PDU.norm({pdu: [1]}), PDU.tagText(null), PDU.live(null)]") == [None, None, "", None]


def test_live_lines_parse_into_the_same_form():
    line = pdu.line(json.dumps({"layers": next(l for l in PACKETS if l.get("bgp_type") == ["1"])}), mac="aa:c1:ab:36:90:08")
    o = run_js(f"PDU.parseLive({json.dumps(line)})")
    assert o["egress"] is True and o["info"] == "OPEN Message"
    n = run_js(f"PDU.live(PDU.parseLive({json.dumps(line)}).pdu)")
    assert n["proto"] == "BGP OPEN" and n["tag"] == ["My AS", "Hold time", "BGP ID"] and n["fresh"] == []
    assert run_js(f"PDU.tagText(PDU.live(PDU.parseLive({json.dumps(line)}).pdu))") == "My AS 65001 · Hold time 180 s · BGP ID 10.255.0.1"
    assert run_js('PDU.parseLive("  1 0.000 10.0.0.1 → 10.0.0.2 TCP 66 x")') is None   # a summary line: the old path


def test_live_frames_run_along_the_captured_link():
    # #337: the capture on pc3:eth1 (peer sw1) and on r2's LAN port (peer the switch): a frame never leaves that link
    addrs = {"192.168.10.11": {"node": "pc1"}, "192.168.10.13": {"node": "pc3"}, "10.0.10.4": {"node": "r4"}, "10.0.10.2": {"node": "r2"}}
    ends = lambda o, node="pc3", peer="sw1": run_js(f"PDU.ends({json.dumps(o)}, {json.dumps(node)}, {json.dumps(peer)}, {json.dumps(addrs)})")
    assert ends({"src": "aa:c1:ab:9c:30:8a", "egress": False}) == ["sw1", "pc3"]          # pc1's flooded ARP request
    assert ends({"src": "aa:c1:ab:9e:37:05", "egress": True}) == ["pc3", "sw1"]
    assert ends({"src": "10.0.10.4", "dst": "224.0.0.5"}, "r2", "sw1") == ["sw1", "r2"]     # r4's Hello, no egress
    assert ends({"src": "10.0.10.2", "dst": "224.0.0.5"}, "r2", "sw1") == ["r2", "sw1"]
    assert ends({"src": "aa:bb:cc:dd:ee:ff", "dst": "192.168.10.13"}) == ["sw1", "pc3"]     # unknown source, to pc3
    assert ends({"src": "aa:bb:cc:dd:ee:ff", "dst": ""}) == ["pc3", "sw1"]


def test_step_frames_carry_their_pdus():
    step = {"caption": "c", "send": [
        {"from": "r1", "to": "r2", "label": "OPEN", "pdu": {"proto": "BGP OPEN", "My AS": 65001}},
        {"path": ["r2", "r1", "r3"], "label": "x"},
    ]}
    fr = run_js(f"S.frames({json.dumps(step)})")
    assert fr[0]["pdu"]["fields"] == [["My AS", "65001"]] and fr[1]["pdu"] is None
    assert run_js(f"S.pdus({json.dumps(step)})") == [{"n": fr[0]["pdu"], "label": "OPEN", "note": "r1 → r2", "bad": []}]


def test_bad_fields_are_carried_to_the_card():
    # bad: (2026-12-20) names the wrong field a failure lab is about; the card draws it in red
    step = {"caption": "c", "send": [{"from": "r2", "to": "r1", "drop": "1500 > 1400", "bad": ["MTU"],
                                      "pdu": {"proto": "OSPF DB Description", "Flags": "I|M|MS", "MTU": 1500}}]}
    assert run_js(f"S.pdus({json.dumps(step)})")[0]["bad"] == ["MTU"]


# ---------------------------------------------------------------- the capture panel's decode (core.tshark_argv)

def test_capture_decodes_the_protocols_the_filter_names(monkeypatch):
    # #339: an ARP capture showed only "Address Resolution Protocol (request)", no fields
    monkeypatch.setattr(core, "pid", lambda lab, node: 7)

    def o(bpf, detail="auto"):
        a = core.tshark_argv(None, "pc3", "eth1", bpf, detail)
        return a[a.index("-O") + 1] if "-O" in a else None
    assert o("arp") == "arp"
    assert o("arp or icmp") == "arp,icmp"
    assert o("proto 89") == "ospf" and o("udp port 3784") == "bfd"
    assert "arp" in o("").split(",") and "icmp" in o("").split(",")     # Everything: ARP decoded too
    assert o("arp", "summary") is None and o("arp", "full") is None
    assert o("udp port 5060") == "sip,sdp"                                # the SIP preset
    assert set("sip sdp rtp udp".split()) <= set(o("udp").split(","))     # Voice: SIP and RTP together

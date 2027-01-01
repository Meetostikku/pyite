"""vxlan.py: VTEPs, VNIs and the tunnels between them, from dc-evpn-vxlan-l2-route-type-2-forwarding-frr as
recorded on the Yoga (FRR 10.4.5, solved, 2026-12-30): leaf1 (10.255.0.11) and leaf2 (10.255.0.12) carry VNI
10010 in bridge br10, EVPN learned each other by Route Type 3, flooding by head-end replication."""
import json

from conftest import fixture_text
from pyite import vxlan

FX = json.loads(fixture_text("vxlan", "dc-evpn-vxlan-l2-frr.json"))


def vteps(node):
    n = FX["nodes"][node]
    return vxlan.vteps_of(n["links"], n["fdb"], n["evpn"])


def test_each_vxlan_interface_gives_its_vni_local_vtep_port_and_bridge():
    assert [{k: v[k] for k in ("vni", "if", "local", "port", "bridge")} for v in vxlan.parse_links(FX["nodes"]["leaf1"]["links"])] == \
        [{"vni": 10010, "if": "vxlan10010", "local": "10.255.0.11", "port": 4789, "bridge": "br10"}]


def test_remote_vteps_come_from_evpn_and_from_the_flood_entries_once_each():
    v = vteps("leaf1")[0]
    assert v["remotes"] == ["10.255.0.12"] and v["evpn"] and v["flood"] == "HER" and v["type"] == "L2"
    assert vxlan.parse_fdb(FX["nodes"]["leaf1"]["fdb"]) == {"vxlan10010": ["10.255.0.12"]}


def test_two_leaves_make_one_tunnel_with_the_vni_they_share():
    t, loose = vxlan.tunnels({n: vteps(n) for n in ("leaf1", "leaf2")}, FX["addrs"])
    assert t == [{"a": "leaf1", "b": "leaf2", "vnis": [10010], "flood": "HER", "from": ["leaf1", "leaf2"]}] and loose == []


def test_a_remote_vtep_no_node_holds_is_a_loose_end():
    t, loose = vxlan.tunnels({"leaf1": vteps("leaf1")}, {})
    assert t == [] and loose == [{"node": "leaf1", "vni": 10010, "remote": "10.255.0.12"}]


def test_a_node_without_vxlan_has_no_vteps():
    assert vxlan.vteps_of([], [], []) == []
    assert vxlan.parse_links([{"ifname": "eth1", "linkinfo": {"info_kind": "veth"}}]) == []


def test_the_layer_is_off_in_a_troubleshooting_lab(monkeypatch):
    import pytest
    from pyite import core
    monkeypatch.setattr(core, "is_troubleshooting", lambda lab: True)
    with pytest.raises(vxlan.VxlanError, match="troubleshooting"):
        vxlan.layer(object())


def test_a_tunnel_only_one_end_sends_on_says_which_end():
    t, _ = vxlan.tunnels({"leaf1": vteps("leaf1"), "leaf2": []}, FX["addrs"])
    assert t[0]["from"] == ["leaf1"]

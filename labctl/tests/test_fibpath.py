"""fibpath.py: the route path to a destination as each router's own tables decide it, with the label stack,
walked over srmpls-segment-routing-prefix-node-sids as recorded on the Yoga (FRR 10.4.5, solved, 2026-12-30).
The same capture's traceroute from h1 to h2 answered at 192.168.1.1 (r1), then r2 and r3 silent (they forward
on the label), then 10.0.4.1 (r5) and h2: five hops, as the walk finds."""
import json

import pytest

from conftest import fixture_text
from pyite import fibpath

FX = json.loads(fixture_text("fibpath", "srmpls-prefix-node-sids.json"))


def addrs():
    out = {}
    for k, v in FX["out"].items():
        if k.endswith("ip -j -4 addr"):
            for i in v:
                for a in i.get("addr_info", []):
                    if i["ifname"] != "eth0" and not a["local"].startswith("127."):
                        out[a["local"]] = k.split()[0]
    return out


def ask(node, what, dst):
    key = {"route": f"{node}: show ip route {dst} json", "mpls": f"{node}: show mpls table json",
           "host": f"{node} (shell): ip -j route get {dst}"}[what]
    v = FX["out"].get(key, "")
    return v if isinstance(v, str) else json.dumps(v)


def walk(src, dst, kinds=None):
    return fibpath.walk(src, dst, ask, addrs(), kinds or FX["kinds"], FX["links"])


def hops(r, i=0):
    return [(h["node"], h["next"], h["op"], h["stack"]) for h in r["paths"][i]]


def test_a_loopback_is_reached_over_its_node_sid_with_php_before_the_egress():
    r = walk("h1", "10.255.0.5")
    assert r["end"] == ["reached"]
    assert hops(r) == [("h1", "r1", "ip", []), ("r1", "r2", "push", [16005]), ("r2", "r3", "swap", [16005]),
                       ("r3", "r5", "pop", [])]


def test_a_bgp_route_rides_the_label_of_its_next_hop_and_ends_on_the_connected_lan():
    r = walk("h1", "192.168.2.10")
    assert r["end"] == ["reached"]
    assert [h["proto"] for h in r["paths"][0]] == ["kernel", "bgp", "SR (IS-IS)", "SR (IS-IS)", "connected"]
    assert hops(r)[-1] == ("r5", "h2", "ip", [])


def test_each_hop_names_the_lab_link_it_leaves_on():
    ids = {l["id"] for l in FX["links"]}
    for h in walk("h1", "192.168.2.10")["paths"][0]:
        assert h["links"] and set(h["links"]) <= ids


def test_a_router_with_no_route_ends_the_path_and_says_so():
    r = walk("r1", "203.0.113.9")
    assert r["paths"] == [[]] and r["end"] == ["r1 has no route to 203.0.113.9"]


def test_a_node_it_cannot_read_ends_the_path_there():
    kinds = {**FX["kinds"], "r2": "srl"}
    r = walk("h1", "10.255.0.5", kinds)
    assert hops(r)[-1][0] == "r1" and r["end"] == ["r2: not followed (srl node)"]


def test_only_an_address_reaches_a_command():
    with pytest.raises(ValueError):
        walk("h1", "10.255.0.5; reboot")


@pytest.mark.parametrize("stack_out, op, after", [([3], "pop", []), ([16005], "swap", [16005]), ([16004, 24001], "swap", [16004, 24001])])
def test_a_labelled_packet_follows_the_label_table_and_label_3_pops(stack_out, op, after):
    mpls = {"16005": {"nexthops": [{"type": "SR (IS-IS)", "outLabelStack": stack_out, "nexthop": "10.0.4.1", "interface": "eth2", "installed": True}]}}
    links = [{"id": "l1", "a": "p", "a_if": "eth2", "b": "pe", "b_if": "eth1"}]
    r = fibpath.walk("p", "10.255.0.5", lambda n, w, d: json.dumps(mpls), {"10.0.4.1": "pe", "10.255.0.5": "pe"},
                     {"p": "frr", "pe": "frr"}, links, stack=[16005])
    assert [(h["op"], h["stack"]) for h in r["paths"][0]] == [(op, after)] and r["end"] == ["reached"]


class _Lab:
    id = "srmpls"
    def __init__(self):
        self.nodes = {n: {"kind": k if k == "frr" else "host"} for n, k in FX["kinds"].items()}
        self.links = [type("L", (), l) for l in FX["links"]]


def _wire(monkeypatch, troubleshooting=False):
    from pyite import core, peers
    a = addrs()
    ifs = {}
    for k, v in FX["out"].items():
        if k.endswith("ip -j -4 addr"):
            for i in v:
                for x in i.get("addr_info", []):
                    ifs[x["local"]] = (k.split()[0], i["ifname"])
    monkeypatch.setattr(core, "is_troubleshooting", lambda lab: troubleshooting)
    monkeypatch.setattr(core, "topo_up", lambda lab: True)
    monkeypatch.setattr(peers, "_addresses", lambda lab: ifs)

    def run(lab, node, cmd, via=None, timeout=60):
        what = "host" if via == "sh" else "mpls" if "mpls" in cmd else "route"
        return type("R", (), {"stdout": ask(node, what, cmd.split()[4 if what == "host" else 3] if what != "mpls" else "")})
    monkeypatch.setattr(core, "run", run)
    return a


def test_the_lab_side_takes_a_node_as_the_destination_and_uses_its_loopback(monkeypatch):
    _wire(monkeypatch)
    r = fibpath.path(_Lab(), "h1", "r5")
    assert r["dst"] == "10.255.0.5" and r["dst_node"] == "r5" and r["end"] == ["reached"]


def test_the_route_path_is_off_in_a_troubleshooting_lab(monkeypatch):
    _wire(monkeypatch, troubleshooting=True)
    with pytest.raises(fibpath.PathError, match="troubleshooting"):
        fibpath.path(_Lab(), "h1", "r5")


# ---------------------------------------------------------------- SR Linux (ROADMAP §3: it stopped there)
# dc-leaf-spine-underlay-ecmp-multipath-relax, solved, as SR Linux 25.10.1 answered on the Windows laptop
# (2027-01-01): eBGP to two spines with multipath, so leaf1 has two next hops to h2's LAN.
SRL = json.loads(fixture_text("fibpath", "srl-leaf-spine-ecmp.json"))


def srl_ask(node, what, dst):
    key = {"host": f"{node} (shell): ip -j route get {dst}",
           "srl": f"{node}: info from state network-instance default route-table | as json"}.get(what, "")
    v = SRL["out"].get(key, "")
    return v if isinstance(v, str) else json.dumps(v)


def srl_walk(src, dst):
    return fibpath.walk(src, dst, srl_ask, SRL["addrs"], SRL["kinds"], SRL["links"])


def test_srl_a_bgp_route_with_multipath_branches_over_both_spines_to_the_far_lan():
    r = srl_walk("h1", "192.168.2.10")
    assert r["end"] == ["reached", "reached"]
    got = sorted(tuple((h["node"], h["next"], h["proto"], h["out_if"], h["via"]) for h in p) for p in r["paths"])
    assert got == [
        (("h1", "leaf1", "kernel", "eth1", "192.168.1.1"), ("leaf1", "spine1", "bgp", "e1-1", "10.0.1.1"),
         ("spine1", "leaf2", "bgp", "e1-2", "10.0.3.0"), ("leaf2", "h2", "connected", "e1-3", "")),
        (("h1", "leaf1", "kernel", "eth1", "192.168.1.1"), ("leaf1", "spine2", "bgp", "e1-2", "10.0.2.1"),
         ("spine2", "leaf2", "bgp", "e1-2", "10.0.4.0"), ("leaf2", "h2", "connected", "e1-3", ""))]
    for p in r["paths"]:
        assert all(h["links"] for h in p)
    assert r["paths"][0][-1]["links"] == ["l5"]


def test_srl_the_longest_prefix_wins_and_a_local_route_is_on_the_link():
    rt = SRL["out"]["leaf1: info from state network-instance default route-table | as json"]
    assert fibpath.srl_route(rt, "10.0.1.1")["ipv4-prefix"] == "10.0.1.0/31"
    assert fibpath.srl_route(rt, "192.168.2.10")["route-type"] == "bgp"
    assert fibpath.srl_route(rt, "172.16.0.1") is None
    r = fibpath.srl_route(rt, "10.0.1.1")
    assert fibpath.srl_nexthops(rt, r["next-hop-group"], local=True) == [("e1-1", "")]


def test_srl_no_route_ends_the_path_there():
    r = srl_walk("leaf1", "172.16.0.1")
    assert r["end"] == ["leaf1 has no route to 172.16.0.1"]

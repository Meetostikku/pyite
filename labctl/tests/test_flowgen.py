"""Flow skeletons from the capture (pyite/flowgen.py, docs/BIG_LABS.md "Flows from the capture").

The replication fixture was recorded once from a running Lab 3 (fixtures/flowgen-replication.json): the
flows.snapshot entry of the DC1 → DC2 PostgreSQL replication stream, flows.packets for it (the same
packet on all ten links), and the answers the live lookups gave (VRFs, FRR next hops).
"""
import json
from pathlib import Path

import pytest
import yaml

from conftest import FIXTURES
from pyite import core, flowgen

ROOT = Path(__file__).resolve().parents[2]
LAB3 = ROOT / "labs" / "19-big-labs" / "03-three-data-centers"


class Replay:
    def __init__(self, log):
        self.log = log

    def vrf(self, node, iface):
        return self.log["vrf"].get(f"{node}|{iface}")

    def vni_vrf(self, node, vni):
        return self.log["vni"].get(f"{node}|{vni}")

    def nexthops(self, node, vrf, dst):
        return self.log["nh"].get(f"{node}|{vrf}|{dst}", [])


@pytest.fixture(scope="module")
def lab3():
    return core.load_lab(LAB3)


@pytest.fixture(scope="module")
def replication(lab3):
    fx = json.loads((FIXTURES / "flowgen-replication.json").read_text())
    links = [{"id": l.id, "a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in lab3.links]
    kinds = {n: s["kind"] for n, s in lab3.nodes.items()}
    return flowgen.build(fx["snap"], fx["packets"], links, fx["owners"], kinds, Replay(fx["live"]))


def outs(h):
    o = h.get("out")
    return [o] if isinstance(o, str) else list(o or [])


def protos(items):
    return [str(s).replace("outer ", "").split()[0].lower() for s in items or []]


def test_replication_matches_the_hand_written_flow(lab3, replication):
    """Same hops, interfaces, ECMP sets and push/pop as the flow an author wrote. Where the hand-written
    path draws one ECMP branch and the capture saw the other, the node may differ (spine1 vs spine2), as
    long as both are reached through the previous hop's ECMP interfaces."""
    hand = next(f for f in lab3.data["flows"] if f["id"] == "replication")
    gen = replication["hops"]
    assert len(gen) == len(hand["hops"]) == 11
    adj = {}
    for l in lab3.links:
        adj.setdefault(l.a, {})[l.a_if] = l.b
        adj.setdefault(l.b, {})[l.b_if] = l.a
    for k, (g, h) in enumerate(zip(gen, hand["hops"])):
        if g["at"] != h["at"]:
            prev = hand["hops"][k - 1]
            assert len(outs(prev)) > 1, f"hop {k + 1}: {g['at']} vs {h['at']} with no ECMP before it"
            assert {adj[prev["at"]][i] for i in outs(prev)} >= {g["at"], h["at"]}
            continue
        if gen[k - 1]["at"] == hand["hops"][k - 1]["at"]:   # after the other ECMP branch it arrives elsewhere
            assert g.get("in") == h.get("in"), f"hop {k + 1} ({g['at']})"
        assert sorted(outs(g)) == sorted(outs(h)), f"hop {k + 1} ({g['at']}) out"
        gp, hp = g.get("packet") or {}, h.get("packet") or {}
        assert sorted(protos(gp.get("pop"))) == sorted(protos(hp.get("pop"))), f"hop {k + 1} ({g['at']}) pop"
        assert protos(gp.get("push")) == protos(hp.get("push")), f"hop {k + 1} ({g['at']}) push"
        # every rewrite the author wrote is found (the capture may find more: a MAC an author left out)
        assert set(protos(hp.get("rewrite"))) <= set(protos(gp.get("rewrite"))), f"hop {k + 1} ({g['at']}) rewrite"
    # the why lookups name the VRFs the author did
    whys = {h["at"]: [w["cmd"] for w in h.get("why", [])] for h in gen}
    assert "show ip route vrf prod 10.2.10.12" in whys["dc1-leaf3"]
    assert "show ip route vrf prod 10.2.10.12" in whys["dc1-border1"]
    assert whys["ispa-pe1"] == ["show ip route vrf corp 10.102.255.1"]
    assert whys["dc1-db"] == ["ip route get 10.2.10.12"]
    assert replication["from"] == {"node": "dc1-db", "ip": "10.1.10.12"}
    assert replication["traffic"]["port"] == 5432


def test_skeleton_yaml_passes_check_flows_and_round_trips(lab3, replication):
    flow = {**replication, "id": "replication-gen"}
    item = yaml.safe_load(flowgen.to_yaml(flow))[0]
    assert item["hops"] == [{k: v for k, v in h.items() if k != "note"} for h in flow["hops"]]
    links = [{"a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in lab3.links]
    assert flowgen.labgen_check([item], lab3.nodes, links) == []
    assert flowgen.labgen_check(lab3.data["flows"], lab3.nodes, links) == []


def L(proto, title, **f):
    return {"proto": proto, "title": title, "fields": [[k.replace("_", " "), str(v)] for k, v in f.items()]}


def eth(s, d):
    return L("eth", f"Ethernet {s} → {d}", Source=s, Destination=d)


def ip(s, d, ttl):
    return L("ipv4", f"IPv4 {s} → {d}", Source=s, Destination=d, TTL=ttl)


TCP = L("tcp", "TCP 40000 → 80 [ACK]", Source_port=40000, Destination_port=80)


def test_diff_routed_hop():
    a = [eth("h1", "r1"), ip("1.1.1.1", "2.2.2.2", 64), TCP]
    b = [eth("r1", "r2"), ip("1.1.1.1", "2.2.2.2", 63), TCP]
    assert flowgen.diff(a, b) == {"rewrite": ["eth → r2", "ipv4 ttl −1"]}


def test_diff_bridged_hop_is_empty():
    a = [eth("h1", "h2"), ip("1.1.1.1", "1.1.1.2", 64), TCP]
    assert flowgen.diff(a, a) == {}


def test_diff_nat():
    a = [eth("h1", "r1"), ip("10.0.0.5", "8.8.8.8", 64), TCP]
    b = [eth("r1", "isp"), ip("203.0.113.1", "8.8.8.8", 63), TCP]
    assert flowgen.diff(a, b)["rewrite"] == ["eth → isp", "ipv4 ttl −1", "ipv4 src 10.0.0.5 → 203.0.113.1"]


def test_diff_mpls_push_swap_pop():
    a = [eth("ce", "pe"), ip("1.1.1.1", "2.2.2.2", 64), TCP]
    m = lambda lab: L("mpls", f"MPLS label {lab}", Label=lab)
    b = [eth("pe", "p"), m(100), m(80), ip("1.1.1.1", "2.2.2.2", 63), TCP]
    assert flowgen.diff(a, b) == {"rewrite": ["eth → p", "ipv4 ttl −1"], "push": ["mpls label 80", "mpls label 100"]}
    c = [eth("p", "pe2"), m(200), m(80), ip("1.1.1.1", "2.2.2.2", 63), TCP]
    assert flowgen.diff(b, c) == {"rewrite": ["eth → pe2", "mpls → label 200 (swapped from 100)"]}
    d = [eth("p", "pe2"), m(80), ip("1.1.1.1", "2.2.2.2", 63), TCP]
    assert flowgen.diff(b, d) == {"pop": ["mpls label 100"], "rewrite": ["eth → pe2"]}


def test_model_drops_only_a_tunnels_outer_ethernet():
    inner = [eth("a", "b"), ip("1.1.1.1", "2.2.2.2", 64), TCP]
    assert flowgen.model(inner) == inner
    vx = [eth("x", "y"), ip("9.9.9.1", "9.9.9.2", 64), L("udp", "UDP 5 → 4789"), L("vxlan", "VXLAN VNI 7"), *inner]
    assert flowgen.model(vx) == vx[1:]


def test_order_takes_the_shortest_path_through_both_ecmp_branches():
    links = {i: dict(zip(("a", "a_if", "b", "b_if"), x)) | {"id": i} for i, x in {
        "1": ("h1", "eth1", "r1", "eth1"), "2": ("r1", "eth2", "s1", "eth1"), "3": ("r1", "eth3", "s2", "eth1"),
        "4": ("s1", "eth2", "r2", "eth2"), "5": ("s2", "eth2", "r2", "eth3"), "6": ("r2", "eth1", "h2", "eth1")}.items()}
    path = flowgen.order(list(links), links, {"h1"}, {"h2"})
    assert [n for n, _ in path] == ["h1", "r1", "s1", "r2", "h2"]
    assert path[-1][1] is None
    # destination outside the lab: as far as the links go
    assert [n for n, _ in flowgen.order(["1", "2"], links, {"h1"}, set())] == ["h1", "r1", "s1"]


LAB_TEXT = """title: T
flows:
  - id: one
    hops:
      - {at: r1}

checks: []
"""


def test_insert_into_existing_flows_keeps_the_rest():
    flow = {"id": "two", "title": "x", "hops": [{"at": "r1", "out": "eth1"}, {"at": "r2", "in": "eth1"}]}
    out = flowgen.insert(LAB_TEXT, flow)
    d = yaml.safe_load(out)
    assert [f["id"] for f in d["flows"]] == ["one", "two"] and d["checks"] == []
    assert out.startswith("title: T\nflows:\n  - id: one\n")
    with pytest.raises(ValueError):
        flowgen.insert(out, flow)
    flow2 = {**flow, "title": "y"}
    again = yaml.safe_load(flowgen.insert(out, flow2, replace=True))
    assert [f["title"] for f in again["flows"] if f["id"] == "two"] == ["y"] and len(again["flows"]) == 2


def test_insert_without_flows_goes_above_labgens_generated_part():
    text = f"title: T\nchecks: []\n{flowgen.MARKER_RE.pattern[1:]} ...\ntopology:\n  nodes: {{}}\n"
    out = flowgen.insert(text, {"id": "a", "hops": [{"at": "r1"}]})
    assert out.index("flows:") < out.index("# ---- GENERATED")
    assert yaml.safe_load(out)["flows"][0]["id"] == "a"
    plain = flowgen.insert("title: T\n", {"id": "a", "hops": [{"at": "r1"}]})
    assert yaml.safe_load(plain)["flows"][0]["hops"] == [{"at": "r1"}]


def test_check_flows_catches_a_wrong_in_interface(lab3):
    """Gitea #48: the next hop's `in` must be where the previous hop's link arrives."""
    links = [{"a": l.a, "a_if": l.a_if, "b": l.b, "b_if": l.b_if} for l in lab3.links]
    bad = {"id": "x", "hops": [{"at": "dc2-border1", "out": "eth1"}, {"at": "dc2-ss1", "in": "eth5"}]}
    probs = flowgen.labgen_check([bad], lab3.nodes, links)
    assert probs and "arrives on ['eth9']" in probs[0]

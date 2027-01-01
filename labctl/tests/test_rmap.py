"""rmap.py: route-map hits per BGP neighbor, from bgp-best-path-decision-localpref-frr as recorded on the Yoga
(FRR 10.4.5, solved, 2026-12-30): edge1 applies import-isp1 (seq 10 sets LOCAL_PREF 200 on 198.51.100.0/24) in
from isp1, import-isp2 in from isp2, export-ebgp out to both; edge2 applies ISP-IN / ISP-OUT to isp2."""
import json

import pytest
from conftest import fixture_text
from pyite import rmap

FX = json.loads(fixture_text("rmap", "bgp-best-path-localpref-frr.json"))
ADDRS = {ip: tuple(v) for ip, v in FX["addrs"].items()}


def node_hits(n):
    d = FX["nodes"][n]
    return rmap.hits(rmap.parse_maps(d["route_map"]), rmap.parse_neighbors(d["neighbors"]), n, ADDRS)


def test_each_rule_counts_the_routes_it_matched_from_bgpd_not_zebra():
    m = rmap.parse_maps(FX["nodes"]["edge1"]["route_map"])["import-isp1"]
    assert [(r["seq"], r["type"], r["invoked"]) for r in m["rules"]] == [(10, "permit", 1), (100, "permit", 14)]
    assert m["invoked"] == 15 and m["nomatch"] == 0 and m["rules"][0]["set"] == ["local-preference 200"]


def test_routes_no_rule_matched_fell_to_the_implicit_deny():
    m = rmap.parse_maps(FX["nodes"]["edge1"]["route_map"])["export-ebgp"]
    assert m["invoked"] == 29 and [r["invoked"] for r in m["rules"]] == [4] and m["nomatch"] == 25


def test_each_ebgp_neighbor_gets_its_in_and_out_map_at_its_link_the_ibgp_loopback_none():
    got = sorted((h["peer_node"], h["peer_if"], h["dir"], h["map"]) for h in node_hits("edge1"))
    assert got == [("isp1", "eth1", "in", "import-isp1"), ("isp1", "eth1", "out", "export-ebgp"),
                   ("isp2", "eth1", "in", "import-isp2"), ("isp2", "eth1", "out", "export-ebgp")]
    assert {h["afi"] for h in node_hits("edge1")} == {"IPv4"}
    assert sorted((h["peer_node"], h["dir"], h["map"]) for h in node_hits("edge2")) == [("isp2", "in", "ISP-IN"), ("isp2", "out", "ISP-OUT")]


def test_a_count_never_goes_below_zero_when_rules_count_a_route_twice():
    m = rmap.parse_maps({"bgpd": {"x": {"invoked": 2, "rules": [{"sequenceNumber": 10, "invoked": 2}, {"sequenceNumber": 20, "invoked": 2}]}}})
    assert m["x"]["nomatch"] == 0


def test_the_layer_is_off_in_a_troubleshooting_lab(monkeypatch):
    from pyite import core
    monkeypatch.setattr(core, "is_troubleshooting", lambda lab: True)
    with pytest.raises(rmap.RmapError, match="troubleshooting"):
        rmap.layer(object())

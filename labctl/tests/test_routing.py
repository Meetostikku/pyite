"""The viewer's Routing tab (VISUALIZATION_PLAN C1, C2): labctl/pyite/routing.py turns recorded FRR output
into the SPF engine's graph and the best-path engine's paths; labctl/ui/viewer-routing.js (run under node,
skipped where node isn't installed) runs the engines on them and checks the tree against the routes."""
import copy
import json
import shutil
import subprocess
from pathlib import Path

import pytest
from conftest import FakeLink, fixture_text

from pyite import routing

UI = Path(__file__).resolve().parents[1] / "ui"
F = lambda name: json.loads(fixture_text("routing", name))

# ospf-lsdb-spf-ecmp-frr: r1-r2 10, r1-r3 15, r2-r4 20, r3-r4 a LAN (DR r3) at 15 each way
OSPF_LINKS = [FakeLink("r1", "eth1", "r2", "eth1"), FakeLink("r1", "eth2", "r3", "eth1"),
              FakeLink("r2", "eth2", "r4", "eth1"), FakeLink("r3", "eth2", "r4", "eth2")]
# isis-broadcast-dis-lan-dis-pseudonode-frr: r1, r2, r3 on sw1's LAN; r1-r3 direct (also a LAN)
ISIS_LINKS = [FakeLink("r1", "eth1", "sw1", "eth1"), FakeLink("r2", "eth1", "sw1", "eth2"),
              FakeLink("r3", "eth1", "sw1", "eth3"), FakeLink("r1", "eth2", "r3", "eth2"),
              FakeLink("r1", "eth3", "h1", "eth1"), FakeLink("r3", "eth3", "h2", "eth1")]
ISIS_ADDRS = {"10.0.10.1": ("r1", "eth1"), "10.0.10.2": ("r2", "eth1"), "10.0.10.3": ("r3", "eth1"),
              "10.0.2.0": ("r1", "eth2"), "10.0.2.1": ("r3", "eth2")}


def ospf_addrs():
    return {ip: (n, i) for n, m in F("ospf_addrs.json").items() for ip, i in m.items()}


def ospf():
    return routing.ospf_graph(F("ospf_router.json"), F("ospf_network.json"), ospf_addrs(), OSPF_LINKS)


def isis():
    return routing.isis_graph(F("isis_db.json"), routing.isis_hostnames(fixture_text("routing", "isis_hostname.txt")),
                              ISIS_LINKS, {"r1", "r2", "r3", "sw1", "h1", "h2"})


def edges(g):
    return {(l["a"], l["b"]): (l["ab"], l["ba"], tuple(l["lab"])) for l in g["links"]}


def test_ospf_graph_from_the_lsdb():
    g = ospf()
    assert g["sel"] == "0.0.0.0" and not g["notes"]
    assert [n["id"] for n in g["nodes"]] == ["r1", "r2", "r3", "r4", "net 10.0.4.0/30"]
    net = g["nodes"][-1]
    assert net["kind"] == "switch" and net["members"] == ["r3", "r4"] and net["on_link"] == "r3:eth2--r4:eth2"
    e = edges(g)
    assert e[("r1", "r2")] == (10, 10, ("r1:eth1--r2:eth1",))
    assert e[("r1", "r3")] == (15, 15, ("r1:eth2--r3:eth1",))
    assert e[("r2", "r4")] == (20, 20, ("r2:eth2--r4:eth1",))
    assert e[("r3", "net 10.0.4.0/30")][:2] == (15, 0) and e[("r4", "net 10.0.4.0/30")][:2] == (15, 0)
    assert ["10.255.0.4/32", 0] in next(n for n in g["nodes"] if n["id"] == "r4")["prefixes"]


def test_ospf_one_way_link_is_left_out():
    rj = F("ospf_router.json")
    r2 = next(x for x in rj["routerLinkStates"]["areas"]["0.0.0.0"] if x["advertisingRouter"] == "10.255.0.2")
    r2["routerLinks"] = {k: v for k, v in r2["routerLinks"].items() if v.get("neighborRouterId") != "10.255.0.1"}
    g = routing.ospf_graph(rj, F("ospf_network.json"), ospf_addrs(), OSPF_LINKS)
    assert ("r1", "r2") not in edges(g) and ("r2", "r1") not in edges(g)
    assert any("not two-way" in n for n in g["notes"])


def test_ospf_route_checks():
    g = ospf()
    c = routing.route_checks(g, F("ospf_routes_r1.json"), ospf_addrs(), "ospf", "r1")
    assert c["r4"] == {"prefix": "10.255.0.4/32", "stub": 0, "metric": 30, "nh": ["r2", "r3"], "installed": True}
    assert c["r2"]["nh"] == ["r2"] and "r1" not in c


def test_isis_graph_with_pseudonodes():
    g = isis()
    assert g["sel"] == "core/2" and g["choices"][0]["label"] == "level-2 (area tag core)"
    ids = {n["id"]: n for n in g["nodes"]}
    assert set(ids) == {"r1", "r2", "r3", "r3.02", "r3.03"}
    assert ids["r3.02"]["kind"] == "switch" and ids["r3.02"]["at"] == "sw1" and ids["r3.02"]["members"] == ["r1", "r2", "r3"]
    assert ids["r3.03"]["on_link"] == "r1:eth2--r3:eth2"
    e = edges(g)
    assert e[("r1", "r3.02")] == (10, 0, ("r1:eth1--sw1:eth1",))
    assert e[("r2", "r3.02")][:2] == (10, 0) and e[("r1", "r3.03")][:2] == (20, 0)
    assert ["10.255.0.2/32", 10] in ids["r2"]["prefixes"]


def test_isis_circuits_place_the_roots_pseudonodes():
    hosts = routing.isis_hostnames(fixture_text("routing", "isis_hostname.txt"))
    c = routing.isis_circuits(F("isis_neighbor_detail_r1.json"), {}, hosts, ISIS_LINKS, "r1")
    assert {k: v.id for k, v in c.items()} == {"r3.02": "r1:eth1--sw1:eth1", "r3.03": "r1:eth2--r3:eth2"}
    # the guess alone goes wrong when the topology misleads it: with r1's own LANs known, it can't
    swapped = [ISIS_LINKS[3], ISIS_LINKS[0], ISIS_LINKS[1], ISIS_LINKS[2]] + ISIS_LINKS[4:]
    g = routing.isis_graph(F("isis_db.json"), hosts, swapped, {"r1", "r2", "r3", "sw1", "h1", "h2"}, None, c)
    ids = {n["id"]: n for n in g["nodes"]}
    assert ids["r3.02"]["at"] == "sw1" and ids["r3.03"]["on_link"] == "r1:eth2--r3:eth2"


def test_isis_cut_cable_keeps_r1s_pseudonode_on_its_cable():
    # recorded 8 s after cutting r3:eth1--sw1:eth3: r3 purged r3.02, r1 is DIS on the r1-r3 cable (r1.03),
    # and r1's adjacency there gives its LAN ID without the pseudonode byte; the interface says is-dis
    hosts = routing.isis_hostnames(fixture_text("routing", "isis_hostname.txt"))
    c = routing.isis_circuits(F("isis_cut_neighbor_detail_r1.json"), F("isis_cut_interface_detail_r1.json"),
                              hosts, ISIS_LINKS, "r1")
    assert c["r1.03"].id == "r1:eth2--r3:eth2"
    g = routing.isis_graph(F("isis_cut_db.json"), hosts, ISIS_LINKS, {"r1", "r2", "r3", "sw1", "h1", "h2"}, None, c)
    ids = {n["id"]: n for n in g["nodes"]}
    assert ids["r1.03"]["on_link"] == "r1:eth2--r3:eth2" and "r3.02" not in ids and "r1.02" not in ids
    assert any(n.startswith("r3.02's LSP was purged") for n in g["notes"])
    assert not any("r1.02" in n for n in g["notes"])   # purged and listed by nobody: not worth a note


def test_isis_purged_lsp_left_out():
    # a resigning DIS purges its pseudonode LSP: FRR then prints the holdtime in brackets and only the
    # header is left. Built from the recorded database, as such an LSP looks a moment after the purge.
    db = copy.deepcopy(F("isis_db.json"))
    for lsp in db["areas"][0]["levels"][0]["lsps"]:
        if lsp["lsp"]["id"] == "r3.02-00":
            lsp["holdtime"] = "(30)"
            lsp.pop("extReach", None)
    g = routing.isis_graph(db, routing.isis_hostnames(fixture_text("routing", "isis_hostname.txt")),
                           ISIS_LINKS, {"r1", "r2", "r3", "sw1", "h1", "h2"})
    assert "r3.02" not in {n["id"] for n in g["nodes"]}
    assert any("r3.02's LSP was purged" in n for n in g["notes"])


def test_isis_route_checks():
    g = isis()
    c = routing.route_checks(g, F("isis_routes_r1.json"), ISIS_ADDRS, "isis", "r1")
    assert c["r2"]["prefix"] == "10.255.0.2/32" and c["r2"]["metric"] == 20 and c["r2"]["nh"] == ["r2"]


def test_isis_hostnames():
    assert routing.isis_hostnames(fixture_text("routing", "isis_hostname.txt")) == {
        "0000.0000.0001": "r1", "0000.0000.0002": "r2", "0000.0000.0003": "r3"}


NODES = {"edge1", "edge2", "isp1", "isp2", "dst", "h1", "h2"}


def test_bgp_paths_ibgp_vs_ebgp():
    r = routing.bgp_paths(F("bgp_edge2_198.51.100.0.json"), {}, 100, NODES)
    a, b = r["paths"]
    assert (a["name"], a["peer"], a["local_pref"], a["as_path"], a["igp_cost"]) == ("edge1", "ibgp", 200, "65100 65300", 20)
    assert (b["name"], b["peer"], b["local_pref"], b["as_path"]) == ("isp2", "ebgp", 100, "65200 65300")
    assert r["best"] == "edge1" and r["reason"] == "Local Pref"


def test_bgp_paths_local_route():
    p = routing.bgp_paths(F("bgp_edge1_192.168.1.0.json"), {}, 100, NODES)["paths"][0]
    assert p["peer"] == "local" and p["weight"] == 32768 and p["as_path"] == "" and p["peer_address"] is None


def test_bgp_options():
    o = routing.bgp_options(fixture_text("routing", "bgp_edge1_config.txt"))
    assert o["compare_routerid"] and not o["always_compare_med"] and o["unsupported"] == []


def test_bgp_prefix_is_checked():
    with pytest.raises(routing.RoutingError):
        routing._check_prefix("10.0.0.0/8; reload")
    assert routing._check_prefix("198.51.100.0/24") == "198.51.100.0/24"


def test_troubleshooting_lab_is_refused():
    class L:
        id, data = "ospf-troubleshooting-frr", {}
    with pytest.raises(routing.RoutingError):
        routing.guard(L())


# ---------------------------------------------------------------- the engines on live data (node)
def node_run(script: str):
    if not shutil.which("node"):
        pytest.skip("node not installed")
    r = subprocess.run(["node", "-e", script], capture_output=True, text=True, cwd=UI, timeout=30)
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)


def test_js_live_tree_matches_routes():
    g = ospf()
    g["root"] = "r1"
    g["checks"] = routing.route_checks(g, F("ospf_routes_r1.json"), ospf_addrs(), "ospf", "r1")
    out = node_run(f"""const R = require("./viewer-routing.js");
      const d = {json.dumps(g)}; const r = R.tree(d);
      console.log(JSON.stringify({{rows: R.rows(d, r), steps: r.run.steps.length}}));""")
    rows = {x["v"]: x for x in out["rows"]}
    assert rows["r4"]["cost"] == 30 and rows["r4"]["nh"] == ["r2", "r3"] and rows["r4"]["check"]["state"] == "match"
    assert rows["r3"]["check"]["state"] == "match" and out["steps"] == 5


def test_js_live_tree_says_when_routes_differ():
    g = ospf()
    g["root"] = "r1"
    g["checks"] = {"r4": {"prefix": "10.255.0.4/32", "stub": 0, "metric": 30, "nh": ["r2"], "installed": True}}
    out = node_run(f"""const R = require("./viewer-routing.js");
      const d = {json.dumps(g)}; console.log(JSON.stringify(R.rows(d, R.tree(d))));""")
    r4 = next(x for x in out if x["v"] == "r4")
    assert r4["check"]["state"] == "differs" and "r2" in r4["check"]["text"]


def test_js_isis_tree():
    g = isis()
    g["root"] = "r1"
    out = node_run(f"""const R = require("./viewer-routing.js");
      const d = {json.dumps(g)}; const r = R.tree(d); console.log(JSON.stringify(r.run.result));""")
    assert out["r2"]["cost"] == 10 and out["r2"]["nh"] == ["r2"] and out["r3"]["cost"] == 10


def test_js_waterfall_agrees_with_frr():
    for f, opts, best, rule in (("bgp_edge2_198.51.100.0.json", {}, "edge1", "local_pref"),
                                ("bgp_edge1_192.168.2.0.json", {"compare_routerid": True}, "isp1", "router_id"),
                                # two eBGP paths that arrived together: no path selected yet, so FRR skips 9a
                                ("bgp_dst_192.168.1.0.json", {}, "isp1", "router_id")):
        d = routing.bgp_paths(F(f), {**opts, "unsupported": []}, 100, NODES)
        out = node_run(f"""const R = require("./viewer-routing.js");
          const d = {json.dumps(d)}; const w = R.waterfall(d);
          console.log(JSON.stringify({{winner: w.res.paths[w.res.winner].name, by: w.res.decidedBy, agree: w.agree}}));""")
        assert out == {"winner": best, "by": rule, "agree": True}, f

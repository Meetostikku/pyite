"""The Route table tab (labctl/pyite/tabs/cloud_routes.py, ADR-0020, area plan V2) on real captures.

Fixtures (labctl/tests/fixtures/tabs/cloud_routes/<step>/) are split from dispatch.py captures made with the
script-<series>.txt files there (split_capture.py): `cloudsync export` on api, `ip -j route show table <n>` on the
VPC routers, `ip -j route show vrf <v>` and `vtysh -c 'show ip route vrf <v> json'` on the hubs. A table file the
capture printed as `[]` (an empty kernel table, which `ip` reports as "FIB table does not exist") is not kept.
"""
import json
import subprocess
from pathlib import Path

import pytest

from pyite import tabs
from pyite.tabs import _cloud, cloud_routes as C

FIX = Path(__file__).parent / "fixtures/tabs/cloud_routes"
HYBRID = FIX / "cloud-hybrid-dc-vpn-two-tunnels"
TRANSIT = FIX / "cloud-transit-hub-route-evaluation"
SEGMENT = FIX / "cloud-transit-hub-segmentation"
EGRESS = FIX / "cloud-transit-hub-centralized-egress"
PEERING = FIX / "cloud-transit-hub-inter-region-peering"


def export(d: Path) -> dict:
    return json.loads((d / "export.json").read_text())


def tgw_rt(m, name):
    return next(r for r in m["tgw_route_tables"] if r["name"] == name)


def atts(m):
    return {a["id"]: a for a in m["tgw_attachments"]}


def cells(ans):
    return [r["cells"] for r in ans["rows"]]


# ---------------------------------------------------------------- parsing

def test_parse_kernel_multipath_and_connected():
    ks = C.parse_kernel((HYBRID / "hub.vrf-tgw-rt.ip.json").read_text())
    bgp = next(k for k in ks if k["dst"] == "192.168.10.0/24")
    assert bgp["proto"] == "bgp" and bgp["words"] == "via 169.254.10.2 dev vpn0t1, via 169.254.10.6 dev vpn0t2"
    assert next(k for k in ks if k["dst"] == "10.255.1.0/31")["proto"] == "connected"
    assert C.parse_kernel((HYBRID / "hub.vrf-tgw-none.ip.json").read_text()) == [
        {"dst": "0.0.0.0/0", "proto": "boot", "words": "blackhole", "metric": 0, "devs": [], "used": True}]
    assert bgp["devs"] == ["vpn0t1", "vpn0t2"]      # the ports the next hops leave by (#1972)


def test_parse_frr_selected_and_leaked_nexthop():
    fr = C.parse_frr((HYBRID / "hub.vrf-tgw-rt.frr.json").read_text())
    bgp = next(r for r in fr if r["dst"] == "192.168.10.0/24")
    assert (bgp["proto"], bgp["used"], bgp["distance"]) == ("bgp", True, 20)
    leaked = C.parse_frr((HYBRID / "hub.vrf-tgw-rtb-6ff6b57.frr.json").read_text())
    assert leaked[0]["words"] == "via 10.255.1.0 dev eth1 (vrf tgw-rt)"   # route leaking into the attachment's VRF


# ---------------------------------------------------------------- transit gateway route tables

def test_hybrid_vpn_propagation_comes_from_the_hubs_bgp():
    m = export(HYBRID)
    ans = C.tgw_answer(tgw_rt(m, "tgw-rt"), atts(m), (HYBRID / "hub.vrf-tgw-rt.frr.json").read_text())
    by = {c["dst"]: c for c in cells(ans)}
    assert set(by) == {"10.20.0.0/16", "192.168.10.0/24"}          # connected/local link routes are not listed
    assert by["10.20.0.0/16"]["origin"] == "propagated" and "(VPC, vpc-" in by["10.20.0.0/16"]["target"]
    vpn = by["192.168.10.0/24"]
    assert vpn["origin"] == "propagated" and "Site-to-Site VPN" in vpn["target"] and "(BGP)" in vpn["node"]
    assert ans["caption"].endswith("VRF tgw-rt (table 201) on hub")


def test_hybrid_destination_marks_the_one_match():
    m = export(HYBRID)
    ans = C.tgw_answer(tgw_rt(m, "tgw-rt"), atts(m), (HYBRID / "hub.vrf-tgw-rt.frr.json").read_text(), "192.168.10.5")
    marked = [r for r in ans["rows"] if r["mark"]]
    assert len(marked) == 1 and marked[0]["cells"]["dst"] == "192.168.10.0/24" and marked[0]["tone"] == "ok"
    assert any("most specific" in n for n in ans["notes"])
    ans = C.tgw_answer(tgw_rt(m, "tgw-rt"), atts(m), (HYBRID / "hub.vrf-tgw-rt.frr.json").read_text(), "8.8.8.8")
    assert not any(r["mark"] for r in ans["rows"]) and "No route in this table matches 8.8.8.8." in ans["notes"]


def test_tgw_not_built():
    m = export(HYBRID)
    ans = C.tgw_answer(tgw_rt(m, "tgw-rt"), atts(m), None)
    assert ans["rows"][0]["cells"]["node"] == "not built" and "not built in the lab yet" in ans["caption"]
    assert any("no BGP routes" in n for n in ans["notes"])


def hub_answer(d, name, addr=""):
    m = export(d)
    rt = tgw_rt(m, name)
    return C.tgw_answer(rt, atts(m), (d / f"{rt['hub']}.vrf-{rt['vrf']}.frr.json").read_text(), addr)


def marked(ans):
    return [r for r in ans["rows"] if r["mark"]]


def test_route_evaluation_solved_tgw_rt():
    ans = hub_answer(TRANSIT, "tgw-rt", "10.3.1.10")
    by = {c["dst"]: c for c in cells(ans)}
    # the four VPCs propagated, the data center's LAN from BGP; the attachment links are not routes
    assert set(by) == {"10.1.0.0/16", "10.2.0.0/16", "10.3.0.0/16", "10.4.0.0/16", "192.168.10.0/24"}
    assert not any(r["tone"] == "warn" for r in ans["rows"])
    assert [r["cells"]["dst"] for r in marked(ans)] == ["10.3.0.0/16"]   # Task 3 removed the more specific routes
    assert "(VPC, vpc-" in marked(ans)[0]["cells"]["target"]


def test_segmentation_blackhole_and_leaked_routes():
    ans = hub_answer(SEGMENT, "rt-spokes", "10.2.1.10")
    hit = marked(ans)
    assert [r["cells"]["dst"] for r in hit] == ["10.0.0.0/8"] and hit[0]["tone"] == "bad"
    assert hit[0]["cells"]["target"] == "blackhole" and hit[0]["cells"]["node"] == "blackhole (kernel route)"
    assert "A blackhole route drops the traffic it matches." in ans["notes"]
    # the VPN's routes reach rt-spokes by propagation: BGP routes imported from tgw-rt's VRF
    vpn = next(c for c in cells(ans) if c["dst"] == "192.168.10.0/24")
    assert "(vrf tgw-rt)" in vpn["node"] and vpn["origin"] == "propagated"
    assert [r["cells"]["dst"] for r in marked(hub_answer(SEGMENT, "rt-spokes", "8.8.8.8"))] == ["0.0.0.0/0"]


def test_inter_region_peering_static_route_on_the_second_hub():
    ans = hub_answer(PEERING, "tgw-west-rt", "10.1.1.10")
    hit = marked(ans)
    assert [r["cells"]["dst"] for r in hit] == ["10.1.0.0/16"]
    assert hit[0]["cells"]["origin"] == "static" and "(peering, tgw-" in hit[0]["cells"]["target"]
    assert ans["caption"].endswith("on hub2")


# ---------------------------------------------------------------- VPC route tables

def vpc(d, name, addr=""):
    m = export(d)
    rt = next(r for r in m["route_tables"] if r["name"] == name)
    return C.vpc_answer(rt, (d / f"{rt['router']}.table-{rt['table']}.json").read_text(), addr)


def test_centralized_egress_nat_and_internet_gateway():
    ans = vpc(EGRESS, "rt-egress-tgw", "8.8.8.8")
    hit = marked(ans)[0]["cells"]
    assert hit["target"].startswith("nat-") and hit["target"].endswith("(NAT gateway)")
    assert hit["node"] == "via 10.4.1.20 dev eth1 (kernel route)"
    hit = marked(vpc(EGRESS, "rt-egress-pub", "8.8.8.8"))[0]["cells"]
    assert hit["target"].endswith("(internet gateway)") and hit["node"] == "via 10.4.255.1 dev eth4 (kernel route)"
    # the longest prefix wins: 10.0.0.0/8 to the transit gateway, not the default route
    assert [r["cells"]["dst"] for r in marked(vpc(EGRESS, "rt-egress-pub", "10.1.1.10"))] == ["10.0.0.0/8"]


def test_route_evaluation_vpc_local_route_and_tgw():
    assert [r["cells"]["dst"] for r in marked(vpc(TRANSIT, "rt-shared", "10.3.1.10"))] == ["10.3.0.0/16"]
    assert [r["cells"]["dst"] for r in marked(vpc(TRANSIT, "rt-prod", "10.3.1.10"))] == ["10.0.0.0/8"]
    assert not any(r["tone"] == "warn" for r in vpc(TRANSIT, "rt-prod")["rows"])


def test_vpc_route_table_against_its_kernel_table():
    m = export(HYBRID)
    rt = next(r for r in m["route_tables"] if r["name"] == "rt-app")
    ans = C.vpc_answer(rt, (HYBRID / "vrouter.table-101.json").read_text(), "192.168.10.5")
    by = {c["dst"]: c for c in cells(ans)}
    assert by["10.20.0.0/16"]["node"] == "the router's main table" and by["10.20.0.0/16"]["origin"] == "local"
    tgw = by["192.168.0.0/16"]
    assert tgw["target"].endswith("(transit gateway)") and tgw["node"] == "via 10.255.1.1 dev eth2 (kernel route)"
    assert [r["cells"]["dst"] for r in ans["rows"] if r["mark"]] == ["192.168.0.0/16"]
    # the local route matches inside the VPC
    ans = C.vpc_answer(rt, (HYBRID / "vrouter.table-101.json").read_text(), "10.20.1.10")
    assert [r["cells"]["dst"] for r in ans["rows"] if r["mark"]] == ["10.20.0.0/16"]


def test_vpc_differences_and_missing_routes():
    m = export(HYBRID)
    rt = next(r for r in m["route_tables"] if r["name"] == "rt-app")
    ans = C.vpc_answer(rt, "[]")                                      # an empty kernel table
    row = next(r for r in ans["rows"] if r["cells"]["dst"] == "192.168.0.0/16")
    assert row["cells"]["node"] == "not built" and row["tone"] == "warn" and "via 10.255.1.1 dev eth2" in row["detail"]
    # a kernel table whose route goes elsewhere than cloudsync builds it: the main table's route, recorded
    other = (HYBRID / "vrouter.table-101.json").read_text().replace("eth2", "eth9")
    row = next(r for r in C.vpc_answer(rt, other)["rows"] if r["cells"]["dst"] == "192.168.0.0/16")
    assert row["cells"]["node"].startswith("differs:") and row["tone"] == "warn"


def test_vpc_without_a_router():
    m = export(HYBRID)
    rt = next(r for r in m["route_tables"] if not r["router"])       # moto's default VPC
    ans = C.vpc_answer(rt, None)
    assert ans["rows"][0]["cells"]["node"] == "not built" and "no router in the lab" in ans["caption"]


def test_choices_grouped_tgw_first_unmapped_last():
    cs = C.choices(export(HYBRID))
    assert cs[0]["group"].startswith("Transit gateway tgw (tgw-")
    assert [c["label"].split()[0] for c in cs if c["group"].startswith("Transit")] == ["tgw-rtb-6ff6b57f0a6c1bb13",
                                                                                     "tgw-rt"]
    assert cs[-1]["group"].endswith(", not in the lab")
    assert any(c["label"].startswith("rt-app (rtb-") and c["group"].startswith("VPC vpc-app (vpc-") for c in cs)


# ---------------------------------------------------------------- query() end to end, core.run replayed

class Lab:
    id = "cloud-hybrid-dc-vpn-two-tunnels"
    nodes = {"api": {"kind": "linux"}, "hub": {"kind": "frr"}, "vrouter": {"kind": "linux"}}
    data = {"views": [{"tabs": ["cloud-routes"]}]}
    clab_name = "cloud-hybrid-dc"


def replay(d: Path, ran: list):
    def run(lab, node, cmd, via=None, timeout=60):
        ran.append((node, cmd))
        if cmd == "cloudsync export":
            return subprocess.CompletedProcess(cmd, 0, (d / "export.json").read_text(), "")
        if cmd.startswith("ip -j route show table "):
            f = d / f"{node}.table-{cmd.split()[-1]}.json"
            if f.exists():
                return subprocess.CompletedProcess(cmd, 0, f.read_text(), "")
            # as recorded: an empty table doesn't exist in the kernel
            return subprocess.CompletedProcess(cmd, 2, "[]\n",
                                               "Error: ipv4: FIB table does not exist.\nDump terminated\n")
        if cmd.startswith("vtysh -c 'show ip route vrf "):
            return subprocess.CompletedProcess(cmd, 0, (d / f"{node}.vrf-{cmd.split()[6]}.frr.json").read_text(), "")
        return subprocess.CompletedProcess(cmd, 127, "", f"not recorded: {cmd}")
    return run


@pytest.fixture
def live(monkeypatch):
    ran = []
    _cloud._cache.clear()
    monkeypatch.setattr(C.core, "run", replay(HYBRID, ran))
    monkeypatch.setattr(tabs.core, "topo_up", lambda lab: True)
    yield ran
    _cloud._cache.clear()


def test_query_tgw_route_table(live):
    lab = Lab()
    form = C.form(lab, {})
    pick = next(c["value"] for c in form[0]["choices"] if c["label"].startswith("tgw-rt "))
    ans = tabs.answer(lab, "cloud-routes", {"table": pick, "dst": "192.168.10.5"})
    assert ans["source"] == ["api: cloudsync export", "hub: vtysh -c 'show ip route vrf tgw-rt json'"]
    assert [r["cells"]["dst"] for r in ans["rows"] if r["mark"]] == ["192.168.10.0/24"]
    assert "evidence" not in ans


def test_query_vpc_route_tables(live):
    lab = Lab()
    m = export(HYBRID)
    main = next(r for r in m["route_tables"] if r["router"] and r["main"])
    ans = tabs.answer(lab, "cloud-routes", {"table": main["id"]})   # table 100: empty, "does not exist"
    assert ans["rows"][0]["cells"]["node"] == "the router's main table"
    assert ans["source"][-1] == "vrouter: ip -j route show table 100"
    app = next(r for r in m["route_tables"] if r["name"] == "rt-app")
    ans = tabs.answer(lab, "cloud-routes", {"table": app["id"]})
    assert any(c["node"] == "via 10.255.1.1 dev eth2 (kernel route)" for c in cells(ans))


def test_query_defaults_and_errors(live):
    lab = Lab()
    ans = tabs.answer(lab, "cloud-routes", {})
    assert ans["caption"].startswith("tgw-rt (tgw-rtb-")          # the table that routes the attachments
    with pytest.raises(tabs.TabError):
        tabs.answer(lab, "cloud-routes", {"table": "rtb-gone"})
    with pytest.raises(tabs.TabError):
        tabs.answer(lab, "cloud-routes", {"table": tgw_rt(export(HYBRID), "tgw-rt")["id"], "dst": "not-an-ip"})


def test_troubleshooting_lab_gets_evidence(live):
    lab = Lab()
    lab.id = "cloud-hybrid-dc-troubleshooting"
    ans = tabs.answer(lab, "cloud-routes", {"table": tgw_rt(export(HYBRID), "tgw-rt")["id"]})
    assert ans["evidence"] is True
    assert C.PROVIDER.troubleshooting and C.PROVIDER.poll == 5 and C.PROVIDER.render == "table"


def test_no_cloudsync(monkeypatch):
    _cloud._cache.clear()
    monkeypatch.setattr(C.core, "run", lambda *a, **k: subprocess.CompletedProcess("", 127, "", "cloudsync: not found"))
    ans = C.query(Lab(), {}, {})
    assert ans["rows"] == [] and "no cloudsync" in ans["notes"][0]
    _cloud._cache.clear()


# ---------------------------------------------------------------- the UI spec's stand-in answers

UI = FIX / "ui.json"   # scripts/ui-tests/tests/viewer-tab-routes.spec.mjs serves these as /tabs and /tab/cloud-routes


def ui_answers() -> dict:
    lab = Lab()
    m = export(HYBRID)
    tgw = tgw_rt(m, "tgw-rt")["id"]
    app = next(r for r in m["route_tables"] if r["name"] == "rt-app")["id"]
    strip = lambda a: {k: v for k, v in a.items() if k != "t"}
    return {"tabs": tabs.listing(lab),
            "tgw": strip(tabs.answer(lab, "cloud-routes", {"table": tgw})),
            "tgw_dst": strip(tabs.answer(lab, "cloud-routes", {"table": tgw, "dst": "192.168.10.5"})),
            "vpc": strip(tabs.answer(lab, "cloud-routes", {"table": app}))}


def test_ui_stand_in_is_the_providers_own_answer(live):
    """The UI spec's JSON is what query() makes of the captures: regenerate with PYITE_REGEN=1."""
    import os
    now = ui_answers()
    if os.environ.get("PYITE_REGEN"):
        UI.write_text(json.dumps(now, indent=1) + "\n")
    assert json.loads(UI.read_text()) == now


def test_query_transit_hub_every_table(monkeypatch):
    """Every route table of inter-region-peering through query(): two hubs, five VPC routers, nothing not built."""
    ran = []
    _cloud._cache.clear()
    monkeypatch.setattr(C.core, "run", replay(PEERING, ran))
    lab = Lab()
    lab.id, lab.clab_name = "cloud-transit-hub-inter-region-peering", "cloud-transit-hub"
    lab.nodes = {n: {"kind": "linux"} for n in ("api", "hub", "hub2", "r-prod", "r-dev", "r-shared", "r-egress",
                                                "r-west")}
    for c in C.form(lab, {})[0]["choices"]:
        ans = C.query(lab, {}, {"table": c["value"]})
        if c["group"].endswith("not in the lab"):
            continue
        assert ans["rows"] and not any(r["cells"]["node"] == "not built" for r in ans["rows"]), c
    assert ("hub2", "vtysh -c 'show ip route vrf tgw-west-rt json'") in ran
    _cloud._cache.clear()


# ---------------------------------------------------------------- #1972: a Direct Connect gateway's routes

DX = FIX / "cloud-hybrid-dc-direct-connect"      # dispatch-logs/20261226-013526-cur-cloud, split_capture.py


def test_direct_connect_route_is_not_the_vpns():
    """cloud-hybrid-dc-direct-connect: the hub's BGP route to the data center goes by eth4 and eth5, its links to
    dx1 and dx2 (the Direct Connect locations), not by the VPN's tunnels: the target is the Direct Connect gateway
    there, not the VPN attachment (#1972). The same route without the hub's ports keeps the old reading."""
    from pyite import core
    lab = core.find_lab("cloud-hybrid-dc-direct-connect")
    ports = {l.a_if if l.a == "hub" else l.b_if: (l.b, lab.nodes[l.b].get("label", "")) if l.a == "hub" else
             (l.a, lab.nodes[l.a].get("label", "")) for l in lab.links if "hub" in (l.a, l.b)}
    assert ports["eth4"] == ("dx1", "Direct Connect location 1") and ports["eth5"][0] == "dx2"
    m = export(DX)
    frr = (DX / "hub.vrf-tgw-rt.frr.json").read_text()
    ans = C.tgw_answer(tgw_rt(m, "tgw-rt"), atts(m), frr, "192.168.10.5", ports=ports)
    row = next(r for r in ans["rows"] if r["cells"]["dst"] == "192.168.10.0/24")
    assert row["cells"]["target"] == ("Direct Connect gateway: dx1 (Direct Connect location 1), "
                                      "dx2 (Direct Connect location 2)")
    assert row["cells"]["origin"] == "propagated" and row["mark"] and "Site-to-Site VPN" not in row["detail"]
    assert row["cells"]["node"] == "via 10.255.101.0 dev eth4, via 10.255.102.0 dev eth5 (BGP)"
    assert "from dx1, dx2" in row["detail"] and "moto has no Direct Connect" in row["detail"]
    # over the VPN's tunnels (vpn-two-tunnels): still the VPN attachment, with the same ports known
    hm = export(HYBRID)
    vpn = C.tgw_answer(tgw_rt(hm, "tgw-rt"), atts(hm), (HYBRID / "hub.vrf-tgw-rt.frr.json").read_text(), ports=ports)
    assert "Site-to-Site VPN" in next(c for c in cells(vpn) if c["dst"] == "192.168.10.0/24")["target"]


def test_query_direct_connect_end_to_end(monkeypatch):
    from pyite import core
    _cloud._cache.clear()
    monkeypatch.setattr(C.core, "run", replay(DX, []))
    monkeypatch.setattr(tabs.core, "topo_up", lambda lab: True)
    lab = core.find_lab("cloud-hybrid-dc-direct-connect")
    pick = next(c["value"] for c in C.form(lab, {})[0]["choices"] if c["label"].startswith("tgw-rt "))
    ans = tabs.answer(lab, "cloud-routes", {"table": pick, "dst": "192.168.10.5"})
    assert [r["cells"]["target"] for r in ans["rows"] if r["mark"]] == [
        "Direct Connect gateway: dx1 (Direct Connect location 1), dx2 (Direct Connect location 2)"]
    _cloud._cache.clear()

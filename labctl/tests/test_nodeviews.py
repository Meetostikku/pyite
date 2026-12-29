"""The node window's view buttons, ordered per lab and node (nodeviews.py, Gitea #2783, layout A)."""
import copy

from pyite import core, nodeviews

FRR = list(core.kinds()["frr"]["views"])
SRL = list(core.kinds()["srl"]["views"])
HOST = list(core.kinds()["host"]["views"])


def _split(o):
    v = o["views"]
    return v[:o["focus"]], v[o["focus"]:o["main"]], v[o["main"]:]


def test_frr_and_srl_have_the_new_protocol_views():
    for v in ("OSPF", "OSPFv3", "LDP", "PIM", "MSDP", "BFD"):
        assert v in FRR, v
    assert "OSPF" in SRL


def test_focus_then_basics_then_more():
    focus, main, more = _split(nodeviews.order(FRR, ["MPLS", "LDP", "BGP"], {"mpls", "ldp", "bgp", "isis"}))
    assert focus == ["MPLS", "LDP", "BGP", "IS-IS"]   # the lab's protocols, then the one this node also runs
    assert main == ["Interfaces", "Routes", "LLDP", "Config"]   # always there, even in an MPLS lab
    assert set(more) == set(FRR) - set(focus) - set(main) and "Kernel" in more
    assert sorted(focus + main + more) == sorted(FRR)   # nothing lost


def test_a_focus_protocol_the_node_does_not_run_moves_to_more():
    focus, _, more = _split(nodeviews.order(FRR, ["MPLS", "LDP", "BGP"], {"bgp"}))   # a CE router
    assert focus == ["BGP"] and {"MPLS", "LDP"} <= set(more)


def test_a_node_with_no_files_keeps_every_focus_view():
    assert _split(nodeviews.order(FRR, ["MPLS", "LDP", "BGP"], None))[0] == ["MPLS", "LDP", "BGP"]


def test_a_lab_without_focus_shows_the_basics_first():
    focus, main, more = _split(nodeviews.order(SRL, [], set()))
    assert focus == [] and main == ["Interfaces", "Routes", "LLDP", "Config"] and "BGP" in more


def test_a_view_the_kind_lacks_is_skipped():
    assert _split(nodeviews.order(SRL, ["MPLS", "LDP", "BGP"], None))[0] == ["BGP"]


def test_hosts_keep_their_own_order_and_no_more():
    o = nodeviews.order(HOST, ["OSPF"], set())
    assert o["views"] == HOST and o["focus"] == 0 and o["main"] == len(HOST)
    o = nodeviews.order(HOST, ["Listeners"], None)
    assert o["views"][0] == "Listeners" and o["focus"] == 1 and o["main"] == len(HOST)


def test_lab_focus_from_override_track_then_id():
    assert nodeviews.lab_focus("x", "mpls", ["BFD"]) == ["BFD"]
    assert nodeviews.lab_focus("ospf-adjacencies-p2p", "ospf", None) == ["OSPF"]
    assert nodeviews.lab_focus("mpls-l3vpn-vrf-pe-ce", "mpls", None) == ["MPLS", "LDP", "BGP"]
    assert nodeviews.lab_focus("switching-inter-vlan-routing-irb", "switching", None) == []
    assert nodeviews.lab_focus("troubleshooting-ospf-bfd", "tshoot", None) == ["OSPF", "BFD"]


def test_real_labs():
    ospf = nodeviews.for_lab(core.find_lab("ospf-adjacencies-p2p"))
    assert all(_split(ospf[r])[0][0] == "OSPF" for r in ("r1", "r2", "r3", "r4"))   # SR Linux and FRR
    mpls = nodeviews.for_lab(core.find_lab("mpls-l3vpn-vrf-pe-ce"))
    assert _split(mpls["pe1"])[0][:3] == ["MPLS", "LDP", "BGP"]
    assert _split(mpls["pe1"])[1] == ["Interfaces", "Routes", "LLDP", "Config"]
    vlan = nodeviews.for_lab(core.find_lab("switching-inter-vlan-routing-router-on-a-stick"))
    assert _split(vlan["sw1"])[0] == [] and "BGP" in _split(vlan["sw1"])[2]


def _validate_with(views):
    lab = copy.copy(core.find_lab("ospf-adjacencies-p2p"))
    lab.data = {**lab.data, "node_views": views}
    return [e for e in core.validate(lab) if e.startswith("node_views")]


def test_validator_checks_node_views():
    assert _validate_with(["OSPF", "BFD"]) == []
    assert _validate_with(["Listeners"]) == []   # a host view is a known name too
    errs = _validate_with(["OSPf"])
    assert len(errs) == 1 and "unknown view 'OSPf'" in errs[0] and "'OSPF'" in errs[0]
    assert _validate_with("OSPF") and _validate_with([]) and _validate_with([{"OSPF": 1}])
    assert any("twice" in e for e in _validate_with(["OSPF", "OSPF"]))
    assert "node_views" in core.LAB_KEYS

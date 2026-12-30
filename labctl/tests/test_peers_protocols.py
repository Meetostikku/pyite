"""peers.py: every protocol that forms a neighbor or session, parsed from recorded router output, and
placed on the link end the router uses (or drawn as a session line between routers that aren't linked).
"""
from conftest import FakeLink, fixture_text
from pyite import peers


def frr(**parts):
    """One FRR node's probe output, as _parts gives it: protocol -> recorded text."""
    return peers._frr("r1", {k: fixture_text("peers", f) for k, f in parts.items()})


def test_frr_isis_adjacency_carries_its_level_and_skips_empty_circuits():
    ends = frr(ISIS="frr_isis_neighbor.json")
    assert [(e["if"], e["peer"], e["state"], e["level"]) for e in ends] == \
        [("eth1", "r2", "L2 Up", "up"), ("eth2", "r6", "L2 Up", "up")]


def test_frr_ospf6_neighbor_on_its_interface():
    ends = frr(OSPF6="frr_ospf6_neighbor.json")
    assert {(e["if"], e["peer"], e["state"]) for e in ends} == {("eth2", "10.255.0.3", "Full"), ("eth1", "10.255.0.1", "Full")}
    assert all(e["proto"] == "ospf6" and e["role"] == "" for e in ends)   # point-to-point: no DR/BDR


def test_frr_ldp_sessions_are_named_by_lsr_id():
    ends = frr(LDP="frr_ldp_neighbor.json")
    assert [(e["addr"], e["state"], e["level"]) for e in ends] == \
        [("10.255.0.2", "Operational", "up"), ("10.255.0.4", "Operational", "up"), ("10.255.0.6", "Operational", "up")]
    assert not any(e.get("if") for e in ends)   # placed later, from the address map


def test_frr_bfd_single_hop_session_sits_on_its_interface():
    ends = frr(BFD="frr_bfd_peers.json")
    assert [(e["if"], e["state"], e["level"], e["role"]) for e in ends] == [("eth1", "Up", "up", ""), ("eth2", "Up", "up", "")]


def test_frr_msdp_peer():
    ends = frr(MSDP="frr_msdp_peer.json")
    assert [(e["proto"], e["addr"], e["state"], e["level"]) for e in ends] == [("msdp", "10.255.0.3", "Established", "up")]


def test_frr_unnumbered_bgp_peer_is_placed_by_its_interface():
    ends = frr(BGP="frr_bgp_summary_unnumbered.json")
    assert {(e["if"], e["peer"], e["role"]) for e in ends} == {("eth1", "spine1", "eBGP"), ("eth2", "spine2", "eBGP")}


def test_frr_daemon_not_running_or_unconfigured_gives_no_ends():
    assert peers._frr("r1", {"BFD": "bfdd is not running", "OSPF6": "% OSPFv3 instance not found", "LDP": ""}) == []


def test_srl_batch_reads_isis_adjacencies_and_bfd_peers():
    ends = peers._parse_srl("r1", fixture_text("peers", "srl_batch_isis_bfd.txt"))
    isis = [(e["if"], e["peer"], e["state"], e["level"]) for e in ends if e["proto"] == "isis"]
    assert isis == [("e1-1", "r2", "L2 Up", "up"), ("e1-2", "r3", "L2 Up", "up")]
    bfd = [e for e in ends if e["proto"] == "bfd"]
    assert [(e["local"], e["addr"], e["state"], e["level"], e["role"]) for e in bfd] == \
        [("10.0.2.0", "10.0.2.1", "Up", "up", "ISIS-0")]
    assert not [e for e in ends if e["proto"] in ("ospf", "bgp")]   # neither runs on this router


def test_srl_batch_still_reads_ospf_neighbors():
    ends = peers._parse_srl("r1", fixture_text("peers", "srl_ospf_neighbors.txt"))
    assert {e["peer"] for e in ends if e["proto"] == "ospf"} == {"10.255.0.2", "10.255.0.3", "10.255.0.4"}


def test_srl_queries_only_what_the_lab_configures():
    assert "isis" not in peers._srl_cmds({}) and "bfd" not in peers._srl_cmds({})
    cmds = peers._srl_cmds({"isis": True, "bfd": True}).splitlines()
    assert len(cmds) == 4 and cmds[2].endswith("adjacency-level *") and cmds[3].startswith("info from state bfd")


def test_lacp_bundled_members():
    ends = peers._lacp("sw2", fixture_text("peers", "linux_bond_slaves_bundled.json"))
    assert sorted((e["if"], e["state"], e["level"]) for e in ends) == [("eth1", "Bundled", "up"), ("eth2", "Bundled", "up")]


def test_lacp_member_with_no_partner_is_down():
    ends = peers._lacp("sw2", fixture_text("peers", "linux_bond_slaves_no_partner.json"))
    assert sorted((e["if"], e["state"], e["level"]) for e in ends) == [("eth1", "No partner", "down"), ("eth2", "No partner", "down")]


# ---------------------------------------------------------------- placement
RLFA_LINKS = [FakeLink("r1", "eth1", "r2", "eth1"), FakeLink("r1", "eth2", "r6", "eth2"), FakeLink("r2", "eth2", "r3", "eth1"),
              FakeLink("r3", "eth2", "r4", "eth1")]
RLFA_ADDRS = {"10.255.0.1": ("r1", "lo"), "10.255.0.2": ("r2", "lo"), "10.255.0.4": ("r4", "lo"), "10.255.0.6": ("r6", "lo"),
              "10.0.1.0": ("r1", "eth1"), "10.0.1.1": ("r2", "eth1")}


def placed(ends, addrs, links):
    for e in ends:
        e["level"] = e.get("level") or peers.level(e["state"])
    return peers._place(ends, addrs, links)


def test_ldp_to_a_linked_router_sits_on_that_link_and_targeted_ldp_is_a_session_line():
    ends = frr(LDP="frr_ldp_neighbor.json")
    sessions = placed(ends, RLFA_ADDRS, RLFA_LINKS)
    assert {(e["peer_node"], e.get("if")) for e in ends} == {("r2", "eth1"), ("r6", "eth2"), ("r4", None)}
    assert [(s["a"], s["b"], s["proto"]) for s in sessions] == [("r1", "r4", "ldp")]


def test_ldp_over_parallel_links_marks_every_link():
    ends = [{"node": "r1", "proto": "ldp", "addr": "10.255.0.2", "peer": "10.255.0.2", "state": "Operational"}]
    links = [FakeLink("r1", "eth1", "r2", "eth1"), FakeLink("r1", "eth3", "r2", "eth3")]
    assert placed(ends, RLFA_ADDRS, links) == []
    assert sorted(e["if"] for e in ends) == ["eth1", "eth3"]


def test_msdp_between_loopbacks_of_unlinked_routers_is_a_session_line():
    ends = frr(MSDP="frr_msdp_peer.json")
    sessions = placed(ends, {"10.255.0.3": ("r3", "lo")}, RLFA_LINKS)
    assert [(s["a"], s["b"], s["proto"], s["level"]) for s in sessions] == [("r1", "r3", "msdp", "up")]


def test_bgp_to_the_link_address_sits_on_the_link_but_to_a_loopback_is_a_session_line():
    ends = [{"node": "r1", "proto": "bgp", "addr": "10.0.1.1", "peer": "10.0.1.1", "state": "Established"},
            {"node": "r1", "proto": "bgp", "addr": "10.255.0.2", "peer": "10.255.0.2", "state": "Established"}]
    sessions = placed(ends, RLFA_ADDRS, RLFA_LINKS)
    assert ends[0]["if"] == "eth1" and not ends[1].get("if")
    assert [(s["a"], s["b"]) for s in sessions] == [("r1", "r2")]


def test_srl_bfd_finds_its_interface_from_its_own_address():
    ends = [e for e in peers._parse_srl("r1", fixture_text("peers", "srl_batch_isis_bfd.txt")) if e["proto"] == "bfd"]
    addrs = {"10.0.2.0": ("r1", "e1-2"), "10.0.2.1": ("r3", "e1-1")}
    assert placed(ends, addrs, [FakeLink("r1", "e1-2", "r3", "e1-1")]) == []
    assert ends[0]["if"] == "e1-2"


def test_srl_lag_members_bundled():
    ends = peers._parse_srl("sw1", fixture_text("peers", "srl_batch_lacp.txt"))
    assert [(e["if"], e["peer"], e["state"], e["level"]) for e in ends] == \
        [("e1-1", "lag1", "Bundled", "up"), ("e1-2", "lag1", "Bundled", "up")]


def test_srl_lag_member_whose_partner_left_the_bond():
    ends = peers._parse_srl("sw1", fixture_text("peers", "srl_batch_lacp_one_partner_gone.txt"))
    assert [(e["if"], e["state"], e["level"]) for e in ends] == [("e1-1", "No partner", "down"), ("e1-2", "Bundled", "up")]


def test_frr_ospf_point_to_point_has_no_role():
    # #342: FRR's "Full/-" on a point-to-point link read as role "-", so the chip said "OSPF · - · Full"
    text = '{"neighbors":{"10.255.0.2":[{"nbrState":"Full/-","ifaceName":"eth2:10.0.1.0","ifaceAddress":"10.0.1.1"}],' \
           '"10.255.0.3":[{"nbrState":"Full/Backup","ifaceName":"eth1:10.0.10.1","ifaceAddress":"10.0.10.3"}]}}'
    ends = peers._frr("r1", {"OSPF": text})
    assert [(e["if"], e["state"], e["role"]) for e in ends] == [("eth2", "Full", ""), ("eth1", "Full", "BDR")]


def _membership(node, proto, ifaces, groups):
    return peers._membership(node, proto, fixture_text("peers", ifaces), fixture_text("peers", groups))


def test_igmp_querier_and_non_querier_on_the_shared_lan():
    """r1 and r2 share 192.168.2.0/24: the lower address (r1) is the querier, r2 listens. Interfaces that run PIM
    only (mtraceOnly) and the loopback get no chip."""
    r1 = _membership("r1", "igmp", "frr_ip_igmp_interface_r1.json", "frr_ip_igmp_groups_r1.json")
    assert [(e["if"], e["state"], e["level"], e["peer"]) for e in r1] == [("eth2", "Querier · 2 groups", "up", "192.168.2.1")]
    r2 = _membership("r2", "igmp", "frr_ip_igmp_interface_r2.json", "frr_ip_igmp_groups_r2.json")
    assert [(e["if"], e["state"].split(" · ")[0], e["level"], e["peer"]) for e in r2] == [("eth1", "Non-querier", "steady", "192.168.2.1")]


def test_mld_counts_only_groups_wider_than_link_local():
    """MLD nests interfaces under the VRF; the router's own ff02:: groups (solicited-node, all-routers) aren't counted."""
    ends = _membership("r1", "mld", "frr_ipv6_mld_interface_r1.json", "frr_ipv6_mld_groups_r1.json")
    assert [(e["proto"], e["if"], e["state"], e["level"]) for e in ends] == [("mld", "eth2", "Querier · 2 groups", "up")]
    assert peers._mcast_scope("ff02::16") == 2 and peers._mcast_scope("ff0e::1") == 14 and peers._mcast_scope("239.1.1.1") == -1


def test_lldpcli_neighbors_name_the_far_device_and_its_port_in_lab_names():
    ends = peers._lldp("sw2", fixture_text("peers", "lldpcli_neighbors.json"))
    assert [(e["if"], e["peer"], e["state"], e["level"]) for e in ends] == [("eth2", "sw1", "sw1 e1-1", "up"), ("eth1", "sw1", "sw1 e1-2", "up")]


def test_lldpcli_one_interface_is_an_object_and_a_mac_port_id_falls_back_to_its_description():
    text = ('{"lldp": {"interface": {"eth1": {"chassis": {"pc1": {}}, '
            '"port": {"id": {"type": "mac", "value": "aa:c1:ab:00:00:01"}, "descr": "eth0"}}}}}')
    assert [(e["if"], e["state"]) for e in peers._lldp("sw2", text)] == [("eth1", "pc1 eth0")]
    assert peers._lldp("sw2", "unable to connect to socket") == []


def test_srl_lldp_neighbors_on_their_ports():
    ends = peers._parse_srl("sw1", fixture_text("peers", "srl_lldp.txt"))
    assert [(e["proto"], e["if"], e["peer"], e["state"]) for e in ends] == \
        [("lldp", "e1-1", "sw2", "sw2 eth2"), ("lldp", "e1-2", "sw2", "sw2 eth1")]


def test_rpki_rtr_session_to_the_cache_with_its_vrp_count():
    ends = peers._rpki("edge", fixture_text("peers", "frr_rpki_cache_connection.json"), '{"ipv4PrefixCount":2,"ipv6PrefixCount":1}')
    assert [(e["proto"], e["addr"], e["state"], e["level"]) for e in ends] == [("rpki", "192.168.9.10", "up · 3 VRPs", "up")]
    down = '{"connections":[{"host":"192.168.9.10","state":"disconnected"}]}'
    assert [(e["state"], e["level"]) for e in peers._rpki("edge", down, "")] == [("down", "down")]
    assert peers._rpki("edge", "% RPKI is not configured", "") == []


def test_bmp_session_from_show_bmp_text():
    ends = peers._bmp("edge", fixture_text("peers", "frr_show_bmp.txt"))
    assert [(e["proto"], e["addr"], e["state"], e["level"]) for e in ends] == [("bmp", "192.168.9.10", "up · 18 sent", "up")]
    waiting = "  Targets \"mon\":\n    Outbound connections:\n remote  state  timer  local\n ----\n 192.168.9.10:11019   RetryWait   Connection refused   00:00:04   (unspec)\n"
    assert [(e["state"], e["level"]) for e in peers._bmp("edge", waiting)] == [("RetryWait", "down")]


def test_rpki_and_bmp_sessions_are_placed_like_bgp():
    assert {"rpki", "bmp"} <= peers.SESSION_PROTOS

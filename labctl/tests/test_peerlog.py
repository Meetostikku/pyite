"""peerlog.py: neighbor state changes from FRR's `terminal monitor`, as recorded on routing-vrrp's r3 (FRR 10.4.5,
the Yoga, 2026-12-30) while r1 shut and reopened its link to r3. Peering v2 (ROADMAP §3)."""
import collections

from conftest import fixture_text
from pyite import peerlog


def parsed(name, node="r3"):
    return [e for e in (peerlog.parse(ln, node) for ln in fixture_text("peerlog", name).splitlines()) if e]


def test_the_nsm_debug_gives_every_state_the_poll_misses_in_order():
    got = [(e["from"], e["to"], e["why"]) for e in parsed("frr-ospf-nsm-debug.txt")]
    assert got == [("Full", "Down", "KillNbr"), ("Down", "Init", "HelloReceived"), ("Init", "ExStart", "2-WayReceived"),
                   ("ExStart", "Exchange", "NegotiationDone"), ("Exchange", "Full", "ExchangeDone")]


def test_a_transition_names_the_interface_and_the_neighbor_as_the_poll_does():
    e = parsed("frr-ospf-nsm-debug.txt")[0]
    assert {k: e[k] for k in ("node", "proto", "if", "peer")} == {"node": "r3", "proto": "ospf", "if": "eth1", "peer": "10.255.0.1"}
    assert e["addr"] == ""   # the NSM line's address is r3's own, not the neighbor's


def test_exstart_to_full_took_milliseconds_which_a_poll_every_few_seconds_never_sees():
    ts = {e["to"]: e["t"] for e in parsed("frr-ospf-nsm-debug.txt")}
    assert 0 < ts["Full"] - ts["ExStart"] < 0.01


def test_log_adjacency_changes_detail_lines_carry_the_neighbor_address():
    adj = [e for e in parsed("frr-ospf-adjchg-detail.txt") if e["addr"]]
    assert [(e["from"], e["to"], e["addr"]) for e in adj] == [("Full", "Down", "10.0.1.0"), ("Down", "Init", "10.0.1.0")]


def test_the_same_change_logged_by_the_debug_and_by_adjchg_is_kept_once():
    out = collections.deque()
    kept = [peerlog.add(out, e) for e in parsed("frr-ospf-adjchg-detail.txt")]
    assert [(e["from"], e["to"]) for e in out] == [("Full", "Down"), ("Down", "Init")]
    assert kept.count(False) == 2


def test_other_log_lines_are_not_transitions():
    for ln in ["2026-12-31 03:08:09.692 [DEBG] ospfd: [XZKBC-MPA7B] ISM[eth1:10.0.1.1]: State change Point-To-Point -> Down",
               "2026-12-31 03:08:22.763 [INFO] ospfd: [S5PCG-77H23] Packet[DD]: Neighbor 10.255.0.1 Negotiation done (Master).",
               "r3# terminal monitor", ""]:
        assert peerlog.parse(ln, "r3") is None


def test_a_router_clock_off_utc_is_read_in_its_own_zone():
    ln = "2026-12-31 03:08:09.691 [DEBG] ospfd: [J91RT-VKRP4] NSM[eth1:10.0.1.1:10.255.0.1:default]: State change Full -> Deleted (KillNbr)"
    assert peerlog.parse(ln, "r3", "+0100")["t"] == peerlog.parse(ln, "r3", "+0000")["t"] - 3600


def test_the_tail_writes_nothing_to_the_config_and_is_found_by_its_tag():
    argv = peerlog.Tail._argv(None)
    assert argv[:2] == ["sh", "-c"] and argv[-1] == peerlog.TAG
    assert "debug ospf nsm status" in argv[2] and "terminal monitor" in argv[2]
    assert "configure" not in argv[2] and "conf t" not in argv[2]


def test_a_lab_that_is_not_up_has_no_transitions_and_no_tails(monkeypatch):
    class Lab:
        id = "x"
        nodes = {"r1": {"kind": "frr"}}
    monkeypatch.setattr(peerlog.core, "topo_up", lambda lab: False)
    assert peerlog.recent(Lab()) == []
    assert "x" not in peerlog._LABS


def test_bgp_lines_are_left_to_the_poll():
    """BGP stays polled (the user, Dec 31): a learner's own `debug bgp neighbor-events` lines play no steps."""
    assert [e for e in parsed("frr-bgp-isis-debug.txt", "pe1") if e["proto"] == "bgp"] == []
    assert "bgp" not in peerlog.DEBUGS


def test_isis_adjacency_changes_name_the_level_as_the_poll_does():
    got = [(e["if"], e["peer"], e["from"], e["to"]) for e in parsed("frr-bgp-isis-debug.txt", "pe1") if e["proto"] == "isis"]
    assert got == [("eth1", "rr1", "L2 Up", "L2 Down"), ("eth1", "rr1", "L2 Unknown", "L2 Initializing"),
                   ("eth1", "rr1", "L2 Initializing", "L2 Up")]


def test_the_tail_turns_on_each_protocols_debug():
    argv = peerlog.Tail._argv(None)[2]
    assert all(cmd in argv for cmd, _ in peerlog.DEBUGS.values())

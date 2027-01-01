"""acltrace.py: the nftables decisions in one probe's trace, from compliance-controls-boundary as recorded on the
Yoga (solved, 2026-12-30): fw1's forward chain is deny by default; ext1 -> srv1 192.168.2.10 TCP 80 is allowed
("Internet to the intranet page"), TCP 22 is not, a ping is."""
import pytest
from conftest import fixture_text
from pyite import acltrace

DST = "192.168.2.10"


def hits(k):
    return acltrace.hits(fixture_text("acltrace", f"fw1-{k}.txt"), DST)


def test_an_allowed_flow_shows_the_rule_that_let_it_in_and_the_one_that_let_the_reply_back():
    assert [(h["dir"], h["chain"], h["comment"] or h["rule"], h["verdict"]) for h in hits("t80")] == [
        ("request", "forward", "Internet to the intranet page", "accept"),
        ("reply", "forward", "ct state established,related accept", "accept")]


def test_a_flow_no_rule_allows_is_dropped_by_the_chain_policy_and_pyite_own_table_is_left_out():
    assert hits("t22") == [{"dir": "request", "table": "boundary", "chain": "forward", "rule": "policy", "comment": "", "verdict": "drop"}]


def test_a_ping_is_let_through_by_its_own_rule():
    assert [(h["dir"], h["rule"]) for h in hits("ic")] == [("request", "icmp type echo-request accept"),
                                                            ("reply", "ct state established,related accept")]


@pytest.mark.parametrize("proto, port, why", [("gre", "", "icmp, tcp or udp"), ("tcp", "", "needs a port"), ("udp", "70000", "needs a port")])
def test_only_a_known_protocol_and_a_real_port_reach_a_command(monkeypatch, proto, port, why):
    from pyite import core
    monkeypatch.setattr(core, "is_troubleshooting", lambda lab: False)
    with pytest.raises(acltrace.AclError, match=why):
        acltrace.probe(object(), "ext1", "srv1", proto, port)


def test_the_probe_is_off_in_a_troubleshooting_lab(monkeypatch):
    from pyite import core
    monkeypatch.setattr(core, "is_troubleshooting", lambda lab: True)
    with pytest.raises(acltrace.AclError, match="troubleshooting"):
        acltrace.probe(object(), "ext1", "srv1")

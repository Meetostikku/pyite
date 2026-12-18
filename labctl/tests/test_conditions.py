"""The viewer's network conditions panel (conditions.py): netem lines in and out, and the lab check."""
import types

import pytest

from pyite import conditions as cd


def test_parse_tc_output_and_command_lines():
    show = "qdisc netem 8001: root refcnt 2 limit 200 delay 20ms  10ms loss 2% rate 10Mbit"
    assert cd.parse(show) == {"delay_ms": 20.0, "jitter_ms": 10.0, "loss_pct": 2.0, "rate_mbit": 10.0, "limit": 200}
    line = "tc qdisc replace dev eth2 root netem delay 20ms rate 10mbit limit 200"
    assert cd.parse(line) == {"delay_ms": 20.0, "jitter_ms": 0.0, "loss_pct": 0.0, "rate_mbit": 10.0, "limit": 200}
    assert cd.parse("qdisc noqueue 0: root")["delay_ms"] == 0.0
    assert cd.parse("netem delay 500us loss random 0.5% rate 512Kbit")["delay_ms"] == 0.5


def test_command_is_built_from_checked_numbers():
    assert cd.command("eth2", {"delay_ms": 40, "jitter_ms": 10, "loss_pct": 1.5, "rate_mbit": 10}, 200) == \
        "tc qdisc replace dev eth2 root netem delay 40ms 10ms loss 1.5% rate 10mbit reorder 0% corrupt 0% duplicate 0% limit 200"
    assert cd.command("eth1", {"delay_ms": 0}, None) == "tc qdisc replace dev eth1 root netem delay 0ms rate 0mbit reorder 0% corrupt 0% duplicate 0% limit 1000"
    for bad in ({"loss_pct": 80}, {"delay_ms": -1}, {"jitter_ms": "5; reboot"}):
        with pytest.raises(ValueError):
            cd.command("eth2", bad, 200)
    with pytest.raises(ValueError):
        cd.command("eth2; reboot", {"delay_ms": 1}, 200)


def test_command_clears_what_netem_replace_would_keep():
    """#550: tc qdisc replace keeps reorder, corrupt and rate it isn't sent, so each is sent as 0."""
    c = cd.command("eth2", {"delay_ms": 20}, None)
    assert "rate 0mbit" in c and "reorder 0%" in c and "corrupt 0%" in c and "duplicate 0%" in c


def test_validate_the_declaration():
    nodes = {"r1": {"kind": "frr", "exec": ["tc qdisc replace dev eth2 root netem delay 20ms rate 10mbit limit 200"]},
             "client": {"kind": "host"}}
    lab = types.SimpleNamespace(nodes=nodes, data={"views": [{"conditions": {"links": ["r1:eth2"], "run": {"node": "client", "cmd": "iperf3 -c x"}}}]})
    assert cd.validate(lab) == []
    lab.data = {"views": [{"conditions": {"links": ["r1:eth3", "r9:eth1"], "run": {"node": "nobody"}}}]}
    errs = cd.validate(lab)
    assert len(errs) == 3 and "no 'tc qdisc" in errs[0] and "r9:eth1" in errs[1] and "run needs" in errs[2]
    lab.data = {}
    assert cd.validate(lab) == [] and cd.spec(lab) is None


# ---------------------------------------------------------------- Impair this link (#810)
class FakeTc:
    """The root qdisc of each node:interface, changed by the tc commands it is sent."""
    def __init__(self, qdiscs):
        self.q, self.sent = dict(qdiscs), []

    def __call__(self, lab, node, cmd):
        self.sent.append(f"{node}# {cmd}")
        ifc = cmd.split(" dev ")[1].split()[0]
        key = f"{node}:{ifc}"
        if " show " in cmd:
            return types.SimpleNamespace(returncode=0, stdout=self.q.get(key, "qdisc noqueue 0: root refcnt 2"), stderr="")
        if " del " in cmd:
            self.q[key] = "qdisc noqueue 0: root refcnt 2"
        else:
            self.q[key] = "qdisc netem 1: root refcnt 2 " + cmd.split(" netem ", 1)[1]
        return types.SimpleNamespace(returncode=0, stdout="", stderr="")


def impair_lab(monkeypatch, lab_id="tcp-x", qdiscs=None):
    from pyite import core
    link = types.SimpleNamespace(id="r1:eth2--r2:eth1", a="r1", a_if="eth2", b="r2", b_if="eth1")
    nodes = {"r1": {"kind": "frr", "exec": ["tc qdisc replace dev eth2 root netem delay 20ms rate 10mbit limit 200"]},
             "r2": {"kind": "frr"}}
    lab = types.SimpleNamespace(id=lab_id, nodes=nodes, links=[link], data={})
    monkeypatch.setattr(core, "find_link", lambda l, ref: link)
    tc = FakeTc(qdiscs or {"r1:eth2": "qdisc netem 8001: root refcnt 2 limit 200 delay 20ms rate 10Mbit"})
    monkeypatch.setattr(cd, "_tc", tc)
    return lab, tc


def test_impair_both_ends_and_one_end(monkeypatch):
    lab, tc = impair_lab(monkeypatch)
    r = cd.link_apply(lab, "r1:eth2", {"delay_ms": 50, "loss_pct": 2, "corrupt_pct": 1})
    assert r["commands"] == [
        "r1# tc qdisc replace dev eth2 root netem delay 50ms loss 2% rate 0mbit reorder 0% corrupt 1% duplicate 0% limit 200",
        "r2# tc qdisc replace dev eth1 root netem delay 50ms loss 2% rate 0mbit reorder 0% corrupt 1% duplicate 0% limit 1000"]
    assert [e["corrupt_pct"] for e in r["ends"]] == [1.0, 1.0]
    r = cd.link_apply(lab, "r1:eth2", {"delay_ms": 5}, "r2:eth1")   # one direction: r2's egress only
    assert len(r["commands"]) == 1 and r["commands"][0].startswith("r2# ")
    with pytest.raises(Exception, match="which end"):
        cd.link_apply(lab, "r1:eth2", {"delay_ms": 5}, "r9:eth9")


def test_impair_reset_restores_the_labs_own_line_or_none(monkeypatch):
    lab, tc = impair_lab(monkeypatch)
    cd.link_apply(lab, "r1:eth2", {"delay_ms": 50, "corrupt_pct": 1})
    r = cd.link_reset(lab, "r1:eth2")
    # delete, then add: replace would keep the corruption the lab's line doesn't name
    assert r["commands"] == ["r1# tc qdisc del dev eth2 root", "r1# tc qdisc add dev eth2 root netem delay 20ms rate 10mbit limit 200",
                             "r2# tc qdisc del dev eth1 root"]
    assert r["ends"][0]["own"] == "tc qdisc add dev eth2 root netem delay 20ms rate 10mbit limit 200"
    assert r["ends"][1]["qdisc"] == "noqueue" and r["ends"][1]["own"] is None


def test_impair_leaves_a_qos_queue_and_troubleshooting_labs_alone(monkeypatch):
    from pyite import core
    lab, tc = impair_lab(monkeypatch, qdiscs={"r2:eth1": "qdisc tbf 8002: root refcnt 2 rate 5Mbit burst 32Kb lat 50ms"})
    with pytest.raises(core.LabError, match="own tbf queue"):
        cd.link_apply(lab, "r1:eth2", {"delay_ms": 5}, "r2:eth1")
    assert cd.link_reset(lab, "r1:eth2")["commands"] == []    # nothing of ours there: tbf stays
    lab, tc = impair_lab(monkeypatch, lab_id="ospf-troubleshooting")
    for fn in (lambda: cd.link_apply(lab, "r1:eth2", {"delay_ms": 5}), lambda: cd.link_reset(lab, "r1:eth2")):
        with pytest.raises(core.LabError, match="troubleshooting"):
            fn()
    assert tc.sent == []

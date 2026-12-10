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

"""Live cards played in lab tests (livecheck.py, Gitea #1492): a card's state, its tests, its stage."""
import types

from pyite import core, livecheck

README = '''# Lab

```show
title: At the start
text: "Watch the Hellos."
live: {link: "r1:eth1", filter: OSPF, match: Hello}
simulate: [{from: r1, to: r2}]
```

**Task 1.** Mark the voice LAN.

```show
title: After one task
text: "Run Phone pings server and Upload from pc, marked EF (10 s) to watch it."
live: {link: "r1:eth2", filter: "DSCP EF"}
simulate: [{from: r1, to: r2}]
```

```show
title: Before task 3
text: "The backup's own marks, before Task 3."
live: {link: "r1:eth2", filter: icmp}
simulate: [{from: r1, to: r2}]
```

**Task 2.** Give EF a band.

```show
title: Said outright
text: "After Task 1 the capture shows it."
live: {link: "r1:eth2", filter: icmp, after: 0, test: false}
simulate: [{from: r1, to: r2}]
```

```show
title: No live
simulate: [{from: r1, to: r2}]
```
'''

TESTS = [{"name": "Phone pings server", "node": "phone", "cmd": "ping"},
         {"name": "Upload from pc (10 s)", "node": "pc", "cmd": "iperf3"},
         {"name": "Upload from pc, marked EF (10 s)", "node": "pc", "cmd": "iperf3 --dscp EF"}]


def _lab(tmp_path):
    (tmp_path / "README.md").write_text(README)
    return types.SimpleNamespace(path=tmp_path, data={"tests": TESTS}, id="L")


def test_cards_state_and_tests(tmp_path):
    cs = livecheck.cards(_lab(tmp_path))
    assert [c.title for c in cs] == ["At the start", "After one task", "Before task 3", "Said outright"]
    assert [c.state for c in cs] == [0, 1, 2, 0]
    assert cs[0].bpf == "proto 89" and cs[0].match == "Hello"     # a preset resolves to its BPF
    # the longer name wins: "Upload from pc, marked EF (10 s)" does not also start the plain upload
    assert [t["name"] for t in cs[1].tests] == ["Upload from pc, marked EF (10 s)", "Phone pings server"]
    assert not cs[2].tests
    assert cs[3].skip and not cs[0].skip


def test_state_rules():
    assert livecheck.state({"text": "after task 2 and after Task 3"}, 0) == 3
    assert livecheck.state({"text": "before Task 1"}, 4) == 0
    assert livecheck.state({"text": "Task 2 changes the queue"}, 1) == 1    # a bare mention: its place
    assert livecheck.state({"live": {"after": 2}, "text": "after Task 5"}, 0) == 2
    assert livecheck.state({"text": "Watch for real in Task 2, or step through it"}, 1) == 2
    assert livecheck.state({"text": "the EAPOL when you run Task 3"}, 1) == 3


def test_stages(monkeypatch, tmp_path):
    lab = _lab(tmp_path)
    cs = livecheck.cards(lab)
    monkeypatch.setattr(core, "solution_tasks", lambda l: {1: [], 3: []})
    st = livecheck.stages(lab, cs)
    assert [(t, [c.title for c in g]) for t, g in st] == [
        (0, ["At the start"]), (1, ["After one task", "Before task 3"]), (3, [])]
    monkeypatch.setattr(core, "solution_tasks", lambda l: {})       # one whole solution
    st = livecheck.stages(lab, cs)
    assert [(t, [c.title for c in g]) for t, g in st] == [
        (0, ["At the start"]), (None, ["After one task", "Before task 3"])]

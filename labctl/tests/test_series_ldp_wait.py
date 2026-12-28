"""Starting a series at a later lab applies earlier labs' solutions only once LDP is up (Q78): applied
earlier, bgpd and ldpd race for zebra's label blocks and the VPN label differs between starts."""
import json
import subprocess

import pytest

from pyite import core

UP = json.dumps({"neighbors": [{"neighborId": "10.255.0.2", "state": "OPERATIONAL"}]})
HALF = json.dumps({"neighbors": [{"neighborId": "10.255.0.1", "state": "OPERATIONAL"},
                                 {"neighborId": "10.255.0.3", "state": "INITIALIZED"}]})
NONE = json.dumps({"neighbors": []})


def test_ldp_nodes_come_from_startup_configs():
    lab = core.find_lab("mpls-l3vpn-as-override-dataplane")
    assert set(core.ldp_nodes(lab)) == {"pe1", "p1", "pe2"}     # the CEs run no LDP


def test_a_lab_without_ldp_has_none():
    assert core.ldp_nodes(core.find_lab("ospf-adjacencies-hellos")) == {}


def test_states_are_read_from_the_json():
    assert sorted(core._ldp_states(HALF)) == ["INITIALIZED", "OPERATIONAL"]
    assert core._ldp_states(NONE) == []
    assert core._ldp_states("% Unknown command") == []
    assert core._ldp_states("") == []


class Routers:
    """Stands in for core.run: each node answers from its list of replies, the last one repeating."""

    def __init__(self, replies):
        self.replies, self.calls = {n: list(r) for n, r in replies.items()}, []

    def __call__(self, lab, node, cmd, via=None, timeout=60):
        self.calls.append(node)
        r = self.replies[node]
        return subprocess.CompletedProcess([], 0, r.pop(0) if len(r) > 1 else r[0], "")


@pytest.fixture
def clock(monkeypatch):
    """A fake clock for this test's thread only. core.time is the time module itself, so another thread
    (one an earlier test left running) calling time.sleep must really sleep, not move this clock (#710)."""
    import threading
    t, me = [0.0], threading.get_ident()
    real_time, real_sleep = core.time.time, core.time.sleep
    monkeypatch.setattr(core.time, "time", lambda: t[0] if threading.get_ident() == me else real_time())

    def sleep(s):
        if threading.get_ident() == me:
            t[0] += s
        else:
            real_sleep(s)
    monkeypatch.setattr(core.time, "sleep", sleep)
    return t


def _ldp_lab(monkeypatch, nodes):
    lab = core.find_lab("mpls-l3vpn-as-override-dataplane")
    monkeypatch.setattr(core, "ldp_nodes", lambda l: {n: core.kinds()["frr"]["ldp"] for n in nodes})
    return lab


def test_waits_until_every_session_is_up_twice_in_a_row(monkeypatch, clock):
    lab = _ldp_lab(monkeypatch, ["pe1", "p1"])
    routers = Routers({"pe1": [NONE, NONE, UP], "p1": [HALF, UP]})
    monkeypatch.setattr(core, "run", routers)
    assert core.wait_ldp(lab, timeout=90, every=3) is True
    assert 3 <= clock[0] < 90


def test_gives_up_after_the_timeout(monkeypatch, clock):
    lab = _ldp_lab(monkeypatch, ["pe1"])
    monkeypatch.setattr(core, "run", Routers({"pe1": [HALF]}))
    assert core.wait_ldp(lab, timeout=30, every=3) is False
    assert 30 <= clock[0] <= 33


def test_no_ldp_returns_at_once(monkeypatch, clock):
    lab = core.find_lab("ospf-adjacencies-hellos")
    monkeypatch.setattr(core, "run", lambda *a, **k: pytest.fail("polled a lab without LDP"))
    assert core.wait_ldp(lab) is True and clock[0] == 0


@pytest.fixture
def series(tmp_path, monkeypatch):
    """A series at lab 4: records what series_goto does, in order."""
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    lab = core.find_lab("mpls-l3vpn-as-override-dataplane")
    lab.run_dir.mkdir(parents=True)
    done, up = [], [False]
    monkeypatch.setattr(core, "running_labs", lambda: {lab.clab_name} if up[0] else set())
    monkeypatch.setattr(core, "deploy", lambda l: (done.append("deploy"), up.__setitem__(0, True)))
    monkeypatch.setattr(core, "destroy", lambda l: done.append("destroy"))
    monkeypatch.setattr(core, "wait_ldp", lambda l: done.append("wait"))
    monkeypatch.setattr(core, "solve", lambda l: done.append(l.series["step"]))
    return lab, done, up


def test_start_at_a_later_lab_waits_before_the_solutions(series):
    lab, done, _ = series
    assert core.series_goto(lab) == ["mpls-l3vpn-bgp-free-core", "mpls-l3vpn-vrf-pe-ce", "mpls-l3vpn-rd-rt-labels"]
    assert done == ["deploy", "wait", 1, 2, 3]


def test_start_at_the_first_lab_does_not_wait(series):
    lab, done, _ = series
    core.series_goto(core.series_lab(lab, 1))
    assert done == ["deploy"]


def test_next_lab_on_a_running_series_does_not_wait(series):
    lab, done, up = series
    up[0] = True
    (lab.run_dir / "step").write_text("3")
    core.series_goto(lab)
    assert done == [3]


def test_reset_redeploys_and_waits(series):
    lab, done, up = series
    up[0] = True
    (lab.run_dir / "step").write_text("4")
    core.series_goto(lab, redeploy=True)
    assert done == ["destroy", "deploy", "wait", 1, 2, 3]


def test_next_lab_redeploys_a_series_that_asks_for_it(series, monkeypatch):
    lab, done, up = series
    up[0] = True
    monkeypatch.setitem(lab.series, "next", "redeploy")
    (lab.run_dir / "step").write_text("3")
    assert core.series_goto(lab) == ["mpls-l3vpn-bgp-free-core", "mpls-l3vpn-vrf-pe-ce", "mpls-l3vpn-rd-rt-labels"]
    assert done == ["destroy", "deploy", "wait", 1, 2, 3]


def test_rejoining_the_same_lab_does_not_redeploy(series, monkeypatch):
    lab, done, up = series
    up[0] = True
    monkeypatch.setitem(lab.series, "next", "redeploy")
    (lab.run_dir / "step").write_text("4")
    assert core.series_goto(lab) == [] and done == []


def test_series_next_is_continue_unless_set():
    lab = core.find_lab("mpls-l3vpn-as-override-dataplane")
    assert lab.series["next"] == "continue" and not [e for e in core.validate(lab) if "next:" in e]

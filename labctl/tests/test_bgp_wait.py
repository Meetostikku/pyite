"""The "BGP still converging" hint (Q82): peers.bgp_wait and its words, the start marker, the CLI line."""
from pathlib import Path
from types import SimpleNamespace

import pytest

from pyite import cli, core, peers

LABS = Path(__file__).resolve().parents[2] / "labs"


def _lab(tmp_path, cfg="set / network-instance default protocols bgp autonomous-system 65001\n", lab_id="t-bgp"):
    cfg_dir = tmp_path / "configs"
    cfg_dir.mkdir(exist_ok=True)
    (cfg_dir / "r1.cli").write_text(cfg)
    (cfg_dir / "h1.sh").write_text("ip addr add 10.0.0.1/24 dev eth1\n")
    run = tmp_path / "run"
    run.mkdir(exist_ok=True)
    return SimpleNamespace(id=lab_id, path=tmp_path, cfg_dir=cfg_dir, run_dir=run, series=None,
                           nodes={"r1": {"kind": "srl", "config": "r1.cli"}, "h1": {"kind": "host", "config": "h1.sh"}})


@pytest.fixture(autouse=True)
def fresh_bgp_cache():
    peers._BGP_FILES.clear()
    yield
    peers._BGP_FILES.clear()


def _started(lab, t):
    (lab.run_dir / peers.STARTED).write_text(str(t))


def _ends(*states):
    return {"ends": [{"node": "r1", "proto": "bgp", "addr": f"10.0.0.{i}", "state": s, "level": peers.level(s)}
                     for i, s in enumerate(states)]}


def test_sessions_count_each_peer_once_across_address_families():
    ends = [{"node": "r1", "proto": "bgp", "addr": "10.0.0.2", "level": "up"},
            {"node": "r1", "proto": "bgp", "addr": "10.0.0.2", "level": "up"},     # same peer, IPv6 unicast
            {"node": "r1", "proto": "bgp", "addr": "10.0.0.3", "level": "progress"},
            {"node": "r2", "proto": "bgp", "addr": "10.0.0.2", "level": "up"},     # another router's own view
            {"node": "r1", "proto": "ospf", "addr": "10.0.0.9", "level": "down"}]
    assert peers.bgp_sessions(ends) == (2, 3)


def test_a_peer_down_in_one_family_is_not_up():
    ends = [{"node": "r1", "proto": "bgp", "addr": "a", "level": "up"},
            {"node": "r1", "proto": "bgp", "addr": "a", "level": "down"}]
    assert peers.bgp_sessions(ends) == (0, 1)


def test_converging_right_after_start(tmp_path):
    lab = _lab(tmp_path)
    _started(lab, 1000)
    w = peers.bgp_wait(lab, now=1020, snap=_ends("Established", "Active"))
    assert w == {"state": "converging", "up": 1, "total": 2, "since": 20}
    assert peers.bgp_text(w) == "BGP still converging (1/2 sessions up)"


def test_converging_before_any_router_reports_sessions(tmp_path):
    lab = _lab(tmp_path)
    _started(lab, 1000)
    w = peers.bgp_wait(lab, now=1005, snap={"ends": []})
    assert w["state"] == "converging" and w["total"] == 0
    assert peers.bgp_text(w) == "BGP still converging (sessions starting)"


def test_gone_once_every_session_is_established(tmp_path):
    lab = _lab(tmp_path)
    _started(lab, 1000)
    assert peers.bgp_wait(lab, now=1030, snap=_ends("Established", "Established")) is None


def test_softer_note_after_the_bound_then_nothing(tmp_path):
    lab = _lab(tmp_path)
    _started(lab, 1000)
    w = peers.bgp_wait(lab, now=1000 + peers.CONVERGE_S + 1, snap=_ends("Established", "Idle"))
    assert w["state"] == "partial"
    assert peers.bgp_text(w) == "BGP: 1/2 sessions up"
    assert peers.bgp_wait(lab, now=1000 + peers.SOFT_S, snap=_ends("Established", "Idle")) is None


def test_no_soft_note_when_no_session_was_ever_reported(tmp_path):
    lab = _lab(tmp_path)
    _started(lab, 1000)
    assert peers.bgp_wait(lab, now=1000 + peers.CONVERGE_S + 1, snap={"ends": []}) is None


def test_nothing_for_a_lab_without_bgp(tmp_path):
    lab = _lab(tmp_path, cfg="set / network-instance default protocols ospf instance main\n")
    _started(lab, 1000)
    assert peers.bgp_wait(lab, now=1001, snap={"ends": []}) is None


def test_nothing_without_a_start_time(tmp_path):
    lab = _lab(tmp_path)   # a lab started before the marker existed, or stopped (destroy removes it)
    assert peers.bgp_wait(lab, now=1001, snap=_ends("Active")) is None


def test_frr_config_counts(tmp_path):
    lab = _lab(tmp_path, cfg="router bgp 65001\n neighbor 10.0.0.2 remote-as 65002\n")
    assert peers.bgp_at_start(lab)


def _lab_at(rel):
    return next(l for l in core.all_labs() if l.path == LABS / rel)


def test_real_labs_bgp_at_start():
    assert peers.bgp_at_start(_lab_at("09-internet-edge/12-ddos-rtbh"))
    assert not peers.bgp_at_start(_lab_at("02-switching/02-mac/01-learning"))


def test_series_counts_earlier_steps_solutions_not_its_own():
    # ebgp-fundamentals: the series' configs have no BGP; step 1's solution configures it
    first = _lab_at("08-bgp/02-ebgp-fundamentals/01-fsm-session")
    second = _lab_at("08-bgp/02-ebgp-fundamentals/02-timers-liveness")
    assert not peers.bgp_at_start(first)
    assert peers.bgp_at_start(second)


def test_deploy_writes_and_destroy_clears_the_start_marker(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    lab = _lab_at("09-internet-edge/12-ddos-rtbh")
    for f in ("kernel_preflight", "image_preflight", "wait_ready", "clock_reset"):
        monkeypatch.setattr(core, f, lambda *a, **k: None)
    monkeypatch.setattr(core, "_clab_deploy", lambda lab: SimpleNamespace(stdout="", stderr="", returncode=0))
    from pyite import history, traffic
    for mod, f in ((history, "clear"), (history, "ensure"), (history, "stop"), (traffic, "start")):
        monkeypatch.setattr(mod, f, lambda *a, **k: None)
    core.deploy(lab)
    assert peers.started_at(lab) is not None
    monkeypatch.setattr(core, "sh", lambda *a, **k: SimpleNamespace(stdout="", stderr="", returncode=0))
    monkeypatch.setattr(core, "running_labs", lambda **k: set())
    core.destroy(lab)
    assert peers.started_at(lab) is None


def test_cli_prints_the_hint(monkeypatch, capsys):
    monkeypatch.setattr(peers, "bgp_wait", lambda lab: {"state": "converging", "up": 0, "total": 3, "since": 4})
    cli.bgp_hint(object(), started=True)
    out = capsys.readouterr().out
    assert "BGP still converging (0/3 sessions up)" in out and "labctl status" in out
    cli.bgp_hint(object())   # labctl status itself: the state only
    out = capsys.readouterr().out
    assert "BGP still converging (0/3 sessions up)" in out and "labctl status" not in out


def test_cli_quiet_when_converged_or_failing(monkeypatch, capsys):
    monkeypatch.setattr(peers, "bgp_wait", lambda lab: None)
    cli.bgp_hint(object())

    def boom(lab):
        raise RuntimeError("docker gone")
    monkeypatch.setattr(peers, "bgp_wait", boom)
    cli.bgp_hint(object())
    assert capsys.readouterr().out == ""

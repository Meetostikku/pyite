"""labctl agent folded into pyite-rootd (ADR-0022, option 5): its timers keep the helper's context, it
reconciles labs on start, and `labctl agent` defers to the helper with root_helper on."""
import threading

from conftest import FakeLab
from pyite import agent, core, priv, rootd


def test_a_settle_runs_with_the_context_that_saw_the_event(monkeypatch):
    seen, done = [], threading.Event()
    monkeypatch.setattr(agent, "SETTLE", 0.01)
    monkeypatch.setattr(agent.Agent, "settle", lambda self, clab: (seen.append((clab, priv._in_helper())), done.set()))

    def in_helper():
        rootd.IN_HELPER.set(True)
        agent.Agent().seen("t")
    t = threading.Thread(target=in_helper)
    t.start()
    t.join()
    assert done.wait(5)
    assert seen == [("t", True)]   # inside the helper its root steps don't call the helper over its socket


def test_reconcile_looks_at_running_labs_and_at_labs_left_started(monkeypatch, tmp_path):
    up, gone, idle = (FakeLab(n, {"r1": {"kind": "frr"}}, []) for n in ("up", "gone", "idle"))
    for lab in (up, gone, idle):
        monkeypatch.setattr(lab, "run_dir", tmp_path / lab.id, raising=False)
        (tmp_path / lab.id).mkdir()
    (tmp_path / "gone" / "started").write_text("1")
    monkeypatch.setattr(agent, "_labs_by_clab", lambda: {"up": up, "gone": gone, "idle": idle})
    monkeypatch.setattr(core, "running_labs", lambda: {"up"})
    monkeypatch.setattr(priv, "docker_read", lambda argv, **k: type("R", (), {"stdout": "/x/up.clab.yml\n"})())
    a = agent.Agent()
    calls = []
    monkeypatch.setattr(a, "seen", lambda clab, topo=None, started=None: calls.append((clab, topo)))
    agent.reconcile(a)
    assert sorted(calls) == [("gone", None), ("up", "/x/up.clab.yml")]   # "idle" was never started


def test_labctl_agent_defers_to_the_helper_when_it_is_on(monkeypatch, capsys):
    monkeypatch.setenv("PYITE_ROOT_HELPER", "on")
    monkeypatch.setattr(agent, "_main", lambda a: (_ for _ in ()).throw(AssertionError("ran")))
    assert agent.run() == 0
    assert "pyite-rootd" in capsys.readouterr().out


def test_the_helper_starts_the_follower(monkeypatch):
    started = []
    monkeypatch.setattr(agent, "_main", lambda a: started.append(priv._in_helper()))
    agent.start_in_helper().join(5)
    assert started == [False]   # the caller's context: rootd.serve sets IN_HELPER before it starts it


def test_labctl_agent_needs_no_sudo_with_the_helper_on(monkeypatch, capsys):
    import os

    import pytest

    from pyite import cli
    monkeypatch.setattr(os, "geteuid", lambda: 501)
    monkeypatch.setattr(os, "execvp", lambda *a: pytest.fail(f"labctl re-ran itself under sudo: {a}"))
    monkeypatch.setenv("PYITE_ROOT_HELPER", "on")
    assert cli.main(["agent"]) == 0
    assert "pyite-rootd" in capsys.readouterr().out

"""scripts/test-labs.py waits for a lab's baselines by wall time, not by a count of check passes (Gitea #2806):
a baseline that never passes, in a lab whose one pass takes 45 s, used to cost 12 passes (about 10 min) and
overran the dispatcher's watchdog with no output."""
import importlib.util
import types

from pyite import core

spec = importlib.util.spec_from_file_location("test_labs_script_2806", core.REPO / "scripts" / "test-labs.py")
tl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tl)

CHECKS = [{"name": "Task 1: the fix", "node": "r1", "cmd": "x"},
          {"name": "Baseline: the log path", "node": "log1", "cmd": "y"}]


def run(monkeypatch, checks, pass_s=45.0):
    clock = {"t": 0.0, "passes": 0}

    def run_checks(lab, wait=0, check_waits=True):
        clock["passes"] += 1
        clock["t"] += pass_s
        return [{"ok": False, "node": c["node"], "name": c["name"]} for c in checks]

    monkeypatch.setattr(tl.time, "monotonic", lambda: clock["t"])
    monkeypatch.setattr(tl.time, "sleep", lambda s: clock.__setitem__("t", clock["t"] + s))
    monkeypatch.setattr(tl.core, "run_checks", run_checks)
    monkeypatch.setattr(tl.core, "setup_failed", lambda lab: {})
    monkeypatch.setattr(tl.core, "exposed", lambda lab: [])
    monkeypatch.setattr(tl, "labctl", lambda *a, **k: 0)
    monkeypatch.setattr(tl, "LIVE", False)
    lab = types.SimpleNamespace(id="x", data={"checks": checks})
    line = tl._test_one("x", lab, None, 0)
    return line, clock


def test_failing_baseline_stops_waiting_after_baseline_wait(monkeypatch, capsys):
    line, clock = run(monkeypatch, CHECKS)
    out = capsys.readouterr().out
    assert "BASELINE-FAILING  [log1] Baseline: the log path (still failing after 90 s" in out
    # the start pass, two more within 90 s; then the solve and the after checks: far from 12 passes
    assert clock["passes"] <= 5, clock
    assert line.startswith("BAD")


def test_informational_lab_keeps_its_12_passes(monkeypatch, capsys):
    """A big lab (baselines only) converging slowly still gets every pass it had before."""
    line, clock = run(monkeypatch, CHECKS[1:], pass_s=1.0)
    assert clock["passes"] == 13, clock   # the first pass and 12 more
    assert "BASELINE-FAILING" not in capsys.readouterr().out
    assert line.startswith("BAD")

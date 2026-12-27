"""labctl solve exits nonzero when a node's solution fails (Gitea #1704: it exited 0 and hid cloud-transit's
Task 2 apply failure)."""
import subprocess
from types import SimpleNamespace

from pyite import cli, core


def _solve_with(monkeypatch, results):
    monkeypatch.setattr(cli, "_lab_at", lambda lab_id: SimpleNamespace(id=lab_id))
    monkeypatch.setattr(core, "solve", lambda lab, task=None: [
        (node, subprocess.CompletedProcess([], rc, stdout=out, stderr="")) for node, rc, out in results])
    return cli.cmd_solve(SimpleNamespace(lab="x", task=None))


def test_a_failed_node_makes_solve_fail(monkeypatch, capsys):
    rc = _solve_with(monkeypatch, [("r1", 0, ""), ("r2", 3, "apply failed")])
    out = capsys.readouterr()
    assert rc == 1
    assert "applied solution to r2: exit 3" in out.out and "apply failed" in out.out
    assert "the solution failed on r2" in out.err


def test_every_node_ok_is_a_clean_solve(monkeypatch, capsys):
    assert not _solve_with(monkeypatch, [("r1", 0, ""), ("r2", 0, "")])
    assert "error" not in capsys.readouterr().err


def _test_labs():
    import importlib.util
    spec = importlib.util.spec_from_file_location("test_labs_script_1704", core.REPO / "scripts" / "test-labs.py")
    tl = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tl)
    return tl


def _one(monkeypatch, solve_rc):
    """test-labs' _test_one on a lab whose one check fails before and passes after the solve."""
    tl = _test_labs()
    rounds = iter([[{"ok": False, "node": "r1", "name": "c"}], [{"ok": True, "node": "r1", "name": "c"}]])
    monkeypatch.setattr(tl, "labctl", lambda *a, quiet=False: solve_rc if a[0] == "solve" else 0)
    monkeypatch.setattr(tl.core, "run_checks", lambda lab, **kw: next(rounds))
    monkeypatch.setattr(tl.time, "sleep", lambda s: None)
    lab = SimpleNamespace(id="x", data={"checks": [{"name": "c"}]})
    return tl._test_one("x", lab, None, 0)


def test_test_labs_marks_a_lab_bad_when_its_solve_fails(monkeypatch):
    """#1704: checks that pass after a failed solution step don't cover that step: the lab is BAD."""
    line = _one(monkeypatch, 1)
    assert line.startswith("BAD  x  ") and line.endswith("after=pass solve=FAIL")


def test_test_labs_passes_a_lab_whose_solve_and_checks_pass(monkeypatch):
    assert _one(monkeypatch, 0) == "OK   x  before=fails after=pass"

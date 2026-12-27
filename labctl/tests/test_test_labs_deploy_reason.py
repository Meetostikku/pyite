"""scripts/test-labs.py prints labctl's last lines when a quiet labctl call fails (Gitea #684)."""
import importlib.util
import subprocess

from pyite import core

spec = importlib.util.spec_from_file_location("test_labs_script_684", core.REPO / "scripts" / "test-labs.py")
tl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tl)


def fake_popen(rc, out):
    class Popen:
        def __init__(self, cmd, **kw):
            self.returncode, self.stdout = None, iter(out.splitlines(keepends=True))

        def wait(self):
            self.returncode = rc
            return rc
    return Popen


def test_quiet_failure_prints_reason(monkeypatch, capsys):
    monkeypatch.setattr(tl.subprocess, "Popen", fake_popen(1, "deploying ...\nerror: lab busy\n"))
    assert tl.labctl("start", "--keep", "x", quiet=True) == 1
    out = capsys.readouterr().out
    assert "labctl start --keep x exited 1:" in out and "    | error: lab busy" in out


def test_quiet_success_prints_nothing(monkeypatch, capsys):
    monkeypatch.setattr(tl.subprocess, "Popen", fake_popen(0, "x is up.\n"))
    assert tl.labctl("start", "x", quiet=True) == 0
    assert capsys.readouterr().out == ""


def test_quiet_passes_heartbeats_through(monkeypatch, capsys):
    """A quiet labctl's heartbeat (#1633) reaches the job log at once, so the watchdog sees progress."""
    out = "deploying x\nlabctl: still deploying x (60 s)\nx is up.\n"
    monkeypatch.setattr(tl.subprocess, "Popen", fake_popen(0, out))
    assert tl.labctl("start", "x", quiet=True) == 0
    assert capsys.readouterr().out == "  labctl: still deploying x (60 s)\n"

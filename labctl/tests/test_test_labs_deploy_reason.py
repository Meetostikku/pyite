"""scripts/test-labs.py prints labctl's last lines when a quiet labctl call fails (Gitea #684)."""
import importlib.util
import subprocess

from pyite import core

spec = importlib.util.spec_from_file_location("test_labs_script_684", core.REPO / "scripts" / "test-labs.py")
tl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tl)


def fake_run(rc, out):
    def run(cmd, **kw):
        return subprocess.CompletedProcess(cmd, rc, stdout=out if kw.get("stdout") else None)
    return run


def test_quiet_failure_prints_reason(monkeypatch, capsys):
    monkeypatch.setattr(tl.subprocess, "run", fake_run(1, "deploying ...\nerror: lab busy\n"))
    assert tl.labctl("start", "--keep", "x", quiet=True) == 1
    out = capsys.readouterr().out
    assert "labctl start --keep x exited 1:" in out and "    | error: lab busy" in out


def test_quiet_success_prints_nothing(monkeypatch, capsys):
    monkeypatch.setattr(tl.subprocess, "run", fake_run(0, "x is up.\n"))
    assert tl.labctl("start", "x", quiet=True) == 0
    assert capsys.readouterr().out == ""

"""In test mode (PYITE_TEST_LIMITS=1, set by scripts/test-labs.py) a long, captured step says it is still
running (Gitea #1633): sh() keeps all output until it returns, and the dispatcher's watchdog stops a job after
its per-lab limit of silence. When the dispatcher passes that limit (PYITE_LAB_LIMIT_S), labctl's limits sit
below it and a timeout names the step. Without it the limits stay 900 s / 600 s; without the flag a learner's
labctl behaves as before, with no heartbeat either."""
import subprocess
import time

import pytest

from pyite import core


@pytest.fixture
def testmode(monkeypatch):
    monkeypatch.setenv("PYITE_TEST_LIMITS", "1")
    monkeypatch.delenv("PYITE_LAB_LIMIT_S", raising=False)


class HostLab:
    id = "cloud-x"
    nodes = {"ctl": {"kind": "host"}}

    def kind(self, node):
        return {"apply": ["bash", "-s"]}

    def container(self, node):
        return f"nf-x-{node}"


def test_a_slow_command_gets_a_heartbeat(testmode, monkeypatch, capsys):
    monkeypatch.setattr(core, "HEARTBEAT_S", 0.05)

    def slow(cmd, timeout=600, check=False, input=None):
        time.sleep(0.3)
        return subprocess.CompletedProcess(cmd, 0, "done\n", "")
    monkeypatch.setattr(core, "sh", slow)
    r = core.apply_config(HostLab(), "ctl", "tofu apply\n", name="task1/ctl.sh")
    assert (r.returncode, r.stdout, r.stderr) == (0, "done\n", "")   # captured output untouched
    err = capsys.readouterr().err
    assert "labctl: still applying task1/ctl.sh on ctl (" in err and " of 600 s)" in err
    assert err.count("labctl: still") >= 2


def test_a_fast_command_is_quiet(testmode, monkeypatch, capsys):
    monkeypatch.setattr(core, "HEARTBEAT_S", 5)
    monkeypatch.setattr(core, "sh", lambda cmd, timeout=600, check=False, input=None:
                        subprocess.CompletedProcess(cmd, 0, "", ""))
    core.apply_config(HostLab(), "ctl", "true\n", name="ctl.sh")
    assert "still" not in capsys.readouterr().err


def test_heartbeat_stops_when_the_step_fails(testmode, monkeypatch, capsys):
    with pytest.raises(RuntimeError):
        with core.heartbeat("deploying x", every=0.05):
            raise RuntimeError("boom")
    time.sleep(0.15)
    assert "still" not in capsys.readouterr().err


def test_host_solution_timeout_names_the_step(testmode, monkeypatch):
    monkeypatch.setenv("PYITE_LAB_LIMIT_S", "300")
    seen = {}

    def hang(cmd, timeout=600, check=False, input=None):
        seen["timeout"] = timeout
        raise subprocess.TimeoutExpired(cmd, timeout)
    monkeypatch.setattr(core, "sh", hang)
    with pytest.raises(core.LabError, match=r"cloud-x: applying task2/ctl\.sh on ctl timed out after 420 s"):
        core.apply_config(HostLab(), "ctl", "tofu apply\n", name="task2/ctl.sh")
    assert seen["timeout"] == core.host_apply_timeout() == 420


def test_deploy_timeout_names_the_lab(testmode, tmp_path, monkeypatch):
    monkeypatch.setenv("PYITE_LAB_LIMIT_S", "300")
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "DEPLOY_LOCK", tmp_path / "deploy.lock")
    lab = core.find_lab("ospf-adjacencies-hellos")
    core.render(lab)
    seen = {}

    def sh(cmd, timeout=600, check=False, input=None):
        if cmd[:2] == ["containerlab", "deploy"]:
            seen["timeout"] = timeout
            raise subprocess.TimeoutExpired(cmd, timeout)
        return subprocess.CompletedProcess(cmd, 0, "", "")
    monkeypatch.setattr(core, "sh", sh)
    with pytest.raises(core.LabError, match=r"containerlab deploy of ospf-adjacencies-hellos timed out after 540 s"):
        core._clab_deploy(lab)
    assert seen["timeout"] == 540


@pytest.mark.parametrize("limit, want", [(None, 900), ("1200", 1140), ("300", 540), ("junk", 900)])
def test_deploy_limit_follows_the_dispatcher(testmode, monkeypatch, limit, want):
    if limit is not None:
        monkeypatch.setenv("PYITE_LAB_LIMIT_S", limit)
    assert core.deploy_timeout() == want


@pytest.mark.parametrize("limit, want", [(None, 600), ("1200", 1140), ("300", 420), ("junk", 600)])
def test_host_solution_limit_follows_the_dispatcher(testmode, monkeypatch, limit, want):
    if limit is not None:
        monkeypatch.setenv("PYITE_LAB_LIMIT_S", limit)
    assert core.host_apply_timeout() == want


def test_host_solution_timeout_uses_the_dispatcher_limit(testmode, monkeypatch):
    monkeypatch.setenv("PYITE_LAB_LIMIT_S", "1200")
    seen = {}

    def hang(cmd, timeout=600, check=False, input=None):
        seen["timeout"] = timeout
        raise subprocess.TimeoutExpired(cmd, timeout)
    monkeypatch.setattr(core, "sh", hang)
    with pytest.raises(core.LabError, match=r"applying task1/cp\.sh on ctl timed out after 1140 s"):
        core.apply_config(HostLab(), "ctl", "kubectl wait\n", name="task1/cp.sh")
    assert seen["timeout"] == 1140


def test_without_the_flag_nothing_changes(monkeypatch, capsys):
    monkeypatch.delenv("PYITE_TEST_LIMITS", raising=False)
    monkeypatch.setenv("PYITE_LAB_LIMIT_S", "1200")   # ignored outside test mode
    monkeypatch.setattr(core, "HEARTBEAT_S", 0.05)
    assert (core.deploy_timeout(), core.host_apply_timeout()) == (900, 600)
    seen = {}

    def slow(cmd, timeout=600, check=False, input=None):
        seen["timeout"] = timeout
        time.sleep(0.3)
        return subprocess.CompletedProcess(cmd, 0, "done\n", "")
    monkeypatch.setattr(core, "sh", slow)
    r = core.apply_config(HostLab(), "ctl", "tofu apply\n", name="ctl.sh")
    assert (r.returncode, r.stdout, seen["timeout"]) == (0, "done\n", 600)
    assert "still" not in capsys.readouterr().err

    def hang(cmd, timeout=600, check=False, input=None):
        raise subprocess.TimeoutExpired(cmd, timeout)
    monkeypatch.setattr(core, "sh", hang)
    with pytest.raises(subprocess.TimeoutExpired):   # as before: no LabError outside test mode
        core.apply_config(HostLab(), "ctl", "tofu apply\n", name="ctl.sh")


def test_without_the_flag_deploy_keeps_900(tmp_path, monkeypatch):
    monkeypatch.delenv("PYITE_TEST_LIMITS", raising=False)
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "DEPLOY_LOCK", tmp_path / "deploy.lock")
    lab = core.find_lab("ospf-adjacencies-hellos")
    core.render(lab)
    seen = {}

    def sh(cmd, timeout=600, check=False, input=None):
        if cmd[:2] == ["containerlab", "deploy"]:
            seen["timeout"] = timeout
            raise subprocess.TimeoutExpired(cmd, timeout)
        return subprocess.CompletedProcess(cmd, 0, "", "")
    monkeypatch.setattr(core, "sh", sh)
    with pytest.raises(core.LabError, match=r"containerlab deploy timed out after 900 s"):
        core._clab_deploy(lab)
    assert seen["timeout"] == 900

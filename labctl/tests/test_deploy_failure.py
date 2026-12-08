"""A failed containerlab deploy must not leave a half-deployed lab listed as running (Gitea #192): labctl
destroys it again, and retries when Docker refused a management address another deploy took."""
import subprocess

import pytest

from pyite import core


class Clab:
    """Stands in for `sh`: containerlab deploy answers from `deploys`, docker ps from `states`."""

    def __init__(self, lab, deploys, states):
        self.lab, self.deploys, self.states, self.calls = lab, list(deploys), states, []

    def __call__(self, cmd, timeout=600, check=False, input=None):
        self.calls.append(cmd[:2])
        if cmd[:2] == ["containerlab", "deploy"]:
            rc, err = self.deploys.pop(0)
            return subprocess.CompletedProcess(cmd, rc, "", err)
        if cmd[:2] == ["docker", "ps"]:
            out = "".join(f"{self.lab.container(n)} {s}\n" for n, s in self.states.items())
            return subprocess.CompletedProcess(cmd, 0, out, "")
        return subprocess.CompletedProcess(cmd, 0, "", "")


@pytest.fixture
def lab(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "DEPLOY_LOCK", tmp_path / "deploy.lock")
    monkeypatch.setattr(core.time, "sleep", lambda s: None)
    lab = core.find_lab("ospf-adjacencies-hellos")
    core.render(lab)
    return lab


def _destroys(clab):
    return clab.calls.count(["containerlab", "destroy"])


def test_address_clash_is_retried(lab, monkeypatch):
    clab = Clab(lab, [(1, 'node "r1" deploy: Error response from daemon: Address already in use'), (0, "")],
                {n: "running" for n in lab.nodes})
    monkeypatch.setattr(core, "sh", clab)
    core._clab_deploy(lab)
    assert clab.calls.count(["containerlab", "deploy"]) == 2
    assert _destroys(clab) == 1


def test_address_clash_gives_up_after_three_attempts(lab, monkeypatch):
    clash = (1, "Error response from daemon: Address already in use")
    clab = Clab(lab, [clash, clash, clash], {})
    monkeypatch.setattr(core, "sh", clab)
    with pytest.raises(core.LabError, match="removed again"):
        core._clab_deploy(lab)
    assert clab.calls.count(["containerlab", "deploy"]) == 3
    assert _destroys(clab) == 3


def test_a_failed_deploy_is_destroyed(lab, monkeypatch):
    clab = Clab(lab, [(1, "some other error")], {})
    monkeypatch.setattr(core, "sh", clab)
    with pytest.raises(core.LabError, match="removed again"):
        core._clab_deploy(lab)
    assert clab.calls.count(["containerlab", "deploy"]) == 1
    assert _destroys(clab) == 1


def test_nodes_left_created_count_as_a_failure(lab, monkeypatch):
    states = {n: "running" for n in lab.nodes}
    first = next(iter(states))
    states[first] = "created"
    clab = Clab(lab, [(0, "")], states)
    monkeypatch.setattr(core, "sh", clab)
    with pytest.raises(core.LabError, match=first):
        core._clab_deploy(lab)
    assert _destroys(clab) == 1


def test_a_good_deploy_is_kept(lab, monkeypatch):
    clab = Clab(lab, [(0, "")], {n: "running" for n in lab.nodes})
    monkeypatch.setattr(core, "sh", clab)
    core._clab_deploy(lab)
    assert _destroys(clab) == 0

"""labctl stop of a series lab once said "destroying" and left its containers up (#623, #529): destroy
checks for the lab's containers in any state, tries containerlab once more, then removes what is left by
the lab's label, and holds the containerlab lock so it never runs alongside a deploy."""
import subprocess

import pytest

from pyite import core


class Docker:
    """Stands in for `sh`: each containerlab destroy pops whether the containers survive it."""

    def __init__(self, lab, survive, rm_works=True):
        self.lab, self.survive, self.rm_works, self.calls, self.up = lab, list(survive), rm_works, [], True

    def __call__(self, cmd, timeout=600, check=False, input=None):
        self.calls.append(cmd[:2])
        if cmd[:2] == ["containerlab", "destroy"]:
            assert core.DEPLOY_LOCK.exists(), "destroy ran without the containerlab lock"
            self.up = self.survive.pop(0)
            return subprocess.CompletedProcess(cmd, 0, "", "")
        if cmd[:2] == ["docker", "ps"]:
            out = "".join(f"{self.lab.container(n)} exited\n" for n in self.lab.nodes) if self.up else ""
            return subprocess.CompletedProcess(cmd, 0, out, "")
        if cmd[:2] == ["docker", "rm"]:
            self.up = self.up and not self.rm_works
            return subprocess.CompletedProcess(cmd, 0 if self.rm_works else 1, "", "" if self.rm_works else "busy")
        return subprocess.CompletedProcess(cmd, 0, "", "")


@pytest.fixture
def lab(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "DEPLOY_LOCK", tmp_path / "deploy.lock")
    monkeypatch.setattr(core, "clock_reset", lambda: None)
    from pyite import history
    monkeypatch.setattr(history, "stop", lambda lab: None)
    lab = core.find_lab("switching-lacp-lldp-lldp-frr")   # lab 3 of a series: the series' containers
    assert lab.series
    return lab


def test_a_clean_destroy_runs_containerlab_once(lab, monkeypatch):
    d = Docker(lab, [False]); monkeypatch.setattr(core, "sh", d)
    core.destroy(lab)
    assert d.calls.count(["containerlab", "destroy"]) == 1 and ["docker", "rm"] not in d.calls


def test_containers_left_in_any_state_get_a_second_destroy(lab, monkeypatch):
    d = Docker(lab, [True, False]); monkeypatch.setattr(core, "sh", d)
    core.destroy(lab)
    assert d.calls.count(["containerlab", "destroy"]) == 2 and ["docker", "rm"] not in d.calls


def test_what_two_destroys_leave_is_removed_and_said(lab, monkeypatch):
    d = Docker(lab, [True, True]); monkeypatch.setattr(core, "sh", d)
    out = core.destroy(lab)
    assert ["docker", "rm"] in d.calls and not d.up
    assert "removed them with docker rm -f" in out and lab.container(next(iter(lab.nodes))) in out


def test_containers_nothing_removes_are_an_error(lab, monkeypatch):
    d = Docker(lab, [True, True], rm_works=False); monkeypatch.setattr(core, "sh", d)
    with pytest.raises(core.LabError, match="could not remove them"):
        core.destroy(lab)


def test_labctl_stop_says_what_it_cleaned_up(lab, monkeypatch, capsys):
    from types import SimpleNamespace

    from pyite import cli
    d = Docker(lab, [True, True]); monkeypatch.setattr(core, "sh", d)
    cli.cmd_stop(SimpleNamespace(lab=lab.id, all=False))
    out = capsys.readouterr().out
    assert f"destroying {lab.id}" in out and "note: containerlab destroy" in out and "docker rm -f" in out

"""labctl runs as root through sudo; what it writes under .run stays the learner's to clean up."""
import os
import stat

import pytest

from pyite import core


@pytest.fixture
def as_root(monkeypatch):
    monkeypatch.setattr(os, "geteuid", lambda: 0)
    monkeypatch.setenv("SUDO_GID", str(os.getgid()))   # a group this test user is in, so chown works unprivileged
    old = os.umask(0o022)
    yield
    os.umask(old)


def test_old_and_new_folders_become_group_writable_and_setgid(tmp_path, as_root):
    run = tmp_path / ".run"
    (run / "lab1" / "history").mkdir(parents=True)
    (run / "lab1" / "history" / "a.pcap").write_text("x")
    core.share_run_dir(run)
    for d in (run, run / "lab1", run / "lab1" / "history"):
        m = d.stat().st_mode
        assert m & stat.S_ISGID and m & 0o070 == 0o070, d
    assert (run / "lab1" / "history" / "a.pcap").stat().st_mode & 0o020
    assert os.umask(0o002) == 0o002                    # new files: group-writable too
    (run / "lab2").mkdir()
    assert (run / "lab2").stat().st_mode & 0o020


def test_not_root_or_no_sudo_changes_nothing(tmp_path, monkeypatch):
    run = tmp_path / ".run"
    monkeypatch.delenv("SUDO_GID", raising=False)
    core.share_run_dir(run)
    assert not run.exists()

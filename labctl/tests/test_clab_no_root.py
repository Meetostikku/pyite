"""labctl clab only reads lab files and writes the .clab.yml and its guide: no sudo, so it runs on a Mac
checkout as the author (#712)."""
import os

from pyite import cli


def test_clab_check_runs_without_sudo(monkeypatch, capsys):
    monkeypatch.setattr(os, "geteuid", lambda: 501)

    def no_sudo(*a, **kw):
        raise AssertionError(f"labctl re-ran itself under sudo: {a}")

    monkeypatch.setattr(os, "execvp", no_sudo)
    monkeypatch.setattr(cli.core, "share_run_dir", lambda: None)
    assert cli.main(["clab", "ospf-adjacencies-frr", "--check"]) == 0


def test_clab_is_a_no_root_command():
    assert "clab" in cli.NO_ROOT and "guide" in cli.NO_ROOT

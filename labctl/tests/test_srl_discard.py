"""A failed SR Linux CLI session leaves the shared candidate dirty: labctl discards it (the next commit
from anyone would otherwise carry the half-typed changes in)."""
import subprocess

import pytest

from pyite import core


class FakeLab:
    nodes = {"r1": {"kind": "srl"}, "f1": {"kind": "frr"}}

    def kind(self, node):
        return ({"apply": ["sr_cli", "-ec"], "shell": ["sr_cli"], "discard": ["enter candidate", "discard now"]}
                if node == "r1" else {"apply": ["vtysh", "-f", "/dev/stdin"], "shell": ["vtysh"]})

    def container(self, node):
        return f"nf-x-{node}"


@pytest.fixture
def calls(monkeypatch):
    seen = []

    def sh(cmd, timeout=600, check=False, input=None):
        seen.append((cmd, input))
        rc = 1 if input and "bogus" in input else 0
        return subprocess.CompletedProcess(cmd, rc, "", "Parsing error" if rc else "")
    monkeypatch.setattr(core, "sh", sh)
    return seen


def test_failed_apply_discards_the_candidate(calls):
    r = core.apply_config(FakeLab(), "r1", "set / interface ethernet-1/99 bogus true\n")
    assert r.returncode == 1
    assert calls[-1] == (["docker", "exec", "-i", "nf-x-r1", "sr_cli"], "enter candidate\ndiscard now\n")


def test_failed_paste_discards_the_candidate(calls):
    core.run_lines(FakeLab(), "r1", ["enter candidate", "set / bogus", "commit now"])
    assert calls[-1][1] == "enter candidate\ndiscard now\n"


def test_a_good_apply_or_a_kind_without_discard_types_nothing_more(calls):
    core.apply_config(FakeLab(), "r1", "set / system name host-name r1\n")
    core.apply_config(FakeLab(), "f1", "bogus\n")
    assert len(calls) == 2


def test_srl_kind_declares_its_discard_lines():
    assert core.kinds()["srl"]["discard"] == ["enter candidate", "discard now"]

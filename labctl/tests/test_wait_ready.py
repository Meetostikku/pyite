"""wait_ready: how long labctl waits for a lab's nodes to answer after deploy (Gitea #1907)."""
import subprocess
import types

import pytest

from pyite import core


def lab_of(kinds):
    return types.SimpleNamespace(nodes={f"n{i}": {"kind": k} for i, k in enumerate(kinds)})


@pytest.fixture
def never_ready(monkeypatch):
    """No node ever answers; the clock moves 100 s per probe round, so the limit shows in the error."""
    now = [0.0]
    monkeypatch.setattr(core.time, "time", lambda: now[0])
    monkeypatch.setattr(core.time, "sleep", lambda s: now.__setitem__(0, now[0] + 100))
    monkeypatch.setattr(core, "run", lambda lab, n, cmd, timeout=60: subprocess.CompletedProcess([], 1))
    monkeypatch.setattr(core, "family", lambda k: k)


@pytest.mark.parametrize("kinds, limit", [(["linux", "frr"], 240), (["vm"], 600), (["linux", "vm"], 600)])
def test_a_guest_vm_lab_gets_longer_to_answer(never_ready, kinds, limit):
    with pytest.raises(core.LabError, match=f"not ready after {limit}s"):
        core.wait_ready(lab_of(kinds))


def test_a_given_limit_still_wins(never_ready):
    with pytest.raises(core.LabError, match="not ready after 30s"):
        core.wait_ready(lab_of(["vm"]), timeout=30)

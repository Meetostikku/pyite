"""destroy() checks that the lab's containers are gone; it retries once, then fails loudly (#529)."""
import subprocess
import types

import pytest

from pyite import core, history
from pyite.core import LabError


def _lab(tmp_path):
    topo = tmp_path / "topology.clab.yml"
    topo.write_text("name: x\n")
    return types.SimpleNamespace(id="demo", clab_name="demo", topo_file=topo, run_dir=tmp_path)


def _setup(monkeypatch, tmp_path, still_up):
    calls = []
    monkeypatch.setattr(history, "stop", lambda lab: None)
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "clock_reset", lambda: 0)
    monkeypatch.setattr(core, "sh", lambda cmd, **k: calls.append(cmd) or
                        subprocess.CompletedProcess(cmd, 1, "", "docker: timeout"))
    seen = iter(still_up)
    monkeypatch.setattr(core, "running_labs", lambda every_session=False: {"demo"} if next(seen) else set())
    return calls


def test_clean_destroy_runs_once(monkeypatch, tmp_path):
    calls = _setup(monkeypatch, tmp_path, [False])
    core.destroy(_lab(tmp_path))
    assert len(calls) == 1


def test_leftover_containers_retry_once(monkeypatch, tmp_path):
    calls = _setup(monkeypatch, tmp_path, [True, False])
    core.destroy(_lab(tmp_path))
    assert len(calls) == 2


def test_still_up_after_retry_is_an_error(monkeypatch, tmp_path):
    _setup(monkeypatch, tmp_path, [True, True])
    with pytest.raises(LabError, match="left containers running"):
        core.destroy(_lab(tmp_path))

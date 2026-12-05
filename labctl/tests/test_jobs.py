"""Lab jobs (start, stop, reset) are one at a time per topology: the steps of a series share one."""
import threading
from types import SimpleNamespace

import pytest

from pyite import ui_server
from pyite.core import LabError


def lab(id, series=None):
    return SimpleNamespace(id=id, clab_name=series or id)


@pytest.fixture
def jobs(monkeypatch):
    monkeypatch.setattr(ui_server, "JOBS", {})
    gate = threading.Event()
    yield gate
    gate.set()


def test_a_second_job_on_the_same_lab_is_refused(jobs):
    ui_server._job(lab("a"), "reset", jobs.wait)
    with pytest.raises(LabError, match="busy"):
        ui_server._job(lab("a"), "stop", lambda: None)


def test_another_step_of_the_same_series_is_refused_too(jobs):
    ui_server._job(lab("s-step1", "s"), "reset", jobs.wait)
    with pytest.raises(LabError, match="s-step1 is busy"):
        ui_server._job(lab("s-step2", "s"), "stop", lambda: None)


def test_other_labs_still_run_alongside(jobs):
    ui_server._job(lab("s-step1", "s"), "reset", jobs.wait)
    ui_server._job(lab("other"), "start", lambda: None)


def test_a_finished_job_frees_the_topology(jobs):
    done = threading.Event()
    ui_server._job(lab("s-step1", "s"), "reset", done.set)
    done.wait(2)
    for _ in range(100):
        if ui_server.JOBS["s-step1"]["state"] == "done":
            break
        threading.Event().wait(0.01)
    ui_server._job(lab("s-step2", "s"), "stop", lambda: None)

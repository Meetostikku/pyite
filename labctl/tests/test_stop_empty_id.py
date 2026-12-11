"""labctl stop "" (#577) and a bare labctl stop (#597) must not stop every running lab; --all does."""
import types

import pytest

from pyite import cli, core
from pyite.core import LabError


def _args(lab, all_=False):
    return types.SimpleNamespace(lab=lab, all=all_)


@pytest.mark.parametrize("lab", ["", "  "])
def test_empty_id_is_an_error(monkeypatch, lab):
    destroyed = []
    monkeypatch.setattr(core, "running_labs", lambda: ["a", "b"])
    monkeypatch.setattr(core, "destroy", lambda l: destroyed.append(l))
    with pytest.raises(LabError, match="empty lab id"):
        cli.cmd_stop(_args(lab))
    assert destroyed == []


def test_no_argument_is_an_error(monkeypatch):   # #597: stopping every lab takes --all
    destroyed = []
    monkeypatch.setattr(core, "running_labs", lambda: ["a", "b"])
    monkeypatch.setattr(core, "destroy", lambda l: destroyed.append(l))
    with pytest.raises(LabError, match="--all"):
        cli.cmd_stop(_args(None))
    assert destroyed == []


def test_all_stops_every_lab(monkeypatch):
    destroyed = []
    monkeypatch.setattr(core, "running_labs", lambda: ["a", "b"])
    monkeypatch.setattr(core, "unscoped", lambda x: x)
    monkeypatch.setattr(core, "find_lab", lambda x: types.SimpleNamespace(id=x))
    monkeypatch.setattr(core, "destroy", lambda l: destroyed.append(l.id))
    cli.cmd_stop(_args(None, all_=True))
    assert destroyed == ["a", "b"]

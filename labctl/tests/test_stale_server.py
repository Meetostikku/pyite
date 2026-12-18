"""#831: an old UI server reading new lab files built a topology with no nodes, deployed nothing and said done."""
import os

import pytest
from conftest import lab_yaml_form

from pyite import core, ui_server


def test_render_refuses_a_topology_with_no_nodes(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    lab = lab_yaml_form(next(l for l in core.all_labs() if l.id == "shell-first-steps-commands"))
    lab.nodes, lab.links = type(lab.nodes)(), []
    with pytest.raises(core.LabError, match="no nodes"):
        core.render(lab)


def test_every_lab_that_starts_has_nodes():
    assert [l.id for l in core.all_labs() if not l.reading and not l.nodes] == []


def test_server_notices_its_code_changed_on_disk(monkeypatch):
    assert not ui_server.code_is_stale()
    monkeypatch.setattr(ui_server, "_CODE_AT_START", ui_server._code_stamp() - 60)
    assert ui_server.code_is_stale()
    assert "restart" in ui_server.STALE_MSG.lower()


def test_code_stamp_follows_the_newest_file(tmp_path, monkeypatch):
    for name, t in (("a.py", 1000), ("b.py", 5000)):
        f = tmp_path / name
        f.write_text("")
        os.utime(f, (t, t))
    monkeypatch.setattr(core, "__file__", str(tmp_path / "core.py"))
    assert ui_server._code_stamp() == 5000

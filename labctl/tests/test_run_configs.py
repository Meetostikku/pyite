"""A router's "write memory" must not change the lab (#41): FRR nodes get a per-run copy of their config."""
from pathlib import Path

from conftest import lab_yaml_form

from pyite import core


def frr_lab():
    return next(l for l in core.all_labs() if any(n["kind"] == "frr" and n.get("config") for n in l.nodes.values()))


def test_frr_config_is_a_per_run_copy(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    lab = frr_lab()
    name, spec = next((n, s) for n, s in lab.nodes.items() if s["kind"] == "frr" and s.get("config"))
    source = lab.cfg_dir / spec["config"]
    topo = core.yaml.safe_load(core.render(lab_yaml_form(lab)).read_text())["topology"]["nodes"]
    bind = next(b for b in topo[name]["binds"] if b.endswith(":/etc/frr/frr.conf"))
    copy = Path(bind.rsplit(":", 1)[0])
    assert copy.is_relative_to(tmp_path)              # under .run/, never the lab folder
    assert copy.read_text() == source.read_text()
    copy.write_text("hostname changed-by-write-memory\n")
    assert source.read_text() != copy.read_text()     # the lab is untouched
    core.render(lab_yaml_form(lab))                                  # the next start begins from the lab again
    assert copy.read_text() == source.read_text()

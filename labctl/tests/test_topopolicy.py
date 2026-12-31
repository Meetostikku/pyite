"""The root helper's topology policy and staged deploy (ADR-0022 step 2b, topopolicy.py). No lab runs."""
import os
import subprocess
from pathlib import Path

import pytest
import yaml

from pyite import core, priv, rootd, topopolicy


class Lab:
    def __init__(self, root: Path, lab_id="t-lab"):
        self.id, self.path, self.series = lab_id, root / "labs" / "m" / lab_id, None
        self.run_dir, self.clab_name = root / ".run" / lab_id, f"pyite-{lab_id}"
        self.path.mkdir(parents=True)
        (self.path / "configs").mkdir()
        self.run_dir.mkdir(parents=True)
        self.topo_file = self.path / f"{lab_id}.clab.yml"

    def write(self, topo: dict) -> dict:
        self.topo_file.write_text(yaml.safe_dump(topo, sort_keys=False))
        return topo


def topo(**node):
    return {"name": "t", "prefix": "", "topology": {
        "nodes": {"r1": {"kind": "linux", "image": "pyite/frr:latest", "binds": ["configs/r1.conf:/etc/frr/frr.conf"],
                         **node}, "r2": {"kind": "linux", "image": "pyite/frr:latest"}},
        "links": [{"endpoints": ["r1:eth1", "r2:eth1"]}]}}


@pytest.fixture
def lab(tmp_path, monkeypatch):
    monkeypatch.setattr(topopolicy, "STAGE", tmp_path / "stage")
    monkeypatch.setattr(topopolicy, "ALLOWED", tmp_path / "allowed.json")
    monkeypatch.setattr(core, "pack_dirs", lambda: [tmp_path / "labs"])   # this lab is "in a pack" called labs
    lab = Lab(tmp_path)
    (lab.path / "configs" / "r1.conf").write_text("hostname r1\n")
    return lab


def found(lab, t):
    lab.write(t)
    return topopolicy.problems(lab, t, lab.topo_file)


def test_every_curriculum_topology_passes():
    bad = {}
    for lab in core.all_labs(include_off=True):
        if lab.reading or not lab.clab_source:
            continue
        lines = topopolicy.problems(lab, yaml.safe_load(lab.clab_source.read_text()), lab.clab_source)
        if lines:
            bad[lab.id] = lines[:3]
    assert not bad


def test_a_plain_lab_passes(lab):
    assert found(lab, topo()) == []


@pytest.mark.parametrize("node, why", [
    ({"binds": ["/:/host"]}, "outside the lab's folders"),
    ({"binds": ["/etc/shadow:/x"]}, "outside the lab's folders"),
    ({"network-mode": "host"}, "network-mode"),
    ({"ports": ["2222:22"]}, "ports"),
    ({"devices": ["/dev/mem"]}, "devices"),
    ({"cap-add": ["SYS_ADMIN"]}, "cap-add"),
    ({"image": "evil/image:latest"}, "is not one of PYITE's"),
    ({"kind": "host"}, "is not one PYITE runs"),
    ({"startup-config": "/etc/passwd"}, "outside the lab's folders"),
])
def test_refused(lab, node, why):
    lines = found(lab, topo(**node))
    assert any(why in line for line in lines), lines


def test_a_symlinked_config_pointing_out_is_refused(lab, tmp_path):
    (tmp_path / "secret").write_text("x")
    (lab.path / "configs" / "r1.conf").unlink()
    (lab.path / "configs" / "r1.conf").symlink_to(tmp_path / "secret")
    assert any("outside" in line for line in found(lab, topo()))


def test_a_bound_folder_with_a_link_out_is_refused(lab, tmp_path):
    (lab.path / "configs" / "sub").mkdir()
    (lab.path / "configs" / "sub" / "x").symlink_to("/etc")
    assert any("links outside" in line for line in found(lab, topo(binds=["configs/sub:/x"])))


def test_host_links_and_extra_settings_are_refused(lab):
    t = topo()
    t["topology"]["links"].append({"endpoints": ["r1:eth2", "host:eth0"]})
    t["mgmt"] = {"network": "host"}
    lines = found(lab, t)
    assert any("host:eth0" in line for line in lines) and any("mgmt" in line for line in lines)


def test_stage_copies_binds_into_a_root_only_folder(lab):
    lab.write(topo(**{"startup-config": "configs/r1.conf"}))
    out = topopolicy.stage(lab)
    assert out == topopolicy.staged_topo(lab) and out.parent.stat().st_mode & 0o077 == 0
    staged = yaml.safe_load(out.read_text())["topology"]["nodes"]["r1"]
    src = staged["binds"][0].split(":")[0]
    assert Path(src).is_relative_to(topopolicy.STAGE) and Path(src).read_text() == "hostname r1\n"
    assert Path(staged["startup-config"]).is_relative_to(topopolicy.STAGE)
    (lab.path / "configs" / "r1.conf").write_text("changed after the check\n")
    assert Path(src).read_text() == "hostname r1\n"   # what was checked is what deploys


def test_stage_refuses_and_writes_nothing(lab):
    lab.write(topo(binds=["/:/host"]))
    with pytest.raises(topopolicy.PolicyError, match="outside"):
        topopolicy.stage(lab)
    assert not topopolicy.staged_topo(lab).exists()


def test_a_link_swapped_in_after_the_check_is_caught_at_the_copy(lab, tmp_path):
    roots = topopolicy._roots(lab, lab.topo_file)
    f = lab.path / "configs" / "late"
    f.symlink_to("/etc/hosts")
    with pytest.raises(topopolicy.PolicyError, match="outside"):
        topopolicy._copy(f, tmp_path / "dst", roots, [10**6, 10])


def test_an_allowed_pack_may_have_what_was_allowed_and_no_more(lab):
    t = topo(binds=["configs/r1.conf:/etc/frr/frr.conf", "/lib/modules:/lib/modules:ro"])
    lines = found(lab, t)
    assert lines and topopolicy.pack_of(lab) == "labs"
    with pytest.raises(topopolicy.PolicyError, match="labctl packs allow labs"):
        topopolicy.stage(lab)
    topopolicy.allow("labs", {lab.id: lines}, uid=0)
    staged = yaml.safe_load(topopolicy.stage(lab).read_text())["topology"]["nodes"]["r1"]["binds"]
    assert staged[1] == "/lib/modules:/lib/modules:ro" and Path(staged[0].split(":")[0]).is_relative_to(topopolicy.STAGE)
    lab.write(topo(binds=["/:/host"]))
    with pytest.raises(topopolicy.PolicyError, match="/:/host|bind /"):
        topopolicy.stage(lab)


def test_priv_clab_deploys_the_staged_copy_inside_the_helper(lab, monkeypatch):
    ran = []
    monkeypatch.setattr(core, "sh", lambda argv, **kw: ran.append(argv) or subprocess.CompletedProcess(argv, 0, "", ""))
    monkeypatch.setenv("PYITE_ROOT_HELPER", "off")
    lab.write(topo())
    priv.clab(lab, "deploy")
    assert ran[-1][3] == str(lab.topo_file)   # off: as before
    token = rootd.IN_HELPER.set(True)
    try:
        priv.clab(lab, "deploy")
        assert ran[-1][3] == str(topopolicy.staged_topo(lab))
        priv.clab(lab, "destroy")
        assert ran[-1][:4] == ["containerlab", "destroy", "-t", str(topopolicy.staged_topo(lab))]
    finally:
        rootd.IN_HELPER.reset(token)


def test_pack_allow_from_the_web_ui_can_be_turned_off(monkeypatch):
    from pyite import actions_rootd
    monkeypatch.setattr(core, "settings", lambda: {"pack_allow": "cli"})
    token = rootd.PEER_UID.set(os.getuid() or 1000)
    try:
        with pytest.raises(rootd.Refused, match="command line only"):
            actions_rootd.a_pack_allow({"pack": "acme"}, [], None)
    finally:
        rootd.PEER_UID.reset(token)

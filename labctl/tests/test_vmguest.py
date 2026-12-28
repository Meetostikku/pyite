"""Guest-VM lab nodes (ADR-0019): the `vm` kind, its image's pins, its resource default, and a lab's topology."""
import re
import subprocess
import sys
from pathlib import Path

import pytest

from pyite import clabsrc, core, resources

REPO = Path(__file__).resolve().parents[2]
IMG = REPO / "images/vmguest"


def _settings(tmp_path, monkeypatch, text):
    f = tmp_path / "settings.yaml"
    f.write_text(text)
    monkeypatch.setattr(core, "SETTINGS", f)
    monkeypatch.setattr(core, "_SETTINGS", (None, {}))


@pytest.fixture
def vmguest_on(tmp_path, monkeypatch):
    _settings(tmp_path, monkeypatch, "size: M\n")


def test_vm_kind_is_on_by_default(vmguest_on):
    """On by default (ADR-0019, the user's answer of Dec 21): no kinds_off line lists the guest-VM labs."""
    assert "vm" not in core.kinds_off()
    assert "hardening-selinux-guest" in {l.id for l in core.all_labs()}


def test_no_vmguest_greys_the_guest_vm_labs(tmp_path, monkeypatch):
    """--no-vmguest is the vmguest image set (Gitea #1487): its labs stay listed, greyed, and won't start."""
    _settings(tmp_path, monkeypatch, "kinds_off: [vm]\n")
    lab = core.find_lab("hardening-selinux-guest")
    assert lab.id in {l.id for l in core.all_labs()}
    assert core.kinds_missing(lab) == [] and core.sets_missing(lab) == ["vmguest"]
    with pytest.raises(core.LabError, match="needs the vmguest .*install.sh --add-areas vmguest"):
        core.deploy(lab)


def test_settings_script_leaves_vm_out_and_puts_it_back(tmp_path):
    f = tmp_path / "s.yaml"
    run = lambda *a: subprocess.run([sys.executable, str(REPO / "scripts/pyite-settings.py"), str(f), *a],
                                    capture_output=True, text=True)
    assert "Guest-VM nodes: included" in run().stdout
    run("vm", "off")
    assert "Guest-VM nodes: left out" in run().stdout
    assert core._load_yaml(f.read_text())["kinds_off"] == ["vm"]
    run("vm", "on")
    assert "kinds_off" not in (core._load_yaml(f.read_text()) or {})


def test_install_builds_vmguest_unless_left_out():
    install = (REPO / "scripts/install.sh").read_text()
    from pyite import imagesets
    spec = imagesets.load()
    assert spec["builds"]["vmguest"] == "vmguest"
    assert "vmguest" in imagesets.plan(spec, set())["build"]
    assert "vmguest" not in imagesets.plan(spec, imagesets.sets_off({"kinds_off": ["vm"]}, spec))["build"]
    assert "--no-vmguest) VMG=off" in install and '"$SETTINGS" vm "$VMG"' in install


def test_vm_kind_reaches_the_guest_through_pyite_vm():
    k = core.kinds()["vm"]
    assert k["clab_kind"] == "linux" and k["image"] == "pyite/vmguest:latest" and k["pull"] is False
    assert k["node"]["cmd"] == "pyite-vm start"
    # containerlab runs exec lines after the deploy and waits for them: the lab is up once the guest is
    assert k["node"]["exec"] == ["pyite-vm wait", "pyite-vm init"]
    assert k["run"] == ["pyite-vm", "root", "{cmd}"] and k["apply"] == ["pyite-vm", "root", "bash -s"]
    assert k["shell"] == ["pyite-vm", "ssh"]
    assert k["script"] == ["pyite-vm", "root", "bash -s"]   # solutions' .sh files run in the guest
    # no devices: line: a privileged node sees /dev/kvm when the VM has one, and a missing device would fail the deploy
    assert "devices" not in k["node"]


def test_install_builds_the_image_and_locks_list_it():
    assert "vmguest" in core._load_yaml((REPO / "images.yaml").read_text())["builds"]
    assert "vmguest" in (REPO / "scripts/dev/image-locks.sh").read_text()


def test_guest_image_is_pinned_by_versioned_name_and_sha256():
    df = (IMG / "Dockerfile").read_text()
    code = "\n".join(l for l in df.splitlines() if not l.lstrip().startswith("#"))
    assert "-latest" not in code
    assert re.search(r"^ARG ALMA=9\.9 ALMA_BUILD=\d{8}$", df, re.M)
    for arch in ("arm64", "amd64"):
        assert re.search(rf"^ARG ALMA_SHA256_{arch}=[0-9a-f]{{64}}$", df, re.M), arch
    assert "sha256sum -c" in df
    # every FROM is by digest
    assert all("@sha256:" in l for l in df.splitlines() if l.startswith("FROM "))


def test_guest_network_is_restricted_and_cloud_init_reads_only_the_seed():
    pv = (IMG / "pyite-vm").read_text()
    assert "restrict=on" in pv and "hostfwd=tcp:127.0.0.1:" in pv
    assert "serial=ds=nocloud" in pv
    assert "-accel" in pv and "kvm" in pv and "tcg" in pv


def test_pyite_vm_is_valid_bash():
    assert subprocess.run(["bash", "-n", str(IMG / "pyite-vm")]).returncode == 0


def test_resources_default_for_a_guest():
    assert resources.DEFAULT_MB["vm"] >= 600


def test_a_vm_node_config_runs_in_the_guest(vmguest_on):
    """config: binds the file at /pyite-init.sh, which `pyite-vm init` runs in the guest; nothing runs it in
    the container (no extra exec line), and reading the .clab.yml back gives config: again."""
    lab = core.find_lab("hardening-selinux-guest")
    assert lab.nodes["srv1"]["kind"] == "vm"
    topo, _ = clabsrc.build(lab, clabsrc.topo_dir(lab))
    n = topo["topology"]["nodes"]["srv1"]
    assert n["binds"] == ["configs/srv1.sh:/pyite-init.sh:ro"]
    assert "exec" not in n
    g = topo["topology"]["groups"]["vm"]
    assert g["exec"][:2] == ["pyite-vm wait", "pyite-vm init"]
    back = clabsrc.topology(lab.clab_source)["nodes"]["srv1"]
    assert back["kind"] == "vm" and back["config"] == "srv1.sh"


def test_a_vm_solution_script_runs_in_the_guest(vmguest_on, monkeypatch):
    lab = core.find_lab("hardening-selinux-guest")
    seen = []
    monkeypatch.setattr(core, "sh", lambda argv, **kw: seen.append(argv) or subprocess.CompletedProcess(argv, 0, "", ""))
    core.apply_config(lab, "srv1", "getenforce\n", shell=True)
    assert seen[0][-3:] == ["pyite-vm", "root", "bash -s"]

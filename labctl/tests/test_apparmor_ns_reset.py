"""post_destroy removes the AppArmor namespaces of lab nodes that are gone (32-linux-security): containerlab's
destroy gives a node's systemd no time to remove its own, and the namespace lives in the VM's kernel."""
from types import SimpleNamespace

from pyite import core


def _setup(tmp_path, monkeypatch, nss, alive):
    root = tmp_path / "apparmor"
    nsdir = root / "policy" / "namespaces"
    nsdir.mkdir(parents=True)
    for n in nss:
        (nsdir / n).mkdir()
    monkeypatch.setattr(core, "AA_NS_DIR", nsdir)
    monkeypatch.setattr(core, "sh", lambda cmd, **kw: SimpleNamespace(returncode=0, stdout="\n".join(alive), stderr=""))
    return root


def test_only_namespaces_of_gone_nodes_are_removed(tmp_path, monkeypatch):
    root = _setup(tmp_path, monkeypatch, ["pyite-nf-a--lab-srv1", "pyite-nf-a--lab-ws1", "other-ns"], ["nf-a--lab-ws1"])
    assert core.apparmor_ns_reset() == ["pyite-nf-a--lab-srv1"]
    assert (root / ".remove").read_text() == ":pyite-nf-a--lab-srv1:"


def test_nothing_to_do_without_apparmor(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "AA_NS_DIR", tmp_path / "missing")
    assert core.apparmor_ns_reset() == []


def test_nothing_is_removed_when_docker_cannot_list_containers(tmp_path, monkeypatch):
    root = _setup(tmp_path, monkeypatch, ["pyite-nf-a--lab-srv1"], [])
    monkeypatch.setattr(core, "sh", lambda cmd, **kw: SimpleNamespace(returncode=1, stdout="", stderr="no docker"))
    assert core.apparmor_ns_reset() == []
    assert not (root / ".remove").exists()


def test_post_destroy_reports_what_it_removed(tmp_path, monkeypatch):
    _setup(tmp_path, monkeypatch, ["pyite-nf-a--lab-srv1"], [])
    monkeypatch.setattr(core, "clock_reset", lambda: None)
    monkeypatch.setattr(core, "disks_release", lambda lab: "")   # tested on its own in test_disks_release.py
    monkeypatch.setattr(core, "RUN_DIR", tmp_path / "run")
    lab = SimpleNamespace(id="lab", clab_name="a--lab", run_dir=tmp_path / "run" / "lab")
    monkeypatch.setattr("pyite.history.stop", lambda lab: None)
    assert "pyite-nf-a--lab-srv1" in core.post_destroy(lab)

"""labctl stop left a container behind when its NFS server, in the same lab, went first (Gitea #866): before
containerlab destroy, the NFS mounts in the lab's running containers are unmounted. /proc and docker are faked."""
import subprocess

from pyite import core


def test_clients_unmount_then_servers_stop(tmp_path, monkeypatch):
    lab = core.find_lab("switching-lacp-lldp-lldp-frr")
    monkeypatch.setattr(core, "PROC", tmp_path)
    monkeypatch.setattr(core, "_lab_containers", lambda lab: {"srv1": "running", "nas1": "running", "old": "exited"})
    for pid, fs in ((101, "nfs4"), (102, "nfsd")):
        (tmp_path / str(pid)).mkdir()
        (tmp_path / str(pid) / "mounts").write_text(f"overlay / overlay rw 0 0\nx /mnt/x {fs} rw 0 0\n")
    calls = []

    def sh(cmd, timeout=600, check=False, input=None):
        calls.append(cmd)
        out = "/srv1 101\n/nas1 102\n" if cmd[:2] == ["docker", "inspect"] else ""
        return subprocess.CompletedProcess(cmd, 0, out, "")
    monkeypatch.setattr(core, "sh", sh)
    note = core.nfs_unmount(lab)
    assert calls[0][-2:] == ["srv1", "nas1"]   # running containers only
    assert calls[1:] == [["docker", "exec", "srv1", "umount", "-a", "-f", "-l", "-t", "nfs,nfs4"],   # clients first
                         ["docker", "exec", "nas1", "rpc.nfsd", "0"]]                            # then the server
    assert "unmounted NFS in srv1" in note and "stopped the NFS server in nas1" in note


def test_a_lab_with_nothing_running_costs_nothing(monkeypatch):
    lab = core.find_lab("switching-lacp-lldp-lldp-frr")
    monkeypatch.setattr(core, "_lab_containers", lambda lab: {"old": "exited"})
    monkeypatch.setattr(core, "sh", lambda *a, **k: (_ for _ in ()).throw(AssertionError("no docker call")))
    assert core.nfs_unmount(lab) == ""

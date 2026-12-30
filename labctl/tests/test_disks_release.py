"""A stopped storage lab left its loop devices, LVM volumes and swap attached to the VM (Gitea #846): post_destroy
releases the devices whose backing file sits in a folder named after one of the lab's containers, and what is
built on them, and leaves every other lab's devices alone. /sys/block and /proc/swaps are faked here."""
import subprocess
from pathlib import Path

import pytest

from pyite import core


class Run:
    """Stands in for `sh`: records the commands and detaches a loop device in the fake /sys when told to."""

    def __init__(self, sysblock, swap=(), fs=None, gone=()):
        self.sysblock, self.swap, self.fs, self.calls = sysblock, set(swap), fs or {}, []
        self.gone = set(gone)   # containers Docker has no record of

    def __call__(self, cmd, timeout=600, check=False, input=None):
        self.calls.append(cmd)
        if cmd[:3] == ["docker", "container", "inspect"]:
            names = cmd[5:]
            out = "".join(f"/{n}\n" for n in names if n not in self.gone)
            err = "".join(f"Error response from daemon: No such container: {n}\n" for n in names if n in self.gone)
            return subprocess.CompletedProcess(cmd, 1 if err else 0, out, err)
        if cmd[:2] == ["losetup", "-d"]:
            (self.sysblock / cmd[2].removeprefix("/dev/") / "loop" / "backing_file").unlink()
        if cmd[0] == "blkid":   # what signature the device holds
            kind = "swap" if cmd[-1] in self.swap else "ext4" if cmd[-1] in self.fs else ""
            return subprocess.CompletedProcess(cmd, 0, kind + "\n" if kind else "", "")
        if cmd[0] == "mount":   # the file system's files appear in the folder
            for f in self.fs.get(cmd[-2], ()):
                (Path(cmd[-1]) / f).write_text("")
        if cmd[0] == "umount":
            for f in Path(cmd[-1]).iterdir():
                f.unlink()
        return subprocess.CompletedProcess(cmd, 0, "", "")


def loop(sysblock, n, backing, parts=0):
    d = sysblock / f"loop{n}"
    (d / "loop").mkdir(parents=True)
    (d / "holders").mkdir()
    (d / "loop" / "backing_file").write_text(backing + "\n")
    for p in range(1, parts + 1):
        (d / f"loop{n}p{p}" / "holders").mkdir(parents=True)
    return d


def dm(sysblock, n, name, on, uuid=""):
    """A device-mapper volume dm-N called name, built on the devices `on` (paths of their folders)."""
    d = sysblock / f"dm-{n}"
    (d / "dm").mkdir(parents=True)
    (d / "holders").mkdir()
    (d / "dm" / "name").write_text(name + "\n")
    (d / "dm" / "uuid").write_text(uuid + "\n")
    for dev in on:
        (dev / "holders" / f"dm-{n}").touch()


@pytest.fixture
def labs(tmp_path, monkeypatch):
    sysblock = tmp_path / "sys-block"
    sysblock.mkdir()
    monkeypatch.setattr(core, "SYS_BLOCK", sysblock)
    monkeypatch.setattr(core, "PROC_SWAPS", tmp_path / "swaps")
    monkeypatch.setattr(core, "SWAP_MOUNT_DIR", tmp_path)
    run = Run(sysblock, swap={"/dev/loop0p2", "/dev/loop1"})
    monkeypatch.setattr(core, "sh", run)
    mine = core.find_lab("switching-lacp-lldp-lldp-frr")
    other = next(lab for lab in core.all_labs() if lab.clab_name != mine.clab_name and lab.nodes and not lab.reading)
    return sysblock, run, mine, other


def test_only_this_labs_devices_are_released(labs):
    sysblock, run, mine, other = labs
    c, o = mine.containers()[0], other.containers()[0]
    l0 = loop(sysblock, 0, f"{core.DISKS_DIR}/{c}/sdb.img", parts=2)           # this lab: partitions, LVM, swap
    loop(sysblock, 1, f"{core.DISKS_DIR}/{o}/sdb.img")                          # another lab's disk
    loop(sysblock, 2, f"{core.DISKS_DIR}/{c}0/sdb.img")                         # a name that only starts like it
    loop(sysblock, 3, "/home/someone/disk.img")                                 # not a lab's at all
    (sysblock / "loop4" / "loop").mkdir(parents=True)                           # a loop device nobody uses
    dm(sysblock, 0, "vgweb-web-real", [l0 / "loop0p1"])
    dm(sysblock, 1, "vgweb-web", [sysblock / "dm-0"])                            # the origin, on -real
    dm(sysblock, 2, "vgweb-snap", [sysblock / "dm-0"])                           # its snapshot
    dm(sysblock, 3, "vgother-data", [sysblock / "loop1"])
    # as the containers named them: this lab's /dev/sdb2 is loop0p2, the other lab's /dev/sdb is loop1
    core.PROC_SWAPS.write_text("Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n"
                               "/sdb2                                   partition\t65532\t\t0\t\t-2\n"
                               "/sdb                                    partition\t65532\t\t0\t\t-3\n")
    note = core.disks_release(mine)
    assert [c for c in run.calls if c[0] == "swapoff"] == [["swapoff", "/dev/loop0p2"]]
    assert not any(c[0] == "blkid" and c[-1] in ("/dev/loop1", "/dev/loop2", "/dev/loop3") for c in run.calls)
    removed = [c[3] for c in run.calls if c[:2] == ["dmsetup", "remove"]]
    assert set(removed) == {"vgweb-web-real", "vgweb-web", "vgweb-snap"}
    assert removed.index("vgweb-web-real") > max(removed.index("vgweb-web"), removed.index("vgweb-snap"))
    assert [c for c in run.calls if c[0] == "losetup"] == [["losetup", "-d", "/dev/loop0"]]
    assert "/dev/loop0" in note and "still attached" not in note


def test_a_lab_without_disks_does_nothing(labs):
    sysblock, run, mine, other = labs
    loop(sysblock, 1, f"{core.DISKS_DIR}/{other.containers()[0]}/sdb.img")
    assert core.disks_release(mine) == "" and run.calls == []


def test_a_deleted_backing_file_still_matches(labs):
    sysblock, run, mine, other = labs
    loop(sysblock, 5, f"{core.DISKS_DIR}/{mine.containers()[-1]}/sdc.img (deleted)")
    core.disks_release(mine)
    assert run.calls == [["losetup", "-d", "/dev/loop5"]]   # no swap on: no device is even asked


def test_post_destroy_releases_the_disks(labs, tmp_path, monkeypatch):
    sysblock, run, mine, other = labs
    monkeypatch.setattr(core, "RUN_DIR", tmp_path / "run")
    monkeypatch.setattr(core, "clock_reset", lambda: None)
    from pyite import history
    monkeypatch.setattr(history, "stop", lambda lab: None)
    loop(sysblock, 0, f"{core.DISKS_DIR}/{mine.containers()[0]}/sdb.img")
    assert "released the disks" in core.post_destroy(mine)
    assert core.post_destroy(mine) == ""   # twice is fine: nothing left


def test_a_swap_file_on_the_labs_disk_is_turned_off(labs, tmp_path):
    """A swap file outlives the container's mounts and holds its file system, and the loop device, open: /proc/swaps
    names it from that file system's root. Measured in the VM: mounting the file system again finds it."""
    sysblock, run, mine, other = labs
    run.fs = {"/dev/loop0p1": ["swapfile"]}
    loop(sysblock, 0, f"{core.DISKS_DIR}/{mine.containers()[0]}/sdb.img", parts=1)
    core.PROC_SWAPS.write_text("Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n"
                               "/swapfile                               file\t\t8188\t\t0\t\t-2\n"
                               "/other-labs-swapfile                    file\t\t8188\t\t0\t\t-3\n")
    note = core.disks_release(mine)
    mounts = [c for c in run.calls if c[0] == "mount"]
    assert len(mounts) == 1 and mounts[0][-2] == "/dev/loop0p1"
    d = mounts[0][-1]
    assert [c for c in run.calls if c[0] == "swapoff"] == [["swapoff", f"{d}/swapfile"]]
    assert run.calls.index(["umount", d]) < run.calls.index(["losetup", "-d", "/dev/loop0"])
    assert "loop0p1:/swapfile" in note and not Path(d).exists()


def test_a_merged_snapshots_leftover_goes_too(labs):
    """Measured in the VM: after lvconvert --merge, vgoffice-websnap stayed behind as an error target built on
    nothing. It shares the LVM-<volume group UUID> start of its UUID with the lab's other volumes."""
    sysblock, run, mine, other = labs
    vg, vg2 = "LVM-" + "a" * 32, "LVM-" + "b" * 32
    l0 = loop(sysblock, 0, f"{core.DISKS_DIR}/{mine.containers()[0]}/sdb.img")
    l1 = loop(sysblock, 1, f"{core.DISKS_DIR}/{other.containers()[0]}/sdb.img")
    dm(sysblock, 0, "vgoffice-web", [l0], vg + "w" * 32)
    dm(sysblock, 3, "vgoffice-websnap", [], vg + "s" * 32)                      # the leftover
    dm(sysblock, 4, "vgother-data", [l1], vg2 + "d" * 32)
    dm(sysblock, 5, "vgother-old", [], vg2 + "o" * 32)                          # another lab's: stays
    dm(sysblock, 6, "plain", [])                                                # not LVM's: stays
    core.disks_release(mine)
    removed = [c[3] for c in run.calls if c[:2] == ["dmsetup", "remove"]]
    assert sorted(removed) == ["vgoffice-web", "vgoffice-websnap"]


def test_a_raid_array_on_the_labs_disks_is_stopped(labs, monkeypatch):
    """Gitea #1855: a RAID 1 on two of the lab's disks, LUKS on the array. The encrypted volume goes first (dmsetup),
    then the array is stopped through md's array_state (md(4)), then the loop devices are detached."""
    sysblock, run, mine, other = labs
    c = mine.containers()[0]
    l0 = loop(sysblock, 0, f"{core.DISKS_DIR}/{c}/sdb.img")
    l1 = loop(sysblock, 1, f"{core.DISKS_DIR}/{c}/sdc.img")
    md = sysblock / "md127"
    (md / "md").mkdir(parents=True)
    (md / "holders").mkdir()
    state = md / "md" / "array_state"
    state.write_text("clean\n")
    for d in (l0, l1):
        (d / "holders" / "md127").touch()
    dm(sysblock, 0, "officesafe", [md])
    seen = []

    def watch(cmd, **kw):   # the array's state when each command runs
        seen.append((cmd[0], state.read_text().strip()))
        return run(cmd, **kw)
    monkeypatch.setattr(core, "sh", watch)
    note = core.disks_release(mine)
    assert seen[0] == ("dmsetup", "clean")                     # the encrypted volume on the array first
    assert [s for cmd, s in seen if cmd == "losetup"] == ["clear", "clear"]   # array stopped before the disks go
    assert [c for c in run.calls if c[0] == "dmsetup"] == [["dmsetup", "remove", "--retry", "officesafe"]]
    assert "/dev/md127" in note and "/dev/loop1" in note


def raid(sysblock, n, on):
    """An md RAID array mdN on the devices `on`, active."""
    md = sysblock / f"md{n}"
    (md / "md").mkdir(parents=True)
    (md / "holders").mkdir()
    (md / "md" / "array_state").write_text("clean\n")
    for d in on:
        (d / "holders" / f"md{n}").touch()
    return md / "md" / "array_state"


def test_a_gone_labs_raid_array_and_disks_are_released(labs):
    """Gitea #2803: a killed test run's storage lab was removed with containerlab destroy, not labctl stop, and its
    RAID 1 (srv1:office) stayed on loop0-loop3; the next run's array name found the old one. Any later start or
    stop releases the disks of a container Docker no longer has, and only those."""
    sysblock, run, mine, other = labs
    gone, alive = "nf-ms6zi--storage-protect-srv1", other.containers()[0]
    run.gone = {gone}
    ls = [loop(sysblock, i, f"{core.DISKS_DIR}/{gone}/sd{c}.img (deleted)") for i, c in enumerate("bcde")]
    state = raid(sysblock, 125, ls)
    loop(sysblock, 4, f"{core.DISKS_DIR}/{alive}/sdb.img")          # a running lab's disk: stays
    loop(sysblock, 5, "/home/someone/disk.img")                      # not a lab's at all: stays
    assert core.orphan_loops() == ["loop0", "loop1", "loop2", "loop3"]
    note = core.orphan_disks_release()
    assert state.read_text().strip() == "clear"                      # the array stopped, then its disks detached
    assert [c[2] for c in run.calls if c[0] == "losetup"] == ["/dev/loop0", "/dev/loop1", "/dev/loop2", "/dev/loop3"]
    assert "/dev/md125" in note and "still attached" not in note
    assert (sysblock / "loop4" / "loop" / "backing_file").exists() and (sysblock / "loop5" / "loop" / "backing_file").exists()
    assert core.orphan_disks_release() == ""                          # nothing left: twice is fine


def test_no_answer_from_docker_releases_nothing(labs):
    """Only Docker saying a container is gone counts: a failed or empty answer leaves every disk alone."""
    sysblock, run, mine, other = labs
    loop(sysblock, 0, f"{core.DISKS_DIR}/nf-somewhere-srv1/sdb.img")
    assert core.orphan_loops() == [] and core.orphan_disks_release() == ""
    assert not [c for c in run.calls if c[0] == "losetup"]
    run.calls.clear()
    (sysblock / "loop0" / "loop" / "backing_file").unlink()
    assert core.orphan_loops() == [] and run.calls == []              # no lab disks: Docker isn't even asked

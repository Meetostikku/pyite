"""The capture panel's Export these packets and Wireshark routes (#817): tshark writes the packets it prints,
one pcapng per capture under .run/<lab>/captures/ (the newest kept), and how to watch a link in Wireshark."""
import os
import types

import pytest

from pyite import core


def fake_lab(tmp_path):
    return types.SimpleNamespace(id="tcp-x", clab_name="tcp-x", run_dir=tmp_path / "tcp-x", nodes={"r1": {"kind": "frr"}})


def test_tshark_writes_what_it_prints(monkeypatch, tmp_path):
    monkeypatch.setattr(core, "pid", lambda lab, node: 7)
    f = tmp_path / "c.pcapng"
    a = core.tshark_argv(None, "r1", "eth2", "icmp", "auto", save=f)
    assert a[a.index("-w") + 1] == str(f) and "-P" in a        # -P: still print while writing
    assert "-w" not in core.tshark_argv(None, "r1", "eth2", "icmp")


def test_capture_file_ids_and_keeping_the_newest(tmp_path):
    lab = fake_lab(tmp_path)
    for bad in ("", "../x", "ABC12345", "short", "a" * 33, "a b c d e"):
        with pytest.raises(core.LabError):
            core.capture_file(lab, bad)
    d = lab.run_dir / "captures"
    d.mkdir(parents=True)
    for i in range(core.CAPTURE_KEEP + 3):
        f = d / f"{i:08d}.pcapng"
        f.write_bytes(b"x")
        os.utime(f, (1000 + i, 1000 + i))
    new = core.capture_file(lab, "feedfacecafe0001", new=True)
    assert new == d / "feedfacecafe0001.pcapng"
    left = sorted(p.name for p in d.glob("*.pcapng"))
    assert len(left) == core.CAPTURE_KEEP - 1                 # room for the new one
    assert left[0] == f"{4:08d}.pcapng"                       # the oldest went first
    assert core.capture_file(lab, "feedfacecafe0001") == new  # reading makes no room


def test_wireshark_routes_name_the_lab_not_a_path(tmp_path):
    r = core.wireshark_routes(fake_lab(tmp_path), "r1", "eth2")
    assert r["command"] == "containerlab capture --name tcp-x --target r1:eth2 -w -"
    assert r["lima"].startswith("limactl shell pyite -- containerlab capture --name tcp-x") and r["lima"].endswith("-k -i -")
    assert r["ssh"].startswith("ssh <pyite-host> containerlab capture") and "wireshark -k -i -" in r["ssh"]
    for node, ifc in (("r9", "eth2"), ("r1", "eth2; reboot"), ("r1", "")):
        with pytest.raises(core.LabError):
            core.wireshark_routes(fake_lab(tmp_path), node, ifc)

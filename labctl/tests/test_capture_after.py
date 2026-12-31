"""labctl capture --after <task>: solve up to a task, then save a pcap (Q71)."""
import struct
import subprocess
import sys
import types

import pytest

from pyite import cli, core, priv
from pyite.core import LabError

HDR = struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1)


def _rec(payload: bytes) -> bytes:
    return struct.pack("<IIII", 1, 0, len(payload), len(payload)) + payload


def _args(**kw):
    base = dict(lab="L", node="r1", iface=None, filter=None, bpf=None, write=None, count=0, seconds=0,
                after=None, during=False)
    base.update(kw)
    return types.SimpleNamespace(**base)


def test_target_forms():
    assert cli._capture_target(_args(node="r1", iface="e1-1")) == ("r1", "e1-1", "")
    assert cli._capture_target(_args(node="r1:e1-1")) == ("r1", "e1-1", "")
    assert cli._capture_target(_args(node="r1:e1-1", iface="tcp port 179")) == ("r1", "e1-1", "tcp port 179")
    assert cli._capture_target(_args(node="r1:e1-1", bpf="proto 89")) == ("r1", "e1-1", "proto 89")
    with pytest.raises(LabError):
        cli._capture_target(_args(node="r1"))
    with pytest.raises(LabError):
        cli._capture_target(_args(node="r1:e1-1", iface="tcp", bpf="udp"))


def test_solve_steps(monkeypatch):
    lab = types.SimpleNamespace(id="L")
    monkeypatch.setattr(core, "solution_tasks", lambda l: {1: [], 2: [], 4: []})
    assert cli._solve_steps(lab, "2") == [1, 2]
    assert cli._solve_steps(lab, "3") == [1, 2]
    assert cli._solve_steps(lab, "9") == [1, 2, 4]
    assert cli._solve_steps(lab, "all") == [None]
    with pytest.raises(LabError):
        cli._solve_steps(lab, "0")
    with pytest.raises(LabError):
        cli._solve_steps(lab, "two")
    monkeypatch.setattr(core, "solution_tasks", lambda l: {})
    with pytest.raises(LabError, match="--after all"):
        cli._solve_steps(lab, "1")


def test_pcap_count(tmp_path):
    p = tmp_path / "x.pcap"
    p.write_bytes(b"")
    assert cli.pcap_count(p) == 0
    p.write_bytes(HDR)
    assert cli.pcap_count(p) == 0
    p.write_bytes(HDR + _rec(b"a" * 60) + _rec(b"b" * 42) + _rec(b"c" * 30)[:20])   # last one cut off
    assert cli.pcap_count(p) == 2
    p.write_bytes(b"not a pcap at all, really not")
    with pytest.raises(ValueError):
        cli.pcap_count(p)


# A stand-in for tcpdump -w -: says it is listening, writes the pcap header, then one packet per solve
# step the test logged before it started plus one after, then waits to be stopped.
FAKE = r'''
import sys, struct, time, os
log = sys.argv[1]
sys.stdout.buffer.write(struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1)); sys.stdout.flush()
open(log, "a").write("capture-start\n")
sys.stderr.write("listening on e1-1, link-type EN10MB\n"); sys.stderr.flush()
rec = lambda: sys.stdout.buffer.write(struct.pack("<IIII", 1, 0, 60, 60) + b"x" * 60)
rec(); sys.stdout.flush()
time.sleep(30)
'''


@pytest.fixture
def fake(monkeypatch, tmp_path):
    log = tmp_path / "log"
    log.write_text("")
    script = tmp_path / "fake_tcpdump.py"
    script.write_text(FAKE)
    lab = types.SimpleNamespace(id="L", run_dir=tmp_path / "run")
    monkeypatch.setattr(core, "find_lab", lambda name: lab)
    monkeypatch.setattr(core, "solution_tasks", lambda l: {1: [], 2: [], 3: []})
    monkeypatch.setattr(priv, "capture_open", lambda l, n, i, tool, bpf="", pcap=False, count=0, **popen:
                        subprocess.Popen([sys.executable, str(script), str(log)], **popen))

    def solve(l, task=None):
        with open(log, "a") as f:
            f.write(f"solve {task}\n")
        return [(f"task{task}/r1.conf", types.SimpleNamespace(returncode=0, stdout="", stderr=""))]
    monkeypatch.setattr(core, "solve", solve)
    return types.SimpleNamespace(log=log, lab=lab)


def test_after_solves_then_captures(fake, capsys):
    assert cli.cmd_capture(_args(node="r1:e1-1", after="2", seconds=1)) == 0
    assert fake.log.read_text().split("\n")[:3] == ["solve 1", "solve 2", "capture-start"]
    pcaps = list((fake.lab.run_dir / "captures").glob("r1_e1-1_after2_*.pcap"))
    assert len(pcaps) == 1 and cli.pcap_count(pcaps[0]) == 1
    assert "1 packet in" in capsys.readouterr().out


def test_during_captures_first(fake, tmp_path):
    out = tmp_path / "o.pcap"
    assert cli.cmd_capture(_args(node="r1", iface="e1-1", after="1", during=True, seconds=1, write=str(out))) == 0
    assert fake.log.read_text().split("\n")[:2] == ["capture-start", "solve 1"]
    assert cli.pcap_count(out) == 1


def test_failed_step_does_not_capture(fake, monkeypatch):
    monkeypatch.setattr(core, "solve", lambda l, task=None:
                        [("task1/r1.conf", types.SimpleNamespace(returncode=1, stdout="", stderr="bad"))])
    assert cli.cmd_capture(_args(node="r1:e1-1", after="1", seconds=1)) == 1
    assert "capture-start" not in fake.log.read_text()


def test_during_needs_after(fake):
    with pytest.raises(LabError):
        cli.cmd_capture(_args(node="r1:e1-1", during=True))

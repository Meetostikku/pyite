"""Resource meter follow-ups (ROADMAP §2): flow history's disk use, the capture count, and the VM's numbers."""
import os
from pathlib import Path

from pyite import core, history, resources


class _Lab:
    def __init__(self, run_dir: Path):
        self.id = run_dir.name
        self.run_dir = run_dir


def _rings(run_dir: Path, sizes: dict) -> None:
    for rel, n in sizes.items():
        f = run_dir / "history" / rel
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_bytes(b"x" * n)


def test_disk_bytes_counts_ring_files_only(tmp_path):
    d = tmp_path / "ospf"
    _rings(d, {"r1_eth1/cp.pcap0": 1000, "r1_eth1/bulk.pcap1": 500, "r2_eth1/data.pcap0": 250})
    (d / "history" / "recorder.log").write_text("not a ring")
    assert history.disk_bytes(d) == 1750
    assert history.disk_bytes(tmp_path / "never-ran") == 0


def test_stop_records_the_total_and_start_forgets_it(tmp_path, monkeypatch):
    monkeypatch.setattr(history, "recorder_pids", lambda *a, **k: [])
    lab = _Lab(tmp_path / "bgp")
    _rings(lab.run_dir, {"a/cp.pcap0": 4096})
    history.stop(lab)
    assert history.recorded_sizes(tmp_path) == {"bgp": 4096}
    history.stop(lab)                      # destroy and post_destroy both stop: same answer, one entry
    assert history.recorded_sizes(tmp_path) == {"bgp": 4096}
    history.clear(lab)                     # the next start deletes the files: the entry goes too
    assert history.recorded_sizes(tmp_path) == {}


def test_stop_of_a_lab_without_history_writes_nothing(tmp_path, monkeypatch):
    monkeypatch.setattr(history, "recorder_pids", lambda *a, **k: [])
    history.stop(_Lab(tmp_path / "plain"))
    assert not (tmp_path / history.SIZES_NAME).exists()


def test_history_disk_scans_running_labs_at_most_every_30_s(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(resources, "_hist", {"t": 0.0, "labs": frozenset(), "running": {}, "recorders": {}})
    _rings(tmp_path / "up", {"l/cp.pcap0": 3 * 2**20})
    history.note_sizes(tmp_path, {"old": 5 * 2**20, "up": 9 * 2**20, "_all": True})   # "up" is running again
    calls = []
    real = history.disk_bytes
    monkeypatch.setattr(history, "disk_bytes", lambda d: calls.append(d) or real(d))
    h = resources.history_disk({"up"}, now=1000.0)
    assert h["running"] == {"up": 3.0} and h["running_mb"] == 3.0
    assert (h["stopped_mb"], h["stopped_labs"], h["counting"]) == (5.0, 1, False)   # a running lab isn't "stopped"
    resources.history_disk({"up"}, now=1020.0)
    assert len(calls) == 1                 # 20 s later: the last scan stands
    resources.history_disk({"up"}, now=1031.0)
    assert len(calls) == 2
    resources.history_disk({"up", "new"}, now=1032.0)
    assert len(calls) == 4                 # a lab started: scanned now, not in 30 s


def test_backfill_adds_older_labs_once(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(resources, "_backfill", {"thread": None})
    _rings(tmp_path / "a", {"x/cp.pcap0": 2**20})
    _rings(tmp_path / "b", {"x/cp.pcap0": 2**20})
    (tmp_path / "empty").mkdir()
    resources._start_backfill({"b"})       # b is running: the meter scans it itself
    resources._backfill["thread"].join()
    assert history.recorded_sizes(tmp_path) == {"a": 2**20, "_all": True}


def _proc(root: Path, pid: int, argv: list, rss_kb: int = 1024, netns: str = "net:[1]") -> None:
    d = root / str(pid)
    (d / "ns").mkdir(parents=True)
    (d / "cmdline").write_bytes(b"\0".join(a.encode() for a in argv) + b"\0")
    (d / "status").write_text(f"Name:\tx\nVmRSS:\t{rss_kb} kB\n")
    os.symlink(netns, d / "ns" / "net")


def test_procs_counts_tcpdump_and_tells_captures_apart(tmp_path):
    _proc(tmp_path, 10, ["python3", "/pyite/labctl/pyite/ui_server.py"], 50 * 1024)
    _proc(tmp_path, 11, ["python3", "/pyite/labctl/pyite/recorder.py", "ospf"], 30 * 1024)
    _proc(tmp_path, 12, ["tcpdump", "-i", "eth1", "-U", "-nn", "-w", "-"], 7 * 1024, "net:[42]")   # #2869
    _proc(tmp_path, 13, ["tshark", "-l", "-n", "-Q", "-i", "eth2", "-P", "-d", "tcp.port==11019,bmp"], 20 * 1024)
    _proc(tmp_path, 14, ["tshark", "-r", "/pyite/.run/ospf/history/a/cp.pcap0", "-n"], 10 * 1024)   # a reader
    _proc(tmp_path, 15, ["tcpdump", "-i", "lo", "-ddd", "arp"], 1024)                                 # compiles a filter
    _proc(tmp_path, 16, ["sleep", "100"], 99 * 1024)                                                   # not PYITE's
    (tmp_path / "self").mkdir()
    mb, caps = resources._procs(str(tmp_path))
    assert mb == 50 + 30 + 7 + 20 + 10 + 1
    assert caps["recorders"] == [11]
    assert sorted((c["tool"], c["iface"], c["netns"]) for c in caps["live"]) == [
        ("tcpdump", "eth1", "net:[42]"), ("tshark", "eth2", "net:[1]")]


def test_vm_info_names_the_host_tool_and_new_disk(monkeypatch):
    monkeypatch.setattr(resources, "_meminfo", lambda: {"MemTotal": 15956})
    monkeypatch.setattr(os, "uname", lambda: os.uname_result(("Linux", "lima-pyite", "", "", "")))
    v = resources.vm_info(115.2)
    assert (v["mem_gb"], v["disk_gb"], v["name"], v["tool"], v["new_disk_gb"]) == (16, 115, "pyite", "lima", 60)
    assert [s["name"] for s in v["sizes"]] == ["S", "M", "L", "XL", "XXL"]

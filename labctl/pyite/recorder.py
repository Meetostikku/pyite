"""The flow-history recorder: one process per running lab, recording every link (ICD §8.7).

It writes the same ring files the per-link tcpdumps used to write (history.py reads them with tshark):

  .run/<lab>/history/<link>/cp.pcap0..3     control plane, always on: history.CP_FILTER, compiled by
                                            tcpdump once and attached to each link's socket
  .run/<lab>/history/<link>/bulk.pcap0..1   bulk one-way streams, always on: history.BULK_FILTER (syslog,
                                            NetFlow, IPFIX), a ring of their own (#1482)
  .run/<lab>/history/<link>/data.pcap0..1   every frame's first 128 bytes, while history.record()
                                            has asked for it (until the time in data.until)

One process with a socket per link costs about 30 MB; a tcpdump per link cost about 7 MB each.
Run detached by history.ensure():  python3 .../pyite/recorder.py <lab id> [<PYITE_LAB_PREFIX>]
"""
from __future__ import annotations

import errno
import os
import select
import signal
import struct
import sys
import time
from pathlib import Path

if __package__ in (None, ""):   # run as a script: import the package next to it
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from pyite import capture, core, history  # noqa: E402

RETRY = 10.0        # seconds between attempts to open links that aren't capturable yet (node starting)
GIVE_UP = 120.0     # exit after this long with no link open (the lab is gone)


class Ring:
    """tcpdump -C <mb> -W <files> -w <base>: pcap files base0..N-1, the oldest overwritten."""
    def __init__(self, base: Path, mb: int, files: int, snap: int):
        self.base, self.limit, self.files, self.snap = base, mb * 1_000_000, files, snap
        self.i, self.f = -1, None
        self._next()

    def _next(self):
        if self.f:
            self.f.close()
        self.i = (self.i + 1) % self.files
        self.f = open(f"{self.base}{self.i}", "wb")
        self.f.write(struct.pack("IHHiIII", 0xA1B23C4D, 2, 4, 0, 0, self.snap, 1))   # nanosecond pcap, Ethernet
        self.size = 24

    def write(self, frame: bytes, ts: float, length: int):
        if self.size >= self.limit:
            self._next()
        sec = int(ts)
        rec = struct.pack("IIII", sec, int((ts - sec) * 1e9), len(frame), length) + frame
        self.f.write(rec)
        self.f.flush()
        self.size += len(rec)

    def close(self):
        if self.f:
            self.f.close()
            self.f = None


def _ring_args(ring: tuple) -> tuple[int, int]:
    return int(ring[1]), int(ring[3])     # ("-C", "1", "-W", "4")


class Recorder:
    def __init__(self, lab: core.Lab):
        self.lab = lab
        self.dir = history._dir(lab)
        self.bpf = capture.compile_filter(history.CP_FILTER)
        self.conv = {l.id for l in history.conv_links(lab)}
        self.conv_bpf = capture.compile_filter(history.CONV_FILTER) if self.conv else None
        self.bulk_bpf = capture.compile_filter(history.BULK_FILTER) if history.BULK_FILTER else None
        self.socks: dict = {}           # socket -> (link, kind, ring)
        self.open_cp: set = set()       # link ids with a control-plane socket
        self.data_until = 0.0
        self.pids: dict = {}
        self.running = True

    def _pid(self, node: str) -> int:
        p = self.pids.get(node)
        if p and os.path.exists(f"/proc/{p}"):
            return p
        p = self.pids[node] = core.pid(self.lab, node)
        return p

    def _open(self, link, kind: str):
        d = self.dir / history._safe(link)
        d.mkdir(parents=True, exist_ok=True)
        if kind == "cp":
            mb, n = _ring_args(history.CP_RING)
            s = capture.open_capture(self._pid(link.a), link.a_if, self.bpf)
            ring = Ring(d / "cp.pcap", mb, n, 262144)
        elif kind == "bulk":
            mb, n = _ring_args(history.BULK_RING)
            s = capture.open_capture(self._pid(link.a), link.a_if, self.bulk_bpf)
            ring = Ring(d / "bulk.pcap", mb, n, 262144)
        elif kind == "conv":
            mb, n = _ring_args(history.CONV_RING)
            s = capture.open_capture(self._pid(link.a), link.a_if, self.conv_bpf)
            ring = Ring(d / "conv.pcap", mb, n, history.CONV_SNAPLEN)
        else:
            mb, n = _ring_args(history.DATA_RING)
            s = capture.open_capture(self._pid(link.a), link.a_if)
            ring = Ring(d / "data.pcap", mb, n, int(history.DATA_SNAPLEN))
        self.socks[s] = (link, kind, ring)

    def open_missing_cp(self):
        for link in self.lab.links:
            if link.id not in self.open_cp:
                try:
                    for s, (l2, k, ring) in list(self.socks.items()):   # what is left of a failed link: reopened together
                        if l2.id == link.id and k in ("cp", "conv", "bulk"):
                            s.close(); ring.close(); del self.socks[s]
                    self._open(link, "cp")
                    if link.id in self.conv:
                        self._open(link, "conv")
                    if self.bulk_bpf:
                        self._open(link, "bulk")
                    self.open_cp.add(link.id)
                except (OSError, core.LabError):
                    self.pids.pop(link.a, None)

    def check_data(self):
        """Start or stop data recording to match data.until (written by history.record)."""
        try:
            until = float((self.dir / "data.until").read_text())
        except (OSError, ValueError):
            until = 0.0
        now = time.time()
        recording = any(k == "data" for _, k, _ in self.socks.values())
        if until > now and (not recording or until != self.data_until):
            self._close(lambda k: k == "data")
            for link in self.lab.links:
                try:
                    self._open(link, "data")
                except (OSError, core.LabError):
                    pass
        elif until <= now and recording:
            self._close(lambda k: k == "data")
        self.data_until = until

    def _close(self, which):
        for s, (link, kind, ring) in list(self.socks.items()):
            if which(kind):
                s.close()
                ring.close()
                del self.socks[s]
                if kind in ("cp", "conv", "bulk"):
                    self.open_cp.discard(link.id)

    def run(self):
        last_retry = last_check = 0.0
        idle_since = time.time()
        while self.running:
            now = time.time()
            if now - last_retry > RETRY and len(self.open_cp) < len(self.lab.links):
                self.open_missing_cp()
                last_retry = now
            if now - last_check > 1.0:
                self.check_data()
                last_check = now
            if not self.socks:
                if now - idle_since > GIVE_UP:
                    break
                time.sleep(1)
                continue
            idle_since = now
            ready, _, _ = select.select(list(self.socks), [], [], 1.0)
            for s in ready:
                link, kind, ring = self.socks[s]
                snap = ring.snap if kind not in ("cp", "bulk") else 65535
                try:
                    while True:
                        frame, ts, length = capture.read_frame(s, snap)
                        ring.write(frame, ts or time.time(), length)
                except BlockingIOError:
                    pass
                except OSError as e:
                    if e.errno != errno.ENETDOWN:   # a pulled link comes back on the same socket
                        s.close()
                        ring.close()
                        del self.socks[s]
                        if kind in ("cp", "conv", "bulk"):
                            self.open_cp.discard(link.id)
        self._close(lambda k: True)


def main(lab_id: str, prefix: str = ""):
    if prefix:   # the session's copy of the lab (#252)
        os.environ[core.PREFIX_ENV] = prefix
    else:
        os.environ.pop(core.PREFIX_ENV, None)
    lab = core.find_lab(lab_id)
    rec = Recorder(lab)

    def _stop(*_):
        rec.running = False
    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    rec.run()


if __name__ == "__main__":
    main(*sys.argv[1:3])

"""Raw packet capture on lab links without a process per link.

A socket made inside a node's network namespace stays there, so one process can read every link of a
lab: the live flow overlay (flows.py) and the history recorder (recorder.py) each use one thread for
all links. Frames come back as libpcap would give them: VLAN tags the kernel took off are put back,
with the kernel's receive time and the frame's full length.
"""
from __future__ import annotations

import ctypes
import os
import socket
import struct
import subprocess

SOL_PACKET, PACKET_AUXDATA = 263, 8
SO_TIMESTAMPNS = getattr(socket, "SO_TIMESTAMPNS", 35)
SO_ATTACH_FILTER = getattr(socket, "SO_ATTACH_FILTER", 26)
TP_STATUS_VLAN_VALID, TP_STATUS_VLAN_TPID_VALID = 0x10, 0x40
SNAP = 512                # bytes kept by default: headers only


def _setns(fd: int):
    if hasattr(os, "setns"):
        os.setns(fd, os.CLONE_NEWNET)
    elif ctypes.CDLL(None, use_errno=True).setns(fd, 0x40000000) != 0:   # Python < 3.12
        raise OSError(ctypes.get_errno(), "setns")


def compile_filter(expr: str) -> bytes:
    """A tcpdump filter expression as the classic BPF program tcpdump itself would attach (needs root)."""
    r = subprocess.run(["tcpdump", "-i", "lo", "-ddd", expr], capture_output=True, text=True, timeout=30)
    if r.returncode:
        raise ValueError(f"bad capture filter: {r.stderr.strip()}")
    nums = [int(x) for x in r.stdout.split()]
    return b"".join(struct.pack("HBBI", *nums[1 + 4 * i:5 + 4 * i]) for i in range(nums[0]))


def open_capture(pid: int, ifname: str, bpf: bytes = b"") -> socket.socket:
    """A non-blocking raw packet socket on `ifname` inside process `pid`'s network namespace, with an
    optional compiled filter. Only the calling thread enters the namespace, and only while the socket
    is made and bound."""
    home = os.open("/proc/thread-self/ns/net", os.O_RDONLY)
    target = os.open(f"/proc/{pid}/ns/net", os.O_RDONLY)
    try:
        _setns(target)
        try:
            s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, 0)   # bound below, so nothing queues first
            s.setsockopt(SOL_PACKET, PACKET_AUXDATA, 1)
            s.setsockopt(socket.SOL_SOCKET, SO_TIMESTAMPNS, 1)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1 << 20)
            if bpf:
                buf = ctypes.create_string_buffer(bpf)
                prog = struct.pack("HL", len(bpf) // 8, ctypes.addressof(buf))
                s.setsockopt(socket.SOL_SOCKET, SO_ATTACH_FILTER, prog)
            s.bind((ifname, 3))      # ETH_P_ALL on this interface only (Python byte-swaps it itself)
        finally:
            _setns(home)
    finally:
        os.close(home)
        os.close(target)
    s.setblocking(False)
    return s


def read_frame(s: socket.socket, snap: int = SNAP) -> tuple[bytes, float, int]:
    """(frame, kernel receive time, full length) of the next frame; raises BlockingIOError when none."""
    data, anc, _, _ = s.recvmsg(snap, socket.CMSG_SPACE(32) + socket.CMSG_SPACE(16))
    ts, length = 0.0, len(data)
    for level, typ, cd in anc:
        if level == SOL_PACKET and typ == PACKET_AUXDATA and len(cd) >= 24:
            status, length, _, _, _, tci, tpid = struct.unpack_from("IIIHHHH", cd)
            if status & TP_STATUS_VLAN_VALID or tci:
                tpid = tpid if status & TP_STATUS_VLAN_TPID_VALID and tpid else 0x8100
                data = data[:12] + struct.pack("!HH", tpid, tci) + data[12:]
                length += 4
        elif level == socket.SOL_SOCKET and typ == SO_TIMESTAMPNS and len(cd) >= 16:
            sec, nsec = struct.unpack_from("qq", cd)
            ts = sec + nsec / 1e9
    return data, ts, length

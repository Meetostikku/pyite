#!/usr/bin/env python3
"""pyite-traffic: crafted traffic for PYITE labs (docs/adr/0015-crafted-traffic.md).

Standard library only: labctl imports it for the marker format, and copies this same file into lab
hosts as /usr/local/bin/pyite-traffic, where it runs as

    pyite-traffic send <config.json>   one process per host: every crafted flow this host sends
    pyite-traffic sink <config.json>   one process per host: counts what arrives for its flows

A config is {"flows": [{"id", "tag", "src", "dst", "proto", "port", "sport", "pps" | "schedule"
+ "period", "size"}]}. Each packet is built whole (IP header, TCP/UDP/ICMP, payload) and sent on a
raw IP socket with the header included; the kernel adds only Ethernet. Every payload starts with
the marker: magic, version, flags, header length, flow tag, sequence number, send time.
"""
from __future__ import annotations

import ipaddress
import json
import os
import select
import socket
import struct
import sys
import time
import zlib

MAGIC = b"PYTG"
VERSION = 1
MARKER = struct.Struct("!4sBBHIIQ")   # magic, version, flags, header length, tag, seq, send time (ns)
MARKER_LEN = MARKER.size              # 24
MAX_FLOW_PPS = 100
MAX_HOST_PPS = 300
MIN_SIZE, MAX_SIZE = MARKER_LEN, 1400
PROTOS = {"tcp": 6, "udp": 17, "icmp": 1}
STATE = "/run/pyite-traffic"


def tag(flow_id: str) -> int:
    """The flow's 32-bit tag in every marker: CRC-32 of its id in lab.yaml."""
    return zlib.crc32(flow_id.encode())


def marker(tag_: int, seq: int, size: int, now_ns: int | None = None) -> bytes:
    head = MARKER.pack(MAGIC, VERSION, 0, MARKER_LEN, tag_ & 0xFFFFFFFF, seq & 0xFFFFFFFF,
                       time.time_ns() if now_ns is None else now_ns)
    return head + bytes(max(0, size - MARKER_LEN))


def unmarker(payload: bytes):
    """(tag, seq, sent_ns) if the payload starts with a marker, else None."""
    if len(payload) < MARKER_LEN or payload[:4] != MAGIC:
        return None
    magic, ver, _flags, hlen, tg, seq, ts = MARKER.unpack_from(payload)
    if ver != VERSION or hlen < MARKER_LEN:
        return None
    return tg, seq, ts


def rate(flow: dict, t: float) -> float:
    """Packets per second for this flow, t seconds after the sender started (schedule or pps), capped."""
    sch = flow.get("schedule")
    if sch:
        period = float(flow.get("period") or 0)
        if period > 0:
            t %= period
        pps = 0.0
        for at, v in sch:
            if t >= at:
                pps = float(v)
        return min(pps, MAX_FLOW_PPS)
    return min(float(flow.get("pps") or 0), MAX_FLOW_PPS)


# ---------------------------------------------------------------- packet building
def _csum(b: bytes) -> int:
    if len(b) % 2:
        b += b"\0"
    s = sum(struct.unpack(f"!{len(b) // 2}H", b))
    while s >> 16:
        s = (s & 0xFFFF) + (s >> 16)
    return ~s & 0xFFFF


def _l4(flow: dict, seq: int, payload: bytes, src, dst) -> bytes:
    proto, v6 = flow["proto"], src.version == 6
    if proto == "icmp":
        ident = flow["tag"] & 0xFFFF
        hdr = struct.pack("!BBHHH", 128 if v6 else 8, 0, 0, ident, seq & 0xFFFF)
        seg = hdr + payload
        nh = 58 if v6 else 1
    elif proto == "udp":
        seg = struct.pack("!HHHH", flow["sport"], flow["port"], 8 + len(payload), 0) + payload
        nh = 17
    else:   # tcp: PSH+ACK, the sequence number advances by the payload size; no handshake
        tseq = (flow["tag"] + seq * len(payload)) & 0xFFFFFFFF
        seg = struct.pack("!HHIIBBHHH", flow["sport"], flow["port"], tseq, 1, 5 << 4, 0x18, 65535, 0, 0) + payload
        nh = 6
    if v6:
        pseudo = src.packed + dst.packed + struct.pack("!IxxxB", len(seg), nh)
    else:
        pseudo = src.packed + dst.packed + struct.pack("!xBH", nh, len(seg)) if nh != 1 else b""
    c = _csum(pseudo + seg)
    if nh == 17 and c == 0:
        c = 0xFFFF
    off = {1: 2, 58: 2, 17: 6, 6: 16}[nh]
    return seg[:off] + struct.pack("!H", c) + seg[off + 2:]


def build(flow: dict, seq: int, now_ns: int | None = None) -> bytes:
    """One whole IP packet of this flow: IP header, L4 header, marker and padding."""
    src, dst = ipaddress.ip_address(flow["src"]), ipaddress.ip_address(flow["dst"])
    payload = marker(flow["tag"], seq, int(flow.get("size") or 64), now_ns)
    seg = _l4(flow, seq, payload, src, dst)
    if src.version == 6:
        nh = {"icmp": 58, "udp": 17, "tcp": 6}[flow["proto"]]
        first = (6 << 28) | (flow["tag"] & 0xFFFFF)   # traffic class 0, flow label from the tag
        return struct.pack("!IHBB", first, len(seg), nh, 64) + src.packed + dst.packed + seg
    hdr = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(seg), seq & 0xFFFF, 0x4000, 64,
                      PROTOS[flow["proto"]], 0, src.packed, dst.packed)
    hdr = hdr[:10] + struct.pack("!H", _csum(hdr)) + hdr[12:]
    return hdr + seg


# ---------------------------------------------------------------- the sender
def _write(name: str, data: dict):
    os.makedirs(STATE, exist_ok=True)
    tmp = f"{STATE}/{name}.tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.replace(tmp, f"{STATE}/{name}")


def send(flows: list[dict], duration: float | None = None):
    socks = {}
    for fam in {ipaddress.ip_address(f["src"]).version for f in flows}:
        if fam == 4:
            s = socket.socket(socket.AF_INET, socket.SOCK_RAW, socket.IPPROTO_RAW)
            s.setsockopt(socket.IPPROTO_IP, socket.IP_HDRINCL, 1)
        else:   # Linux: IPPROTO_RAW on an IPv6 socket means the header is included
            s = socket.socket(socket.AF_INET6, socket.SOCK_RAW, socket.IPPROTO_RAW)
        socks[fam] = s
    t0 = time.monotonic()
    state = [{"seq": 0, "next": t0, "sent": 0, "errors": 0, "error": ""} for _ in flows]
    last_report = 0.0
    while duration is None or time.monotonic() - t0 < duration:
        now = time.monotonic()
        # the host's total stays under MAX_HOST_PPS: every flow slows by the same factor
        want = [rate(f, now - t0) for f in flows]
        scale = min(1.0, MAX_HOST_PPS / sum(want)) if sum(want) else 1.0
        for f, st, pps in zip(flows, state, want):
            pps *= scale
            if pps <= 0:
                st["next"] = now + 0.5
                continue
            if now < st["next"]:
                continue
            fam = ipaddress.ip_address(f["src"]).version
            try:
                socks[fam].sendto(build(f, st["seq"]), (f["dst"], 0))
                st["sent"] += 1
            except OSError as e:     # no route yet while the lab converges: count it and go on
                st["errors"] += 1
                st["error"] = e.strerror or str(e)
            st["seq"] += 1
            # keep the schedule: never let a late wake-up turn into a burst
            st["next"] = max(st["next"] + 1 / pps, now - 1 / pps)
        if now - last_report >= 2:
            last_report = now
            _write("send.json", {"t": time.time(), "flows": {f["id"]: {
                "sent": st["sent"], "seq": st["seq"], "errors": st["errors"], "error": st["error"],
                "pps": round(rate(f, now - t0) * scale, 2)} for f, st in zip(flows, state)}})
        nxt = min((st["next"] for st in state), default=now + 0.5)
        time.sleep(max(0.0, min(0.5, nxt - time.monotonic())))


# ---------------------------------------------------------------- the sink
class Counter:
    """What arrived of one flow: received, lost (gaps), reordered, duplicates, one-way delay."""
    def __init__(self):
        self.first = self.top = None
        self.received = self.reordered = self.dups = 0
        self.recent: dict[int, None] = {}
        self.delay_sum = 0.0
        self.last = 0.0

    def add(self, seq: int, sent_ns: int, now_ns: int):
        if seq in self.recent:
            self.dups += 1
            return
        self.recent[seq] = None
        if len(self.recent) > 4096:
            self.recent.pop(next(iter(self.recent)))
        if self.first is None:
            self.first = self.top = seq
        elif seq < self.top:
            self.reordered += 1
        else:
            self.top = seq
        self.received += 1
        self.delay_sum += (now_ns - sent_ns) / 1e6
        self.last = now_ns / 1e9

    def out(self) -> dict:
        expected = 0 if self.first is None else self.top - self.first + 1
        return {"received": self.received, "first": self.first, "last_seq": self.top,
                "lost": max(0, expected - self.received), "reordered": self.reordered, "dups": self.dups,
                "delay_ms": round(self.delay_sum / self.received, 3) if self.received else None,
                "last": self.last}


def _payload_v4(pkt: bytes, proto: int) -> bytes:
    ihl = (pkt[0] & 0x0F) * 4
    return pkt[ihl + {6: (pkt[ihl + 12] >> 4) * 4 if len(pkt) > ihl + 12 else 20, 17: 8, 1: 8}[proto]:]


def _payload_v6(seg: bytes, proto: int) -> bytes:   # an IPv6 raw socket gives the L4 segment only
    return seg[{6: (seg[12] >> 4) * 4 if len(seg) > 12 else 20, 17: 8, 58: 8}[proto]:]


def sink(flows: list[dict], duration: float | None = None):
    tags = {f["tag"]: f["id"] for f in flows}
    counters = {f["id"]: Counter() for f in flows}
    socks = {}
    keep = []
    for f in flows:
        v6 = ipaddress.ip_address(f["dst"]).version == 6
        fam = socket.AF_INET6 if v6 else socket.AF_INET
        proto = {"tcp": 6, "udp": 17, "icmp": 58 if v6 else 1}[f["proto"]]
        if (fam, proto) not in socks:
            socks[(fam, proto)] = socket.socket(fam, socket.SOCK_RAW, proto)
        if f["proto"] == "udp":   # a bound socket, so the kernel sends no "port unreachable"
            u = socket.socket(fam, socket.SOCK_DGRAM)
            u.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
            try:
                u.bind((f["dst"], f["port"]))
                keep.append(u)
            except OSError:
                pass
    by_fd = {s: k for k, s in socks.items()}
    t0 = time.monotonic()
    last_report = 0.0
    while duration is None or time.monotonic() - t0 < duration:
        ready, _, _ = select.select(list(by_fd) + keep, [], [], 0.5)
        for s in ready:
            if s in keep:
                s.recv(65535)   # drain: the raw socket already counted it
                continue
            fam, proto = by_fd[s]
            pkt = s.recv(65535)
            try:
                pay = _payload_v6(pkt, proto) if fam == socket.AF_INET6 else _payload_v4(pkt, proto)
            except (IndexError, KeyError):
                continue
            m = unmarker(pay)
            if m and m[0] in tags:
                counters[tags[m[0]]].add(m[1], m[2], time.time_ns())
        now = time.monotonic()
        if now - last_report >= 2:
            last_report = now
            _write("recv.json", {"t": time.time(), "flows": {k: c.out() for k, c in counters.items()}})


def main(argv: list[str]) -> int:
    if len(argv) < 3 or argv[1] not in ("send", "sink"):
        print(__doc__)
        return 2
    with open(argv[2]) as f:
        flows = json.load(f)["flows"]
    if not flows:
        return 0
    (send if argv[1] == "send" else sink)(flows)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

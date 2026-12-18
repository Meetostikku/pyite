"""Whole TCP connections for the viewer's Connections tab (the ladder), from the recorder's conv ring.

Labs whose `views:` has `timeline` get a third ring per host link (history.conv_links, recorder.py):
TCP headers only, always on. This module reads those rings and turns their segments into connections:
handshake, data, window, retransmissions, close, and each end's TCP state, as the link nearest the
client saw them (the link where the SYN appeared first). User decisions (2026-12-06): connections are
kept for 5 minutes and the learner picks one; sequence numbers are relative, raw on request.

Pure functions (parse_pcap, tcp_segment, build) are tested without a lab: labctl/tests/test_conversations.py.
"""
from __future__ import annotations

import ipaddress
import struct
import threading
import time
from pathlib import Path

WINDOW = 300            # seconds of connections the viewer can pick from
MAX_SEGMENTS = 400      # segments kept per connection for the ladder; the counts cover all of them
MAX_CONNECTIONS = 60    # newest connections returned
MAX_BINS = 150          # points per performance series
BIN_STEPS = (5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000)   # ms
FLAG_BITS = [(0x01, "FIN"), (0x02, "SYN"), (0x04, "RST"), (0x08, "PSH"), (0x10, "ACK"), (0x20, "URG"),   # Wireshark's order
             (0x40, "ECE"), (0x80, "CWR")]

_cache: dict[str, tuple] = {}
_lock = threading.Lock()


# ------------------------------------------------------------------ decoding
def parse_pcap(data: bytes) -> list[tuple[float, bytes]]:
    """(timestamp, frame) for every record of a classic pcap file (micro- or nanosecond, either byte order)."""
    if len(data) < 24:
        return []
    magic = data[:4]
    order = {b"\xd4\xc3\xb2\xa1": ("<", 1e-6), b"\xa1\xb2\xc3\xd4": (">", 1e-6),
             b"\x4d\x3c\xb2\xa1": ("<", 1e-9), b"\xa1\xb2\x3c\x4d": (">", 1e-9)}.get(magic)
    if not order:
        return []
    e, unit = order
    out, o = [], 24
    while o + 16 <= len(data):
        sec, frac, incl, _orig = struct.unpack_from(e + "IIII", data, o)
        o += 16
        if o + incl > len(data):
            break           # the record still being written
        out.append((sec + frac * unit, data[o:o + incl]))
        o += incl
    return out


def _options(b: bytes) -> dict:
    """The TCP options a learner reads in a handshake: MSS, window scale, SACK permitted, SACK blocks,
    timestamps."""
    out, i = {}, 0
    while i < len(b):
        kind = b[i]
        if kind == 0:
            break
        if kind == 1:
            i += 1
            continue
        if i + 1 >= len(b) or b[i + 1] < 2:
            break
        ln = b[i + 1]
        v = b[i + 2:i + ln]
        if kind == 2 and ln == 4:
            out["mss"] = struct.unpack("!H", v)[0]
        elif kind == 3 and ln == 3:
            out["wscale"] = v[0]
        elif kind == 4:
            out["sack_ok"] = True
        elif kind == 5:
            out["sack"] = [list(struct.unpack_from("!II", v, k)) for k in range(0, len(v) - 7, 8)]
        elif kind == 8 and ln == 10:
            out["ts"] = list(struct.unpack("!II", v))
        i += ln
    return out


def tcp_segment(frame: bytes) -> dict | None:
    """The addresses and TCP header of an Ethernet frame (VLAN tags skipped), or None if it isn't TCP.
    `len` is the payload length from the IP header, so it is right even though the frame was cut."""
    o = 12
    if len(frame) < 14:
        return None
    et = struct.unpack_from("!H", frame, o)[0]
    while et in (0x8100, 0x88A8) and len(frame) >= o + 6:
        o += 4
        et = struct.unpack_from("!H", frame, o)[0]
    o += 2
    try:
        if et == 0x0800:
            ihl = (frame[o] & 0x0F) * 4
            total = struct.unpack_from("!H", frame, o + 2)[0]
            if frame[o + 9] != 6:
                return None
            src, dst = (str(ipaddress.IPv4Address(frame[o + k:o + k + 4])) for k in (12, 16))
            ecn = frame[o + 1] & 3
            t, payload_total = o + ihl, total - ihl
        elif et == 0x86DD:
            if frame[o + 6] != 6:
                return None       # extension headers before TCP: not in the labs that use this view
            plen = struct.unpack_from("!H", frame, o + 4)[0]
            src, dst = (ipaddress.IPv6Address(frame[o + k:o + k + 16]).compressed for k in (8, 24))
            ecn = (struct.unpack_from("!I", frame, o)[0] >> 20) & 3
            t, payload_total = o + 40, plen
        else:
            return None
        sp, dp, seq, ack, offflags, win = struct.unpack_from("!HHIIHH", frame, t)
    except (IndexError, struct.error, ValueError):
        return None
    off = (offflags >> 12) * 4
    return {"src": src, "dst": dst, "sport": sp, "dport": dp, "seq": seq, "ack": ack,
            "flags": [n for bit, n in FLAG_BITS if offflags & bit], "win": win,
            "len": max(0, payload_total - off), "opts": _options(frame[t + 20:t + off]), "ecn": ecn}


# ------------------------------------------------------------------ connections
def _rel(v: int, base: int | None) -> int | None:
    return None if base is None else (v - base) % 2 ** 32


class _Conn:
    def __init__(self, client: tuple, server: tuple, link: str, t0: float, syn_seen: bool):
        self.client, self.server, self.link, self.t0 = client, server, link, t0
        self.syn_seen = syn_seen
        self.isn = {"c": None, "s": None}
        self.opts = {"c": {}, "s": {}}
        self.wscale = None          # (client, server) once both SYNs carried it
        self.high = {"c": None, "s": None}      # highest sequence end sent, relative
        self.last_ack = {"c": None, "s": None}
        self.dup = {"c": 0, "s": 0}
        self.retrans = 0
        self.dupacks = 0
        self.fin = {"c": None, "s": None}       # relative seq of each side's FIN
        self.closed_by = None
        self.reset_by = None
        self.segs, self.total = [], 0
        self.end = t0
        self.state = {"c": "CLOSED", "s": "LISTEN"}
        self.states = []
        self.first = {}             # side -> when this link first saw a segment of it
        self.ev = []                # every segment, for the performance series: (t, side, end, ack, win, len, retrans, dup)

    def _set(self, t, side, st):
        if self.state[side] != st:
            self.state[side] = st
            self.states.append({"t": round((t - self.t0) * 1000, 3), "side": "client" if side == "c" else "server", "state": st})

    def add(self, t: float, s: dict):
        d = "c" if (s["src"], s["sport"]) == self.client else "s"
        o = "s" if d == "c" else "c"
        f = set(s["flags"])
        if "SYN" in f:
            if self.isn[d] is None:
                self.isn[d] = s["seq"]
            self.opts[d] = s["opts"]
            if "wscale" in self.opts["c"] and "wscale" in self.opts["s"]:
                self.wscale = (self.opts["c"]["wscale"], self.opts["s"]["wscale"])
        if self.isn[d] is None:         # joined mid-connection: count from the first segment seen
            self.isn[d] = (s["seq"] - 1) % 2 ** 32
        if "ACK" in f and self.isn[o] is None:
            self.isn[o] = (s["ack"] - 1) % 2 ** 32
        seq, ack = _rel(s["seq"], self.isn[d]), _rel(s["ack"], self.isn[o]) if "ACK" in f else None
        span = s["len"] + ("SYN" in f) + ("FIN" in f)
        notes = []
        if span:
            end = (seq + span) % 2 ** 32
            if self.high[d] is not None and (self.high[d] - end) % 2 ** 32 < 2 ** 31:
                notes.append("retransmission")
                self.retrans += 1
            else:
                self.high[d] = end
        elif "ACK" in f and not f & {"SYN", "FIN", "RST"}:
            if ack == self.last_ack[d] and self.high[o] is not None and ack != self.high[o]:
                self.dup[d] += 1
                self.dupacks += 1
                notes.append(f"duplicate ACK {self.dup[d]}")
            else:
                self.dup[d] = 0
            if s["win"] == 0:
                notes.append("zero window")
        if "ACK" in f:
            self.last_ack[d] = ack
        scale = (self.wscale[0] if d == "c" else self.wscale[1]) if self.wscale and "SYN" not in f else 0
        # each end's TCP state, as this link sees it (RFC 9293 §3.3.2)
        if "RST" in f:
            self.reset_by = "client" if d == "c" else "server"
            self._set(t, "c", "CLOSED")
            self._set(t, "s", "CLOSED")
        elif "SYN" in f and "ACK" not in f:
            self._set(t, d, "SYN-SENT")
        elif "SYN" in f:
            self._set(t, d, "SYN-RECEIVED")
        else:
            if self.state[d] == "SYN-SENT" and "ACK" in f:
                self._set(t, d, "ESTABLISHED")
            if self.state[o] == "SYN-RECEIVED" and "ACK" in f and ack == 1:
                self._set(t, o, "ESTABLISHED")
            if "FIN" in f and self.fin[d] is None:
                self.fin[d] = (seq + s["len"]) % 2 ** 32   # a FIN may carry the last data: it comes after it
                if self.closed_by is None:
                    self.closed_by = "client" if d == "c" else "server"
                    self._set(t, d, "FIN-WAIT-1")
                    self._set(t, o, "CLOSE-WAIT")
                else:
                    self._set(t, d, "LAST-ACK" if self.state[d] == "CLOSE-WAIT" else "CLOSING")
            if "ACK" in f and self.fin[o] is not None and ack == (self.fin[o] + 1) % 2 ** 32:
                if self.state[o] == "FIN-WAIT-1":
                    self._set(t, o, "FIN-WAIT-2")
                elif self.state[o] in ("LAST-ACK", "CLOSING"):
                    self._set(t, o, "CLOSED" if self.state[o] == "LAST-ACK" else "TIME-WAIT")
                if self.state[d] == "FIN-WAIT-2" and self.fin[o] is not None:
                    self._set(t, d, "TIME-WAIT")
        if s["ecn"] == 3:
            notes.append("congestion experienced (ECN CE)")
        if "ECE" in f and "SYN" not in f:
            notes.append("ECN echo")
        self.total += 1
        self.end = t
        self.first.setdefault(d, t)
        self.ev.append((t, d, (seq + span) % 2 ** 32 if span else None, ack if "ACK" in f else None,
                        s["win"] << scale, s["len"], "retransmission" in notes, any(n.startswith("duplicate") for n in notes)))
        opts = s["opts"]
        if opts.get("sack"):   # SACK blocks count in the other side's sequence numbers
            opts = {**opts, "raw_sack": opts["sack"], "sack": [[_rel(x, self.isn[o]) for x in blk] for blk in opts["sack"]]}
        if len(self.segs) < MAX_SEGMENTS:
            self.segs.append({"t": round((t - self.t0) * 1000, 3), "dir": "c2s" if d == "c" else "s2c",
                              "flags": s["flags"], "seq": seq, "ack": ack, "len": s["len"],
                              "win": s["win"] << scale, "raw_seq": s["seq"], "raw_ack": s["ack"] if "ACK" in f else None,
                              "opts": opts, "notes": notes})

    def done(self) -> bool:
        return self.reset_by is not None or (self.fin["c"] is not None and self.fin["s"] is not None
                                             and {self.state["c"], self.state["s"]} <= {"TIME-WAIT", "CLOSED"})

    def _bytes(self, d: str) -> int:
        """Data bytes this side has sent: its highest sequence number, less the SYN and FIN. A segment lost
        before this link and resent still counts once, a duplicate never."""
        h = self.high[d]
        return 0 if h is None else max(0, h - 1 - (self.fin[d] is not None))

    def perf(self, d: str) -> dict:
        """How the data side `d` fared, over time: goodput, round trip, bytes in flight against the receiver's
        window, and where segments were lost. Measured on this link, which should be the one nearest `d`
        (a round trip is only right where the data leaves). Round trips follow Karn: none from a resent segment."""
        o = "s" if d == "c" else "c"
        ev = self.ev
        if not ev:
            return {}
        t0, dur = ev[0][0], max(ev[-1][0] - ev[0][0], 0.001)
        step = next((b for b in BIN_STEPS if dur * 1000 / b <= MAX_BINS), BIN_STEPS[-1]) / 1000
        n = int(dur / step) + 1
        acked = [0] * n
        flight = [0] * n
        rwnd = [None] * n
        seen = [False] * n  # a bin with any packet of this conversation
        rtts = [[] for _ in range(n)]
        lost, dups, samples = [], [], []
        sent = []           # (end, t, clean) of d's segments, in order
        high = last_ack = None
        for t, side, end, ack, win, ln, re, dup in ev:
            b = min(n - 1, int((t - t0) / step))
            seen[b] = True
            if side == d:
                if end is not None:
                    if re:
                        lost.append(round((t - t0) * 1000, 1))
                        for k, (e, ts, _) in enumerate(sent):     # Karn: what it resends gives no round trip
                            if (e - end) % 2 ** 32 < 2 ** 31:
                                sent[k] = (e, ts, False)
                    else:
                        sent.append((end, t, True))
                        high = end
            else:
                if win is not None:
                    rwnd[b] = win
                if dup:
                    dups.append(round((t - t0) * 1000, 1))
                if ack is not None:
                    if last_ack is not None and (ack - last_ack) % 2 ** 32 < 2 ** 31:
                        acked[b] += (ack - last_ack) % 2 ** 32
                    if last_ack is None or (ack - last_ack) % 2 ** 32 < 2 ** 31:
                        last_ack = ack
                    got = None
                    while sent and (ack - sent[0][0]) % 2 ** 32 < 2 ** 31:
                        got = sent.pop(0)
                    if got and got[2]:
                        r = (t - got[1]) * 1000
                        rtts[b].append(r)
                        samples.append(r)
            if high is not None and last_ack is not None:
                flight[b] = max(flight[b], (high - last_ack) % 2 ** 32 if (high - last_ack) % 2 ** 32 < 2 ** 31 else 0)
        for k in range(1, n):          # the window stays what it was until the receiver says otherwise
            if rwnd[k] is None:
                rwnd[k] = rwnd[k - 1]
            if not seen[k]:            # and so does what is in flight: a quiet bin is the sender waiting for
                flight[k] = flight[k - 1]   # ACKs a round trip away, not idle (#627: goodput read 2x too high)
        mbit = [round(a * 8 / step / 1e6, 3) for a in acked]
        busy = [k for k in range(n) if flight[k]]
        limited = [k for k in busy if rwnd[k] and flight[k] >= 0.9 * rwnd[k]]
        jitter = (sum(abs(a - b) for a, b in zip(samples, samples[1:])) / (len(samples) - 1)) if len(samples) > 1 else None
        rmin = min(samples) if samples else None
        peak = max(acked) / step if acked else 0
        total = sum(acked)
        span = (len(busy) * step) or dur
        # Window-limited or link-limited (#551). A sender may keep at most the offered window unacknowledged
        # (RFC 9293 §3.8.6), so a full window out is "receive-window limited" in Linux's sense (tcp_info
        # tcpi_rwnd_limited, the time tcp_write_xmit stopped on tcp_snd_wnd_test). That also happens on a
        # saturated link when the window is bigger than the pipe: by Little's law the bytes in flight are
        # rate × round trip, so a window above rate × lowest round trip (the bandwidth-delay product,
        # RFC 7323 §1.1, RFC 6349 §3.3.1) only waits in the bottleneck's queue and does not slow delivery.
        # pipe_bytes is that product at the rate achieved; rwnd_limited_avg the window while it was full.
        rate = total / span
        pipe = round(rate * rmin / 1000) if rmin else None
        wl = [rwnd[k] for k in limited]
        return {"side": "client" if d == "c" else "server", "bin_ms": round(step * 1000),
                "goodput_mbit": mbit, "in_flight": flight, "rwnd": rwnd,
                "rtt_ms": [[round(min(x), 2), round(sum(x) / len(x), 2), round(max(x), 2)] if x else None for x in rtts],
                "retransmissions_ms": lost, "duplicate_acks_ms": dups,
                "stats": {"goodput_mbit": round(rate * 8 / 1e6, 3), "bytes_acked": total,
                          "rtt_min_ms": round(rmin, 2) if rmin is not None else None,
                          "rtt_avg_ms": round(sum(samples) / len(samples), 2) if samples else None,
                          "rtt_max_ms": round(max(samples), 2) if samples else None,
                          "jitter_ms": round(jitter, 2) if jitter is not None else None, "rtt_samples": len(samples),
                          "window_limited": round(len(limited) / len(busy), 3) if busy else None,
                          "bdp_bytes": round(peak * rmin / 1000) if rmin else None,
                          "rwnd_max": max((w for w in rwnd if w), default=None),
                          "pipe_bytes": pipe, "rwnd_limited_avg": round(sum(wl) / len(wl)) if wl else None}}

    def summary(self, names: dict) -> dict:
        (ca, cp), (sa, sp) = self.client, self.server
        rtt = None
        syn = next((x for x in self.segs if x["flags"] == ["SYN"]), None)
        synack = next((x for x in self.segs if "SYN" in x["flags"] and "ACK" in x["flags"]), None)
        if syn and synack:
            rtt = round(synack["t"] - syn["t"], 3)
        state = ("reset" if self.reset_by else "closed" if self.done()
                 else "closing" if self.closed_by else "open" if self.state["c"] == "ESTABLISHED" else "opening")
        return {"id": f"{ca}:{cp}>{sa}:{sp}@{self.t0:.6f}",
                "client": {"addr": ca, "port": cp, "node": names.get(ca)},
                "server": {"addr": sa, "port": sp, "node": names.get(sa)},
                "link": self.link, "start": self.t0, "end": self.end, "duration_ms": round((self.end - self.t0) * 1000, 3),
                "state": state, "closed_by": self.closed_by, "reset_by": self.reset_by, "handshake_seen": self.syn_seen,
                "isn": {"client": self.isn["c"], "server": self.isn["s"]},
                "options": {"client": self.opts["c"], "server": self.opts["s"]},
                "wscale": list(self.wscale) if self.wscale else None, "rtt_ms": rtt,
                "bytes": {"client": self._bytes("c"), "server": self._bytes("s")},
                "retransmissions": self.retrans, "duplicate_acks": self.dupacks,
                "segments_total": self.total, "segments": self.segs, "states": self.states,
                "final": {"client": self.state["c"], "server": self.state["s"]}}


def _split(link: str, segs: list[tuple[float, dict]]) -> list[_Conn]:
    """One link's segments as connections: a new one for each fresh SYN on four ports already used."""
    out, open_ = [], {}   # finished connections; the open one per four ports
    for t, s in sorted(segs, key=lambda x: x[0]):
        k = frozenset([(s["src"], s["sport"]), (s["dst"], s["dport"])])
        f = set(s["flags"])
        c = open_.get(k)
        fresh_syn = "SYN" in f and "ACK" not in f
        if c and fresh_syn and (c.done() or (c.isn["c"] is not None and s["seq"] != c.isn["c"])):
            out.append(c)
            c = None
        if c is None:
            a, b = (s["src"], s["sport"]), (s["dst"], s["dport"])
            if fresh_syn:
                client, server = a, b
            elif "SYN" in f:
                client, server = b, a
            else:
                client, server = (a, b) if a[1] > b[1] else (b, a)
            c = open_[k] = _Conn(client, server, link, t, "SYN" in f)
        c.add(t, s)
    return out + list(open_.values())


def build(per_link: dict[str, list[tuple[float, dict]]], names: dict | None = None) -> list[dict]:
    """Connections from each link's TCP segments ({link id: [(t, segment)]}), oldest first. The ladder is
    told from the link that saw the connection first (the one nearest the client); its client is whoever
    sent the SYN (or, joined late, the end with the higher port). The performance series come from the
    link nearest the side that sent the most data, where its round trips can be measured."""
    names = names or {}
    groups: list[list[_Conn]] = []
    for link, segs in per_link.items():
        for c in _split(link, segs):
            k = {c.client, c.server}
            g = next((g for g in groups if {g[0].client, g[0].server} == k and abs(g[0].t0 - c.t0) < 2.0), None)
            if g:
                g.append(c)
            else:
                groups.append([c])
    out = []
    for g in groups:
        main = min(g, key=lambda c: c.t0)
        d = "s" if main._bytes("s") > main._bytes("c") else "c"
        near = min((c for c in g if d in c.first), key=lambda c: c.first[d], default=main)
        if near.client != main.client:     # seen from the far side first: same ends, so same naming
            near = main
        out.append((main, near, d))
    out.sort(key=lambda x: x[0].t0)
    res = []
    for main, near, d in out:
        r = main.summary(names)
        r["perf"] = near.perf(d)
        r["perf_link"] = near.link
        res.append(r)
    return res


# ------------------------------------------------------------------ a running lab
def _segments(path: Path) -> list[tuple[float, dict]]:
    st = path.stat()
    key = (st.st_mtime, st.st_size)
    with _lock:
        hit = _cache.get(str(path))
        if hit and hit[0] == key:
            return hit[1]
    segs = [(t, s) for t, fr in parse_pcap(path.read_bytes()) if (s := tcp_segment(fr))]
    with _lock:
        _cache[str(path)] = (key, segs)
    return segs


def connections(lab, window: int = WINDOW) -> dict:
    """The lab's TCP connections from the last `window` seconds, newest last (GET /api/labs/<id>/connections)."""
    from . import core, history
    now = time.time()
    links = history.conv_links(lab)
    per_link = {}
    for link in links:
        d = history._dir(lab) / history._safe(link)
        segs = []
        for path in sorted(d.glob("conv.pcap*")) if d.is_dir() else []:
            segs += [(t, s) for t, s in _segments(path) if t >= now - window]
        per_link[link.id] = segs
    try:
        names = {ip: v["node"] for ip, v in core.address_map(lab).items()}
    except core.LabError:
        names = {}
    conns = build(per_link, names)
    return {"now": now, "window": window, "enabled": bool(links),
            "connections": conns[-MAX_CONNECTIONS:], "truncated": len(conns) > MAX_CONNECTIONS}

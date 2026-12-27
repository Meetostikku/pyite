"""TCP (RFC 9293): segments of any connection; the decoder of last resort for show cards.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['tcp.srcport', 'tcp.dstport', 'tcp.flags', 'tcp.seq', 'tcp.ack', 'tcp.window_size', 'tcp.len', 'tcp.options.mss_val', 'tcp.options.wscale.shift', 'tcp.options.sack_perm']

TCP_FLAGS = [(0x002, "SYN"), (0x001, "FIN"), (0x004, "RST"), (0x008, "PSH"), (0x010, "ACK"), (0x040, "ECE"), (0x080, "CWR")]


def pdu_tcp(L: dict) -> dict | None:
    fl = _pint(_one(L, "tcp.flags"), 0) or 0
    names = [n for b, n in TCP_FLAGS if fl & b]
    # SYN, SYN-ACK, FIN-ACK, RST name the segment; anything else is a plain "segment" with its flags
    p = _Pdu("TCP " + "-".join(n for n in names if n in ("SYN", "FIN", "RST", "ACK")) if fl & 0x007 else "TCP segment")
    p.add("Flags", " ".join(names) or "none", tag=not fl & 0x007)
    p.add("Ports", f"{_one(L, 'tcp.srcport')} > {_one(L, 'tcp.dstport')}")
    p.add("Seq", _one(L, "tcp.seq"), tag=True)
    if fl & 0x010:
        p.add("Ack", _one(L, "tcp.ack"), tag=True)
    p.add("Window", _one(L, "tcp.window_size"), tag=True)
    ln = _one(L, "tcp.len")
    if ln not in ("", "0"):
        p.add("Length", ln)
    opts = []
    if _one(L, "tcp.options.mss_val"):
        opts.append(f"MSS {_one(L, 'tcp.options.mss_val')}")
    if _one(L, "tcp.options.wscale.shift"):
        opts.append(f"WS {_one(L, 'tcp.options.wscale.shift')}")
    if _all(L, "tcp.options.sack_perm"):
        opts.append("SACK")
    if opts:
        p.add("Options", " · ".join(opts))
    return p.out()


DESCRIPTOR = Descriptor(
    name="tcp",
    title="TCP",
    pdu_fields=PDU_FIELDS,
    pdu=[("tcp", pdu_tcp, 900)],
    presets=['TCP'],
)

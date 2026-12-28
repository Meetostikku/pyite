"""LDP (RFC 5036): label distribution between MPLS routers.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['ldp.msg.type', 'ldp.hdr.ldpid.lsr', 'ldp.hdr.ldpid.lsid', 'ldp.msg.tlv.hello.hold', 'ldp.msg.tlv.hello.targeted', 'ldp.msg.tlv.sess.ka', 'ldp.msg.tlv.fec.pfval', 'ldp.msg.tlv.generic.label']

LDP_MSG = {0x0001: "Notification", 0x0100: "Hello", 0x0200: "Initialization", 0x0201: "KeepAlive", 0x0300: "Address",
           0x0301: "Address Withdraw", 0x0400: "Label Mapping", 0x0401: "Label Request", 0x0402: "Label Withdraw",
           0x0403: "Label Release", 0x0404: "Label Abort Request"}


def pdu_ldp(L: dict) -> dict | None:
    types = [_pint(x) for x in _all(L, "ldp.msg.type")]
    t = types[0] if types else None
    p = _Pdu(f"LDP {LDP_MSG.get(t, f'type {t}')}")
    lsr, sp = _one(L, "ldp.hdr.ldpid.lsr"), _one(L, "ldp.hdr.ldpid.lsid", "0")
    p.add("LDP ID", f"{lsr}:{sp}" if lsr else "", tag=True)
    if len(types) > 1:
        p.add("Messages", len(types))
    if t == 0x0100:
        hold = _one(L, "ldp.msg.tlv.hello.hold")
        p.add("Hold time", f"{hold} s" if hold else "", tag=True)
        p.add("Hello", "targeted" if _bit(_one(L, "ldp.msg.tlv.hello.targeted")) else "link")
    elif t == 0x0200:
        ka = _one(L, "ldp.msg.tlv.sess.ka")
        p.add("KeepAlive", f"{ka} s" if ka else "", tag=True)
    elif t in (0x0400, 0x0402, 0x0403):
        fec, lab = _all(L, "ldp.msg.tlv.fec.pfval"), _all(L, "ldp.msg.tlv.generic.label")
        if fec:
            p.add("FEC", _list(fec, 2), tag=True)
        if lab:
            p.add("Label", _list(lab, 2), tag=True)
    return p.out()


DESCRIPTOR = Descriptor(
    name="ldp",
    title="LDP",
    udp={646: ('ldp', 'LDP')},
    tcp={646: ('ldp', 'LDP')},
    capture=['port 646'],
    control=['ldp'],
    control_ports=['646'],
    pdu_fields=PDU_FIELDS,
    pdu=[("ldp", pdu_ldp, 20)],
    presets=['LDP'],
)

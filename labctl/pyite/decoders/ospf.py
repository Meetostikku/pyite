"""OSPF (RFC 2328, RFC 5340): hellos, database exchange and flooding.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['ospf.version', 'ospf.msg', 'ospf.srcrouter', 'ospf.area_id', 'ospf.hello.network_mask', 'ospf.hello.hello_interval', 'ospf.hello.router_dead_interval', 'ospf.hello.router_priority', 'ospf.hello.designated_router', 'ospf.hello.backup_designated_router', 'ospf.hello.active_neighbor', 'ospf.db.interface_mtu', 'ospf.db.dd_sequence', 'ospf.dbd.i', 'ospf.dbd.m', 'ospf.dbd.ms', 'ospf.ls.number_of_lsas', 'ospf.lsa', 'ospf.v3.lsa', 'ospf.lsa.id', 'ospf.advrouter', 'ospf.lsa.seqnum', 'ospf.lsa.age']

OSPF_MSG = {1: "Hello", 2: "DB Description", 3: "LS Request", 4: "LS Update", 5: "LS Ack"}

OSPF_LSA = {1: "Router", 2: "Network", 3: "Summary", 4: "ASBR-Summary", 5: "AS-External", 7: "NSSA",
            9: "Opaque-link", 10: "Opaque-area", 11: "Opaque-AS"}

OSPF3_LSA = {0x2001: "Router", 0x2002: "Network", 0x2003: "Inter-Area-Prefix", 0x2004: "Inter-Area-Router",
             0x4005: "AS-External", 0x2007: "NSSA", 0x0008: "Link", 0x2009: "Intra-Area-Prefix"}


def pdu_ospf(L: dict) -> dict | None:
    msg = _pint(_one(L, "ospf.msg"))
    v3 = _one(L, "ospf.version") == "3"
    p = _Pdu(f"OSPF{'v3' if v3 else ''} {OSPF_MSG.get(msg, f'type {msg}')}")
    p.add("Router ID", _one(L, "ospf.srcrouter"), tag=True)
    if msg == 1:
        hello, dead = _one(L, "ospf.hello.hello_interval"), _one(L, "ospf.hello.router_dead_interval")
        p.add("Area", _one(L, "ospf.area_id"))
        p.add("Hello/Dead", f"{hello}/{dead} s" if hello else "", tag=True)
        p.add("Priority", _one(L, "ospf.hello.router_priority"))
        p.add("DR", _one(L, "ospf.hello.designated_router"), tag=True)
        p.add("BDR", _one(L, "ospf.hello.backup_designated_router"))
        p.add("Neighbors", _list(_all(L, "ospf.hello.active_neighbor")))
        p.add("Mask", _one(L, "ospf.hello.network_mask"))
    elif msg == 2:
        flags = [n for f, n in (("ospf.dbd.i", "I"), ("ospf.dbd.m", "M"), ("ospf.dbd.ms", "MS")) if _bit(_one(L, f))]
        p.add("Flags", "|".join(flags) or "none", tag=True)
        p.add("MTU", _one(L, "ospf.db.interface_mtu"), tag=True)
        p.add("DD seq", _one(L, "ospf.db.dd_sequence"))
        n = len(_all(L, "ospf.lsa.id"))
        p.add("LSA headers", n)
    else:
        ids, advs = _all(L, "ospf.lsa.id"), _all(L, "ospf.advrouter")
        types = [OSPF3_LSA.get(_pint(t), t) for t in _all(L, "ospf.v3.lsa")] if v3 else [OSPF_LSA.get(_pint(t), t) for t in _all(L, "ospf.lsa")]
        if msg == 4:
            p.add("LSAs", _one(L, "ospf.ls.number_of_lsas") or len(ids), tag=True)
        elif ids:
            p.add("LSAs" if msg == 3 else "LSA headers", len(ids), tag=True)
        if types:
            p.add("First LSA", f"{types[0]} {ids[0] if ids else ''}".strip(), tag=True)
        if advs:
            p.add("Adv router", advs[0])
        seqs = _all(L, "ospf.lsa.seqnum")
        if seqs:
            p.add("Seq", _hex(seqs[0]))
    return p.out()


DESCRIPTOR = Descriptor(
    name="ospf",
    title="OSPF",
    ip={89: ('ospf', 'OSPF')},
    capture=['ip proto 89', 'ip6 proto 89'],
    control=['ospf'],
    pdu_fields=PDU_FIELDS,
    pdu=[("ospf", pdu_ospf, 30)],
    presets=['OSPF'],
)

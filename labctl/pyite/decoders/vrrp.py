"""VRRP (RFC 5798): the virtual router's advertisements.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['vrrp.version', 'vrrp.type', 'vrrp.virt_rtr_id', 'vrrp.prio', 'vrrp.adver_int', 'vrrp.ip_addr']


def pdu_vrrp(L: dict) -> dict | None:
    v = _one(L, "vrrp.version")
    p = _Pdu(f"VRRPv{v} Advertisement" if v else "VRRP Advertisement")
    p.add("VRID", _one(L, "vrrp.virt_rtr_id"), tag=True)
    p.add("Priority", _one(L, "vrrp.prio"), tag=True)
    adv = _pint(_one(L, "vrrp.adver_int"))
    if adv is not None:
        p.add("Interval", f"{adv / 100:g} s" if v == "3" else f"{adv} s")
    p.add("Address", _list(_all(L, "vrrp.ip_addr"), 2), tag=True)
    return p.out()


DESCRIPTOR = Descriptor(
    name="vrrp",
    title="VRRP",
    ip={112: ('vrrp', 'VRRP')},
    capture=['ip proto 112'],
    control=['vrrp'],
    pdu_fields=PDU_FIELDS,
    pdu=[("vrrp", pdu_vrrp, 60)],
    presets=['VRRP'],
)

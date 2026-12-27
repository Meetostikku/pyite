"""PIM sparse mode (RFC 7761): hellos, joins and prunes.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['pim.type', 'pim.holdtime', 'pim.dr_priority', 'pim.upstream_neighbor', 'pim.group', 'pim.join_ip', 'pim.prune_ip']

PIM_TYPE = {0: "Hello", 1: "Register", 2: "Register-Stop", 3: "Join/Prune", 4: "Bootstrap", 5: "Assert",
            8: "C-RP-Advertisement"}


def pdu_pim(L: dict) -> dict | None:
    t = _pint(_one(L, "pim.type"))
    p = _Pdu(f"PIM {PIM_TYPE.get(t, f'type {t}')}")
    hold = _one(L, "pim.holdtime")
    if t == 0:
        p.add("Hold time", f"{hold} s" if hold else "", tag=True)
        p.add("DR priority", _one(L, "pim.dr_priority"), tag=True)
    elif t == 3:
        p.add("Upstream", _one(L, "pim.upstream_neighbor"), tag=True)
        p.add("Group", _list(_all(L, "pim.group"), 2), tag=True)
        j, pr = _all(L, "pim.join_ip"), _all(L, "pim.prune_ip")
        if j:
            p.add("Join", _list(j, 2), tag=True)
        if pr:
            p.add("Prune", _list(pr, 2), tag=True)
        p.add("Hold time", f"{hold} s" if hold else "")
    return p.out()


DESCRIPTOR = Descriptor(
    name="pim",
    title="PIM",
    ip={103: ('pim', 'PIMv2')},
    capture=['ip proto 103', 'ip6 proto 103'],
    control=['pim'],
    pdu_fields=PDU_FIELDS,
    pdu=[("pim", pdu_pim, 70)],
    presets=['PIM'],
)

"""IS-IS (ISO 10589, RFC 1195): hellos, LSPs and sequence-number PDUs.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['isis.type', 'isis.hello.circuit_type', 'isis.hello.source_id', 'isis.hello.holding_timer', 'isis.hello.priority', 'isis.hello.lan_id', 'isis.hello.adjacency_state', 'isis.hello.neighbor_systemid', 'isis.lsp.lsp_id', 'isis.lsp.sequence_number', 'isis.lsp.remaining_life', 'isis.csnp.source_id', 'isis.psnp.source_id', 'isis.csnp.lsp_id', 'isis.csnp.lsp_seq_num']

ISIS_TYPE = {15: "L1 LAN IIH", 16: "L2 LAN IIH", 17: "P2P IIH", 18: "L1 LSP", 20: "L2 LSP",
             24: "L1 CSNP", 25: "L2 CSNP", 26: "L1 PSNP", 27: "L2 PSNP"}

ISIS_CIRCUIT = {1: "L1", 2: "L2", 3: "L1L2"}

ISIS_ADJ = {0: "Up", 1: "Initializing", 2: "Down"}


def pdu_isis(L: dict) -> dict | None:
    t = _pint(_one(L, "isis.type"))
    p = _Pdu(f"IS-IS {ISIS_TYPE.get(t, f'type {t}')}")
    if t in (15, 16, 17):
        p.add("Source ID", _one(L, "isis.hello.source_id"), tag=True)
        ct = _pint(_one(L, "isis.hello.circuit_type"))
        p.add("Circuit type", ISIS_CIRCUIT.get(ct, ct) if ct is not None else "")
        hold = _one(L, "isis.hello.holding_timer")
        p.add("Holding time", f"{hold} s" if hold else "", tag=True)
        if t == 17:
            st = _pint(_one(L, "isis.hello.adjacency_state"))
            p.add("3-way state", ISIS_ADJ.get(st, st) if st is not None else "", tag=True)
            p.add("Neighbor", _one(L, "isis.hello.neighbor_systemid"))
        else:
            p.add("Priority", _one(L, "isis.hello.priority"))
            p.add("LAN ID", _one(L, "isis.hello.lan_id"), tag=True)
    elif t in (18, 20):
        p.add("LSP ID", _one(L, "isis.lsp.lsp_id"), tag=True)
        p.add("Seq", _hex(_one(L, "isis.lsp.sequence_number")), tag=True)
        life = _one(L, "isis.lsp.remaining_life")
        p.add("Lifetime", f"{life} s" if life else "", tag=True)
    elif t in (24, 25, 26, 27):
        src = _one(L, "isis.csnp.source_id") if t in (24, 25) else _one(L, "isis.psnp.source_id")
        p.add("Source ID", src, tag=True)
        ids = _all(L, "isis.csnp.lsp_id")
        p.add("LSP entries", len(ids), tag=True)
        if ids:
            p.add("First", ids[0])
    return p.out()


DESCRIPTOR = Descriptor(
    name="isis",
    title="IS-IS",
    capture=['isis'],
    control=['isis'],
    pdu_fields=PDU_FIELDS,
    pdu=[("isis", pdu_isis, 40)],
    presets=['IS-IS'],
)

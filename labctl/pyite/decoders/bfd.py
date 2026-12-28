"""BFD (RFC 5880): fast failure detection between two routers.

The descriptor of this protocol (decoders/__init__.py): what the recorder captures, how the live
show cards summarize a packet (pdu.py) and, where it has one, its ladder (exchanges.py)."""
from __future__ import annotations

from ._base import Descriptor, Ladder
from ._pdu import _all, _bit, _hex, _int as _pint, _list, _one, _Pdu

# ---------------------------------------------------------------- live show cards (pdu.py)
PDU_FIELDS = ['bfd.sta', 'bfd.my_discriminator', 'bfd.your_discriminator', 'bfd.desired_min_tx_interval', 'bfd.required_min_rx_interval', 'bfd.detect_time_multiplier']

BFD_STATE = {0: "AdminDown", 1: "Down", 2: "Init", 3: "Up"}


def pdu_bfd(L: dict) -> dict | None:
    st = _pint(_one(L, "bfd.sta"))
    p = _Pdu(f"BFD Control · {BFD_STATE.get(st, st)}")
    p.add("State", BFD_STATE.get(st, st) if st is not None else "", tag=True)
    p.add("My disc", _one(L, "bfd.my_discriminator"))
    p.add("Your disc", _one(L, "bfd.your_discriminator"))
    tx, rx = _pint(_one(L, "bfd.desired_min_tx_interval")), _pint(_one(L, "bfd.required_min_rx_interval"))
    p.add("Min TX", f"{tx // 1000} ms" if tx is not None else "", tag=True)
    p.add("Min RX", f"{rx // 1000} ms" if rx is not None else "")
    p.add("Multiplier", _one(L, "bfd.detect_time_multiplier"), tag=True)
    return p.out()


DESCRIPTOR = Descriptor(
    name="bfd",
    title="BFD",
    udp={3784: ('bfd', 'BFD Control'), 3785: ('bfd', 'BFD Echo'), 4784: ('bfd', 'BFD Control')},
    capture=['udp port 3784', 'udp port 3785', 'udp port 4784'],
    control=['bfd'],
    control_ports=['3784', '3785', '4784'],
    pdu_fields=PDU_FIELDS,
    pdu=[("bfd", pdu_bfd, 50)],
    presets=['BFD'],
)

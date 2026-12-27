"""Protocol descriptors: everything the platform knows about one protocol, in one module (#1481).

Before, a protocol was spread over the live header parser's port tables (pktparse.py), the
recorder's capture filter (history.CP_FILTER), flows.CONTROL, the show-card decoder (pdu.py), the
ladders (exchanges.py), core.py's list of ladders and the viewer. Now each of those reads the
descriptors here, and a protocol is added by adding its module to MODULES.

  decoders/<proto>.py   one protocol: DESCRIPTOR = Descriptor(...) (fields in _base.py), with its
                        show-card summary and its ladder or stream functions beside it
  decoders/named.py     protocols that are only named, recorded or counted (DESCRIPTORS = [...])
  decoders/_pdu.py, _ladder.py   helpers the summaries and ladders share

The capture presets stay in labctl/ui/protocols.yaml (the browser reads it); a descriptor names its
presets, and a test checks they exist there.
"""
from __future__ import annotations

from importlib import import_module

from ._base import Descriptor, Ladder, Stream

# Order matters where tables meet: the ladders are offered in this order, and the first module
# claiming a port keeps it.
MODULES = ["arp", "dhcp", "dns", "icmp", "bgp", "snmp", "kerberos", "ldap", "ospf", "isis", "ldp", "bfd", "vrrp", "pim",
           "syslog", "ipfix", "tcp"]

_all: list[Descriptor] | None = None


def all() -> list[Descriptor]:   # noqa: A001 - decoders.all() reads as English
    global _all
    if _all is None:
        out = [import_module(f".{m}", __name__).DESCRIPTOR for m in MODULES]
        out += import_module(".named", __name__).DESCRIPTORS
        names = [d.name for d in out]
        dup = {n for n in names if names.count(n) > 1}
        if dup:
            raise ValueError(f"two protocol descriptors named {sorted(dup)}")
        _all = out
    return _all


def get(name: str) -> Descriptor | None:
    return next((d for d in all() if d.name == name), None)


def _ports(kind: str) -> dict:
    out: dict = {}
    for d in all():
        for k, v in getattr(d, kind).items():
            out.setdefault(k, v)
    return out


def udp_ports() -> dict:
    """{UDP port: (frame.protocols name, Protocol column)} (pktparse.UDP_PORTS)."""
    return _ports("udp")


def tcp_ports() -> dict:
    return _ports("tcp")


def ip_protos() -> dict:
    return _ports("ip")


def capture_filter(ring: str = "cp") -> str:
    """The BPF filter of one recorder ring: every descriptor's capture clauses for that ring."""
    seen: list[str] = []
    for d in all():
        if d.ring == ring:
            seen += [c for c in d.capture if c not in seen]
    return " or ".join(seen)


def control_names() -> set[str]:
    return {n for d in all() for n in d.control}


def control_ports() -> set[str]:
    return {str(p) for d in all() for p in d.control_ports}


def pdu_fields() -> list[str]:
    return list(dict.fromkeys(f for d in all() for f in d.pdu_fields))


def pdu_decoders() -> list[tuple]:
    """[(frame.protocols name, summary function)], most specific first (lowest rank)."""
    rows = [(rank, name, fn) for d in all() for name, fn, rank in d.pdu]
    return [(name, fn) for _r, name, fn in sorted(rows, key=lambda r: r[0])]


def decode_as() -> list[str]:
    """tshark -d rules every descriptor asks for (core.DECODE_AS)."""
    return list(dict.fromkeys(r for d in all() for r in d.decode_as))


def redactions() -> list[str]:
    return [p for d in all() for p in d.redact]


def ladders() -> dict[str, Ladder]:
    """{protocol: Ladder}, in MODULES order."""
    return {d.name: d.ladder for d in all() if d.ladder}


def streams() -> dict[str, Stream]:
    return {d.name: d.stream for d in all() if d.stream}


__all__ = ["Descriptor", "Ladder", "Stream", "all", "get", "udp_ports", "tcp_ports", "ip_protos", "capture_filter",
           "control_names", "control_ports", "pdu_fields", "pdu_decoders", "decode_as", "redactions", "ladders", "streams"]

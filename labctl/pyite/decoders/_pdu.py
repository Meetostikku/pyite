"""Shared pieces of the live show-card decoders (pdu.py): a protocol's summary function uses these."""
from __future__ import annotations

MAX_FIELDS = 8      # a compact table, not a dissection


def _all(layers: dict, field: str) -> list[str]:
    k = field.replace(".", "_")
    v = layers.get(k)              # tshark -T ek keeps a field's case (kerberos_CNameString, snmp_msgVersion)
    if v is None:
        v = layers.get(k.lower())
    if v is None:
        return []
    return [str(x) for x in (v if isinstance(v, list) else [v])]



def _one(layers: dict, field: str, default: str = "") -> str:
    v = _all(layers, field)
    return v[0] if v else default



def _int(s: str, default: int | None = None) -> int | None:
    try:
        return int(str(s), 0)
    except (TypeError, ValueError):
        return default



def _list(vals: list[str], n: int = 3) -> str:
    """At most n values, then "+k"."""
    if not vals:
        return "none"
    return ", ".join(vals[:n]) + (f" +{len(vals) - n}" if len(vals) > n else "")



def _bit(s: str) -> bool:
    return str(s).lower() in ("1", "true")



def _hex(s: str) -> str:
    n = _int(s)
    return f"0x{n:08x}" if n is not None else s



class _Pdu:
    def __init__(self, proto: str):
        self.proto, self.fields, self.tag = proto, [], []

    def add(self, key: str, value, tag: bool = False):
        if value is None or value == "":
            return self
        self.fields.append([key, str(value)])
        if tag:
            self.tag.append(key)
        return self

    def out(self) -> dict:
        return {"proto": self.proto, "fields": self.fields[:MAX_FIELDS], "tag": [t for t in self.tag if t in dict(self.fields[:MAX_FIELDS])]}

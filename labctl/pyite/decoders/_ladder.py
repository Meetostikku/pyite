"""Shared pieces of the ladders (exchanges.py): a protocol's descriptor module groups its messages with these."""
from __future__ import annotations

BCAST_MAC = "ff:ff:ff:ff:ff:ff"
MAX_MESSAGES = 400       # per exchange; the counts cover all of them


def _1(r: dict, k: str, i: int = 0, default=None):
    v = r.get(k) or []
    return v[i] if len(v) > i else default



def _int(v, default=None):
    try:
        return int(str(v), 0)
    except (TypeError, ValueError):
        return default



def _ms(v: float) -> str:
    return f"{v / 1000:.2f} s" if v >= 1000 else f"{v * 1000:.0f} µs" if v < 1 else f"{v:.1f} ms" if v < 10 else f"{v:.0f} ms"



class Names:
    """Which node an address or a MAC belongs to: {ip: node}, {mac: node}, {node: kind}."""
    def __init__(self, ips: dict | None = None, macs: dict | None = None, kinds: dict | None = None):
        self.ips, self.macs, self.kinds = ips or {}, {k.lower(): v for k, v in (macs or {}).items()}, kinds or {}

    def ip(self, a):
        return self.ips.get(a) if a else None

    def mac(self, m):
        return self.macs.get((m or "").lower())



class _Msg:
    __slots__ = ("t", "last", "link", "pk", "seen", "proto", "dkey", "xkey", "src", "dst", "label", "kind",
                 "fields", "data", "ttl")

    def __init__(self, **kw):
        self.seen = []
        self.ttl = None
        for k, v in kw.items():
            setattr(self, k, v)



class _X:
    def __init__(self, proto, key, t):
        self.proto, self.key, self.t0, self.end = proto, key, t, t
        self.msgs: list[_Msg] = []
        self.total = 0
        self.lanes: list[str] = []
        self.sub = {}            # lane -> address shown under its name
        self.states = []         # (message index, lane, state)
        self.res = None          # DNS: the resolver's address

    def add(self, m):
        self.total += 1
        self.end = max(self.end, m.t)
        if len(self.msgs) < MAX_MESSAGES:
            self.msgs.append(m)



def _group(msgs, proto, keyf):
    from . import get        # the protocol's quiet gap, from its descriptor
    gap = get(proto).ladder.gap
    xs, open_ = [], {}
    for m in msgs:
        k = keyf(m)
        x = open_.get(k)
        if x is None or m.t - x.end > gap:
            x = open_[k] = _X(proto, k, m.t)
            xs.append(x)
        x.add(m)
    return xs


def _node(names: Names, ip=None, mac=None, prefer_mac=False):
    a, b = names.mac(mac), names.ip(ip)
    return (a or b) if prefer_mac else (b or a)


def _lane(x: _X, node, addr=None):
    if node is None:
        return None
    if node not in x.lanes:
        x.lanes.append(node)
    if addr and node not in x.sub:
        x.sub[node] = addr
    return node

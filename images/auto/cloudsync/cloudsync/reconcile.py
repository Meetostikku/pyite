"""One pass: snapshot -> World -> every construct module -> one Plan. Pure: given a snapshot and a map, the same plan."""
from __future__ import annotations

from . import edge, routes, sg, tgw, vpc, vpn
from .items import Plan
from .world import Numbers, World

# links before the routes that use them (#1528); edge before sg: the peering guard comes first in the forward chain
MODULES = (vpc, edge, tgw, routes, sg, vpn)
from . import ipv6, nacl, prefixlists, tgwpeer  # noqa: E402  sync2:net
MODULES += (prefixlists, nacl, tgwpeer, ipv6)   # sync2:net: after sg (its sets), tgw (its VRFs), routes (its tables)
from . import tgwsubnet  # noqa: E402  sync2:net (#1586)
MODULES += (tgwsubnet,)                          # sync2:net: after routes (its tables)
from . import appliance, flowlogs, lb, mirror  # noqa: E402  sync2:inspect
MODULES += (lb, appliance, mirror, flowlogs)    # sync2:inspect: last: flowlogs reads every drop rule (sg, nacl)
from . import dns, endpoints  # noqa: E402  sync2:dns
MODULES += (endpoints, dns)                    # sync2:dns: after routes (its tables); endpoints before dns (names)
from . import deps  # noqa: E402  sync2:net (#1607)
MODULES += (deps,)                               # sync2:net: keep LAST: it reads every other module's items


def plan(snap: dict, lab: dict, numbers: Numbers | None = None) -> tuple[Plan, list[str]]:
    w = World(snap, lab, numbers)
    p = Plan()
    for m in MODULES:
        m.build(w, p)
    for node, t in sorted(w.tables.items()):
        p.add(node, t.item("source/destination check, security groups, peering guard"))
    return p, w.warnings

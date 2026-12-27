"""Items that route through a device follow the item that puts the device in a VRF (Gitea #1607).

`ip link set <dev> master <vrf>` (and `nomaster`) takes the device down and up, and the kernel then deletes every
route through it, in every table: re-associating a transit gateway attachment (tgw.py), moving a VPN's tunnel device
(vpn.py) or a peering link (tgwpeer.py) to another route table would leave other tables' routes through it gone,
while their items, unchanged, are never applied again. So each item whose commands name `dev <dev>` carries a no-op
line with a digest of the item that sets <dev>'s VRF: when that item changes, they change too, and the agent undoes
and re-applies them after it (links come before the routes that use them in a node's plan, #1528).
Runs after every other construct module."""
from __future__ import annotations

import hashlib
import re

from .items import Plan

MASTER = re.compile(r"\bip link set (\S+) (?:master \S+|nomaster)\b")


def build(w, plan: Plan) -> None:
    for node, items in plan.nodes.items():
        owners: dict[str, tuple[str, str]] = {}          # device -> (item id, digest of its commands)
        for i in items.values():
            for c in i.apply:
                for dev in MASTER.findall(c):
                    owners[dev] = (i.id, hashlib.sha256("\n".join(i.apply + i.undo).encode()).hexdigest()[:12])
        if not owners:
            continue
        for i in items.values():
            text = "\n".join(i.apply)
            for dev, (oid, digest) in sorted(owners.items()):
                if oid != i.id and re.search(rf"\bdev {re.escape(dev)}(\s|$)", text):
                    i.apply.append(f": after {oid} {digest}")      # a no-op for sh; changes when the VRF changes

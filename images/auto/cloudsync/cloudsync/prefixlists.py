"""Managed prefix lists: a named set of ranges that route tables and security groups refer to by id.

In a VPC route table, a route whose destination is a prefix list becomes one kernel route per entry, all to the
route's target; a route to one of the same ranges given as a plain CIDR wins over the prefix list's entry. In a
security group, a rule whose peer is a prefix list matches an nftables interval set pl_<id> holding its entries
(sg.py writes the rule, this module the set), so editing the list changes what the rule allows without touching it.
Network ACL entries take CIDR blocks only, as in AWS. Transit gateway prefix list references are not in moto 5.2.7,
so a transit gateway route table holds plain CIDRs only."""
from __future__ import annotations

import ipaddress
import re

from .items import Item, Plan
from .world import World, table_name


def set_name(pl_id: str) -> str:
    return re.sub(r"[^A-Za-z0-9_]", "_", pl_id)          # pl-0a1… -> pl_0a1…


def lists(w: World) -> dict[str, dict]:
    return {p["PrefixListId"]: p for p in w.s.get("prefix_lists", [])}


def is6(pl: dict) -> bool:
    return pl.get("AddressFamily", "IPv4").lower() == "ipv6"


def sg_peer(w: World, pl_id: str, side: str) -> str:
    """The nft words for a security group rule whose peer is this prefix list (sg.py calls it)."""
    pl = lists(w).get(pl_id, {})
    return f"{'ip6' if is6(pl) else 'ip'} {side} @{set_name(pl_id)}"


def build(w: World, plan: Plan) -> None:
    pls = lists(w)
    # the sets, on every VPC router whose security groups name a prefix list
    named = {p["PrefixListId"] for g in w.s["security_groups"]
             for perm in g.get("IpPermissions", []) + g.get("IpPermissionsEgress", [])
             for p in perm.get("PrefixListIds", [])}
    for r, t in sorted(w.tables.items()):
        for pid in sorted(named):
            pl = pls.get(pid)
            if not pl:
                w.warn(f"a security group names prefix list {pid}, which the API doesn't list")
                t.set(set_name(pid), "ipv4_addr; flags interval", [])
                continue
            t.set(set_name(pid), f"{'ipv6_addr' if is6(pl) else 'ipv4_addr'}; flags interval",
                  sorted({e["Cidr"] for e in pl.get("Entries", [])}))
    # VPC routes to a prefix list
    from .routes import target
    for rt in w.s["route_tables"]:
        vpc_id, r = rt["VpcId"], w.router(rt["VpcId"])
        if not r:
            continue
        plain = {x.get("DestinationCidrBlock") or x.get("DestinationIpv6CidrBlock") for x in rt.get("Routes", [])}
        n, tn = w.numbers.get(rt["RouteTableId"], 100), table_name(rt)
        for route in rt.get("Routes", []):
            pid = route.get("DestinationPrefixListId")
            if not pid:
                continue
            pl = pls.get(pid)
            if not pl:
                w.warn(f"{rt['RouteTableId']} route to prefix list {pid}: the API doesn't list it")
                continue
            words, problem = target(w, vpc_id, route)
            if not words:
                w.warn(f"{rt['RouteTableId']} route {pid}: {problem}, so it isn't built")
                continue
            for e in sorted(pl.get("Entries", []), key=lambda x: x["Cidr"]):
                dst = e["Cidr"]
                if dst in plain:
                    continue                    # a plain CIDR route to the same range wins
                ip = "ip -6" if ipaddress.ip_network(dst).version == 6 else "ip"
                cmd = f"{ip} route replace {dst} {words} table {n}".replace(f"{dst} blackhole", f"blackhole {dst}")
                plan.add(r, Item(f"route table {n} {dst}", [cmd], [f"{ip} route del {dst} table {n}"],
                                 why=f"{rt['RouteTableId']} ({tn}) route {pid} ({pl.get('PrefixListName', '')}) "
                                     f"entry {dst}"))

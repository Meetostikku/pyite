"""Transit gateway peering: two transit gateways (two hub nodes, often "in two regions") joined by one link.

A peering attachment is accepted by the other side before it carries anything (state available). On each hub the
peering link belongs to the VRF of the route table that side associated the attachment with (each side associates
it in its own transit gateway). A peering attachment propagates nothing: only static routes send traffic over it, so
each side needs a static route to the other side's ranges, and the return path needs the mirror route on the other
hub. A delay on the link is the lab's (netem), not cloudsync's: no latency is claimed for a real region pair.

    tgw_peerings:      # Name tag of the peering attachment, or found by its two transit gateways' Name tags
      east-west: {tgw-east: {port: eth5, addr: 10.255.200.0}, tgw-west: {port: eth5, addr: 10.255.200.1}}"""
from __future__ import annotations

from .aws import name
from .items import Item, Plan
from .world import World, table_name


def tgw_name(w: World, tid: str) -> str:
    return name(next((t for t in w.s["tgws"] if t["TransitGatewayId"] == tid), {}))


def link(w: World, p: dict) -> dict:
    sides = {tgw_name(w, p["RequesterTgwInfo"]["TransitGatewayId"]),
             tgw_name(w, p["AccepterTgwInfo"]["TransitGatewayId"])}
    m = w.lab["tgw_peerings"].get(name(p)) if name(p) else None
    if not m:
        m = next((v for v in w.lab["tgw_peerings"].values() if set(v) == sides), None)
    if not m:
        w.warn(f"TGW peering {p['TransitGatewayAttachmentId']} ({name(p) or 'no Name tag'}): not in the lab's map")
    return m or {}


def table_of(w: World, tid: str, aid: str) -> dict | None:
    """The route table of transit gateway `tid` that this side associated the attachment with (an explicit one over
    the default table, as World.associated_table)."""
    tgw = next((t for t in w.s["tgws"] if t["TransitGatewayId"] == tid), {})
    default = (tgw.get("Options") or {}).get("AssociationDefaultRouteTableId", "")
    found = [rt for rt in w.s["tgw_route_tables"] if rt["TransitGatewayId"] == tid
             for a in rt.get("Associations", [])
             if a.get("TransitGatewayAttachmentId") == aid and a.get("State", "associated") == "associated"]
    found.sort(key=lambda rt: rt["TransitGatewayRouteTableId"] == default)
    return found[0] if found else None


def build(w: World, plan: Plan) -> None:
    for p in w.s.get("tgw_peerings", []):
        aid = p["TransitGatewayAttachmentId"]
        if p.get("State") != "available":
            continue                                    # pendingAcceptance: nothing crosses yet
        m = link(w, p)
        if not m:
            continue
        a, b = p["RequesterTgwInfo"]["TransitGatewayId"], p["AccepterTgwInfo"]["TransitGatewayId"]
        for me, other in ((a, b), (b, a)):
            hub, mine, theirs = w.hub(me), m.get(tgw_name(w, me)), m.get(tgw_name(w, other))
            if not hub or not mine or not theirs:
                continue
            rt = table_of(w, me, aid)
            vrf = table_name(rt) if rt else "tgw-none"
            port = mine["port"]
            plan.add(hub, Item(f"link {port} {aid}", [
                f"ip link set {port} master {vrf}", f"ip link set {port} up",
                f"ip addr replace {mine['addr']}/31 dev {port}"],
                [f"ip addr del {mine['addr']}/31 dev {port}", f"ip link set {port} nomaster"],
                why=f"{aid} peering {tgw_name(w, me)} <-> {tgw_name(w, other)}: " +
                    (f"associated with {vrf}" if rt else "no route table association")))
            for t in w.s["tgw_route_tables"]:
                if t["TransitGatewayId"] != me:
                    continue
                n, tv = w.numbers.get(t["TransitGatewayRouteTableId"], 200), table_name(t)
                for route in t.get("Routes", []):
                    ta = route.get("TransitGatewayAttachments") or []
                    ta = [ta] if isinstance(ta, dict) else ta
                    dst = route.get("DestinationCidrBlock")
                    if not dst or not any(x.get("TransitGatewayAttachmentId") == aid for x in ta):
                        continue
                    plan.add(hub, Item(f"route vrf {n} {dst}", [
                        f"ip route replace {dst} via {theirs['addr']} dev {port} onlink table {n}"],
                        [f"ip route del {dst} table {n}"],
                        why=f"{t['TransitGatewayRouteTableId']} ({tv}): static route to peering {aid}"))

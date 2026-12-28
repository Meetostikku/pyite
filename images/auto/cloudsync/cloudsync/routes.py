"""Route tables and their subnet associations, as platform-cloud-vpc-route-tables builds them by hand.

Each VPC route table is a kernel table on the VPC router (its number from World.numbers, its name from the Name tag).
A subnet's association is one rule per router port in that subnet: traffic coming in on the port looks up the
subnet's table (the main route table when the subnet has no explicit association), and a rule after it drops what
the table doesn't route, so nothing falls through to the router's own main table. The VPC's local route needs no
entry in any table: vpc.py's rule `to <VPC range> lookup main` comes first."""
from __future__ import annotations

import re

from .items import Item, Plan
from .world import World, table_name


def port_pref(port: str) -> int:
    m = re.search(r"(\d+)$", port)
    return int(m.group(1)) if m else 99


def ports(w: World) -> list[tuple[str, str, str, str]]:
    """(router, router port, subnet id, what) for every port of a VM or NAT gateway in a mapped VPC."""
    out = [(v.router, v.router_port, v.subnet["SubnetId"], v.node) for v in w.vms()]
    for n in w.s["nat_gateways"]:
        nat, m = w.nat_link(n["NatGatewayId"])
        sub = w.subnets.get(nat.get("SubnetId", ""))
        if m and sub and w.router(sub["VpcId"]):
            out.append((w.router(sub["VpcId"]), m["router_port"], sub["SubnetId"], m["node"]))
    return out


def target(w: World, vpc_id: str, r: dict) -> tuple[str, str]:
    """A route's next hop as `ip route` words (via … dev …, or blackhole), and a warning when it has none here."""
    if r.get("State") == "blackhole":
        return "blackhole", ""
    gw = r.get("GatewayId", "")
    if gw.startswith("igw-"):
        link = w.igw_link(gw)
        return (f"via {link['addr']} dev {link['router_port']}", "") if link else ("", f"{gw} isn't in the map")
    if r.get("NatGatewayId"):
        nat, m = w.nat_link(r["NatGatewayId"])
        ip = w.nat_ip(nat, m)
        return (f"via {ip} dev {m['router_port']} onlink", "") if m and ip else ("", f"{r['NatGatewayId']} unmapped")
    if r.get("VpcPeeringConnectionId"):
        me, other = w.peering_side(r["VpcPeeringConnectionId"], vpc_id)
        return (f"via {other['addr']} dev {me['port']}", "") if me and other else ("", "peering not in the map")
    if r.get("TransitGatewayId"):
        link = w.attachment_link(w.attachment(r["TransitGatewayId"], vpc_id))
        return (f"via {link['hub_addr']} dev {link['router_port']}", "") if link else ("", "no attachment link")
    if gw.startswith("vpce-"):                       # sync2:inspect: a gateway load balancer endpoint (lb.py)
        from .lb import endpoint_vm
        ep = endpoint_vm(w, gw)
        if ep:
            return f"via {ep.ip} dev {ep.router_port} onlink", ""
    if gw.startswith("vpce-"):                       # sync2:dns: a gateway endpoint (endpoints.py)
        from .endpoints import gateway_target
        if gateway_target(w, gw):
            return gateway_target(w, gw), ""
    if r.get("NetworkInterfaceId") or r.get("InstanceId"):
        eni = r.get("NetworkInterfaceId") or next(
            (e["NetworkInterfaceId"] for e in w.s["enis"]
             if (e.get("Attachment") or {}).get("InstanceId") == r.get("InstanceId")), "")
        vm = w.vm_by_eni(eni)
        return (f"via {vm.ip} dev {vm.router_port} onlink", "") if vm else ("", f"{eni} isn't on a lab node")
    return "", "this kind of target isn't modeled"


def build(w: World, plan: Plan) -> None:
    tables: dict[str, dict] = {}            # route table id -> table
    main: dict[str, dict] = {}              # VPC id -> its main route table
    explicit: dict[str, str] = {}           # subnet id -> route table id
    for rt in w.s["route_tables"]:
        vpc_id, r = rt["VpcId"], w.router(rt["VpcId"])
        if not r:
            continue
        tables[rt["RouteTableId"]] = rt
        n = w.numbers.get(rt["RouteTableId"], 100)
        tn = table_name(rt)
        plan.add(r, Item(f"table {n} {tn}", [
            f"grep -q '^{n}[[:space:]]' /etc/iproute2/rt_tables || printf '{n}\\t{tn}\\n' >> /etc/iproute2/rt_tables"],
            [f"sed -i '/^{n}[[:space:]]/d' /etc/iproute2/rt_tables", f"ip route flush table {n}"],
            why=f"{rt['RouteTableId']} ({tn})"))
        for a in rt.get("Associations", []):
            if a.get("Main"):
                main[vpc_id] = rt
            elif a.get("SubnetId"):
                explicit[a["SubnetId"]] = rt["RouteTableId"]
            elif a.get("GatewayId") and a.get("AssociationState", {}).get("State", "associated") == "associated":
                edge_route_table(w, plan, r, n, rt, a["GatewayId"])       # sync2:inspect: ingress routing
        for route in rt.get("Routes", []):
            dst = route.get("DestinationCidrBlock")
            if not dst or route.get("GatewayId") == "local":
                continue
            words, problem = target(w, vpc_id, route)
            if not words:
                w.warn(f"{rt['RouteTableId']} route {dst}: {problem}, so it isn't built")
                continue
            plan.add(r, Item(f"route table {n} {dst}", [f"ip route replace {dst} {words} table {n}".replace(
                f"{dst} blackhole", f"blackhole {dst}")], [f"ip route del {dst} table {n}"],
                why=f"{rt['RouteTableId']} ({tn}) route {dst}"))
    for r, port, subnet_id, what in ports(w):
        vpc_id = w.subnets[subnet_id]["VpcId"]
        rt = tables.get(explicit.get(subnet_id, "")) or main.get(vpc_id)
        if not rt:
            continue
        n, i = w.numbers.get(rt["RouteTableId"], 100), port_pref(port)
        how = "explicit association" if subnet_id in explicit else "no explicit association: the main route table"
        plan.add(r, Item(f"rule iif {port}", [
            f"ip rule del pref {100 + i} 2>/dev/null; ip rule add pref {100 + i} iif {port} lookup {n}",
            f"ip rule del pref {900 + i} 2>/dev/null; ip rule add pref {900 + i} iif {port} blackhole"],
            [f"ip rule del pref {100 + i}", f"ip rule del pref {900 + i}"],
            why=f"{subnet_id} ({what}) -> {rt['RouteTableId']} ({table_name(rt)}), {how}"))


def edge_route_table(w: World, plan: Plan, r: str, n: int, rt: dict, gw: str) -> None:
    """sync2:inspect: a route table associated with an internet gateway (an edge association) routes what comes IN
    through the gateway: a rule for the gateway's port on the VPC router, ahead of the VPC's local rule (pref 10), so a
    route for a subnet's range to an appliance (an ENI or a gateway load balancer endpoint) wins over local. A
    destination the table has no route for falls through to the local rule, as the local route would take it."""
    link = w.igw_link(gw) if gw.startswith("igw-") else {}
    if not link:
        w.warn(f"{rt['RouteTableId']}: edge association with {gw}, which isn't an internet gateway in the lab's map")
        return
    p = link["router_port"]
    plan.add(r, Item(f"rule iif {p}", [f"ip rule del pref 5 iif {p} 2>/dev/null; ip rule add pref 5 iif {p} lookup {n}"],
                     [f"ip rule del pref 5 iif {p}"],
                     why=f"{rt['RouteTableId']} ({table_name(rt)}): edge association with {gw}, ingress routing"))

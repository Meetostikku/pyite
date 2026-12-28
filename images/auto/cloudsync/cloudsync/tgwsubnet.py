"""What enters a VPC from its transit gateway attachment follows the attachment subnet's route table (Gitea #1586).

On AWS a VPC attachment has a network interface in each subnet given when it was made (subnet_ids), and traffic the
transit gateway sends into the VPC arrives there, so that subnet's route table (its explicit association, else the
VPC's main route table) decides where it goes next: centralized egress sends 0.0.0.0/0 from the attachment subnet to
a NAT gateway. Here the attachment is one link on the VPC router, so the link's port gets an ip rule into that table,
and a blackhole rule after it, as a VM's port does (routes.py). The VPC's local rule comes first, so traffic to the
VPC's own ranges is unchanged. An attachment mapped with one link per zone (`zones:`) is left to appliance.py."""
from __future__ import annotations

from .items import Item, Plan
from .routes import port_pref
from .world import World, table_name


def subnet_table(w: World, subnet_id: str, vpc_id: str) -> dict | None:
    main = None
    for rt in w.s["route_tables"]:
        if rt["VpcId"] != vpc_id:
            continue
        for a in rt.get("Associations", []):
            if a.get("SubnetId") == subnet_id:
                return rt
            if a.get("Main"):
                main = rt
    return main


def build(w: World, plan: Plan) -> None:
    subnets = {a["TransitGatewayAttachmentId"]: a.get("SubnetIds") or [] for a in w.s.get("tgw_vpc_attachments", [])}
    for a in w.s["tgw_attachments"]:
        aid, vpc_id = a["TransitGatewayAttachmentId"], a.get("ResourceId", "")
        if a.get("ResourceType") != "vpc" or not w.router(vpc_id) or not subnets.get(aid):
            continue
        link = w.attachment_link(a)
        if not link.get("router_port"):
            continue
        tables = [subnet_table(w, s, vpc_id) for s in subnets[aid]]
        rt = tables[0]
        if not rt:
            continue
        if len({t["RouteTableId"] for t in tables if t}) > 1:
            w.warn(f"{aid}: its subnets use different route tables; the lab's one link follows "
                   f"{subnets[aid][0]}'s ({rt['RouteTableId']})")
        r, port = w.router(vpc_id), link["router_port"]
        n, i = w.numbers.get(rt["RouteTableId"], 100), port_pref(port)
        how = "explicit association" if any(x.get("SubnetId") == subnets[aid][0] for x in rt.get("Associations", [])) \
            else "no explicit association: the main route table"
        plan.add(r, Item(f"rule iif {port}", [
            f"ip rule del pref {100 + i} 2>/dev/null; ip rule add pref {100 + i} iif {port} lookup {n}",
            f"ip rule del pref {900 + i} 2>/dev/null; ip rule add pref {900 + i} iif {port} blackhole"],
            [f"ip rule del pref {100 + i}", f"ip rule del pref {900 + i}"],
            why=f"{aid} arrives in {subnets[aid][0]} -> {rt['RouteTableId']} ({table_name(rt)}), {how}"))

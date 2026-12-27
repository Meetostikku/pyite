"""Transit gateways, as platform-cloud-connect-transit builds them by hand: one hub node, one VRF per transit gateway
route table, one link per VPC attachment.

An attachment's link on the hub belongs to the VRF of the route table it is associated with: that table decides
where its traffic goes. A propagation puts the attached VPC's ranges into a route table; a static route puts in what
the route says (an attachment, or a blackhole), and wins over a propagated route for the same range. A route in one
VRF may leave through a link of another VRF (Linux route leaking), which is how one table reaches every attachment
that propagates into it. An attachment with no association sits in a VRF whose table has nothing: it reaches no one."""
from __future__ import annotations

from .items import Item, Plan
from .world import World, table_name

NONE_TABLE = 199


def build(w: World, plan: Plan) -> None:
    for tgw in w.s["tgws"]:
        tid, hub = tgw["TransitGatewayId"], w.hub(tgw["TransitGatewayId"])
        if not hub:
            continue
        plan.add(hub, Item("forwarding", ["sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.send_redirects=0"],
                           why=tid))
        plan.add(hub, Item("vrf tgw-none", [
            f"ip link add tgw-none type vrf table {NONE_TABLE} 2>/dev/null; ip link set tgw-none up",
            f"ip route replace blackhole default table {NONE_TABLE}"],
            ["ip link del tgw-none"], why="attachments with no route table association"))
        atts = {a["TransitGatewayAttachmentId"]: a for a in w.s["tgw_attachments"] if a["TransitGatewayId"] == tid}
        links = {aid: w.attachment_link(a) for aid, a in atts.items() if a.get("ResourceType") == "vpc"}
        rts = [rt for rt in w.s["tgw_route_tables"] if rt["TransitGatewayId"] == tid]
        for rt in rts:
            rid = rt["TransitGatewayRouteTableId"]
            n, vrf = w.numbers.get(rid, 200), table_name(rt)
            plan.add(hub, Item(f"vrf {vrf}", [
                f"ip link add {vrf} type vrf table {n} 2>/dev/null; ip link set {vrf} up"],
                [f"ip link del {vrf}"], why=f"{rid} ({vrf}), table {n}"))
        for aid, link in links.items():
            if not link:
                continue
            a = atts[aid]
            rt = w.associated_table(aid)
            vrf = table_name(rt) if rt else "tgw-none"
            hp, r = link["hub_port"], w.router(a["ResourceId"])
            plan.add(hub, Item(f"link {hp} {aid}", [
                f"ip link set {hp} master {vrf}", f"ip link set {hp} up",
                f"ip addr replace {link['hub_addr']}/31 dev {hp}"],
                [f"ip link set {hp} nomaster"],
                why=f"{aid} ({a['ResourceId']}): " + (f"associated with {vrf}" if vrf != "tgw-none"
                                                     else "no route table association")))
            plan.add(r, Item(f"link {link['router_port']} {aid}", [
                f"ip link set {link['router_port']} up",
                f"ip addr replace {link['router_addr']}/31 dev {link['router_port']}"],
                [f"ip addr del {link['router_addr']}/31 dev {link['router_port']}"], why=f"{aid} on {tid}"))
        for rt in rts:
            rid = rt["TransitGatewayRouteTableId"]
            n, vrf = w.numbers.get(rid, 200), table_name(rt)
            # #1662: two attachments propagating the same range keep the first one's route, oldest attachment
            # first: AWS doesn't propagate "routes for the newly attached VPC" that a table already holds
            # (AWS, Transit gateway VPC attachments). A different, overlapping range is its own kernel route.
            props = sorted(rt.get("Propagations", []), key=lambda p: (
                str(atts.get(p.get("TransitGatewayAttachmentId", ""), {}).get("CreationTime", "")),
                p.get("TransitGatewayAttachmentId", "")))
            held: dict[str, str] = {}
            for p in props:
                aid = p.get("TransitGatewayAttachmentId", "")
                link, a = links.get(aid), atts.get(aid)
                if p.get("State", "enabled") != "enabled" or not link or not a:
                    continue
                for cidr in w.vpc_cidrs(a["ResourceId"]):
                    if cidr in held:
                        w.warn(f"{rid} ({vrf}): {cidr} from {aid} not propagated, {held[cidr]} already has it")
                        continue
                    held[cidr] = aid
                    plan.add(hub, Item(f"route vrf {n} {cidr}", [
                        f"ip route replace {cidr} via {link['router_addr']} dev {link['hub_port']} onlink table {n}"],
                        [f"ip route del {cidr} table {n}"], why=f"{rid} ({vrf}): propagated from {aid}"))
            for route in rt.get("Routes", []):
                dst = route.get("DestinationCidrBlock")
                if not dst or route.get("Type", "static") != "static":
                    continue
                ta = route.get("TransitGatewayAttachments") or []
                ta = [ta] if isinstance(ta, dict) else ta      # unpatched moto 5.2.7 stored one dict (Gitea #1518)
                aid = (ta[0] if ta else {}).get("TransitGatewayAttachmentId", "")
                if route.get("State") == "blackhole" and not aid:
                    cmd = f"ip route replace blackhole {dst} table {n}"
                elif links.get(aid):
                    cmd = f"ip route replace {dst} via {links[aid]['router_addr']} dev {links[aid]['hub_port']} " \
                          f"onlink table {n}"
                elif atts.get(aid, {}).get("ResourceType") == "vpn":
                    continue                                    # vpn.py routes it into the VPN's tunnel (#1553)
                elif any(x["TransitGatewayAttachmentId"] == aid for x in w.s.get("tgw_peerings", [])):
                    continue                                    # sync2:net: tgwpeer.py, over the peering link
                else:
                    w.warn(f"{rid} static route {dst}: attachment {aid or '?'} isn't in the lab's map")
                    continue
                plan.add(hub, Item(f"route vrf {n} {dst}", [cmd], [f"ip route del {dst} table {n}"],
                                   why=f"{rid} ({vrf}): static route" + (f" to {aid}" if aid else ", blackhole")))

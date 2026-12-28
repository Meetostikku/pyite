"""Transit gateway appliance mode and per-zone attachment links (sync2:inspect).

An attachment for a VPC with inspection appliances in two zones has a network interface in each zone's attachment
subnet; AWS sends traffic into the VPC through the interface in the zone it came from, so a flow from zone a to zone
b goes through zone a's appliance, and its reply through zone b's: a stateful appliance that saw only one direction
drops the flow. With appliance mode on (aws_ec2_transit_gateway_vpc_attachment appliance_mode_support = "enable"),
the transit gateway picks one interface per flow, by a hash of the flow, and uses it both ways.

The map gives the extra zone links (lab.py's `attachments` entry, documented in cloud-sync2-status.md):

    attachments:
      vpc-a:   {router_port: eth2, router_addr: 10.255.1.0, hub_port: eth1, hub_addr: 10.255.1.1, zone: a}
      vpc-hub: {router_port: eth3, router_addr: 10.255.5.0, hub_port: eth5, hub_addr: 10.255.5.1, zone: a,
                subnet: tgw-a,
                zones: {b: {router_port: eth4, router_addr: 10.255.6.0, hub_port: eth6, hub_addr: 10.255.6.1,
                            subnet: tgw-b}}}

`zone` is where an attachment's traffic enters (default a); `subnet` names (Name tag) the zone's attachment subnet,
whose route table then decides where that zone's traffic goes in the VPC (else the attachment's subnet in that zone).
On the hub each zone link joins the attachment's VRF; for every VRF with a route to the attachment, a copy of the
VRF's table per zone sends that route through the zone's link, and a mark chosen on the way in picks the copy:
the source attachment's zone (off), or a hash of the flow kept in the connection's mark, so the reply gets the same
zone (on). The copies hold the VRF's propagated and static routes (tgw.py), not routes that vpn.py adds."""
from __future__ import annotations

import re

from .aws import name
from .items import Item, Plan
from .routes import port_pref
from .world import World, table_name

AUX = 7000          # kernel tables (and marks) of the per-zone copies
PREF = 500          # their ip rules, before the VRFs' l3mdev rule (1000)


def _zones(link: dict) -> dict[str, dict]:
    """zone -> link, the main link first."""
    out = {str(link.get("zone", "a")): link}
    for z, zl in (link.get("zones") or {}).items():
        out[str(z)] = dict(zl or {})
    return out


def _subnet(w: World, vpc_id: str, zone: str, zl: dict, att_subnets: list[str]) -> dict | None:
    if zl.get("subnet"):
        s = next((s for s in w.s["subnets"] if s["VpcId"] == vpc_id and name(s) == zl["subnet"]), None)
        if s:
            return s
    return next((w.subnets[s] for s in att_subnets if s in w.subnets
                 and w.subnets[s].get("AvailabilityZone", "").endswith(zone)), None)


def _table_of(w: World, subnet: dict) -> dict | None:
    main = None
    for rt in w.s["route_tables"]:
        if rt["VpcId"] != subnet["VpcId"]:
            continue
        for a in rt.get("Associations", []):
            if a.get("SubnetId") == subnet["SubnetId"]:
                return rt
            if a.get("Main"):
                main = rt
    return main


def build(w: World, plan: Plan) -> None:
    vpcatt = {a["TransitGatewayAttachmentId"]: a for a in w.s.get("tgw_vpc_attachments", [])}
    for tgw in w.s["tgws"]:
        tid, hub = tgw["TransitGatewayId"], w.hub(tgw["TransitGatewayId"])
        if not hub:
            continue
        atts = [a for a in w.s["tgw_attachments"] if a["TransitGatewayId"] == tid and a.get("ResourceType") == "vpc"]
        multi = [(a, w.attachment_link(a)) for a in atts if (w.attachment_link(a) or {}).get("zones")]
        if not multi:
            continue
        if len(multi) > 1:
            w.warn(f"{tid}: more than one attachment with zone links; only {multi[0][0]['TransitGatewayAttachmentId']}"
                   " gets per-zone steering")
        a, link = multi[0]
        aid, vpc_id = a["TransitGatewayAttachmentId"], a["ResourceId"]
        zones = _zones(link)
        rt = w.associated_table(aid)
        vrf = table_name(rt) if rt else "tgw-none"
        r = w.router(vpc_id)
        mode = (vpcatt.get(aid, {}).get("Options") or {}).get("ApplianceModeSupport", "disable") == "enable"
        # the zone links, and each zone's subnet route table on the VPC router
        for z, zl in zones.items():
            if zl is not link:
                plan.add(hub, Item(f"link {zl['hub_port']} {aid}", [
                    f"ip link set {zl['hub_port']} master {vrf}", f"ip link set {zl['hub_port']} up",
                    f"ip addr replace {zl['hub_addr']}/31 dev {zl['hub_port']}"],
                    [f"ip link set {zl['hub_port']} nomaster"], why=f"{aid} ({vpc_id}) zone {z}: in {vrf}"))
                plan.add(r, Item(f"link {zl['router_port']} {aid}", [
                    f"ip link set {zl['router_port']} up",
                    f"ip addr replace {zl['router_addr']}/31 dev {zl['router_port']}"],
                    [f"ip addr del {zl['router_addr']}/31 dev {zl['router_port']}"], why=f"{aid} zone {z} on {tid}"))
            sub = _subnet(w, vpc_id, z, zl, vpcatt.get(aid, {}).get("SubnetIds") or [])
            srt = _table_of(w, sub) if sub else None
            if not srt:
                w.warn(f"{aid} zone {z}: no attachment subnet found (map `subnet:`), so its route table isn't used")
                continue
            n, i, port = w.numbers.get(srt["RouteTableId"], 100), port_pref(zl["router_port"]), zl["router_port"]
            plan.add(r, Item(f"rule iif {port}", [
                f"ip rule del pref {100 + i} 2>/dev/null; ip rule add pref {100 + i} iif {port} lookup {n}",
                f"ip rule del pref {900 + i} 2>/dev/null; ip rule add pref {900 + i} iif {port} blackhole"],
                [f"ip rule del pref {100 + i}", f"ip rule del pref {900 + i}"],
                why=f"{aid} zone {z} arrives in {sub['SubnetId']} ({name(sub)}) -> {srt['RouteTableId']} "
                    f"({table_name(srt)})"))
        # the hub: a copy of each VRF table that routes to this attachment, one per zone
        via = f"via {link['router_addr']} dev {link['hub_port']} onlink"
        items = plan.nodes.get(hub, {})
        tables: dict[int, list[str]] = {}
        for iid, it in items.items():
            m = re.fullmatch(r"route vrf (\d+) (\S+)", iid)
            if m:
                tables.setdefault(int(m.group(1)), []).extend(it.apply)
        tables = {n: cmds for n, cmds in tables.items() if any(via in c for c in cmds)}
        aux: dict[tuple[int, str], int] = {}
        for n, cmds in sorted(tables.items()):
            for z, zl in zones.items():
                t = w.numbers.get(f"appliance {aid} {n} {z}", AUX)
                aux[(n, z)] = t
                zvia = f"via {zl['router_addr']} dev {zl['hub_port']} onlink"
                copy = [re.sub(rf"table {n}$", f"table {t}", c.replace(via, zvia)) for c in cmds]
                plan.add(hub, Item(f"zone table {t}", [f"ip route flush table {t} 2>/dev/null; true", *copy,
                                                       f"ip rule del pref {PREF + t - AUX} 2>/dev/null; "
                                                       f"ip rule add pref {PREF + t - AUX} fwmark {t} lookup {t}"],
                                   [f"ip rule del pref {PREF + t - AUX}", f"ip route flush table {t}"],
                                   why=f"table {n}, with {aid} through zone {z}'s link"))
        # which zone: the source attachment's (appliance mode off), or the flow's hash (on)
        spokes = []
        for b in w.s["tgw_attachments"]:
            if b["TransitGatewayId"] != tid or b["TransitGatewayAttachmentId"] == aid:
                continue
            bl = w.attachment_link(b) if b.get("ResourceType") == "vpc" else {}
            brt = w.associated_table(b["TransitGatewayAttachmentId"])
            if not bl or not brt:
                continue
            n = w.numbers.get(brt["TransitGatewayRouteTableId"], 200)
            if n in tables:
                # the zone it enters by: the map's `zone`, else its attachment subnet's zone (AWS), else a
                va = next((x for x in w.s.get("tgw_vpc_attachments", [])
                           if x.get("TransitGatewayAttachmentId") == b["TransitGatewayAttachmentId"]), {})
                sz = next((w.subnets[x].get("AvailabilityZone", "") for x in va.get("SubnetIds", []) if x in w.subnets), "")
                spokes.append((bl["hub_port"], str(bl.get("zone") or sz or "a"), n, b["TransitGatewayAttachmentId"]))
        names = list(zones)
        lines = ["table ip appliance", "delete table ip appliance", "table ip appliance {", "  chain prerouting {",
                 "    type filter hook prerouting priority mangle; policy accept;"]
        if mode and spokes:
            ports = ", ".join(f'"{p}"' for p, _, _, _ in spokes)
            lines.append(f"    iifname {{ {ports} }} ct state new ct mark set jhash ip saddr . ip daddr . meta l4proto"
                         f' . th sport . th dport mod {len(names)} offset 1 comment "appliance mode: one zone per flow"')
        for p, z, n, bid in spokes:
            if mode:
                for k, zz in enumerate(names, 1):
                    lines.append(f'    iifname "{p}" ct mark {k} meta mark set {aux[(n, zz)]} '
                                 f'comment "{bid}: this flow uses zone {zz}"')
            else:
                zz = next((x for x in names if x == z or z.endswith(x) or x.endswith(z)), names[0])
                lines.append(f'    iifname "{p}" meta mark set {aux[(n, zz)]} comment "{bid} is in zone {z}: '
                             f'{aid} through zone {zz}"')
        lines += ["  }", "}"]
        plan.add(hub, Item("nft table ip appliance", [
            "sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=0",
            "nft -f - <<'NFT'\n" + "\n".join(lines) + "\nNFT"], ["nft delete table ip appliance"],
            why=f"{aid}: appliance mode {'on: a zone per flow, both ways' if mode else 'off: the source zone'}"))

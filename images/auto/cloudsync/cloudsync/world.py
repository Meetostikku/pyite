"""The snapshot and the lab's map, joined: which lab node and port each AWS object lives on.

Every construct module asks World questions such as "which node is VPC vpc-0a1…'s router?" or "which VM node and
router port holds network interface eni-0b2…?", so the joining is written once, here."""
from __future__ import annotations

import ipaddress
from dataclasses import dataclass

from .aws import name, tag
from .items import Nft


@dataclass
class Vm:
    """A network interface that lives on a lab node: its addresses, subnet and groups, and where it plugs in."""
    node: str            # the lab node (pyite:node tag)
    port: str            # the node's own interface (eth1)
    router: str          # the VPC router node
    router_port: str     # its port toward this VM
    eni: dict            # the network interface as moto describes it
    subnet: dict
    vpc: dict

    @property
    def ip(self) -> str:
        return self.eni["PrivateIpAddress"]

    @property
    def ips(self) -> list[str]:
        return [a["PrivateIpAddress"] for a in self.eni.get("PrivateIpAddresses", [])] or [self.ip]

    @property
    def prefixlen(self) -> int:
        return ipaddress.ip_network(self.subnet["CidrBlock"]).prefixlen

    @property
    def gateway(self) -> str:
        """The subnet's router address: its network address + 1, as in every cloud."""
        return str(ipaddress.ip_network(self.subnet["CidrBlock"]).network_address + 1)


class World:
    def __init__(self, snap: dict, lab: dict, numbers: "Numbers | None" = None) -> None:
        self.s, self.lab = snap, lab
        self.numbers = numbers or Numbers()
        self.vpcs = {v["VpcId"]: v for v in snap["vpcs"]}
        self.subnets = {s["SubnetId"]: s for s in snap["subnets"]}
        self.warnings: list[str] = []
        self.tables: dict[str, Nft] = {}

    def nft(self, node: str) -> Nft:
        """The VPC router's table inet vpc, which vpc.py, sg.py and edge.py each add to."""
        return self.tables.setdefault(node, Nft("inet", "vpc"))

    def warn(self, msg: str) -> None:
        if msg not in self.warnings:
            self.warnings.append(msg)

    # VPCs and their routers -------------------------------------------------------------------------------------
    def router(self, vpc_id: str) -> str:
        """The lab node that plays this VPC's router, or '' if the lab doesn't map the VPC."""
        v = self.vpcs.get(vpc_id)
        return (self.lab["vpcs"].get(name(v)) or {}).get("router", "") if v else ""

    def vpc_cidrs(self, vpc_id: str) -> list[str]:
        v = self.vpcs[vpc_id]
        cidrs = [a["CidrBlock"] for a in v.get("CidrBlockAssociationSet", [])
                 if a.get("CidrBlockState", {}).get("State", "associated") == "associated"]
        return cidrs or [v["CidrBlock"]]

    def mapped_vpcs(self) -> list[dict]:
        out = []
        for v in self.s["vpcs"]:
            if self.router(v["VpcId"]):
                out.append(v)
            elif name(v):
                self.warn(f"VPC {v['VpcId']} ({name(v)}): no router in the lab's map, so nothing is built for it")
        return out

    # VMs --------------------------------------------------------------------------------------------------------
    def vms(self) -> list[Vm]:
        """Every network interface tagged (or attached to an instance tagged) pyite:node = a node in the map."""
        inst_node = {i["InstanceId"]: tag(i, "pyite:node") for i in self.s["instances"] if tag(i, "pyite:node")}
        out = []
        for e in self.s["enis"]:
            node = tag(e, "pyite:node") or inst_node.get((e.get("Attachment") or {}).get("InstanceId", ""), "")
            if not node:
                continue
            m = self.lab["nodes"].get(node)
            sub = self.subnets.get(e.get("SubnetId", ""))
            if not m or not sub:
                self.warn(f"{e['NetworkInterfaceId']} is tagged pyite:node={node}, which the lab's map doesn't list")
                continue
            r = self.router(sub["VpcId"])
            if not r:
                continue
            # sync2:inspect: a node with an ENI in a second VPC: `vpcs: {<VPC Name>: {router_port, port}}` in its entry
            m = {**m, **((m.get("vpcs") or {}).get(name(self.vpcs[sub["VpcId"]])) or {})}
            out.append(Vm(node, m.get("port", "eth1"), r, m["router_port"], e, sub, self.vpcs[sub["VpcId"]]))
        from . import lb                # sync2:inspect: load balancer nodes and GWLB endpoints are VMs in their subnets
        out += lb.vms(self)
        return sorted(out, key=lambda x: (x.router, x.router_port))

    def vm_by_eni(self, eni_id: str) -> Vm | None:
        return next((v for v in self.vms() if v.eni["NetworkInterfaceId"] == eni_id), None)

    # gateways and links -----------------------------------------------------------------------------------------
    def igw_link(self, igw_id: str) -> dict:
        igw = next((g for g in self.s["igws"] if g["InternetGatewayId"] == igw_id), None)
        m = self.lab["internet_gateways"].get(name(igw)) if igw else None
        if igw and not m:
            self.warn(f"internet gateway {igw_id} ({name(igw) or 'no Name tag'}): not in the lab's map")
        return m or {}

    def nat_link(self, nat_id: str) -> tuple[dict, dict]:
        nat = next((n for n in self.s["nat_gateways"] if n["NatGatewayId"] == nat_id), None)
        m = self.lab["nat_gateways"].get(name(nat)) if nat else None
        if nat and not m:
            self.warn(f"NAT gateway {nat_id} ({name(nat) or 'no Name tag'}): not in the lab's map")
        return (nat or {}), (m or {})

    def nat_ip(self, nat: dict, m: dict) -> str:
        """The NAT gateway's private address. moto 5.2.7 picks a random 10.x address outside the subnet, so an
        address outside the subnet gives way to the map's `addr` (what AWS would have taken from the subnet)."""
        ip = (nat.get("NatGatewayAddresses") or [{}])[0].get("PrivateIp", "")
        sub = self.subnets.get(nat.get("SubnetId", ""))
        if sub and ip and ipaddress.ip_address(ip) in ipaddress.ip_network(sub["CidrBlock"]):
            return ip
        return m.get("addr", ip)

    def peering_side(self, pcx_id: str, vpc_id: str) -> tuple[dict, dict]:
        """(this VPC's side, the other side) of a peering link, from the lab's map."""
        p = next((x for x in self.s["peerings"] if x["VpcPeeringConnectionId"] == pcx_id), None)
        m = self.lab["peerings"].get(name(p)) if p else None
        if not p or not m:
            if p:
                self.warn(f"peering {pcx_id} ({name(p) or 'no Name tag'}): not in the lab's map")
            return {}, {}
        me = name(self.vpcs[vpc_id])
        other = next((k for k in m if k != me), "")
        return m.get(me, {}), m.get(other, {})

    def attachment(self, tgw_id: str, vpc_id: str) -> dict:
        return next((a for a in self.s["tgw_attachments"] if a["TransitGatewayId"] == tgw_id
                     and a.get("ResourceType") == "vpc" and a.get("ResourceId") == vpc_id), {})

    def attachment_link(self, att: dict) -> dict:
        """The lab's link for a VPC attachment, found by the attachment's Name tag or else by the attached VPC's
        (moto 5.2.7 drops the tags given when an attachment is created)."""
        m = None
        if att:
            vpc = self.vpcs.get(att.get("ResourceId", ""), {})
            m = self.lab["attachments"].get(name(att)) or self.lab["attachments"].get(name(vpc))
        if att and not m:
            self.warn(f"attachment {att.get('TransitGatewayAttachmentId')} ({name(att) or 'no Name tag'}): "
                      "not in the lab's map")
        if m and not m.get("hub_port") and m.get("zones"):     # sync2:inspect: only `zones:` given (appliance.py)
            (z, first), *rest = sorted(m["zones"].items())     # the first zone's link is the attachment's main link
            m = {**{k: v for k, v in m.items() if k != "zones"}, **(first or {}), "zone": str(z), "zones": dict(rest)}
        return m or {}

    def associated_table(self, att_id: str) -> dict | None:
        """The transit gateway route table an attachment is associated with: an explicit association over the default
        one (moto 5.2.7 keeps both), else the attachment's own Association field (moto lists a VPN attachment's
        default association only there)."""
        found = [rt for rt in self.s["tgw_route_tables"] for a in rt.get("Associations", [])
                 if a.get("TransitGatewayAttachmentId") == att_id and a.get("State", "associated") == "associated"]
        att = next((a for a in self.s["tgw_attachments"] if a["TransitGatewayAttachmentId"] == att_id), {})
        tgw = next((t for t in self.s["tgws"] if t["TransitGatewayId"] == att.get("TransitGatewayId")), {})
        default = (tgw.get("Options") or {}).get("AssociationDefaultRouteTableId", "")
        found.sort(key=lambda rt: rt["TransitGatewayRouteTableId"] == default)
        if found:
            return found[0]
        rid = (att.get("Association") or {}).get("TransitGatewayRouteTableId", "")
        return next((rt for rt in self.s["tgw_route_tables"] if rt["TransitGatewayRouteTableId"] == rid), None)

    def hub(self, tgw_id: str) -> str:
        t = next((x for x in self.s["tgws"] if x["TransitGatewayId"] == tgw_id), None)
        return (self.lab["transit_gateways"].get(name(t)) or {}).get("node", "") if t else ""


class Numbers:
    """Kernel table numbers for route tables and VRFs, kept stable for as long as cloudsync runs (and in a file across
    its restarts), so creating a second route table never renumbers the first."""

    def __init__(self, path: str | None = None) -> None:
        import json
        import os
        self.path, self.map = path, {}
        if path and os.path.exists(path):
            with open(path) as f:
                self.map = json.load(f)

    def get(self, key: str, base: int) -> int:
        if key not in self.map:
            used = set(self.map.values())
            n = base
            while n in used:
                n += 1
            self.map[key] = n
            if self.path:
                import json
                import os
                os.makedirs(os.path.dirname(self.path) or ".", exist_ok=True)
                with open(self.path, "w") as f:
                    json.dump(self.map, f, indent=1)
        return self.map[key]


def table_name(rt: dict) -> str:
    """A route table's name in the kernel: its Name tag if it has one (rt-private), else its id."""
    import re
    main = any(a.get("Main") for a in rt.get("Associations", []))
    n = name(rt) or ("rt-main" if main else "") or rt.get("RouteTableId") or rt.get("TransitGatewayRouteTableId", "")
    return re.sub(r"[^A-Za-z0-9_.-]", "-", n)[:15]

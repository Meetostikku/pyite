"""cloudsync export: one JSON document saying which AWS object lives where in the lab (the viewer's cloud tabs, ADR-0020).

    cloudsync export          print it (the viewer's server runs this on the api node: labctl/pyite/tabs/_cloud.py)

It joins what moto holds with where cloudsync builds it, without changing anything: the kernel table numbers are
read from cloudsync's own file (tables.json) and never written, so a route table cloudsync hasn't built yet shows
`table: null`. Pure (`document(snap, map, numbers)`): tested on the recorded snapshot (labctl/tests/test_cloudsync_export.py).

  vpcs              [{id, name, cidrs, router}]
  subnets           [{id, name, vpc, cidr, az, route_table, association: explicit|main, acl}]
  enis              [{id, node, port, router, router_port, ips, subnet, vpc, groups}]
  route_tables      [{id, name, vpc, router, table, kernel_name, main, subnets, edge,
                      routes: [{dst, target, target_type, origin: local|static|propagated, state, kernel, problem}]}]
  security_groups   [{id, name, vpc, chains: {in, out}, members, rules: [{dir, label, peer}]}]
  network_acls      [{id, vpc, default, subnets, chains: {in, out}, entries: [{n, dir, action, label}]}]
  transit_gateways  [{id, name, hub}]
  tgw_attachments   [{id, tgw, type, resource, name, route_table, hub_port, hub_addr, router_port, router_addr}]
  tgw_route_tables  [{id, name, tgw, hub, vrf, table, attachments,
                      routes: [{dst, attachment, resource, origin: static|propagated, state}]}]
  nodes             {node: [{id, why}]}   every item each node holds, in order, with the AWS object it comes from
  warnings          what the API holds that the lab can't build
"""
from __future__ import annotations

import json
import os
import time

from .aws import name
from .world import Numbers, World, table_name

TARGETS = (("GatewayId", "gateway"), ("NatGatewayId", "nat-gateway"), ("VpcPeeringConnectionId", "peering"),
           ("TransitGatewayId", "transit-gateway"), ("NetworkInterfaceId", "network-interface"),
           ("InstanceId", "instance"), ("EgressOnlyInternetGatewayId", "egress-only-internet-gateway"),
           ("LocalGatewayId", "local-gateway"), ("CarrierGatewayId", "carrier-gateway"),
           ("CoreNetworkArn", "core-network"))


class ReadOnlyNumbers(Numbers):
    """cloudsync's table numbers as the running reconciler saved them, never written: a key it hasn't numbered yet
    gets a number for this one document only (built() says which keys the reconciler really numbered)."""

    def __init__(self, path: str | None = None) -> None:
        super().__init__(path)
        self.path, self.saved = None, set(self.map)

    def built(self, key: str) -> int | None:
        return self.map.get(key) if key in self.saved else None


def _num(w: World, key: str, base: int) -> int | None:
    """The kernel table cloudsync numbered for a route table, or None before it has (ReadOnlyNumbers)."""
    n = w.numbers.get(key, base)
    return w.numbers.built(key) if isinstance(w.numbers, ReadOnlyNumbers) else n


def _target(r: dict) -> tuple[str, str]:
    for k, kind in TARGETS:
        if r.get(k):
            v = r[k]
            if k == "GatewayId":
                kind = "local" if v == "local" else "internet-gateway" if v.startswith("igw-") else \
                    "vpc-endpoint" if v.startswith("vpce-") else "virtual-private-gateway" if v.startswith("vgw-") \
                    else "gateway"
            return v, kind
    return "", "none"


def _origin(r: dict) -> str:
    o = r.get("Origin", "")
    return "local" if o == "CreateRouteTable" else "propagated" if o == "EnableVgwRoutePropagation" else "static"


def _vpc_route_tables(w: World) -> list[dict]:
    from .routes import target as kernel_target
    out = []
    explicit = {a["SubnetId"]: rt["RouteTableId"] for rt in w.s["route_tables"] for a in rt.get("Associations", [])
                if a.get("SubnetId")}
    for rt in w.s["route_tables"]:
        vpc_id, r = rt["VpcId"], w.router(rt["VpcId"])
        main = any(a.get("Main") for a in rt.get("Associations", []))
        subs = [a["SubnetId"] for a in rt.get("Associations", []) if a.get("SubnetId")]
        if main:
            subs += [s["SubnetId"] for s in w.s["subnets"] if s["VpcId"] == vpc_id and s["SubnetId"] not in explicit]
        routes = []
        for route in rt.get("Routes", []):
            dst = route.get("DestinationCidrBlock") or route.get("DestinationIpv6CidrBlock") or \
                route.get("DestinationPrefixListId", "")
            tgt, kind = _target(route)
            kernel, problem = "", ""
            if r and kind != "local" and route.get("DestinationCidrBlock"):
                kernel, problem = kernel_target(w, vpc_id, route)
            routes.append({"dst": dst, "target": tgt, "target_type": kind, "origin": _origin(route),
                           "state": route.get("State", "active"), "kernel": kernel, "problem": problem})
        out.append({"id": rt["RouteTableId"], "name": name(rt), "vpc": vpc_id, "router": r,
                    "table": _num(w, rt["RouteTableId"], 100), "kernel_name": table_name(rt), "main": main,
                    "subnets": sorted(set(subs)),
                    "edge": [a["GatewayId"] for a in rt.get("Associations", []) if a.get("GatewayId")],
                    "routes": routes})
    return out


def _subnets(w: World) -> list[dict]:
    from .nacl import subnet_acls
    acls = subnet_acls(w)
    explicit = {a["SubnetId"]: rt["RouteTableId"] for rt in w.s["route_tables"] for a in rt.get("Associations", [])
                if a.get("SubnetId")}
    main = {rt["VpcId"]: rt["RouteTableId"] for rt in w.s["route_tables"]
            if any(a.get("Main") for a in rt.get("Associations", []))}
    return [{"id": s["SubnetId"], "name": name(s), "vpc": s["VpcId"], "cidr": s.get("CidrBlock", ""),
             "az": s.get("AvailabilityZone", ""), "route_table": explicit.get(s["SubnetId"]) or main.get(s["VpcId"], ""),
             "association": "explicit" if s["SubnetId"] in explicit else "main",
             "acl": (acls.get(s["SubnetId"]) or {}).get("NetworkAclId", "")} for s in w.s["subnets"]]


def _security_groups(w: World) -> list[dict]:
    from .sg import cname, label_of, peers
    members: dict[str, list[str]] = {}
    for v in w.vms():
        for g in v.eni.get("Groups", []):
            members.setdefault(g["GroupId"], []).extend(v.ips)
    out = []
    for g in w.s["security_groups"]:
        gid = g["GroupId"]
        rules = []
        for inbound, key in ((True, "IpPermissions"), (False, "IpPermissionsEgress")):
            for perm in g.get(key, []):
                for _, peer in peers(perm, inbound, w):
                    rules.append({"dir": "inbound" if inbound else "outbound", "label": label_of(perm), "peer": peer})
        out.append({"id": gid, "name": g.get("GroupName", ""), "vpc": g.get("VpcId", ""),
                    "chains": {"in": f"{cname(gid)}_in", "out": f"{cname(gid)}_out"},
                    "members": sorted(set(members.get(gid, []))), "rules": rules})
    return out


def _network_acls(w: World) -> list[dict]:
    from .nacl import STAR, cname, entries, label
    out = []
    for acl in w.s.get("network_acls", []):
        es = []
        for egress in (False, True):
            for e in entries(w, acl, egress):
                es.append({"n": e["RuleNumber"], "dir": "outbound" if egress else "inbound",
                           "action": e.get("RuleAction", ""), "label": label(e)})
            es.append({"n": "*", "dir": "outbound" if egress else "inbound", "action": "deny", "label": "all"})
        out.append({"id": acl["NetworkAclId"], "vpc": acl.get("VpcId", ""), "default": bool(acl.get("IsDefault")),
                    "subnets": sorted(a["SubnetId"] for a in acl.get("Associations", []) if a.get("SubnetId")),
                    "chains": {"in": f"{cname(acl['NetworkAclId'])}_in", "out": f"{cname(acl['NetworkAclId'])}_out"},
                    "entries": es, "star": STAR})
    return out


def _tgw(w: World) -> tuple[list[dict], list[dict], list[dict]]:
    tgws = [{"id": t["TransitGatewayId"], "name": name(t), "hub": w.hub(t["TransitGatewayId"])} for t in w.s["tgws"]]
    atts = []
    for a in w.s["tgw_attachments"]:
        link = w.attachment_link(a) if a.get("ResourceType") == "vpc" else {}
        rt = w.associated_table(a["TransitGatewayAttachmentId"])
        atts.append({"id": a["TransitGatewayAttachmentId"], "tgw": a["TransitGatewayId"],
                     "type": a.get("ResourceType", ""), "resource": a.get("ResourceId", ""), "name": name(a),
                     "route_table": rt["TransitGatewayRouteTableId"] if rt else "",
                     **{k: link.get(k, "") for k in ("hub_port", "hub_addr", "router_port", "router_addr")}})
    by_att = {a["TransitGatewayAttachmentId"]: a for a in w.s["tgw_attachments"]}
    rts = []
    for rt in w.s["tgw_route_tables"]:
        rid = rt["TransitGatewayRouteTableId"]
        routes = []
        for p in rt.get("Propagations", []):
            a = by_att.get(p.get("TransitGatewayAttachmentId", ""), {})
            if a.get("ResourceType") == "vpc" and a.get("ResourceId") in w.vpcs:
                for cidr in w.vpc_cidrs(a["ResourceId"]):
                    routes.append({"dst": cidr, "attachment": a["TransitGatewayAttachmentId"],
                                   "resource": a["ResourceId"], "origin": "propagated",
                                   "state": "active" if p.get("State", "enabled") == "enabled" else "disabled"})
            elif a:   # a VPN or peering attachment propagates what BGP learns: the hub's own table holds those
                routes.append({"dst": "", "attachment": a["TransitGatewayAttachmentId"],
                               "resource": a.get("ResourceId", ""), "origin": "propagated", "state": p.get("State", "")})
        for route in rt.get("Routes", []):
            ta = route.get("TransitGatewayAttachments") or []
            ta = [ta] if isinstance(ta, dict) else ta
            first = ta[0] if ta else {}
            routes.append({"dst": route.get("DestinationCidrBlock", ""),
                           "attachment": first.get("TransitGatewayAttachmentId", ""),
                           "resource": first.get("ResourceId", ""), "origin": route.get("Type", "static"),
                           "state": route.get("State", "active")})
        rts.append({"id": rid, "name": name(rt), "tgw": rt["TransitGatewayId"], "hub": w.hub(rt["TransitGatewayId"]),
                    "vrf": table_name(rt), "table": _num(w, rid, 200),
                    # the attachments whose traffic this table routes (an explicit association over the default one)
                    "attachments": sorted(a["id"] for a in atts if a["route_table"] == rid),
                    "routes": routes})
    return tgws, atts, rts


def document(snap: dict, labmap: dict, numbers: Numbers | None = None) -> dict:
    from .reconcile import plan
    numbers = numbers if numbers is not None else ReadOnlyNumbers()
    p, warnings = plan(snap, labmap, numbers)
    w = World(snap, labmap, numbers)
    tgws, atts, trts = _tgw(w)
    return {
        "version": 1,
        "vpcs": [{"id": v["VpcId"], "name": name(v), "cidrs": w.vpc_cidrs(v["VpcId"]), "router": w.router(v["VpcId"])}
                 for v in snap["vpcs"]],
        "subnets": _subnets(w),
        "enis": [{"id": v.eni["NetworkInterfaceId"], "node": v.node, "port": v.port, "router": v.router,
                  "router_port": v.router_port, "ips": v.ips, "subnet": v.subnet["SubnetId"], "vpc": v.vpc["VpcId"],
                  "groups": [g["GroupId"] for g in v.eni.get("Groups", [])]} for v in w.vms()],
        "route_tables": _vpc_route_tables(w),
        "security_groups": _security_groups(w),
        "network_acls": _network_acls(w),
        "transit_gateways": tgws,
        "tgw_attachments": atts,
        "tgw_route_tables": trts,
        "nodes": {n: [{"id": i.id, "why": i.why} for i in its.values()] for n, its in sorted(p.nodes.items())},
        "warnings": warnings,
    }


def main() -> int:
    from . import aws, lab
    state = os.environ.get("CLOUDSYNC_STATE", "/var/lib/cloudsync")
    m = lab.load()
    doc = document(aws.snapshot_regions(m["regions"]), m, ReadOnlyNumbers(os.path.join(state, "tables.json")))
    doc["t"] = time.time()
    print(json.dumps(doc, indent=1, default=str))
    return 0

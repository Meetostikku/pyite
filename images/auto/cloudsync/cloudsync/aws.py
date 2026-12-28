"""Read moto's objects with the same boto3 Describe calls any AWS client makes, into one plain snapshot (dicts and
lists, as boto3 returns them). The construct modules read only this snapshot, so they can be tested without moto."""
from __future__ import annotations

import os

ENDPOINT = os.environ.get("CLOUDSYNC_ENDPOINT", "http://127.0.0.1:5000")
REGION = os.environ.get("CLOUDSYNC_REGION", "us-east-1")


def client(service: str = "ec2", region: str | None = None):
    import boto3   # imported here: the construct modules and their tests don't need boto3
    return boto3.client(service, endpoint_url=ENDPOINT, region_name=region or REGION,
                        aws_access_key_id="pyite", aws_secret_access_key="pyite")


def _all(call, key: str, **kw) -> list:
    out, token = [], None
    while True:
        r = call(**kw, **({"NextToken": token} if token else {}))
        out += r.get(key, [])
        token = r.get("NextToken")
        if not token:
            return out


def snapshot(region: str | None = None) -> dict:
    ec2 = client("ec2", region)
    s = {
        "vpcs": _all(ec2.describe_vpcs, "Vpcs"),
        "subnets": _all(ec2.describe_subnets, "Subnets"),
        "instances": [i for r in _all(ec2.describe_instances, "Reservations") for i in r["Instances"]
                      if i.get("State", {}).get("Name") not in ("terminated", "shutting-down")],
        "enis": _all(ec2.describe_network_interfaces, "NetworkInterfaces"),
        "route_tables": _all(ec2.describe_route_tables, "RouteTables"),
        "igws": _all(ec2.describe_internet_gateways, "InternetGateways"),
        "nat_gateways": [n for n in _all(ec2.describe_nat_gateways, "NatGateways")
                         if n.get("State") not in ("deleted", "deleting", "failed")],
        "addresses": ec2.describe_addresses().get("Addresses", []),
        "security_groups": _all(ec2.describe_security_groups, "SecurityGroups"),
        "peerings": [p for p in _all(ec2.describe_vpc_peering_connections, "VpcPeeringConnections")
                     if p.get("Status", {}).get("Code") == "active"],
        "tgws": [t for t in _all(ec2.describe_transit_gateways, "TransitGateways") if t.get("State") != "deleted"],
        "tgw_attachments": [a for a in _all(ec2.describe_transit_gateway_attachments, "TransitGatewayAttachments")
                            if a.get("State") not in ("deleted", "deleting")],
        "tgw_route_tables": [t for t in _all(ec2.describe_transit_gateway_route_tables, "TransitGatewayRouteTables")
                             if t.get("State") != "deleted"],
        "vpn_connections": [v for v in ec2.describe_vpn_connections().get("VpnConnections", [])
                            if v.get("State") not in ("deleted", "deleting")],
        "customer_gateways": [c for c in ec2.describe_customer_gateways().get("CustomerGateways", [])
                              if c.get("State") != "deleted"],
    }
    for rt in s["tgw_route_tables"]:
        rid = rt["TransitGatewayRouteTableId"]
        rt["Associations"] = ec2.get_transit_gateway_route_table_associations(
            TransitGatewayRouteTableId=rid).get("Associations", [])
        rt["Propagations"] = ec2.get_transit_gateway_route_table_propagations(
            TransitGatewayRouteTableId=rid).get("TransitGatewayRouteTablePropagations", [])
        rt["Routes"] = ec2.search_transit_gateway_routes(
            TransitGatewayRouteTableId=rid, Filters=[{"Name": "type", "Values": ["static"]}]).get("Routes", [])
    # sync2:net: network ACLs, managed prefix lists (with their entries), egress-only internet gateways, TGW peering
    s["network_acls"] = _all(ec2.describe_network_acls, "NetworkAcls")
    s["prefix_lists"] = [dict(p, Entries=_all(ec2.get_managed_prefix_list_entries, "Entries",
                                              PrefixListId=p["PrefixListId"]))
                         for p in _all(ec2.describe_managed_prefix_lists, "PrefixLists")
                         if p.get("State", "").startswith(("create-complete", "modify-complete"))]
    s["eigws"] = _all(ec2.describe_egress_only_internet_gateways, "EgressOnlyInternetGateways")
    s["tgw_peerings"] = [p for p in _all(ec2.describe_transit_gateway_peering_attachments,
                                         "TransitGatewayPeeringAttachments")
                         if p.get("RequesterTgwInfo")      # moto 5.2.7 lists VPC attachments here too
                         and p.get("State") not in ("deleted", "deleting", "rejected", "failed")]
    s["tgw_vpc_attachments"] = [a for a in _all(ec2.describe_transit_gateway_vpc_attachments,     # #1586
                                                "TransitGatewayVpcAttachments")
                                if a.get("State") not in ("deleted", "deleting")]
    from . import snap_inspect      # sync2:inspect: load balancers, flow logs, traffic mirrors, VPC attachment options
    snap_inspect.add(s, ec2, client("elbv2", region))
    from . import dns              # sync2:dns: Route 53 zones, VPC DNS attributes, Resolver endpoints/rules, endpoints
    dns.add(s, ec2, client("route53", region), client("route53resolver", region))
    return s


def snapshot_regions(regions: list[str] | None) -> dict:
    """sync2:net: one snapshot of every region the lab's map lists (`regions:`), lists joined; an object two regions
    both return (a TGW peering attachment is listed on both sides) is kept once."""
    import json
    if not regions:
        return snapshot()
    out: dict = {}
    for r in regions:
        for k, objs in snapshot(r).items():
            have = out.setdefault(k, [])
            seen = {json.dumps(o, sort_keys=True, default=str) for o in have}
            have += [o for o in objs if json.dumps(o, sort_keys=True, default=str) not in seen]
    return out


def name(obj: dict) -> str:
    """An object's Name tag, the handle a lab's map uses for it ("" if it has none)."""
    return tag(obj, "Name")


def tag(obj: dict, key: str) -> str:
    for t in (obj.get("Tags") or []) + (obj.get("TagSet") or []):     # network interfaces call it TagSet
        if t.get("Key") == key:
            return t.get("Value", "")
    return ""

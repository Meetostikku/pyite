"""The snapshot's part for inspection and load balancing (sync2:inspect): Elastic Load Balancing (application,
network and gateway load balancers with their listeners, attributes and target groups with their targets), VPC flow
logs, traffic mirror filters/targets/sessions, transit gateway VPC attachments with their options (appliance mode),
and VPC endpoints (gateway load balancer endpoints). Every key is optional for the construct modules (.get(k, []))."""
from __future__ import annotations


def _all(call, key: str, marker: str = "NextToken", **kw) -> list:
    """Every page: EC2 pages with NextToken, Elastic Load Balancing with Marker / NextMarker."""
    param = "Marker" if marker == "NextMarker" else marker
    out, token = [], None
    while True:
        r = call(**kw, **({param: token} if token else {}))
        out += r.get(key, [])
        token = r.get(marker)
        if not token:
            return out


def add(s: dict, ec2, elbv2) -> None:
    lbs = _all(elbv2.describe_load_balancers, "LoadBalancers", marker="NextMarker")
    for lb in lbs:
        arn = lb["LoadBalancerArn"]
        lb["Listeners"] = elbv2.describe_listeners(LoadBalancerArn=arn).get("Listeners", [])
        lb["Attributes"] = {a["Key"]: a["Value"] for a in
                            elbv2.describe_load_balancer_attributes(LoadBalancerArn=arn).get("Attributes", [])}
    s["load_balancers"] = lbs
    tgs = _all(elbv2.describe_target_groups, "TargetGroups", marker="NextMarker")
    for tg in tgs:
        arn = tg["TargetGroupArn"]
        tg["Targets"] = [d["Target"] for d in elbv2.describe_target_health(TargetGroupArn=arn).get(
            "TargetHealthDescriptions", [])]
        tg["Attributes"] = {a["Key"]: a["Value"] for a in
                            elbv2.describe_target_group_attributes(TargetGroupArn=arn).get("Attributes", [])}
    s["target_groups"] = tgs
    s["flow_logs"] = _all(ec2.describe_flow_logs, "FlowLogs")
    s["mirror_filters"] = _all(ec2.describe_traffic_mirror_filters, "TrafficMirrorFilters")
    s["mirror_targets"] = _all(ec2.describe_traffic_mirror_targets, "TrafficMirrorTargets")
    s["mirror_sessions"] = _all(ec2.describe_traffic_mirror_sessions, "TrafficMirrorSessions")
    s["tgw_vpc_attachments"] = [a for a in _all(ec2.describe_transit_gateway_vpc_attachments,
                                                "TransitGatewayVpcAttachments")
                                if a.get("State") not in ("deleted", "deleting")]
    try:                                # endpoint services: which gateway load balancer a GWLB endpoint reaches
        s["endpoint_services"] = _all(ec2.describe_vpc_endpoint_service_configurations, "ServiceConfigurations")
    except Exception:                   # noqa: BLE001 (moto may not answer it: lb.py then uses the map or the only GWLB)
        s["endpoint_services"] = []
    if "vpc_endpoints" not in s:        # the dns agent's part may read them too
        s["vpc_endpoints"] = [e for e in _all(ec2.describe_vpc_endpoints, "VpcEndpoints")
                              if str(e.get("State", "")).lower() not in ("deleted", "deleting", "failed")]

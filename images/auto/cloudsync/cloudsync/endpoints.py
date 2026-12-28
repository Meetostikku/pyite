"""VPC endpoints (sync2:dns): private access to a service without the Internet.

Interface endpoint: an address in your subnet in front of a service. The lab's node that plays the service holds
that address on a port of the VPC router (it sets the address itself, like a VM); cloudsync gives the router port
the subnet's .1 as a /32 with proxy ARP and a host route to the address, as vpc.py does for a VM, once the endpoint
exists. With private DNS on, the VPC's resolver (dns.py) answers the service's regional name
(com.amazonaws.us-east-1.monitoring -> monitoring.us-east-1.amazonaws.com) with the endpoint's addresses.
moto 5.2.7 gives an interface endpoint's network interfaces random addresses outside their subnets, so the map's
`addr` is the address (what AWS would have taken from the subnet).

Gateway endpoint: no address, a route. Each route table the endpoint is associated with gets the service's ranges
(the map's `prefixes`, else the AWS-managed prefix list's entries) to the map's next hop. DNS is unchanged.

    vpc_endpoints:                      # Name tag of the endpoint, else its service name
      com.amazonaws.us-east-1.monitoring: {node: svc, router_port: eth4, addr: 10.20.4.10}       # interface
      com.amazonaws.us-east-1.s3: {prefixes: [198.18.10.0/24], router_port: eth5, via: 10.255.9.1,
                                   router_addr: 10.255.9.0}                                     # gateway
`dns_name:` in an interface entry replaces the regional name; `router_addr` (a /31 on router_port) is optional."""
from __future__ import annotations

import ipaddress

from .aws import name
from .items import Item, Plan
from .world import World


def kind(e: dict) -> str:
    return str(e.get("VpcEndpointType", "Gateway")).lower()


def mapping(w: World, e: dict) -> dict:
    m = w.lab.get("vpc_endpoints", {})
    return m.get(name(e)) or m.get(e.get("ServiceName", "")) or {}


def addresses(w: World, e: dict, m: dict) -> list[str]:
    if m.get("addr"):
        return [str(m["addr"])]
    if m.get("addrs"):
        return [str(a) for a in m["addrs"]]
    ids = set(e.get("NetworkInterfaceIds", []))
    return [x["PrivateIpAddress"] for x in w.s["enis"] if x["NetworkInterfaceId"] in ids and x.get("PrivateIpAddress")]


def interface_endpoints(w: World, vpc_id: str | None = None) -> list[tuple[dict, dict]]:
    return [(e, mapping(w, e)) for e in w.s.get("vpc_endpoints", [])
            if kind(e) == "interface" and (vpc_id is None or e.get("VpcId") == vpc_id)]


def private_dns(w: World, vpc_id: str) -> list[tuple[str, list[str], str]]:
    """(name, addresses, why) for each interface endpoint in the VPC with private DNS on."""
    from .dns import fqdn, service_dns_name
    out = []
    for e, m in interface_endpoints(w, vpc_id):
        if not e.get("PrivateDnsEnabled"):
            continue
        n = fqdn(m["dns_name"]) if m.get("dns_name") else service_dns_name(e.get("ServiceName", ""))
        ips = addresses(w, e, m)
        if n and ips:
            out.append((n, ips, f"{e['VpcEndpointId']} private DNS for {e.get('ServiceName')}"))
    return out


def gateway_target(w: World, vpce_id: str) -> str:
    """routes.target's words for a route to a mapped gateway endpoint ('' if it isn't one)."""
    e = next((x for x in w.s.get("vpc_endpoints", []) if x.get("VpcEndpointId") == vpce_id), None)
    if not e or kind(e) != "gateway":
        return ""
    m = mapping(w, e)
    via = m.get("via") or m.get("addr")
    return f"via {via} dev {m['router_port']}" if via and m.get("router_port") else ""


def node_side(w: World, plan: Plan, e: dict, m: dict, ip: str, sub: dict, gw: str) -> None:
    """The endpoint's node, when the map names its `port`: the address in the subnet, routes back to the VPC, and the
    destination NAT to `service` (an address on the node itself, or behind `outside`, with source NAT there)."""
    node, port, eid = m["node"], m["port"], e["VpcEndpointId"]
    plen = ipaddress.ip_network(sub["CidrBlock"]).prefixlen
    plan.add(node, Item(f"address {ip}/{plen}", [f"ip link set {port} up", f"ip addr replace {ip}/{plen} dev {port}"],
                        [f"ip addr del {ip}/{plen} dev {port}"], why=f"{eid} network interface in {sub['SubnetId']}"))
    for cidr in w.vpc_cidrs(e["VpcId"]):
        plan.add(node, Item(f"route {cidr}", [f"ip route replace {cidr} via {gw} dev {port} onlink"],
                            [f"ip route del {cidr} via {gw} dev {port}"], why=f"{e['VpcId']} range, via the subnet's .1"))


def nat(plan: Plan, e: dict, m: dict, ips: list[str]) -> None:
    node, port, eid = m["node"], m["port"], e["VpcEndpointId"]
    svc, out = str(m["service"]), m.get("outside")
    ip = "{ " + ", ".join(ips) + " }"
    nft = ["table ip vpce", "delete table ip vpce", "table ip vpce {", "  chain prerouting {",
           "    type nat hook prerouting priority dstnat; policy accept;",
           f'    iifname "{port}" ip daddr {ip} counter dnat to {svc} comment "{eid}: the endpoint is the service"',
           "  }"]
    if out:
        nft += ["  chain postrouting {", "    type nat hook postrouting priority srcnat; policy accept;",
                f'    oifname "{out}" counter masquerade comment "{eid}: toward the service"', "  }"]
    plan.add(node, Item("nft table ip vpce", (["sysctl -qw net.ipv4.ip_forward=1"] if out else [])
                        + ["nft -f - <<'NFT'\n" + "\n".join(nft + ["}"]) + "\nNFT"],
                        ["nft delete table ip vpce"], why=f"{eid} ({e.get('ServiceName')}) -> {svc}"))


def build(w: World, plan: Plan) -> None:
    for e, m in interface_endpoints(w):
        r = w.router(e.get("VpcId", ""))
        if not r:
            continue
        if not m.get("router_port"):
            w.warn(f"interface endpoint {e['VpcEndpointId']} ({name(e) or e.get('ServiceName')}): not in the "
                   "lab's map (vpc_endpoints), so nothing is built for it")
            continue
        p, subs = m["router_port"], [w.subnets[s] for s in e.get("SubnetIds", []) if s in w.subnets]
        for ip in addresses(w, e, m):
            sub = next((s for s in subs if ipaddress.ip_address(ip) in ipaddress.ip_network(s["CidrBlock"])), None)
            if not sub:
                w.warn(f"interface endpoint {e['VpcEndpointId']}: {ip} is in none of its subnets")
                continue
            gw = str(ipaddress.ip_network(sub["CidrBlock"]).network_address + 1)
            plan.add(r, Item(f"port {p} gateway {gw}", [
                f"ip link set {p} up", f"ip addr replace {gw}/32 dev {p}",
                f"sysctl -qw net.ipv4.conf.{p}.proxy_arp=1 net.ipv4.neigh.{p}.proxy_delay=0 "
                f"net.ipv4.conf.{p}.send_redirects=0"],
                [f"ip addr del {gw}/32 dev {p}", f"sysctl -qw net.ipv4.conf.{p}.proxy_arp=0"],
                why=f"{e['VpcEndpointId']} in {sub['SubnetId']} on {m.get('node', 'its node')}'s port"))
            plan.add(r, Item(f"host route {ip}", [f"ip route replace {ip}/32 dev {p}"], [f"ip route del {ip}/32 dev {p}"],
                             why=f"{e['VpcEndpointId']} ({e.get('ServiceName')}) endpoint address {ip}"))
            if m.get("node") and m.get("port"):
                node_side(w, plan, e, m, ip, sub, gw)
        if m.get("node") and m.get("port") and m.get("service"):
            nat(plan, e, m, addresses(w, e, m))
    for e in w.s.get("vpc_endpoints", []):
        if kind(e) != "gateway":
            continue
        r, m = w.router(e.get("VpcId", "")), mapping(w, e)
        if not r:
            continue
        words = gateway_target(w, e["VpcEndpointId"])
        if not words:
            w.warn(f"gateway endpoint {e['VpcEndpointId']} ({name(e) or e.get('ServiceName')}): not in the lab's map "
                   "(vpc_endpoints with router_port and via), so its routes aren't built")
            continue
        via = ipaddress.ip_address(str(m.get("via") or m.get("addr")))
        mine = m.get("router_addr") or str(ipaddress.ip_address(int(via) ^ 1))      # the other end of via's /31
        p = m["router_port"]
        plan.add(r, Item(f"link {p} {e['VpcEndpointId']}", [
            f"ip link set {p} up", f"ip addr replace {mine}/31 dev {p}"],
            [f"ip addr del {mine}/31 dev {p}"], why=f"{e['VpcEndpointId']} ({e.get('ServiceName')}) link to {via}"))
        prefixes = [str(x) for x in m.get("prefixes") or []]
        pl_id = e.get("DestinationPrefixListId") or ""
        if not prefixes:
            pl = next((x for x in w.s.get("prefix_lists", []) if x.get("PrefixListId") == pl_id
                       or x.get("PrefixListName") == e.get("ServiceName")), {})
            prefixes = sorted(x["Cidr"] for x in pl.get("Entries", []))
        tables = set(e.get("RouteTableIds", []))
        for rt in w.s["route_tables"]:
            if rt["RouteTableId"] not in tables and not any(
                    x.get("GatewayId") == e["VpcEndpointId"] for x in rt.get("Routes", [])):
                continue
            n = w.numbers.get(rt["RouteTableId"], 100)
            plain = {x.get("DestinationCidrBlock") for x in rt.get("Routes", [])}
            for cidr in prefixes:
                if cidr in plain:
                    continue                    # a plain route to the same range wins
                plan.add(r, Item(f"route table {n} {cidr}", [f"ip route replace {cidr} {words} table {n}"],
                                 [f"ip route del {cidr} table {n}"],
                                 why=f"{rt['RouteTableId']} route {pl_id or e.get('ServiceName')} -> "
                                     f"{e['VpcEndpointId']} (gateway endpoint)"))

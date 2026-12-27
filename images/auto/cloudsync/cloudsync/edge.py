"""Where a VPC meets the outside: internet gateways with elastic IP addresses, NAT gateways and peering links, as
platform-cloud-vpc-internet-edge and platform-cloud-connect-peering build them by hand.

Internet gateway: the link between the VPC router and the gateway node, routes back to the VPC's ranges, and the
one-to-one NAT of every elastic IP address associated with a network interface or NAT gateway in the VPC (only an
address with a public address gets out). NAT gateway: a one-armed node in its subnet that rewrites the source of all
it forwards to its own address, on a node of its own or in a VRF on a zone host (nat_gateway). Peering: each side's
address on the link, and the guard that makes peering non-transitive (a peering link carries only traffic to or from
the VPC's own ranges)."""
from __future__ import annotations

import ipaddress

from .aws import name
from .items import Item, Plan
from .sg import FORWARD
from .world import World


def build(w: World, plan: Plan) -> None:
    for igw in w.s["igws"]:
        link = w.igw_link(igw["InternetGatewayId"])
        vpcs = [a["VpcId"] for a in igw.get("Attachments", []) if a.get("State", "available") in
                ("available", "attached") and w.router(a["VpcId"])]
        if not link or not vpcs:
            continue
        g, r, gid = link["node"], w.router(vpcs[0]), igw["InternetGatewayId"]
        gport, outside = link.get("port", "eth1"), link.get("outside", "eth2")
        plan.add(r, Item(f"link {link['router_port']} {gid}", [
            f"ip link set {link['router_port']} up", f"ip addr replace {link['router_addr']}/31 dev {link['router_port']}"],
            [f"ip addr del {link['router_addr']}/31 dev {link['router_port']}"], why=f"{gid} attachment"))
        plan.add(g, Item("forwarding", ["sysctl -qw net.ipv4.ip_forward=1"], why=f"{gid}"))
        plan.add(g, Item(f"link {gport}", [f"ip link set {gport} up",
                                           f"ip addr replace {link['addr']}/31 dev {gport}"],
                         [f"ip addr del {link['addr']}/31 dev {gport}"], why=f"{gid} attachment"))
        for cidr in w.vpc_cidrs(vpcs[0]):
            plan.add(g, Item(f"route {cidr}", [f"ip route replace {cidr} via {link['router_addr']} dev {gport}"],
                             [f"ip route del {cidr}"], why=f"{vpcs[0]} range {cidr}"))
        pairs = []      # (public, private, what)
        vpc_nets = [ipaddress.ip_network(c) for c in w.vpc_cidrs(vpcs[0])]
        for a in w.s["addresses"]:
            priv = a.get("PrivateIpAddress")
            if a.get("PublicIp") and priv and any(ipaddress.ip_address(priv) in n for n in vpc_nets):
                pairs.append((a["PublicIp"], priv, a.get("AllocationId", a["PublicIp"])))
        from .lb import public_pairs    # sync2:inspect: an internet-facing load balancer's node address (map `public`)
        pairs += public_pairs(w, vpcs)
        nat_ips = {}
        for n in w.s["nat_gateways"]:
            if n.get("VpcId") in vpcs:
                nat, m = w.nat_link(n["NatGatewayId"])
                for ad in n.get("NatGatewayAddresses", []):
                    if ad.get("PublicIp") and ad.get("PrivateIp"):
                        nat_ips[ad["PrivateIp"]] = w.nat_ip(nat, m) if m else ad["PrivateIp"]
                        pairs.append((ad["PublicIp"], nat_ips[ad["PrivateIp"]], n["NatGatewayId"]))
        pairs = [(p, nat_ips.get(q, q), x) for p, q, x in pairs]
        pairs = sorted(set(pairs))
        eip_in = ", ".join(f"{p} : {q}" for p, q, _ in pairs)
        eip_out = ", ".join(f"{q} : {p}" for p, q, _ in pairs)
        nft = ["table ip igw", "delete table ip igw", "table ip igw {",
               "  map eip_in  { type ipv4_addr : ipv4_addr;" + (f" elements = {{ {eip_in} }}" if pairs else "") + " }",
               "  map eip_out { type ipv4_addr : ipv4_addr;" + (f" elements = {{ {eip_out} }}" if pairs else "") + " }",
               "  chain prerouting {", "    type nat hook prerouting priority dstnat; policy accept;",
               f'    iifname "{outside}" dnat to ip daddr map @eip_in', "  }",
               "  chain postrouting {", "    type nat hook postrouting priority srcnat; policy accept;",
               f'    oifname "{outside}" snat to ip saddr map @eip_out', "  }",
               "  chain forward {", "    type filter hook forward priority filter; policy drop;",
               "    ct state established,related accept",
               f'    iifname "{outside}" ct status dnat accept comment "inbound, destination is an elastic IP"',
               f'    oifname "{outside}" ip saddr @eip_out accept comment "outbound, source has an elastic IP"',
               '    counter comment "no public address: dropped"', "  }", "}"]
        plan.add(g, Item("nft table ip igw", ["nft -f - <<'NFT'\n" + "\n".join(nft) + "\nNFT"],
                         ["nft delete table ip igw"],
                         why=f"{gid} elastic IP addresses: " + (", ".join(f"{p}={q} ({x})" for p, q, x in pairs)
                                                               or "none")))
    for n in w.s["nat_gateways"]:
        nat_gateway(w, plan, n)
    for p in w.s["peerings"]:
        pid = p["VpcPeeringConnectionId"]
        for side in ("RequesterVpcInfo", "AccepterVpcInfo"):
            vpc_id = p[side]["VpcId"]
            r = w.router(vpc_id)
            me, _ = w.peering_side(pid, vpc_id)
            if not r or not me:
                continue
            plan.add(r, Item(f"link {me['port']} {pid}", [
                f"ip link set {me['port']} up", f"ip addr replace {me['addr']}/31 dev {me['port']}"],
                [f"ip addr del {me['addr']}/31 dev {me['port']}"], why=f"{pid} ({name(p)}) link"))
            nets = "{ " + ", ".join(w.vpc_cidrs(vpc_id)) + " }"
            t = w.nft(r)
            t.hook("forward", FORWARD)
            t.chain("forward",
                    f'iifname "{me["port"]}" ip daddr != {nets} counter drop comment "{pid}: peering is not '
                    'transitive, not for this VPC"',
                    f'oifname "{me["port"]}" ip saddr != {nets} counter drop comment "{pid}: peering is not '
                    'transitive, not from this VPC"')


def vlan(port: str) -> str:
    """A port named <parent>.<VLAN id> (eth1.240, br0.240) that doesn't exist yet: the command that adds it, else ''.
    It lets a NAT gateway share a zone's link with the zone's VMs: tagged frames cross the zone host's bridge."""
    parent, dot, vid = port.rpartition(".")
    if not dot or not vid.isdigit():
        return ""
    return f"ip link show {port} >/dev/null 2>&1 || ip link add link {parent} name {port} type vlan id {vid}"


def nat_gateway(w: World, plan: Plan, n: dict) -> None:
    """One NAT gateway: an address in its subnet, a default route to the subnet's .1 and a source NAT to its own
    address. With `vrf:` in the map entry the NAT gateway runs in a VRF of that name on a node that also does other
    work (a zone host, whose bridge carries the zone's VMs): its port, its routes and its translations stay apart from
    the node's own. The VRF's traffic gets a conntrack zone of its own, so a packet the node's bridge already passed
    (and conntrack saw, with bridge-nf-call-iptables on) is translated when it comes back through the NAT gateway."""
    nat, m = w.nat_link(n["NatGatewayId"])
    sub = w.subnets.get(nat.get("SubnetId", ""))
    ip = w.nat_ip(nat, m)
    if not m or not sub or not ip or not w.router(sub["VpcId"]):
        return
    net = ipaddress.ip_network(sub["CidrBlock"])
    gw, node, port, r = str(net.network_address + 1), m["node"], m.get("port", "eth1"), w.router(sub["VpcId"])
    nid, vrf = n["NatGatewayId"], m.get("vrf", "")
    pre = [c for c in [vlan(port)] if c]
    if vrf:
        t = w.numbers.get(f"vrf {node} {vrf}", 300)
        pre += [f"ip link add {vrf} type vrf table {t} 2>/dev/null; ip link set {vrf} up",
                f"ip link set {port} master {vrf}"]
        route = f"ip route replace default via {gw} dev {port} table {t}"
    else:
        route = f"ip route replace default via {gw} dev {port}"
    plan.add(node, Item(f"address {ip}/{net.prefixlen}", pre + [
        f"ip link set {port} up", f"ip addr replace {ip}/{net.prefixlen} dev {port}", route,
        "sysctl -qw net.ipv4.ip_forward=1 "
        f"net.ipv4.conf.all.send_redirects=0 net.ipv4.conf.{port.replace('.', '/')}.send_redirects=0"],
        [f"ip addr del {ip}/{net.prefixlen} dev {port}"] + ([f"ip link del {vrf}"] if vrf else []) +
        ([f"ip link del {port}"] if vlan(port) else []),
        why=f"{nid} in {sub['SubnetId']}" + (f", VRF {vrf}" if vrf else "")))
    table = f"natgw_{vrf}" if vrf else "natgw"
    zone = ["  chain prerouting {", "    type filter hook prerouting priority raw; policy accept;",
            f'    iifname "{port}" ct zone set {w.numbers.get(f"vrf {node} {vrf}", 300)} comment "the NAT gateway\'s '
            'own conntrack zone"', "  }"] if vrf else []
    plan.add(node, Item(f"nft table ip {table}", ["nft -f - <<'NFT'\n" + "\n".join([
        f"table ip {table}", f"delete table ip {table}", f"table ip {table} {{"] + zone + ["  chain postrouting {",
        "    type nat hook postrouting priority srcnat; policy accept;",
        f'    oifname "{port}" ip saddr != {ip} counter masquerade comment "source NAT to the NAT gateway\'s '
        'own address"', "  }", "}"]) + "\nNFT"], [f"nft delete table ip {table}"], why=f"{nid}"))
    rp = m["router_port"]
    plan.add(r, Item(f"port {rp} gateway {gw}", [c for c in [vlan(rp)] if c] + [
        f"ip link set {rp} up", f"ip addr replace {gw}/32 dev {rp}",
        f"sysctl -qw net.ipv4.conf.{rp.replace('.', '/')}.proxy_arp=1 net.ipv4.neigh.{rp.replace('.', '/')}.proxy_delay=0 "
        f"net.ipv4.conf.{rp.replace('.', '/')}.send_redirects=0"],
        [f"ip addr del {gw}/32 dev {rp}"] + ([f"ip link del {rp}"] if vlan(rp) else []),
        why=f"{nid} in {sub['SubnetId']}"))
    plan.add(r, Item(f"host route {ip}", [f"ip route replace {ip}/32 dev {rp}"], [f"ip route del {ip}/32"],
                     why=f"{nid} {ip}"))

"""IPv6 in a VPC: the VPC's and subnets' IPv6 blocks, VM addresses, IPv6 routes, the internet gateway's IPv6 side and
the egress-only internet gateway.

No layer 2, as for IPv4 (vpc.py): a VM gets its network interface's IPv6 address as a /64 with no on-link prefix
route (noprefixroute) and a default route to fe80::1, the VPC router's link-local address on every VM port, so even
a neighbor in the same /64 is reached through the router. The router holds a /128 per VM address behind its port.
Link-local next hops are this lab's choice: fe80::1 on the VPC router's side of every link, fe80::2 on the gateway's.

An internet gateway forwards IPv6 both ways with no address translation (the addresses are global); security groups
and network ACLs decide what may pass. An egress-only internet gateway is stateful and outbound-only: it forwards
what the VPC starts and the replies to it, and drops every connection started from outside."""
from __future__ import annotations

from .aws import name
from .items import Item, Plan
from .routes import port_pref
from .world import World, table_name

LL_ROUTER, LL_GATEWAY = "fe80::1", "fe80::2"


def v6_blocks(obj: dict) -> list[str]:
    return [a["Ipv6CidrBlock"] for a in obj.get("Ipv6CidrBlockAssociationSet", [])
            if a.get("Ipv6CidrBlockState", {}).get("State", "associated") == "associated" and a.get("Ipv6CidrBlock")]


def v6_addrs(eni: dict) -> list[str]:
    return [a["Ipv6Address"] for a in eni.get("Ipv6Addresses", []) if a.get("Ipv6Address")]


def eigw_link(w: World, eid: str) -> tuple[dict, dict]:
    g = next((x for x in w.s.get("eigws", []) if x["EgressOnlyInternetGatewayId"] == eid), None)
    m = w.lab["egress_only_internet_gateways"].get(name(g)) if g else None
    if g and not m:
        w.warn(f"egress-only internet gateway {eid} ({name(g) or 'no Name tag'}): not in the lab's map")
    return g or {}, m or {}


def gateway_side(plan: Plan, w: World, r: str, node: str, router_port: str, port: str, blocks: list[str],
                 what: str) -> None:
    """The IPv6 link between the VPC router and a gateway node, and the gateway's routes back to the VPC."""
    plan.add(r, Item(f"ipv6 link {router_port}", [
        f"ip link set {router_port} up", f"ip addr replace {LL_ROUTER}/64 dev {router_port} nodad"],
        [f"ip addr del {LL_ROUTER}/64 dev {router_port}"], why=f"{what} link (IPv6)"))
    plan.add(node, Item("ipv6 forwarding", ["sysctl -qw net.ipv6.conf.all.forwarding=1"], why=what))
    plan.add(node, Item(f"ipv6 link {port}", [
        f"ip link set {port} up", f"ip addr replace {LL_GATEWAY}/64 dev {port} nodad"],
        [f"ip addr del {LL_GATEWAY}/64 dev {port}"], why=f"{what} link (IPv6)"))
    for b in blocks:
        plan.add(node, Item(f"ipv6 route {b}", [f"ip -6 route replace {b} via {LL_ROUTER} dev {port}"],
                            [f"ip -6 route del {b}"], why=f"{what}: the VPC's IPv6 block {b}"))


def target6(w: World, vpc_id: str, r: dict) -> tuple[str, str]:
    if r.get("State") == "blackhole":
        return "blackhole", ""
    if r.get("EgressOnlyInternetGatewayId"):
        _, m = eigw_link(w, r["EgressOnlyInternetGatewayId"])
        return (f"via {LL_GATEWAY} dev {m['router_port']}", "") if m else ("", "egress-only gateway isn't in the map")
    gw = r.get("GatewayId", "")
    if gw.startswith("igw-"):
        link = w.igw_link(gw)
        return (f"via {LL_GATEWAY} dev {link['router_port']}", "") if link else ("", f"{gw} isn't in the map")
    if r.get("NetworkInterfaceId"):
        vm = w.vm_by_eni(r["NetworkInterfaceId"])
        a = v6_addrs(vm.eni) if vm else []
        return (f"via {a[0]} dev {vm.router_port} onlink", "") if a else ("", "the interface has no IPv6 address")
    return "", "this kind of target isn't modeled for IPv6"


def build(w: World, plan: Plan) -> None:
    vpcs6 = {v["VpcId"]: v6_blocks(v) for v in w.mapped_vpcs() if v6_blocks(v)}
    if not vpcs6:
        return
    for vpc_id, blocks in vpcs6.items():
        r = w.router(vpc_id)
        plan.add(r, Item("ipv6 router base", ["sysctl -qw net.ipv6.conf.all.forwarding=1"], why="the VPC router (IPv6)"))
        for i, b in enumerate(blocks):
            plan.add(r, Item(f"local route {b}", [
                f"ip -6 route replace blackhole {b}",
                f"ip -6 rule del pref {10 + i} 2>/dev/null; ip -6 rule add pref {10 + i} to {b} lookup main"],
                [f"ip -6 rule del pref {10 + i} to {b} lookup main", f"ip -6 route del blackhole {b}"],
                why=f"{vpc_id} local route {b}"))
    vms = [v for v in w.vms() if v.vpc["VpcId"] in vpcs6]
    for v in vms:
        addrs, eni, p = v6_addrs(v.eni), v.eni["NetworkInterfaceId"], v.router_port
        plan.add(v.router, Item(f"ipv6 port {p}", [
            f"ip link set {p} up", f"ip addr replace {LL_ROUTER}/64 dev {p} nodad"],
            [f"ip addr del {LL_ROUTER}/64 dev {p}"], why=f"{v.subnet['SubnetId']} on {v.node}'s port (IPv6)"))
        for a in addrs:
            plan.add(v.node, Item(f"address {a}/64", [
                f"ip link set {v.port} up", f"ip addr replace {a}/64 dev {v.port} nodad noprefixroute"],
                [f"ip addr del {a}/64 dev {v.port}"], why=f"{eni} IPv6 address"))
            plan.add(v.router, Item(f"host route {a}", [f"ip -6 route replace {a}/128 dev {p}"],
                                    [f"ip -6 route del {a}/128 dev {p}"], why=f"{eni} {a}"))
        if addrs:
            plan.add(v.node, Item(f"default via {LL_ROUTER}", [
                f"ip -6 route replace default via {LL_ROUTER} dev {v.port}"],
                [f"ip -6 route del default via {LL_ROUTER} dev {v.port}"], why=f"{v.subnet['SubnetId']} router (IPv6)"))
    # route tables: the same kernel table numbers as routes.py, IPv6 rules and routes
    main, explicit, tables = {}, {}, {}
    for rt in w.s["route_tables"]:
        if rt["VpcId"] not in vpcs6:
            continue
        tables[rt["RouteTableId"]] = rt
        for a in rt.get("Associations", []):
            if a.get("Main"):
                main[rt["VpcId"]] = rt
            elif a.get("SubnetId"):
                explicit[a["SubnetId"]] = rt["RouteTableId"]
        r, n, tn = w.router(rt["VpcId"]), w.numbers.get(rt["RouteTableId"], 100), table_name(rt)
        for route in rt.get("Routes", []):
            dst = route.get("DestinationIpv6CidrBlock")
            if not dst or route.get("GatewayId") == "local":
                continue
            words, problem = target6(w, rt["VpcId"], route)
            if not words:
                w.warn(f"{rt['RouteTableId']} route {dst}: {problem}, so it isn't built")
                continue
            cmd = f"ip -6 route replace {dst} {words} table {n}".replace(f"{dst} blackhole", f"blackhole {dst}")
            plan.add(r, Item(f"route6 table {n} {dst}", [cmd], [f"ip -6 route del {dst} table {n}"],
                             why=f"{rt['RouteTableId']} ({tn}) route {dst}"))
    for v in vms:
        sid = v.subnet["SubnetId"]
        rt = tables.get(explicit.get(sid, "")) or main.get(v.vpc["VpcId"])
        if not rt:
            continue
        n, i, p = w.numbers.get(rt["RouteTableId"], 100), port_pref(v.router_port), v.router_port
        plan.add(v.router, Item(f"rule6 iif {p}", [
            f"ip -6 rule del pref {100 + i} 2>/dev/null; ip -6 rule add pref {100 + i} iif {p} lookup {n}",
            f"ip -6 rule del pref {900 + i} 2>/dev/null; ip -6 rule add pref {900 + i} iif {p} blackhole"],
            [f"ip -6 rule del pref {100 + i}", f"ip -6 rule del pref {900 + i}"],
            why=f"{sid} ({v.node}) -> {rt['RouteTableId']} ({table_name(rt)}) (IPv6)"))
    # the source/destination check for IPv6 (vpc.py's rule matches IPv4 only); neighbor discovery passes
    for r in sorted({v.router for v in vms}):
        mine = [v for v in vms if v.router == r]
        t = w.nft(r)
        t.set("eni_addrs6", "ifname . ipv6_addr", [f'"{v.router_port}" . {a}' for v in mine for a in v6_addrs(v.eni)])
        t.hook("prerouting", "type filter hook prerouting priority raw; policy accept;")
        t.chain("prerouting",
                "icmpv6 type { nd-router-solicit, nd-neighbor-solicit, nd-neighbor-advert } accept",
                "iifname @vm_ports iifname != @srcdst_check_off ip6 saddr != fe80::/10 iifname . ip6 saddr != "
                '@eni_addrs6 counter drop comment "source/destination check (IPv6)"')
    # internet gateways: IPv6 both ways, no translation
    for igw in w.s["igws"]:
        vpc = next((a["VpcId"] for a in igw.get("Attachments", []) if a["VpcId"] in vpcs6), "")
        link = w.igw_link(igw["InternetGatewayId"]) if vpc else {}
        if link:
            gateway_side(plan, w, w.router(vpc), link["node"], link["router_port"], link.get("port", "eth1"),
                         vpcs6[vpc], igw["InternetGatewayId"])
    # egress-only internet gateways: outbound-initiated only
    for g in w.s.get("eigws", []):
        eid = g["EgressOnlyInternetGatewayId"]
        vpc = next((a["VpcId"] for a in g.get("Attachments", []) if a["VpcId"] in vpcs6), "")
        _, m = eigw_link(w, eid) if vpc else ({}, {})
        if not m:
            continue
        port, outside, node = m.get("port", "eth1"), m.get("outside", "eth2"), m["node"]
        gateway_side(plan, w, w.router(vpc), node, m["router_port"], port, vpcs6[vpc], eid)
        nft = ["table ip6 eigw", "delete table ip6 eigw", "table ip6 eigw {", "  chain forward {",
               "    type filter hook forward priority filter; policy accept;",
               f'    iifname "{outside}" oifname "{port}" ct state established,related accept comment "a reply to '
               'what the VPC started"',
               f'    iifname "{outside}" oifname "{port}" counter drop comment "{eid}: started from outside, dropped"',
               "  }", "}"]
        plan.add(node, Item("nft table ip6 eigw", ["nft -f - <<'NFT'\n" + "\n".join(nft) + "\nNFT"],
                            ["nft delete table ip6 eigw"], why=f"{eid}: outbound only, stateful"))

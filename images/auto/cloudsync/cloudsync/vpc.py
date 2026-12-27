"""Subnets with no layer 2, as platform-cloud-vpc-no-layer2 builds them by hand.

On each VM node: its address from the subnet and a default route to the subnet's .1 (what DHCP gives a cloud VM).
On the VPC router: .1 as a /32 on every VM port, a /32 route per VM address behind its own port, proxy ARP on every
VM port, the VPC's local route (its ranges always resolve in the main table, first), and the source/destination
check: a port may send only from the addresses the cloud gave its network interface."""
from __future__ import annotations

from .items import Item, Plan
from .world import World


def build(w: World, plan: Plan) -> None:
    vms = w.vms()
    for vpc in w.mapped_vpcs():
        r = w.router(vpc["VpcId"])
        plan.add(r, Item("router base", [
            "sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.send_redirects=0",
            "mkdir -p /etc/iproute2 && touch /etc/iproute2/rt_tables"], [], why="the VPC router"))
        for i, cidr in enumerate(w.vpc_cidrs(vpc["VpcId"])):
            plan.add(r, Item(f"local route {cidr}", [
                f"ip route replace blackhole {cidr}",
                f"ip rule del pref {10 + i} 2>/dev/null; ip rule add pref {10 + i} to {cidr} lookup main"],
                [f"ip rule del pref {10 + i} to {cidr} lookup main", f"ip route del blackhole {cidr}"],
                why=f"{vpc['VpcId']} local route {cidr}"))
    for v in vms:
        eni = v.eni["NetworkInterfaceId"]
        plan.add(v.node, Item(f"address {v.ip}/{v.prefixlen}", [
            f"ip link set {v.port} up", f"ip addr replace {v.ip}/{v.prefixlen} dev {v.port}"],
            [f"ip addr del {v.ip}/{v.prefixlen} dev {v.port}"], why=f"{eni} primary private address"))
        plan.add(v.node, Item(f"default via {v.gateway}", [
            f"ip route replace default via {v.gateway} dev {v.port}"],
            [f"ip route del default via {v.gateway} dev {v.port}"], why=f"{v.subnet['SubnetId']} router (.1)"))
        p = v.router_port
        plan.add(v.router, Item(f"port {p} gateway {v.gateway}", [
            f"ip link set {p} up", f"ip addr replace {v.gateway}/32 dev {p}",
            f"sysctl -qw net.ipv4.conf.{p}.proxy_arp=1 net.ipv4.neigh.{p}.proxy_delay=0 "
            f"net.ipv4.conf.{p}.send_redirects=0"],
            [f"ip addr del {v.gateway}/32 dev {p}", f"sysctl -qw net.ipv4.conf.{p}.proxy_arp=0"],
            why=f"{v.subnet['SubnetId']} on {v.node}'s port"))
        for ip in v.ips:
            plan.add(v.router, Item(f"host route {ip}", [f"ip route replace {ip}/32 dev {p}"],
                                    [f"ip route del {ip}/32 dev {p}"], why=f"{eni} {ip}"))
    # the source/destination check: a VM port may send only from its network interface's own addresses
    for r in sorted({v.router for v in vms}):
        mine = [v for v in vms if v.router == r]
        t = w.nft(r)
        t.set("vm_ports", "ifname", [f'"{v.router_port}"' for v in mine])
        t.set("srcdst_check_off", "ifname",
              [f'"{v.router_port}"' for v in mine if not v.eni.get("SourceDestCheck", True)])
        t.set("eni_addrs", "ifname . ipv4_addr", [f'"{v.router_port}" . {ip}' for v in mine for ip in v.ips])
        t.hook("prerouting", "type filter hook prerouting priority raw; policy accept;")
        t.chain("prerouting", 'iifname @vm_ports iifname != @srcdst_check_off iifname . ip saddr != @eni_addrs counter drop '
                'comment "source/destination check"')

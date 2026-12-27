#!/bin/sh
# az-sdn: Azure's software-defined network for three virtual networks (VNets), built by hand in Linux: no mock
# answers Azure's API in this lab. In Azure this is software on every host; here it is one router with one port
# per subnet and one VRF per VNet, holding that VNet's route table:
#   vnet-hub    10.30.0.0/16  table 30  eth3 snet-nva 10.30.1.0/24 (az-nva), eth4 RouteServerSubnet 10.30.2.0/24 (az-rs),
#                                       eth5 snet-nva again, for the second NVA az-nva2 (10.30.1.5, one port per NIC)
#   vnet-spoke1 10.31.0.0/16  table 31  eth1 snet-app 10.31.1.0/24 (az-vm1)
#   vnet-spoke2 10.32.0.0/16  table 32  eth2 snet-app 10.32.1.0/24 (az-vm2)
# The fabric holds .1 of every subnet, Azure's default gateway address. System routes are plain kernel routes
# (no proto), user-defined routes (UDRs) are FRR static routes (proto static), and the routes Route Server programs
# arrive over BGP (proto bgp, see az-sdn.conf).
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.send_redirects=0
for v in vnet-hub:30 vnet-spoke1:31 vnet-spoke2:32; do
  name=${v%%:*}; t=${v#*:}
  ip link show "$name" >/dev/null 2>&1 || ip link add "$name" type vrf table "$t"
  ip link set "$name" up
  # the lab has no Internet: where Azure has 0.0.0.0/0 Internet, a lookup that matches nothing ends here
  ip route replace unreachable default metric 4278198272 table "$t"
  # system route 10.0.0.0/8, next hop None: a private address no other route covers is dropped
  ip route replace blackhole 10.0.0.0/8 table "$t"
done
for p in eth1:vnet-spoke1:10.31.1.1 eth2:vnet-spoke2:10.32.1.1 eth3:vnet-hub:10.30.1.1 eth4:vnet-hub:10.30.2.1; do
  dev=${p%%:*}; rest=${p#*:}; vrf=${rest%%:*}; gw=${rest#*:}
  ip link set "$dev" master "$vrf"
  ip link set "$dev" mtu 1500 up
  sysctl -qw "net.ipv4.conf.$dev.send_redirects=0"
  ip addr replace "$gw/24" dev "$dev"      # the subnet's route: system route, next hop Virtual network
done
# The peering vnet-hub <-> vnet-spoke1, made before the lab: each side gets the other's subnets, next hop
# "Virtual network peering". Azure writes one route per VNet range; here each subnet is a port, so one per subnet.
ip route replace 10.30.1.0/24 dev eth3 table 31
ip route replace 10.30.2.0/24 dev eth4 table 31
# az-nva2 sits in snet-nva too, behind its own port: the fabric answers for .1 there as well, and its /32 is more
# specific than the subnet's route out of eth3 (in vnet-hub and, for the peerings, in both spokes' tables)
ip link set eth5 master vnet-hub
ip link set eth5 mtu 1500 up
sysctl -qw net.ipv4.conf.eth5.send_redirects=0
ip addr replace 10.30.1.1/32 dev eth5
ip route replace 10.30.1.5/32 dev eth5 table 30
ip route replace 10.30.1.5/32 dev eth5 table 31
ip route replace 10.30.1.5/32 dev eth5 table 32
# How the fabric spreads flows over equal routes (ECMP): this lab hashes each packet on its source address and
# source port only (policy 3, fields 0x0011), so a request and its reply can pick different next hops. Azure
# doesn't publish its hash; it says only that VMs choose an NVA for every flow (lab cloud-transit-hub-nva-ecmp).
sysctl -qw net.ipv4.fib_multipath_hash_policy=3 2>/dev/null || true
sysctl -qw net.ipv4.fib_multipath_hash_fields=0x0011 2>/dev/null || true
ip route replace 10.31.1.0/24 dev eth1 table 30
# vnet-spoke2 is new and not peered yet (Task 1).

# Source and destination checks: a network interface (NIC) may send only from its own address and receive only
# packets addressed to it, unless "Enable IP forwarding" is on for it (set ip_forwarding, empty at the start).
nft -f - <<'NFT'
table inet azsdn
delete table inet azsdn
table inet azsdn {
  set nics { type ifname; elements = { "eth1", "eth2", "eth3", "eth4", "eth5" } }
  set nic_addrs {
    type ifname . ipv4_addr
    elements = { "eth1" . 10.31.1.4, "eth2" . 10.32.1.4, "eth3" . 10.30.1.4, "eth4" . 10.30.2.4, "eth5" . 10.30.1.5 }
  }
  set ip_forwarding { type ifname; }
  chain prerouting {
    type filter hook prerouting priority raw; policy accept;
    iifname @nics iifname != @ip_forwarding iifname . ip saddr != @nic_addrs counter drop comment "source check"
  }
  chain postrouting {
    type filter hook postrouting priority filter; policy accept;
    oifname @nics oifname != @ip_forwarding oifname . ip daddr != @nic_addrs counter drop comment "destination check"
  }
}
NFT

# a stuck BGP start in a VRF that appeared after bgpd: restart its sessions once (harmless otherwise)
vtysh -c "clear bgp vrf vnet-hub *" >/dev/null 2>&1 || true

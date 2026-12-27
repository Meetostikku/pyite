#!/bin/bash
# fw1: a firewall appliance, a VM the security team runs in the inspection VPC (subnet fw-a, zone us-east-1a,
# 10.50.1.10). It plays the role AWS Network Firewall's endpoints play: a stateful firewall in the traffic's path,
# put there by route tables. Its second interface, eth2 (10.30.8.10), sits in vpc-web's subnet inspect-a for
# the ingress routing lab, once that lab gives it a network interface there.
# The appliance's own settings, which no cloud API holds: forwarding, a route back by the interface a packet came
# in on, and nftables as the stateful firewall.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1 net.ipv4.conf.all.send_redirects=0 net.ipv4.conf.all.rp_filter=0 \
  net.ipv4.conf.default.rp_filter=0 net.ipv6.conf.all.disable_ipv6=1
for p in eth1 eth2; do ip link set "$p" mtu 1500 up; sysctl -qw net.ipv4.conf.$p.rp_filter=0 net.ipv4.conf.$p.send_redirects=0; done
ip addr replace 10.50.1.10/24 dev eth1
ip route replace default via 10.50.1.1 dev eth1
# what arrives from vpc-web goes back into vpc-web, whatever its destination
ip addr replace 10.30.8.10/24 dev eth2
ip route replace default via 10.30.8.1 dev eth2 table 102
ip rule add pref 102 iif eth2 lookup 102 2>/dev/null
nft -f /dev/stdin <<'NFT'
table inet fw
delete table inet fw
table inet fw {
  chain forward {
    type filter hook forward priority filter; policy accept;
    ct state invalid counter drop comment "no connection for this packet: a reply whose request this appliance never saw"
    meta l4proto tcp tcp flags & (syn | ack) != syn ct state new counter drop comment "a TCP connection that didn't start here with a SYN"
    ct state new counter comment "new flows inspected"
  }
}
NFT
# The appliance's end of the gateway load balancer's Geneve tunnel, as a vendor's gateway load balancer support
# would build it: gnv0 (VNI 1, UDP 6081) to the load balancer at 10.50.5.10, and a hairpin route that sends every
# packet coming out of gnv0 back into it. The inner link addresses are the ones cloudsync gives the load balancer's
# side. eth1 takes jumbo frames: Geneve adds 50 bytes around a 1500-byte packet.
ip link set eth1 mtu 9001
ip link del gnv0 2>/dev/null
ip link add gnv0 type geneve id 1 remote 10.50.5.10 dstport 6081
ip link set gnv0 address 02:00:a9:fe:00:02 mtu 1500 up
sysctl -qw net.ipv4.conf.gnv0.rp_filter=0 net.ipv4.conf.gnv0.send_redirects=0
ip addr replace 169.254.61.2/30 dev gnv0
ip neigh replace 169.254.61.1 lladdr 02:00:a9:fe:00:01 dev gnv0 nud permanent
ip route replace default via 169.254.61.1 dev gnv0 onlink table 61
ip rule del pref 61 2>/dev/null; ip rule add pref 61 iif gnv0 lookup 61
# pyite/host answers on TCP port 80 here too: the load balancer's health checks use it

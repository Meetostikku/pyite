#!/bin/sh
# az-nva2: a second network virtual appliance in vnet-hub's subnet snet-nva (10.30.1.5), built from the same image
# as az-nva: FRR, and a Linux VM whose own forwarding is already on and whose stateful filter (below) is already
# loaded. Azure's side is not done yet: its network interface has no IP forwarding (az-sdn's set ip_forwarding),
# and it has no BGP session with Route Server (lab cloud-transit-hub-nva-ecmp).
ip route del default dev eth0 2>/dev/null || true
ip link set eth1 mtu 1500 up
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.conf.all.send_redirects=0
sysctl -qw net.ipv4.conf.eth1.send_redirects=0
# the firewall every NVA in this hub runs: forward what belongs to a connection the appliance has seen start,
# and drop a packet conntrack can't place in one (counted, so you can read it)
nft -f - <<'NFT'
table inet nva
delete table inet nva
table inet nva {
  chain forward {
    type filter hook forward priority filter; policy accept;
    ct state invalid counter drop comment "not part of a connection this NVA saw start"
  }
}
NFT

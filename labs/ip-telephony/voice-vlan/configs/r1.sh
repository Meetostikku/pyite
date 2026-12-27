#!/bin/sh
# r1: the office router. One trunk to sw1 with a gateway per VLAN, a DHCP server for each, and a
# firewall that lets only the voice VLAN reach the server LAN where the PBX lives.
ip addr add 10.0.50.1/24 dev eth1 2>/dev/null; ip link set eth1 up; ip link set eth2 up
ip link add link eth2 name eth2.10 type vlan id 10 2>/dev/null
ip link add link eth2 name eth2.100 type vlan id 100 2>/dev/null
ip addr add 10.0.10.1/24 dev eth2.10 2>/dev/null; ip link set eth2.10 up
ip addr add 10.0.100.1/24 dev eth2.100 2>/dev/null; ip link set eth2.100 up
sysctl -qw net.ipv4.ip_forward=1
# DHCP for both VLANs (no DNS: port 0). alice's phone always gets 10.0.100.11 in the voice VLAN, the
# PC always 10.0.10.21 in the data VLAN; anyone else gets an address from the pool.
mkdir -p /var/lib/misc
dnsmasq --port=0 --bind-interfaces --interface=eth2.10 --interface=eth2.100 \
  --dhcp-range=10.0.10.100,10.0.10.199,255.255.255.0,1h \
  --dhcp-range=10.0.100.100,10.0.100.199,255.255.255.0,1h \
  --dhcp-host=pc1,10.0.10.21 --dhcp-host=alice,10.0.100.11 \
  --no-ping --dhcp-leasefile=/var/lib/misc/dnsmasq.leases --log-dhcp --log-facility=/var/log/dnsmasq.log
# the office's rule: only the voice VLAN may reach the server LAN (replies to it are fine)
nft -f - <<'NFT'
table inet office {
  chain forward {
    type filter hook forward priority 0; policy accept;
    ct state established,related accept
    oifname "eth1" ip saddr != 10.0.100.0/24 counter drop comment "only the voice VLAN reaches the servers"
  }
}
NFT
# LLDP on the trunk only, without inventory TLVs (the image's own lldpd is replaced once it is up)
setsid sh -c 'for i in $(seq 1 30); do pgrep lldpd >/dev/null && break; sleep 1; done; sleep 1
  pkill lldpd; for i in $(seq 50); do pgrep -x lldpd >/dev/null || break; sleep 0.2; done; lldpd -i -I eth2' </dev/null >/dev/null 2>&1 &

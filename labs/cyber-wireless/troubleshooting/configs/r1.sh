#!/bin/sh
# r1: the office router. eth1 is a trunk to sw1 with one subinterface per VLAN; r1 routes between them
# and hands out addresses on the Wi-Fi VLANs (dnsmasq, DHCP only: port=0 turns its DNS server off).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
sysctl -qw net.ipv4.ip_forward=1
ip link set eth1 up
for v in 10 20 30 40; do
  ip link add link eth1 name eth1.$v type vlan id $v 2>/dev/null || true
  ip link set eth1.$v up
  ip addr add 192.168.$v.1/24 dev eth1.$v
done
cat > /etc/dnsmasq.conf <<'C'
port=0
interface=eth1.10
interface=eth1.20
interface=eth1.40
bind-interfaces
log-dhcp
log-facility=/var/log/dnsmasq.log
dhcp-range=192.168.10.100,192.168.10.200,255.255.255.0,1h
dhcp-range=192.168.20.100,192.168.20.200,255.255.255.0,1h
dhcp-range=192.168.40.100,192.168.40.200,255.255.255.0,1h
dhcp-host=laptop1,192.168.10.50
dhcp-host=laptop2,192.168.20.50
dhcp-host=laptop3,192.168.40.50
C
dnsmasq -C /etc/dnsmasq.conf
# The plan: VLAN 40 (legacy devices) reaches srv1's web service and nothing else.
nft -f - <<'N'
table inet office {
  chain forward {
    type filter hook forward priority 0; policy accept;
    ct state established,related accept
    iifname "eth1.40" ip daddr 192.168.30.20 tcp dport 80 accept
    iifname "eth1.40" counter drop comment "legacy VLAN: srv1 web only"
  }
}
N

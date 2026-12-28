#!/bin/bash
# dns1: the data center's DNS server for Kestrel Water's internal names, on the DNS servers' subnet 192.168.20.0/24
# behind onprem1. NSD is authoritative for the zone kestrel.internal, which names the company's servers in the data
# center and in both clouds. It answers anyone who reaches it; the routers decide who can.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 192.168.20.53/24 dev eth1
ip route replace default via 192.168.20.1 dev eth1
mkdir -p /etc/nsd
cat > /etc/nsd/nsd.conf <<'CONF'
server:
  ip-address: 192.168.20.53
  zonesdir: /etc/nsd
  pidfile: /run/nsd.pid
  username: ""
  database: ""
  logfile: /var/log/nsd.log
  verbosity: 1
zone:
  name: "kestrel.internal."
  zonefile: kestrel.internal.zone
CONF
cat > /etc/nsd/kestrel.internal.zone <<'ZONE'
; kestrel.internal: Kestrel Water's internal names (owner: the DNS team, change DNS-1188)
$ORIGIN kestrel.internal.
$TTL 300
@      SOA  dns1.kestrel.internal. hostmaster.kestrel.internal. 2026121801 3600 600 86400 60
@      NS   dns1
dns1   A    192.168.20.53
lan1   A    192.168.10.10
app1   A    10.20.1.10
db     A    10.20.2.20
azvm   A    10.30.1.10
ZONE
pkill nsd 2>/dev/null; for i in $(seq 50); do pgrep -x nsd >/dev/null || break; sleep 0.2; done
nsd -c /etc/nsd/nsd.conf

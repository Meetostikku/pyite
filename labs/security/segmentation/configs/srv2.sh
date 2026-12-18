# srv2: an application server, VLAN 20 (TCP 22, 80, 443)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.20.11/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.20.1

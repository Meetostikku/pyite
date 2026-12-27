# cam1: a security camera, VLAN 30 (Internet of Things)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.30.10/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.30.1

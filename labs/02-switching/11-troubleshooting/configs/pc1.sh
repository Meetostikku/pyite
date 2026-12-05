# pc1: Sales PC on sw2
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 down; ip link set eth1 address 02:00:00:00:00:11 mtu 1500; ip link set eth1 up
ip addr add 192.168.10.11/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.10.1

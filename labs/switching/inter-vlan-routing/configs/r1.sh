# r1: a Linux router with one cable into each VLAN
#   eth1 -> sw1 e1-3 (VLAN 10), 192.168.10.1/24
#   eth2 -> sw1 e1-4 (VLAN 20), 192.168.20.1/24
pkill lldpd 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link set eth1 down; ip link set eth1 address 02:00:00:00:01:01 mtu 1500; ip link set eth1 up
ip link set eth2 down; ip link set eth2 address 02:00:00:00:01:02 mtu 1500; ip link set eth2 up
ip addr add 192.168.10.1/24 dev eth1
ip addr add 192.168.20.1/24 dev eth2
ip route del default dev eth0 2>/dev/null || true

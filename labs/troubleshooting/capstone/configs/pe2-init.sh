# pe2: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0 2>/dev/null || true
ip link set eth1 mtu 1420
ip link set eth2 mtu 1420
ip link set eth3 mtu 1500
ip link set eth4 mtu 1500
ip link add gre1 type gre local 10.255.0.4 remote 10.255.0.2 ttl 64
ip addr add 10.0.10.1/31 dev gre1
ip link set gre1 mtu 1476 up

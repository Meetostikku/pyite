# r1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
ip link add lo0 type dummy
ip link set lo0 up
ip route del default dev eth0 2>/dev/null || true

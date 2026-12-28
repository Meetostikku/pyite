# r6: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0
ip link set eth1 mtu 1400
ip link set eth2 mtu 1500
ip link add gre1 type gre local 10.0.56.1 remote 10.0.45.0 ttl 64
ip link set gre1 up

# r5: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0
ip link set eth1 mtu 1500
ip link set eth2 mtu 1400
tc qdisc add dev eth1 clsact
tc filter add dev eth1 egress protocol ip flower ip_proto icmp type 3 code 4 action drop

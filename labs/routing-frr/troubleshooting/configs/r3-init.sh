# r3: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0
sh -c 'for i in eth1 eth2 eth3 eth4; do ip link set $i mtu 1500; done'

ip addr flush dev eth1
ip addr flush dev eth2
ip link show eth1.10 >/dev/null 2>&1 || ip link add link eth1 name eth1.10 type vlan id 10
ip link show eth1.20 >/dev/null 2>&1 || ip link add link eth1 name eth1.20 type vlan id 20
ip addr replace 192.168.10.1/24 dev eth1.10
ip addr replace 192.168.20.1/24 dev eth1.20
ip link set eth1.10 up
ip link set eth1.20 up

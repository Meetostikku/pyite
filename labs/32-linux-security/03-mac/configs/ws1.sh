# ws1: a workstation on the office LAN. This lab needs nothing on it.
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1

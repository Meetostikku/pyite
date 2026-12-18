ip addr del 192.168.10.13/16 dev eth1
ip addr add 192.168.10.13/24 dev eth1
ip route replace default via 192.168.10.1

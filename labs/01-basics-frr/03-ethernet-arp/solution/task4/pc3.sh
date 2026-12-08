ip addr del 192.168.10.12/24 dev eth1 2>/dev/null
ip addr replace 192.168.10.13/24 dev eth1
ip route replace default via 192.168.10.1

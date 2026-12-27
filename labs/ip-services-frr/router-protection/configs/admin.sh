# admin: the network engineer's laptop in the operations network (NOC). It logs in to r1 with SSH.
ip addr add 192.168.10.10/25 dev eth1
ip route replace default via 192.168.10.1
ip -6 route del default dev eth0 2>/dev/null || true

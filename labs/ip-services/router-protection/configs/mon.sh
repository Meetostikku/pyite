# mon: the monitoring server, also in the operations network. It pings every router once a minute.
ip addr add 192.168.10.130/25 dev eth1
ip route replace default via 192.168.10.129
ip -6 route del default dev eth0 2>/dev/null || true

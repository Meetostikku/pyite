# cli1: the traffic source on r1's LAN; iperf3 to srv1 crosses r1–r2
ip addr add 192.168.11.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
ip route replace 10.0.0.0/8 via 192.168.11.1
ip route replace 192.168.0.0/16 via 192.168.11.1
true

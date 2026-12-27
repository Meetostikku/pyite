# srv1: a host on its LAN, 203.0.113.10/24, default route through 203.0.113.1
ip addr add 203.0.113.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 203.0.113.1
pgrep -x iperf3 >/dev/null || iperf3 -s -D
true

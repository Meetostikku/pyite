# srv: a web server behind r2. Traffic to it passes THROUGH r1 (transit), which no router filter here may stop.
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 route del default dev eth0 2>/dev/null || true

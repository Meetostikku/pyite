ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip route replace 192.168.0.0/16 via 192.168.1.1
ip -6 addr add 2001:db8:1::10/64 dev eth1
ip -6 route del default dev eth0 2>/dev/null     # the management network's IPv6 default route
ip -6 route add default via 2001:db8:1::1 dev eth1
# answer every traceroute probe: Linux otherwise rate-limits ICMP errors
sysctl -qw net.ipv4.icmp_ratelimit=0

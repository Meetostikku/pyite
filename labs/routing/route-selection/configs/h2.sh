ip addr add 192.168.2.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.2.1
ip route replace 192.168.0.0/16 via 192.168.2.1
# answer every traceroute probe: Linux otherwise rate-limits ICMP errors to one per second per address
sysctl -qw net.ipv4.icmp_ratelimit=0

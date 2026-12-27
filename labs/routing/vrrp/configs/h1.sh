ip addr add 192.168.1.10/24 dev eth1
# today's gateway: r1's own address
ip route replace 10.0.0.0/8 via 192.168.1.2
ip route replace 192.168.0.0/16 via 192.168.1.2
sysctl -qw net.ipv4.icmp_ratelimit=0

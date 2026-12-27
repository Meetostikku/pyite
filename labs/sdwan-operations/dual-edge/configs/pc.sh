# pc: a desk at branch 5 on 10.5.0.0/24. Its one gateway is 10.5.0.1, the address the two edges share
# with VRRP (Task 1): until one of them answers for it, pc reaches nothing beyond the LAN.
ip addr add 10.5.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.5.0.1
sysctl -qw net.ipv4.icmp_ratelimit=0

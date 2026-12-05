ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.2.1
ip route replace 192.168.0.0/16 via 192.168.2.1
sysctl -qw net.ipv4.icmp_ratelimit=0
# a file for the branch to download
head -c 200000 /dev/urandom > /srv/big

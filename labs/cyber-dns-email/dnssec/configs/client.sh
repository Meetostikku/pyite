# client: a laptop on the site LAN. Its stub resolver asks resolver, which is also its gateway.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route add default via 192.168.1.53
printf "nameserver 192.168.1.53\n" > /etc/resolv.conf

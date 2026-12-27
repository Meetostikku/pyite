# web: the real www.pyite.lab (its page says "hello from web").
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 10.0.0.80/24 dev eth1
ip route add 10.0.1.0/24 via 10.0.0.1
ip route add 192.168.1.0/24 via 10.0.0.1

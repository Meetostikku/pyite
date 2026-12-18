# web: the public web server in the DMZ (it listens on TCP 22, 80 and 443)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.2.10/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.2.1

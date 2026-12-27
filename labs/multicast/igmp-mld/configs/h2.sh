ip addr add 192.168.2.11/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 route del default dev eth0 2>/dev/null
ip -6 route del multicast ff00::/8 dev eth0 table local 2>/dev/null
ip -6 addr add 2001:db8:2::11/64 dev eth1
ip -6 route replace default via 2001:db8:2::1 dev eth1
# an older set-top box: it only speaks IGMP version 2
sysctl -qw net.ipv4.conf.eth1.force_igmp_version=2
setsid nohup iperf -s -u -B 239.1.1.2 >/dev/null 2>&1 </dev/null &

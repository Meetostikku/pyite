# Task 1: the inspection subnet 10.20.3.0/24, built like the private subnet: the appliance fw gets its
# own port (eth7), the router holds .1 on it and knows fw as a /32 behind it. The port is associated
# with rt-main, and the source/destination check covers it like every VM port.
ip link set eth7 address 02:00:00:00:fe:07
ip link set eth7 up
sysctl -qw net.ipv4.conf.eth7.send_redirects=0 net.ipv4.neigh.eth7.proxy_delay=0 net.ipv4.conf.eth7.proxy_arp=1
sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.eth7.rp_filter=0   # no reverse-path filter, like a VPC
ip addr replace 10.20.3.1/32 dev eth7
ip route replace 10.20.3.10/32 dev eth7
ip rule del pref 107 2>/dev/null; ip rule add pref 107 iif eth7 lookup rt-main
ip rule del pref 907 2>/dev/null; ip rule add pref 907 iif eth7 blackhole
nft add element inet vpc vm_ports '{ "eth7" }'
nft add element inet vpc eni_addrs '{ "eth7" . 10.20.3.10 }'

# r1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
ip link add vrrp4-1 link eth1 type macvlan mode bridge
ip link set vrrp4-1 address 00:00:5e:00:01:01 addrgenmode none protodown on
ip addr add 192.168.1.1/32 dev vrrp4-1
ip link set vrrp4-1 up
sysctl -qw net.ipv4.conf.eth1.arp_ignore=1 net.ipv4.conf.eth1.arp_announce=2

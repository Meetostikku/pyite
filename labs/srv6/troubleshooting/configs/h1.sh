sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
ip link set eth1 mtu 1500
ip -6 addr add 2001:db8:1::10/64 dev eth1
ip -6 route replace default via 2001:db8:1::1
ip addr add 192.168.1.1/24 dev eth2
ip -6 addr add 2001:db8:10::1/64 dev eth2
nf-srv6 inline 2001:db8:2::10/128 fc00:0:3::
nf-srv6 dx4 fc00:0:10::d4 192.168.1.10 eth2
nf-srv6 encap 192.168.2.0/24 fc00:0:3::,fc00:0:20::d4

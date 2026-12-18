sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
ip -6 addr add 2001:db8:2::10/64 dev eth1
ip -6 route replace default via 2001:db8:2::1
ip addr add 192.168.2.1/24 dev eth2
ip -6 addr add 2001:db8:20::1/64 dev eth2
nf-srv6 inline 2001:db8:1::10/128 fc00:0:3::
nf-srv6 end fc00:0:20::d4 dt6
nf-srv6 encap 192.168.1.0/24 fc00:0:2::,fc00:0:10::d4

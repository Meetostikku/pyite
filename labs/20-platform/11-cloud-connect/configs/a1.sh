# a1: a virtual machine (VM) in VPC A (10.1.0.0/16)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 up
ip addr replace 10.1.1.10/24 dev eth1
ip route del default 2>/dev/null || true
ip route replace default via 10.1.1.1 dev eth1

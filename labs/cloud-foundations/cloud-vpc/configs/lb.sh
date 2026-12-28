# lb: a virtual machine (VM) in the VPC: one NIC, an address from its subnet, the implicit router at .1
pkill lldpd 2>/dev/null                               # a cloud NIC sees no LLDP; keep the link quiet
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 down
ip link set eth1 address 02:00:0a:14:01:1e
ip link set eth1 up
ip addr replace 10.20.1.30/24 dev eth1
ip route del default 2>/dev/null || true             # the management network is not the VPC
ip route replace default via 10.20.1.1 dev eth1
# The load balancer node starts empty: HAProxy is configured and started in the load balancer lab

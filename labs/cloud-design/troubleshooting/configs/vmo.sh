#!/bin/bash
# vmx (in vpc-x), vmy (in vpc-y): one VM each in the two VPCs that were built before there was an address plan.
# Both VPCs use 10.0.0.0/16, and both VMs have the same address, 10.0.1.10: the overlap this series fixes.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.0.1.10/24 dev eth1
ip route replace default via 10.0.1.1 dev eth1

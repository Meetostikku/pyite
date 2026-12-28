#!/bin/bash
# prod1, dev1, shared1, west1: a virtual machine (VM) in its VPC, with the private address its network interface has
# in the API (PYITE_ADDR, set per node in the topology) and a default route to its subnet's .1, as DHCP gives a
# cloud VM. The VPC router answers for .1. pyite/host serves a one-line page on port 80 ("hello from <name>"),
# which the lab's checks fetch.
pkill lldpd 2>/dev/null
ip route del default dev eth0 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace "$PYITE_ADDR/24" dev eth1
ip route replace default via "${PYITE_ADDR%.*}.1" dev eth1

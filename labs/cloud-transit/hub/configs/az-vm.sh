#!/bin/bash
# az-vm1, az-vm2: a VM in its spoke VNet, with its network interface's private address (PYITE_ADDR) and a default
# route to the subnet's .1, which Azure reserves for the default gateway; the fabric (az-sdn) answers there.
# pyite/host serves a one-line page on port 80 ("hello from <name>"), which the checks fetch.
pkill lldpd 2>/dev/null
ip route del default dev eth0 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace "$PYITE_ADDR/24" dev eth1
ip route replace default via "${PYITE_ADDR%.*}.1" dev eth1

#!/bin/sh
# Ticket 1: the subinterface named eth1.101 carries 802.1Q tag 110, while vif-dc-1.txt on ctl gives VLAN 101.
# A VLAN device's tag can't be changed in place: make it again with the right tag and the VIF's address, then
# start the BGP session now instead of at its next connect retry.
if ! ip -d link show eth1.101 2>/dev/null | grep -q "vlan protocol 802.1Q id 101 "; then
  ip link del eth1.101 2>/dev/null
  ip link add link eth1 name eth1.101 type vlan id 101
fi
ip link set eth1.101 up
ip addr replace 169.254.101.2/30 dev eth1.101
for i in $(seq 10); do ping -c 1 -W 1 169.254.101.1 >/dev/null 2>&1 && break; done
vtysh -c 'clear ip bgp 169.254.101.1' >/dev/null

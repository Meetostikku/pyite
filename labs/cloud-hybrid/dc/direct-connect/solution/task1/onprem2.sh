#!/bin/sh
# Task 1: one 802.1Q subinterface per virtual interface, from the VIF files on ctl: VLAN 101 on the
# cross-connect to location 1 (eth1), VLAN 102 on the one to location 2 (eth2), each with your router's
# address, the second of the VIF's /30
for v in 1:101 2:102; do
  port=eth${v%%:*}; vlan=${v#*:}
  ip link show "$port.$vlan" >/dev/null 2>&1 || ip link add link "$port" name "$port.$vlan" type vlan id "$vlan"
  ip link set "$port.$vlan" up
done
ip addr replace 169.254.101.2/30 dev eth1.101
ip addr replace 169.254.102.2/30 dev eth2.102

#!/usr/bin/env bash
# Task 4: w2's own route to the other racks' pod ranges, through its leaf, once the tunnel's old routes are gone (see cp.sh).
for r in $(ip route show dev cilium_host | awk '/ mtu /{print $1}'); do ip route del "$r" dev cilium_host; done
ip route replace 10.42.0.0/16 via 192.168.2.1 dev eth1

#!/usr/bin/env bash
# Task 4: the BGP control plane only announces; this node still needs its own route to the other racks' pod
# ranges. The tunnel's old routes through cilium_host (the ones with an mtu) are /24s and would still win, so
# they go first. Then one route for the whole pod network through the rack's leaf; autoDirectNodeRoutes' /24s
# to the other node on this LAN are more specific and still win.
for r in $(ip route show dev cilium_host | awk '/ mtu /{print $1}'); do ip route del "$r" dev cilium_host; done
ip route replace 10.42.0.0/16 via 192.168.1.1 dev eth1

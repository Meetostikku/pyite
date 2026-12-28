#!/bin/sh
# Task 3, the data center's side: retire the old server's address and stop announcing the two leftover routes
ip addr del 10.3.1.10/24 dev lan0 2>/dev/null
vtysh -c 'configure terminal' -c 'router bgp 65010' -c 'address-family ipv4 unicast' \
  -c 'no network 10.3.0.0/16' -c 'no network 10.3.1.0/24' -c 'exit-address-family' -c 'exit' \
  -c 'no ip route 10.3.0.0/16 blackhole'

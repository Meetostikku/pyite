#!/bin/sh
# Task 2: the data center sends by location 1 too: routes from location 2 get local preference 150, below
# location 1's 200 but still above the VPN's 100
vtysh -c 'configure terminal' \
  -c 'route-map FROM-CIRCUIT-2 permit 10' -c 'set local-preference 150' -c 'exit' \
  -c 'router bgp 65010' -c 'address-family ipv4 unicast' \
  -c 'neighbor 169.254.102.1 route-map FROM-CIRCUIT-2 in' \
  -c 'exit-address-family'

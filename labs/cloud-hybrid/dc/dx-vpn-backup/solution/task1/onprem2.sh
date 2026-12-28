#!/bin/sh
# Task 1: the data center prefers the circuits too: routes from the Direct Connect gateway get local
# preference 200 on onprem2, which onprem1 learns over iBGP and prefers to its own VPN routes (100)
vtysh -c 'configure terminal' \
  -c 'route-map FROM-CIRCUIT permit 10' -c 'set local-preference 200' -c 'exit' \
  -c 'router bgp 65010' -c 'address-family ipv4 unicast' \
  -c 'neighbor 169.254.101.1 route-map FROM-CIRCUIT in' \
  -c 'neighbor 169.254.102.1 route-map FROM-CIRCUIT in' \
  -c 'exit-address-family'

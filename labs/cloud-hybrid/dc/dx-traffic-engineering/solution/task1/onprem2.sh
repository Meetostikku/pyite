#!/bin/sh
# Task 1: the cloud sends to the data center by location 1, location 2 standing by: the data center's range
# goes to location 1 with Direct Connect's high local-preference community, to location 2 with the low one
vtysh -c 'configure terminal' \
  -c 'route-map TO-DX1 permit 10' -c 'match ip address prefix-list DC-PREFIXES' -c 'set community 7224:7300' -c 'exit' \
  -c 'route-map TO-DX2 permit 10' -c 'match ip address prefix-list DC-PREFIXES' -c 'set community 7224:7100' -c 'exit' \
  -c 'router bgp 65010' -c 'address-family ipv4 unicast' \
  -c 'neighbor 169.254.101.1 route-map TO-DX1 out' \
  -c 'neighbor 169.254.102.1 route-map TO-DX2 out' \
  -c 'exit-address-family'

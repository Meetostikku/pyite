#!/bin/sh
# Task 4: the meter-reading half of the LAN, 192.168.10.0/25, by location 2: a longer prefix, announced to
# location 2 only, never to onprem1 (which has the whole /24 on its LAN port)
vtysh -c 'configure terminal' \
  -c 'ip route 192.168.10.0/25 192.168.255.0' \
  -c 'ip prefix-list DC-SPLIT seq 10 permit 192.168.10.0/25' \
  -c 'route-map TO-DX2 permit 5' -c 'match ip address prefix-list DC-SPLIT' -c 'exit' \
  -c 'route-map TO-ONPREM1 deny 10' -c 'match ip address prefix-list DC-SPLIT' -c 'exit' \
  -c 'route-map TO-ONPREM1 permit 20' -c 'exit' \
  -c 'router bgp 65010' -c 'address-family ipv4 unicast' \
  -c 'network 192.168.10.0/25' \
  -c 'neighbor 192.168.255.0 route-map TO-ONPREM1 out' \
  -c 'exit-address-family'

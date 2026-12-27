#!/bin/sh
# Task 2: an eBGP session on each VIF to the Direct Connect gateway's AS 64513, with the VIF's MD5 key and
# the lab's timers (keepalive 30 s, hold 90 s), sending the cloud only the data center's own range
vtysh -c 'configure terminal' \
  -c 'ip prefix-list DC-PREFIXES seq 10 permit 192.168.10.0/24' \
  -c 'route-map TO-CLOUD permit 10' -c 'match ip address prefix-list DC-PREFIXES' -c 'exit' \
  -c 'router bgp 65010' \
  -c 'neighbor 169.254.101.1 remote-as 64513' \
  -c 'neighbor 169.254.101.1 description transit VIF vif-dc-1, Direct Connect location 1' \
  -c 'neighbor 169.254.101.1 password dx-lab-key-101' \
  -c 'neighbor 169.254.101.1 timers 30 90' \
  -c 'neighbor 169.254.102.1 remote-as 64513' \
  -c 'neighbor 169.254.102.1 description transit VIF vif-dc-2, Direct Connect location 2' \
  -c 'neighbor 169.254.102.1 password dx-lab-key-102' \
  -c 'neighbor 169.254.102.1 timers 30 90' \
  -c 'address-family ipv4 unicast' \
  -c 'neighbor 169.254.101.1 route-map TO-CLOUD out' \
  -c 'neighbor 169.254.102.1 route-map TO-CLOUD out' \
  -c 'exit-address-family'

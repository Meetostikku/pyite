#!/bin/sh
# Task 3: Azure's gateway (AS 65515) runs eBGP over each tunnel with the AWS side's inside address (AS 64512), with
# Azure's fixed timers (keepalive 60 s, hold 180 s), and announces vnet-hub's address space
vtysh -c 'configure terminal' -c 'router bgp 65515' -c 'bgp router-id 192.0.2.10' -c 'no bgp ebgp-requires-policy' \
  -c 'neighbor 169.254.21.1 remote-as 64512' -c 'neighbor 169.254.21.1 description AWS, tunnel 1' \
  -c 'neighbor 169.254.21.1 timers 60 180' \
  -c 'neighbor 169.254.22.1 remote-as 64512' -c 'neighbor 169.254.22.1 description AWS, tunnel 2' \
  -c 'neighbor 169.254.22.1 timers 60 180' \
  -c 'address-family ipv4 unicast' -c 'network 10.30.0.0/16' -c 'exit-address-family'

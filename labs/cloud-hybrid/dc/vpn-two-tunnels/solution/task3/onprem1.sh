#!/bin/sh
# Task 3: an eBGP session over each tunnel to the cloud's inside address (AS 64512), announcing the data center LAN
vtysh -c 'configure terminal' -c 'router bgp 65010' \
  -c 'neighbor 169.254.10.1 remote-as 64512' -c 'neighbor 169.254.10.1 description cloud VPN, tunnel 1' \
  -c 'neighbor 169.254.10.5 remote-as 64512' -c 'neighbor 169.254.10.5 description cloud VPN, tunnel 2' \
  -c 'address-family ipv4 unicast' -c 'network 192.168.10.0/24' -c 'exit-address-family'

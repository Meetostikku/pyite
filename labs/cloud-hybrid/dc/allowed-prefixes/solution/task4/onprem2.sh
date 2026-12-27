#!/bin/sh
# Task 4: one summary, 172.16.0.0/17, instead of the 120 networks: three prefixes per transit VIF again. The cloud's
# side tries the closed sessions again after a minute.
vtysh -c 'configure terminal' \
  -c 'no ip prefix-list DC-PREFIXES seq 20' \
  -c 'ip prefix-list DC-PREFIXES seq 20 permit 172.16.0.0/17' \
  -c 'router bgp 65010' -c 'address-family ipv4 unicast' \
  -c 'aggregate-address 172.16.0.0/17 summary-only' \
  -c 'end'

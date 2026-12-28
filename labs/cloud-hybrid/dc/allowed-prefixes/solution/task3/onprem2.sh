#!/bin/sh
# Task 3: the meter team's 120 networks, 172.16.0.0/24 to 172.16.119.0/24 (blackhole routes stand in for the
# meter sites behind onprem2), into BGP, and let them through to the circuits one by one: 121 prefixes on
# location 1's transit VIF and 122 on location 2's, more than the 100 AWS takes
set -- -c 'configure terminal'
i=0; while [ $i -lt 120 ]; do set -- "$@" -c "ip route 172.16.$i.0/24 blackhole"; i=$((i+1)); done
vtysh "$@" -c 'ip prefix-list DC-PREFIXES seq 20 permit 172.16.0.0/17 le 24' \
  -c 'router bgp 65010' -c 'address-family ipv4 unicast' -c 'redistribute static' -c 'end'

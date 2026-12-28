# Task 3: prefer isp2's route to 203.0.113.0/24 (local preference 200); FRR applies the new inbound policy itself
vtysh -c 'configure terminal' -c 'ip prefix-list SRV1 seq 5 permit 203.0.113.0/24' \
  -c 'route-map FROM-ISP2 permit 10' -c 'match ip address prefix-list SRV1' -c 'set local-preference 200' -c 'exit' \
  -c 'route-map FROM-ISP2 permit 20' -c 'exit' \
  -c 'router bgp 65000' -c 'address-family ipv4 unicast' -c 'neighbor 10.0.2.1 route-map FROM-ISP2 in'
# cli1's transfer now crosses eth4: expire it there once it's over (about 25 s from now)
setsid sh -c 'sleep 32; softflowctl -c /run/softflowd-eth4.ctl expire-all' >/dev/null 2>&1 < /dev/null &

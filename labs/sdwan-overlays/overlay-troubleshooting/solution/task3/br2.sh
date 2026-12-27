# br2 had two hand-typed static routes that joined the guest segment to the staff one: guests had a route
# to the printer 10.2.0.10 out of eth1, and the staff table had a route back to the guest LAN.
vtysh -c 'configure terminal' -c 'no ip route 10.102.0.0/24 eth4 nexthop-vrf guest' \
      -c 'vrf guest' -c 'no ip route 10.2.0.10/32 eth1 nexthop-vrf default' >/dev/null 2>&1
true

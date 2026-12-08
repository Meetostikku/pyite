# Option B on asbr1, part 1 (runs before asbr1.conf): take the customer VRF off the ASBR,
# let BGP switch VPN labels on the interfaces facing the PE and the other ASBR, then re-read
# the VPN routes already learned so each one gets a local label bound to its next hop.
if vtysh -c 'show running-config bgpd' | grep -q 'router bgp 65001 vrf cust-a'; then
  vtysh -c 'configure terminal' -c 'no router bgp 65001 vrf cust-a'
fi
vtysh -c 'configure terminal' -c 'interface eth1' -c 'mpls bgp l3vpn-multi-domain-switching' -c 'exit' \
      -c 'interface eth2' -c 'mpls bgp forwarding' -c 'mpls bgp l3vpn-multi-domain-switching'
vtysh -c 'clear bgp ipv4 vpn * soft in'

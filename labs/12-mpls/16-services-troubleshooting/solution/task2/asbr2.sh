vtysh -c 'configure terminal' \
      -c 'interface eth1' -c 'mpls bgp l3vpn-multi-domain-switching' -c 'exit' \
      -c 'interface eth2' -c 'mpls bgp forwarding' -c 'mpls bgp l3vpn-multi-domain-switching' -c 'end'
for _ in 1 2 3 4 5 6 7 8 9 10; do
  vtysh -c 'show ip route 10.255.0.6/32' | grep -q 'label' && break
  sleep 1
done
vtysh -c 'clear bgp ipv4 vpn * soft in'

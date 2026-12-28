vtysh -c 'configure terminal' -c 'router bgp 65001' -c 'address-family ipv4 unicast' -c 'neighbor 10.0.4.1 maximum-prefix 10 restart 1'
vtysh -c 'clear bgp ipv4 unicast 10.0.4.1'
sleep 10

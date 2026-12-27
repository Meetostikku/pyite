# Task 1: core reflects the routes edge sends it to nfacctd, an iBGP route-reflector client
vtysh -c 'configure terminal' -c 'router bgp 65000' \
  -c 'neighbor 192.168.50.10 remote-as 65000' -c 'neighbor 192.168.50.10 description collector (nfacctd)' \
  -c 'address-family ipv4 unicast' -c 'neighbor 192.168.50.10 route-reflector-client'

# VLAN 20 subinterface on the r1-r2 link, in VRF blue
ip link add link eth3 name eth3.20 type vlan id 20
ip link set eth3.20 master blue
ip link set eth3.20 up
vtysh -c 'configure terminal' -c 'interface eth3.20 vrf blue' -c 'ip address 10.0.2.0/31' -c 'exit' -c 'vrf blue' -c 'ip route 0.0.0.0/0 10.0.2.1' -c 'end'

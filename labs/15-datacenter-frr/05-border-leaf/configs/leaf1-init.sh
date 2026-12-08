# leaf1's VXLAN data plane. On a Linux leaf the MAC-VRF is a kernel bridge and the VNI is a VXLAN
# device; FRR (zebra) reads them over netlink and advertises them in BGP EVPN. This is what
# /etc/network/interfaces (ifupdown2) builds on a Linux switch.
ip link add br10 type bridge                    # MAC-VRF vlan10: a Linux bridge
ip link set br10 addrgenmode none
ip link add vxlan10010 type vxlan id 10010 local 10.255.0.11 dstport 4789 nolearning
ip link set vxlan10010 master br10 addrgenmode none
bridge link set dev vxlan10010 neigh_suppress on learning off   # EVPN, not flooding, learns remote MACs
ip link set eth3 master br10                     # the server port joins the MAC-VRF
ip link set vxlan10010 up
ip link set br10 up

# Tenant A's routing, as built in the symmetric IRB series (dc-evpn-irb-frr)
ip link set br10 address 00:00:5e:00:01:01
ip addr replace 192.168.10.1/24 dev br10
ip link add tenant-a type vrf table 1001
ip link set tenant-a up
ip link set br10 master tenant-a
ip route replace unreachable default metric 4278198272 vrf tenant-a
ip link add br50000 type bridge
ip link set br50000 address 02:00:0a:ff:00:0b   # fixed router MAC before any port joins (#42)
ip link set br50000 addrgenmode none
ip link add vxlan50000 type vxlan id 50000 local 10.255.0.11 dstport 4789 nolearning
ip link set vxlan50000 master br50000 addrgenmode none
bridge link set dev vxlan50000 learning off
ip link set br50000 master tenant-a
ip link set vxlan50000 up
ip link set br50000 up

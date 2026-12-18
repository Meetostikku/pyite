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

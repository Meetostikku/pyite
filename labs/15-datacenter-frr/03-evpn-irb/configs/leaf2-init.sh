# leaf2's VXLAN data plane. On a Linux leaf the MAC-VRF is a kernel bridge and the VNI is a VXLAN
# device; FRR (zebra) reads them over netlink and advertises them in BGP EVPN. This is what
# /etc/network/interfaces (ifupdown2) builds on a Linux switch.
ip link add br20 type bridge                    # MAC-VRF vlan20: a Linux bridge
ip link set br20 addrgenmode none
ip link add vxlan10020 type vxlan id 10020 local 10.255.0.12 dstport 4789 nolearning
ip link set vxlan10020 master br20 addrgenmode none
bridge link set dev vxlan10020 neigh_suppress on learning off   # EVPN, not flooding, learns remote MACs
ip link set eth3 master br20                     # the server port joins the MAC-VRF
ip link set vxlan10020 up
ip link set br20 up

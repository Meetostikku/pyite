# leaf2's VXLAN data plane: MAC-VRF tenant-a is the Linux bridge br10, L2 VNI 10010 is vxlan10010.
# FRR (zebra) reads them over netlink and advertises them in BGP EVPN.
ip link add br10 type bridge
ip link set br10 addrgenmode none
ip link add vxlan10010 type vxlan id 10010 local 10.255.0.12 dstport 4789 nolearning
ip link set vxlan10010 master br10 addrgenmode none
bridge link set dev vxlan10010 neigh_suppress on learning off
ip link set eth3 up                              # server link to h1: up, not yet in the MAC-VRF
ip link set vxlan10010 up
ip link set br10 up

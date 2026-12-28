# Task 2: subnet 1 (10.34.1.0/24) of vpc-dev on hv1: a Linux bridge for ovm1's port and a VXLAN device with
# VNI 10341 whose tunnels start at hv1's underlay address. EVPN, not flooding, tells it where remote MACs are.
ip link add br-s1 type bridge 2>/dev/null || true
ip link set br-s1 addrgenmode none
ip link add vx10341 type vxlan id 10341 local 10.200.0.1 dstport 4789 nolearning 2>/dev/null || true
ip link set vx10341 mtu 1500
ip link set vx10341 master br-s1 addrgenmode none
bridge link set dev vx10341 learning off
ip link set eth2 master br-s1
ip link set vx10341 up
ip link set br-s1 up

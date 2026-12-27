# Task 2: vpc-dev's subnets on hv2: subnet 1 (VNI 10341) for ovm2 on eth2, the same VNI as on hv1, and
# subnet 2 (VNI 10342) for ovm3 on eth3, which only hv2 holds
ip link add br-s1 type bridge 2>/dev/null || true
ip link set br-s1 addrgenmode none
ip link add vx10341 type vxlan id 10341 local 10.200.0.2 dstport 4789 nolearning 2>/dev/null || true
ip link set vx10341 mtu 1500
ip link set vx10341 master br-s1 addrgenmode none
bridge link set dev vx10341 learning off
ip link set eth2 master br-s1
ip link set vx10341 up
ip link set br-s1 up
ip link add br-s2 type bridge 2>/dev/null || true
ip link set br-s2 addrgenmode none
ip link add vx10342 type vxlan id 10342 local 10.200.0.2 dstport 4789 nolearning 2>/dev/null || true
ip link set vx10342 mtu 1500
ip link set vx10342 master br-s2 addrgenmode none
bridge link set dev vx10342 learning off
ip link set eth3 master br-s2
ip link set vx10342 up
ip link set br-s2 up

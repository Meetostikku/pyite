# Task 3: vpc-dev's router on hv1. A VRF for the VPC, a layer 3 VNI (10340) in its own bridge with this host's
# router MAC, and the anycast gateway 10.34.1.1 with the shared MAC on subnet 1's bridge.
ip link add vpc-dev type vrf table 1034 2>/dev/null || true
ip link set vpc-dev up
ip route replace unreachable default metric 4278198272 vrf vpc-dev
ip link add br-vpc type bridge 2>/dev/null || true
ip link set br-vpc address 02:00:0a:c8:00:01
ip link set br-vpc addrgenmode none
ip link add vx10340 type vxlan id 10340 local 10.200.0.1 dstport 4789 nolearning 2>/dev/null || true
ip link set vx10340 mtu 1500
ip link set vx10340 master br-vpc addrgenmode none
bridge link set dev vx10340 learning off
ip link set br-vpc master vpc-dev
ip link set vx10340 up
ip link set br-vpc up
ip link set br-s1 address 02:00:0a:22:00:01
ip link set br-s1 master vpc-dev
ip addr replace 10.34.1.1/24 dev br-s1

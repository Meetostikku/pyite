# VRF tenant-a on the border leaf: the WAN handoff port and L3 VNI 50000 join it
ip link add tenant-a type vrf table 1001 2>/dev/null || true
ip link set tenant-a up
ip route replace unreachable default metric 4278198272 vrf tenant-a
ip link set eth3 master tenant-a
ip link add br50000 type bridge 2>/dev/null || true
ip link set br50000 address 02:00:0a:ff:00:0c   # fixed router MAC before any port joins (#42)
ip link set br50000 addrgenmode none
ip link add vxlan50000 type vxlan id 50000 local 10.255.0.12 dstport 4789 nolearning 2>/dev/null || true
ip link set vxlan50000 master br50000 addrgenmode none
bridge link set dev vxlan50000 learning off
ip link set br50000 master tenant-a
ip link set vxlan50000 up
ip link set br50000 up

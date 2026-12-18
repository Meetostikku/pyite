# leaf3's data plane, as built in the EVPN series.
# MAC-VRF vlan10: bridge br10 with L2 VNI 10010, h2's port, and the anycast gateway
ip link add br10 type bridge
ip link set br10 addrgenmode none
ip link add vxlan10010 type vxlan id 10010 local 10.255.0.13 dstport 4789 nolearning
ip link set vxlan10010 master br10 addrgenmode none
bridge link set dev vxlan10010 neigh_suppress on learning off
ip link set eth3 master br10
ip link set vxlan10010 up
ip link set br10 up
ip link set br10 address 00:00:5e:00:01:01
ip addr replace 192.168.10.1/24 dev br10
# MAC-VRF vlan20: bridge br20 with L2 VNI 10020, h3's port, and the anycast gateway
ip link add br20 type bridge
ip link set br20 addrgenmode none
ip link add vxlan10020 type vxlan id 10020 local 10.255.0.13 dstport 4789 nolearning
ip link set vxlan10020 master br20 addrgenmode none
bridge link set dev vxlan10020 neigh_suppress on learning off
ip link set eth4 master br20
ip link set vxlan10020 up
ip link set br20 up
ip link set br20 address 00:00:5e:00:01:01
ip addr replace 192.168.20.1/24 dev br20
# VRF tenant-a with L3 VNI 50000
ip link add tenant-a type vrf table 1001
ip link set tenant-a up
ip link set br10 master tenant-a
ip route replace unreachable default metric 4278198272 vrf tenant-a
ip link add br50000 type bridge
ip link set br50000 address 02:00:0a:ff:00:0d   # fixed router MAC before any port joins (#42)
ip link set br50000 addrgenmode none
ip link add vxlan50000 type vxlan id 50000 local 10.255.0.13 dstport 4789 nolearning
ip link set vxlan50000 master br50000 addrgenmode none
bridge link set dev vxlan50000 learning off
ip link set br50000 master tenant-a
ip link set vxlan50000 up
ip link set br50000 up

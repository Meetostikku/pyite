# leaf1's data plane, as built in the EVPN IRB and multihoming series.
# MAC-VRF vlan10: bridge br10 with L2 VNI 10010 and the LACP bond to h1
ip link add br10 type bridge
ip link set br10 addrgenmode none
ip link add vxlan10010 type vxlan id 10010 local 10.255.0.11 dstport 4789 nolearning
ip link set vxlan10010 master br10 addrgenmode none
bridge link set dev vxlan10010 neigh_suppress on learning off
ip link add bond1 type bond mode 802.3ad lacp_rate fast miimon 100 min_links 1 ad_actor_system 00:00:00:00:01:01 ad_actor_sys_prio 100
ip link set eth3 down
ip link set eth3 master bond1
ip link set bond1 master br10
ip link set eth3 up
ip link set bond1 up
ip link set vxlan10010 up
ip link set br10 up
# Anycast gateway on br10
ip link set br10 address 00:00:5e:00:01:01
ip addr replace 192.168.10.1/24 dev br10
# VRF tenant-a with L3 VNI 50000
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

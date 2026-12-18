# The tenant-a bridge domain: a Linux bridge (br10) with the access port eth3 and the VXLAN
# device for VNI 10010, sourced from the loopback (the VTEP address). Safe to run twice.
ip link add br10 type bridge 2>/dev/null || true
ip link set br10 addrgenmode none
ip link add vxlan10010 type vxlan id 10010 local 10.255.0.12 dstport 4789 nolearning 2>/dev/null || true
ip link set vxlan10010 master br10 addrgenmode none
bridge link set dev vxlan10010 learning off
ip link set eth3 mtu 1500
ip link set eth3 master br10
ip link set vxlan10010 up
ip link set br10 up

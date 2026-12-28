# sw: branch 5's LAN switch (a Linux bridge, no VLANs): pc, e1 and e2 on one segment
ip link add br0 type bridge
for i in eth1 eth2 eth3; do ip link set $i master br0; ip link set $i up; done
ip link set br0 up

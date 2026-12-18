# sw1: the switch in front of srv1's two bonded ports (a Linux bridge, no spanning tree: srv1's active-backup bond
# uses one port at a time, so there is no loop).
ip link add br0 type bridge stp_state 0
for i in eth1 eth2 eth3; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up

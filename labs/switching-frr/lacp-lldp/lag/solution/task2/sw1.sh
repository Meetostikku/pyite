# sw1's side of the bundle: the same 802.3ad bond as sw2's, in place of eth1 in the bridge.
ip link show bond0 >/dev/null 2>&1 || ip link add bond0 type bond mode 802.3ad lacp_rate fast miimon 100
for i in eth1 eth2; do ip link set $i nomaster; ip link set $i down; ip link set $i master bond0; done
ip link set bond0 master br0
ip link set bond0 up
ip link set eth1 up
ip link set eth2 up

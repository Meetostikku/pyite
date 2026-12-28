# The exchange's peering LAN: one plain Ethernet switch every member plugs into.
ip link add br0 type bridge stp_state 0
for i in eth1 eth2 eth3 eth4; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up

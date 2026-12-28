# sw1: the Harbor office LAN switch (a Linux bridge).
ip link add br0 type bridge stp_state 0
for i in eth1 eth2 eth3 eth4 eth5 eth6 eth7 eth8 eth9; do ip link show $i >/dev/null 2>&1 || continue; ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up

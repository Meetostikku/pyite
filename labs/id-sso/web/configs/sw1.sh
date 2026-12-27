# sw1: the office LAN switch, a Linux bridge
ip link add br0 type bridge 2>/dev/null; ip link set br0 up
for i in 1 2 3 4 5 6; do ip link set eth$i master br0; ip link set eth$i up; done

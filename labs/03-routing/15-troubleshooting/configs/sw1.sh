# sw1: the head office switch (Linux bridge)
ip link add br0 type bridge
for i in eth1 eth2 eth3; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up

# sw1: a plain office switch (Linux bridge), no VLANs
ip link add br0 type bridge
for i in eth1 eth2 eth3; do ip link set $i master br0; ip link set $i up; done
ip link set br0 up

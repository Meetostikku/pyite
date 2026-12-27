# sw1: one LAN standing in for the internet, where the customer, the CA and the shop's front door live.
ip link add br0 type bridge
for i in eth1 eth2 eth3; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up

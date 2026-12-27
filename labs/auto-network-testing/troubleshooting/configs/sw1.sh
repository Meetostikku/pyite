# sw1: a plain Linux bridge for the lab LAN (192.168.0.0/24): ctl, the three NetBox nodes, and eth1 of r1-r3.
# Nothing is routed here: it is the management network.
ip link add br0 type bridge mcast_snooping 0
for i in eth1 eth2 eth3 eth4 eth5 eth6 eth7; do
  ip link set "$i" mtu 1500
  ip link set "$i" master br0
  ip link set "$i" up
done
ip link set br0 mtu 1500 up

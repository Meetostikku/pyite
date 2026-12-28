# sw1: a plain Linux bridge for the ops LAN (192.168.0.0/24): ctl, git, the four Copperleaf routers, both web
# servers and both customer probes and mon. Management only: not routed, not in OSPF.
ip link add br0 type bridge mcast_snooping 0
for i in eth1 eth2 eth3 eth4 eth5 eth6 eth7 eth8 eth9 eth10 eth11; do
  ip link set "$i" mtu 1500
  ip link set "$i" master br0
  ip link set "$i" up
done
ip link set br0 mtu 1500 up

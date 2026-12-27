# sw1: a plain Linux bridge for the ops LAN (192.168.0.0/24): ctl, git, the four Copperleaf routers, both web servers
# and the three NetBox nodes. Management only: not routed, not in OSPF. lldpd runs on its ports (the image starts it,
# as on every pyite/host node), with the interface name as port ID, so the routers hear which switch port they are on.
ip link add br0 type bridge mcast_snooping 0
for i in eth1 eth2 eth3 eth4 eth5 eth6 eth7 eth8 eth9 eth10 eth11; do
  ip link set "$i" mtu 1500
  ip link set "$i" master br0
  ip link set "$i" up
done
ip link set br0 mtu 1500 up
pgrep -x lldpd >/dev/null || lldpd -I '*,!eth0,!lo,!br0' >/dev/null 2>&1
for i in $(seq 20); do lldpcli configure lldp portidsubtype ifname >/dev/null 2>&1 && break; sleep 0.5; done
true

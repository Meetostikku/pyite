# sw1: a plain Linux bridge for the ops LAN (192.168.0.0/24): management only, never routed
ip link add br0 type bridge mcast_snooping 0
for i in $(ls /sys/class/net | grep -E '^eth[1-9][0-9]*$'); do
  ip link set "$i" mtu 1500
  ip link set "$i" master br0
  ip link set "$i" up
done
ip link set br0 mtu 1500 up

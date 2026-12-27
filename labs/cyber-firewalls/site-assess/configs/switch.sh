# A plain Ethernet switch: every lab port in one Linux bridge (no VLANs, no spanning tree, no address).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link add br0 type bridge mcast_snooping 0 2>/dev/null || true
for i in $(ls /sys/class/net | grep -E '^eth[1-9]'); do
  ip link set "$i" master br0
  ip link set "$i" up
done
ip link set br0 up

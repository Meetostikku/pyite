# Copy every packet in and out of the staff LAN port to the classifier's port, eth4
tc qdisc add dev eth1 clsact 2>/dev/null
tc filter show dev eth1 ingress | grep -q mirred || \
  tc filter add dev eth1 ingress matchall action mirred egress mirror dev eth4
tc filter show dev eth1 egress | grep -q mirred || \
  tc filter add dev eth1 egress matchall action mirred egress mirror dev eth4
true

for i in eth2 eth3; do
  tc qdisc add dev $i clsact 2>/dev/null
  tc filter del dev $i ingress pref 10 2>/dev/null
  tc filter add dev $i ingress pref 10 protocol ip flower ip_proto udp src_port 67 action drop
done

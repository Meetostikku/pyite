# Every router's exporters, scraped by monitor across the monitoring LAN, listening on the loopback only:
#   node_exporter :9100  Linux's view of the interfaces (node_network_carrier: is the cable in?)
#   frr_exporter  :9342  FRR's view of BGP (frr_bgp_peer_state: 1 when a session is Established)
ip route del default dev eth0 2>/dev/null
# wait until zebra has put the 10.255.0.x address on lo, or the exporters can't bind to it
for i in $(seq 30); do
  lo=$(ip -4 -o addr show dev lo | awk '$4 ~ /^10\.255\./ {sub("/32", "", $4); print $4}')
  [ -n "$lo" ] && break; sleep 1
done
pgrep -x node_exporter >/dev/null || node_exporter --web.listen-address="$lo:9100" --collector.disable-defaults \
  --collector.netdev --collector.netclass \
  --collector.netdev.device-exclude='^(lo|eth0)$' --collector.netclass.ignored-devices='^(lo|eth0)$' \
  >/var/log/node_exporter.log 2>&1 &
pgrep -x frr_exporter >/dev/null || frr_exporter --web.listen-address="$lo:9342" >/var/log/frr_exporter.log 2>&1 &
# what happened on r2 since
tc qdisc replace dev eth1 root netem delay 900ms
true

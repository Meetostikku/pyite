# node_exporter on every router: Linux interface counters (netdev, netclass) and the textfile
# collector, listening on the router's loopback only. Started once, when the lab starts.
ip route del default dev eth0 2>/dev/null
mkdir -p /var/lib/node_exporter/textfile
# wait until zebra has put the loopback address on lo, or node_exporter can't bind to it
for i in $(seq 30); do
  lo=$(ip -4 -o addr show dev lo | awk '$4 ~ /^10\.255\./ {sub("/32", "", $4); print $4}')
  [ -n "$lo" ] && break; sleep 1
done
node_exporter --web.listen-address="$lo:9100" --collector.disable-defaults \
  --collector.netdev --collector.netclass --collector.textfile \
  --collector.textfile.directory=/var/lib/node_exporter/textfile \
  --collector.netdev.device-exclude='^(lo|eth0)$' --collector.netclass.ignored-devices='^(lo|eth0)$' \
  >/var/log/node_exporter.log 2>&1 &

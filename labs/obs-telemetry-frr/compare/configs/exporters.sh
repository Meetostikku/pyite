# Every router's two exporters, started once when the lab starts, listening on the router's loopback
# only. Prometheus on collector scrapes them there, so a pulled link between two routers doesn't
# stop the scrape:
#   node_exporter 1.8.0  :9100  the Linux kernel's view of the router: interface counters and more
#   frr_exporter  1.12.0 :9342  FRR's protocol state, read from each daemon's socket in /var/run/frr
ip route del default dev eth0 2>/dev/null
mkdir -p /var/lib/node_exporter/textfile
# wait until zebra has put the loopback address on lo, or the exporters can't bind to it
for i in $(seq 30); do
  lo=$(ip -4 -o addr show dev lo | awk '$4 ~ /^10\.255\./ {sub("/32", "", $4); print $4}')
  [ -n "$lo" ] && break; sleep 1
done

# net-snmp's agent on every router, read-only community "public" (a lab-only test value): the SNMP
# pipeline polls it through snmp_exporter on collector. Without defaultMonitors, which crash
# net-snmp 5.9.4 in these containers.
cat > /etc/snmp/snmpd.conf <<'CONF'
agentAddress  udp:161
rocommunity   public  192.168.100.0/24
CONF
pgrep -x snmpd >/dev/null || snmpd -Ls d

# node-exporter-run all|net: (re)start node_exporter with every default collector, or with only the
# network ones and the textfile collector (the Runs tab's lever uses it; Task 2 types the same by hand)
cat > /usr/local/bin/node-exporter-run <<SH
#!/bin/sh
pkill -x node_exporter; while pgrep -x node_exporter >/dev/null; do sleep 0.2; done
case "\$1" in
  net) set -- --collector.disable-defaults --collector.netdev --collector.netclass --collector.textfile ;;
  *) set -- ;;
esac
nohup node_exporter --web.listen-address=$lo:9100 --collector.textfile.directory=/var/lib/node_exporter/textfile "\$@" \
  >/var/log/node_exporter.log 2>&1 &
sleep 1; pgrep -x node_exporter >/dev/null && echo "node_exporter running" || echo "node_exporter failed: see /var/log/node_exporter.log"
SH
chmod +x /usr/local/bin/node-exporter-run

# bgp-textfile [seconds]: a value frr_exporter doesn't publish, through node_exporter's textfile
# collector. Every few seconds (15 by default) it asks FRR for its BGP neighbors as JSON and writes two
# counters per neighbor to a file node_exporter reads at each scrape. Not started: Task 4 starts it.
cat > /usr/local/bin/bgp-textfile <<'SH'
#!/bin/sh
dir=/var/lib/node_exporter/textfile
while :; do
  vtysh -c 'show bgp neighbors json' | jq -r '
    "# HELP bgp_neighbor_connections_established_total Times the session reached Established (FRR connectionsEstablished).",
    "# TYPE bgp_neighbor_connections_established_total counter",
    (to_entries[] | "bgp_neighbor_connections_established_total{peer=\"\(.key)\",peer_as=\"\(.value.remoteAs)\"} \(.value.connectionsEstablished)"),
    "# HELP bgp_neighbor_connections_dropped_total Times an Established session went down (FRR connectionsDropped).",
    "# TYPE bgp_neighbor_connections_dropped_total counter",
    (to_entries[] | "bgp_neighbor_connections_dropped_total{peer=\"\(.key)\",peer_as=\"\(.value.remoteAs)\"} \(.value.connectionsDropped)")
  ' > $dir/bgp.prom.$$ && mv $dir/bgp.prom.$$ $dir/bgp.prom
  sleep "${1:-15}"
done
SH
chmod +x /usr/local/bin/bgp-textfile

pgrep -x node_exporter >/dev/null || node-exporter-run net >/dev/null
pgrep -f bgp-textfile >/dev/null || (nohup bgp-textfile 15 >/dev/null 2>&1 &)
pgrep -x frr_exporter >/dev/null || (nohup frr_exporter --web.listen-address="$lo:9342" >/var/log/frr_exporter.log 2>&1 &)
true

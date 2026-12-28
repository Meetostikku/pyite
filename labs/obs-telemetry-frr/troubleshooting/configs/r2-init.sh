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

# pull eth2 | restore eth2: take one of the router's links down or up, and say when, to the millisecond
# (the collector's pager-log prints its times the same way; both read the same clock)
cat > /usr/local/bin/pull <<'SH'
#!/bin/sh
ip link set "${1:?usage: pull <interface>}" down && python3 -c 'import time; t=time.time(); print("pulled %s at %s.%03d" % ("'"$1"'", time.strftime("%H:%M:%S", time.localtime(t)), t%1*1000))'
SH
cat > /usr/local/bin/restore <<'SH'
#!/bin/sh
ip link set "${1:?usage: restore <interface>}" up && python3 -c 'import time; t=time.time(); print("restored %s at %s.%03d" % ("'"$1"'", time.strftime("%H:%M:%S", time.localtime(t)), t%1*1000))'
SH
# wait-page ALERT PEER SINCE: wait up to 120 s for the pager on collector to receive a firing ALERT for
# this router's session to PEER after SINCE (seconds since 1970, with a fraction), and say how long it took
cat > /usr/local/bin/wait-page <<'PY'
#!/usr/bin/env python3
import json, sys, time, urllib.request
name, peer, since = sys.argv[1], sys.argv[2], float(sys.argv[3])
while time.time() < since + 120:
    try:
        lines = urllib.request.urlopen("http://192.168.100.10:9099/", timeout=2).read().decode().splitlines()
    except OSError:
        lines = []
    for a in map(json.loads, lines):
        if a["t"] > since and a["alertname"] == name and a["status"] == "firing" and a["peer"] == peer:
            print("%s for %s: paged %.2f s after %s" % (name, peer, a["t"] - since, time.strftime("%H:%M:%S", time.localtime(since))))
            sys.exit(0)
    time.sleep(0.2)
print("%s for %s: no page in 120 s" % (name, peer)); sys.exit(1)
PY
chmod +x /usr/local/bin/pull /usr/local/bin/restore /usr/local/bin/wait-page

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
dir=/var/lib/node_exporter/textfiles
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
mkdir -p /var/lib/node_exporter/textfiles
pgrep -f bgp-textfile >/dev/null || (nohup bgp-textfile 15 >/dev/null 2>&1 &)
[ -f /var/lib/node_exporter/textfile/bgp.prom ] || vtysh -c 'show bgp neighbors json' | jq -r '
    (to_entries[] | "bgp_neighbor_connections_established_total{peer=\"\(.key)\",peer_as=\"\(.value.remoteAs)\"} \(.value.connectionsEstablished)"),
    (to_entries[] | "bgp_neighbor_connections_dropped_total{peer=\"\(.key)\",peer_as=\"\(.value.remoteAs)\"} \(.value.connectionsDropped)")' \
  > /var/lib/node_exporter/textfile/bgp.prom
# the morning's maintenance (the ticket): r2's session to r1 is reset once, after it first comes up
[ -f /var/lib/pyite-maint ] || { touch /var/lib/pyite-maint; (for i in $(seq 90); do sleep 1
  vtysh -c 'show bgp neighbors 10.0.12.0 json' | grep -q '"bgpState":"Established"' && break; done
  sleep 5; vtysh -c 'clear bgp 10.0.12.0' >/dev/null) & }
pgrep -x frr_exporter >/dev/null || (nohup frr_exporter --web.listen-address="$lo:9342" >/var/log/frr_exporter.log 2>&1 &)
true

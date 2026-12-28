# The three monitoring hosts, started once when the lab starts. mon1 and mon2 sit at the two ends of the
# network, behind r1 and r2; store sits behind r3. All three share the helpers below; what each one runs
# at the start is at the bottom.
case "$(hostname)" in
  mon1) me=192.168.1.10; gw=192.168.1.1 ;;
  mon2) me=192.168.2.10; gw=192.168.2.1 ;;
  store) me=192.168.3.10; gw=192.168.3.1 ;;
esac
# containerlab gives a link a 9500-byte MTU; the routers' ports are at 1500. Host to host, both ends would
# offer a 9460-byte TCP segment and the router could not forward it, so the host link matches the routers.
ip link set eth1 mtu 1500
ip addr add $me/24 dev eth1
# the routers' loopbacks and links (10/8) and the other monitoring LANs (192.168/16) are behind this host's router
ip route replace 10.0.0.0/8 via $gw
ip route replace 192.168.0.0/16 via $gw
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /etc/prometheus/rules /etc/prometheus/scrape /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager /etc/default

# prom QUERY: ask a Prometheus (the local one on :9090, or $PROM) and print each answer as "labels  value"
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --get --data-urlencode "query=$1" "${PROM:-http://127.0.0.1:9090}/api/v1/query" \
  | jq -r 'if .status != "success" then "error: \(.error)" else .data.result[]? | "\(.metric | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])" end'
SH
# promctl start|stop|restart|reload|apply|status [NAME]: run Prometheus with the command-line flags in
# /etc/default/prometheus (or /etc/default/prometheus-NAME, a second Prometheus on the same host).
# reload re-reads prometheus.yml and the rules (SIGHUP); apply reloads a running one and starts a stopped one.
cat > /usr/local/bin/promctl <<'SH'
#!/bin/sh
n=${2:+-$2}; pidf=/run/prometheus$n.pid
. /etc/default/prometheus$n
running() { [ -f $pidf ] && kill -0 "$(cat $pidf)" 2>/dev/null; }
stop() { running && kill "$(cat $pidf)"; for i in $(seq 100); do running || break; sleep 0.2; done; rm -f $pidf; }
start() {
  running && return 0
  nohup prometheus $FLAGS >>/var/log/prometheus$n.log 2>&1 &
  echo $! > $pidf
  for i in $(seq 50); do curl -sf "http://127.0.0.1:${PORT:-9090}/-/ready" >/dev/null && break; sleep 0.2; done
}
case "$1" in
  start) start ;;
  stop) stop ;;
  restart) stop; start ;;
  reload) running && kill -HUP "$(cat $pidf)" ;;
  apply) if running; then kill -HUP "$(cat $pidf)"; else start; fi ;;
  status) running && echo "prometheus$n running (pid $(cat $pidf)): $FLAGS" || echo "prometheus$n is not running" ;;
  *) echo "usage: promctl start|stop|restart|reload|apply|status [NAME]" >&2; exit 2 ;;
esac
SH
# amctl start|stop|restart|reload|apply|status: the same for Alertmanager, flags in /etc/default/alertmanager
cat > /usr/local/bin/amctl <<'SH'
#!/bin/sh
pidf=/run/alertmanager.pid
. /etc/default/alertmanager
running() { [ -f $pidf ] && kill -0 "$(cat $pidf)" 2>/dev/null; }
stop() { running && kill "$(cat $pidf)"; for i in $(seq 100); do running || break; sleep 0.2; done; rm -f $pidf; }
start() {
  running && return 0
  nohup alertmanager $FLAGS >>/var/log/alertmanager.log 2>&1 &
  echo $! > $pidf
  for i in $(seq 50); do curl -sf http://127.0.0.1:9093/-/ready >/dev/null && break; sleep 0.2; done
}
case "$1" in
  start) start ;;
  stop) stop ;;
  restart) stop; start ;;
  reload) running && kill -HUP "$(cat $pidf)" ;;
  apply) if running; then kill -HUP "$(cat $pidf)"; else start; fi ;;
  status) running && echo "alertmanager running (pid $(cat $pidf)): $FLAGS" || echo "alertmanager is not running" ;;
  *) echo "usage: amctl start|stop|restart|reload|apply|status" >&2; exit 2 ;;
esac
SH
chmod +x /usr/local/bin/prom /usr/local/bin/promctl /usr/local/bin/amctl

# The scrape jobs, the same on mon1 and mon2 (prometheus.yml reads them through scrape_config_files)
cat > /etc/prometheus/scrape/routers.yml <<'YML'
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['127.0.0.1:9090']
  - job_name: routers
    static_configs:
      - targets: ['10.255.0.1:9100']
        labels: {router: r1}
      - targets: ['10.255.0.2:9100']
        labels: {router: r2}
      - targets: ['10.255.0.3:9100']
        labels: {router: r3}
  - job_name: frr
    static_configs:
      - targets: ['10.255.0.1:9500']
        labels: {router: r1}
YML
# the series' recording rules and its BGP alert
cat > /etc/prometheus/rules/network.yml <<'YML'
groups:
  - name: network
    interval: 5s
    rules:
      - record: instance_device:node_network_transmit_bits:rate1m
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[1m]) * 8
      - record: router:node_network_transmit_bits:rate1m
        expr: sum by (router) (instance_device:node_network_transmit_bits:rate1m)
YML
cat > /etc/prometheus/rules/alerts.yml <<'YML'
groups:
  - name: alerts
    interval: 5s
    rules:
      - alert: BGPPeerDown
        expr: frr_bgp_peer_up == 0
        for: 20s
        labels: {severity: critical}
        annotations:
          summary: "{{ $labels.router }} has no BGP session to {{ $labels.peer }}"
YML
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_config_files:
  - /etc/prometheus/scrape/*.yml
YML
# --rules.alert.resend-delay is lab-scaled (default 1m): Alertmanager learns sooner that an alert stopped coming
cat > /etc/default/prometheus <<SH
# Prometheus's command-line flags on $(hostname); promctl restart applies a change
FLAGS="--config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 --rules.alert.resend-delay=10s"
SH

# pager: a stand-in for a paging service. It accepts webhook POSTs on port 9099 and appends each alert,
# as one line of JSON, to /var/log/pager.jsonl (only store runs it).
cat > /usr/local/bin/pager <<'PY'
#!/usr/bin/env python3
import http.server, json, time
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with open("/var/log/pager.jsonl", "a") as f:
            for a in body["alerts"]:
                f.write(json.dumps({"received": time.strftime("%H:%M:%S"), "status": a["status"],
                                    "alertname": a["labels"].get("alertname"), "labels": a["labels"],
                                    "from": self.client_address[0],
                                    "summary": a.get("annotations", {}).get("summary", "")}) + "\n")
        self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(("0.0.0.0", 9099), H).serve_forever()
PY
# deadman: a stand-in for a dead man's switch service. Alertmanager posts the always-firing Watchdog alert
# to it on port 9098 every 30 s or so. If none arrives for 90 s, it pages through the pager; when the
# Watchdog comes back, it sends the pager a resolved message. GET / shows its state. It only starts
# watching after the first Watchdog arrives.
cat > /usr/local/bin/deadman <<'PY'
#!/usr/bin/env python3
import http.server, json, threading, time, urllib.request
DEADLINE = 90
st = {"last": None, "paging": False, "seen": 0}
lock = threading.Lock()
def page(status):
    alert = {"status": status, "labels": {"alertname": "DeadMansSwitch", "severity": "critical"},
             "annotations": {"summary": f"no Watchdog from the alerting pipeline for {DEADLINE} s"}}
    req = urllib.request.Request("http://127.0.0.1:9099/", data=json.dumps({"alerts": [alert]}).encode(),
                                 headers={"Content-Type": "application/json"})
    urllib.request.urlopen(req, timeout=5).read()
def watch():
    while True:
        time.sleep(5)
        with lock:
            late = st["last"] is not None and time.time() - st["last"] > DEADLINE and not st["paging"]
            if late: st["paging"] = True
        if late: page("firing")
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if any(a["labels"].get("alertname") == "Watchdog" and a["status"] == "firing" for a in body["alerts"]):
            with lock:
                back = st["paging"]
                st.update(last=time.time(), paging=False, seen=st["seen"] + 1)
            with open("/var/log/deadman.log", "a") as f:
                f.write(f"{time.strftime('%H:%M:%S')} Watchdog from {self.client_address[0]}\n")
            if back: page("resolved")
        self.send_response(200); self.end_headers()
    def do_GET(self):
        with lock:
            s = {"state": "paging" if st["paging"] else ("ok" if st["last"] else "waiting for the first Watchdog"),
                 "watchdogs_received": st["seen"],
                 "seconds_since_last": None if st["last"] is None else round(time.time() - st["last"])}
        body = (json.dumps(s) + "\n").encode()
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a): pass
threading.Thread(target=watch, daemon=True).start()
http.server.ThreadingHTTPServer(("0.0.0.0", 9098), H).serve_forever()
PY
chmod +x /usr/local/bin/pager /usr/local/bin/deadman

case "$(hostname)" in
mon1)
  # the team's one Prometheus, as auto-observability-alerts left it
  promctl start
  ;;
mon2)
  # a copy of mon1's configuration, never started
  ;;
store)
  # store holds no Prometheus yet; the paging stand-ins run here
  rm -f /etc/prometheus/scrape/routers.yml /etc/prometheus/rules/*.yml /etc/default/prometheus /etc/prometheus/prometheus.yml
  nohup /usr/local/bin/pager >/dev/null 2>&1 &
  nohup /usr/local/bin/deadman >/dev/null 2>&1 &
  ;;
esac

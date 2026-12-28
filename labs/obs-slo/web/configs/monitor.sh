# monitor: the monitoring host, in UTC. Running at start: Prometheus (scrapes every second and evaluates
# rules every second), Alertmanager, Grafana and pager, a stand-in for a paging service that keeps every
# message Alertmanager sends it. Sloth (the SLO rule generator) and promtool and amtool are installed.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 172.31.1.1/30 dev eth1 2>/dev/null     # out of band to probe1
ip addr add 172.31.2.1/30 dev eth2 2>/dev/null     # out of band to probe2
ip addr add 192.168.30.10/24 dev eth3 2>/dev/null  # the monitoring LAN, through r3
ip route del default dev eth0 2>/dev/null || true
ip route replace 10.255.0.0/24 via 192.168.30.1    # the routers' loopbacks, where their exporters listen
ip route replace 192.168.0.0/16 via 192.168.30.1
mkdir -p /etc/prometheus/scrape.d /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager \
  /etc/sloth/windows /etc/grafana/provisioning/datasources /etc/grafana/provisioning/dashboards \
  /var/lib/grafana/dashboards /var/log/grafana

# Prometheus: every scrape and every rule once a second, so a lab's minutes hold enough samples. The
# scrape jobs for the probes go in /etc/prometheus/scrape.d/, the rules in /etc/prometheus/rules/.
cat > /etc/prometheus/prometheus.yml <<'YML'
# Prometheus on monitor. Scrape jobs: this file and every file in scrape.d/; rules: every file in rules/.
global:
  scrape_interval: 1s
  scrape_timeout: 1s
  evaluation_interval: 1s
alerting:
  alertmanagers:
    - static_configs: [{targets: ["127.0.0.1:9093"]}]
rule_files: ["/etc/prometheus/rules/*.yml"]
scrape_config_files: ["/etc/prometheus/scrape.d/*.yml"]
scrape_configs:
  - job_name: prometheus
    static_configs: [{targets: ["127.0.0.1:9090"]}]
  - job_name: node            # the routers' interfaces (node_exporter)
    scrape_interval: 5s
    scrape_timeout: 4s
    static_configs:
      - {targets: ["10.255.0.1:9100"], labels: {router: r1}}
      - {targets: ["10.255.0.2:9100"], labels: {router: r2}}
      - {targets: ["10.255.0.3:9100"], labels: {router: r3}}
  - job_name: frr             # the routers' BGP sessions (frr_exporter)
    scrape_interval: 5s
    scrape_timeout: 4s
    static_configs:
      - {targets: ["10.255.0.1:9342"], labels: {router: r1}}
      - {targets: ["10.255.0.2:9342"], labels: {router: r2}}
      - {targets: ["10.255.0.3:9342"], labels: {router: r3}}
YML
pgrep -x prometheus >/dev/null || nohup prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --web.listen-address=127.0.0.1:9090 --web.enable-lifecycle \
  >/var/log/prometheus.log 2>&1 &

# pager: a stand-in for a paging service. Alertmanager POSTs to http://127.0.0.1:9099/<receiver>; pager
# appends each alert in the message, as one line of JSON, to /var/log/pages.jsonl.
cat > /usr/local/bin/pager <<'PY'
#!/usr/bin/env python3
import http.server, json, time
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with open("/var/log/pages.jsonl", "a") as f:
            for a in body["alerts"]:
                f.write(json.dumps({"t": round(time.time(), 1), "time": time.strftime("%H:%M:%S"),
                                    "to": self.path.strip("/"), "status": a["status"],
                                    "alertname": a["labels"].get("alertname"), "labels": a["labels"],
                                    "runbook": a["annotations"].get("runbook_url", "")}) + "\n")
        self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", 9099), H).serve_forever()
PY
chmod +x /usr/local/bin/pager
pgrep -f /usr/local/bin/pager >/dev/null || nohup /usr/local/bin/pager >/var/log/pager.log 2>&1 &

# Alertmanager: two receivers on pager, the on-call phone (page) and the team's ticket queue (ticket).
cat > /etc/alertmanager/alertmanager.yml <<'YML'
# Alertmanager on monitor. severity=page goes to the on-call phone, everything else to the ticket queue.
route:
  receiver: ticket-queue
  group_by: [alertname, sloth_slo]
  group_wait: 1s
  group_interval: 10s
  repeat_interval: 1h
  routes:
    - matchers: ['severity="page"']
      receiver: oncall-phone
receivers:
  - name: oncall-phone
    webhook_configs: [{url: "http://127.0.0.1:9099/page", send_resolved: true}]
  - name: ticket-queue
    webhook_configs: [{url: "http://127.0.0.1:9099/ticket", send_resolved: true}]
YML
# --cluster.listen-address= turns off clustering, which would look for peers on the network
pgrep -x alertmanager >/dev/null || nohup alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --web.listen-address=127.0.0.1:9093 --cluster.listen-address= \
  >/var/log/alertmanager.log 2>&1 &

# Grafana, with Prometheus as its data source; dashboards are the JSON files in /var/lib/grafana/dashboards
cat > /etc/grafana/grafana.ini <<'INI'
; Grafana on monitor. The admin password is a lab-only test credential. Nothing is sent to Grafana Labs.
[server]
http_addr = 127.0.0.1
http_port = 3000
[paths]
data = /var/lib/grafana
logs = /var/log/grafana
provisioning = /etc/grafana/provisioning
[security]
admin_user = admin
admin_password = pyite-lab
[analytics]
reporting_enabled = false
check_for_updates = false
check_for_plugin_updates = false
[news]
news_feed_enabled = false
INI
cat > /etc/grafana/provisioning/datasources/prometheus.yaml <<'YML'
apiVersion: 1
datasources:
  - {name: Prometheus, uid: prometheus, type: prometheus, access: proxy, url: "http://127.0.0.1:9090", isDefault: true,
     jsonData: {timeInterval: 1s}}
YML
cat > /etc/grafana/provisioning/dashboards/lab.yaml <<'YML'
apiVersion: 1
providers:
  - {name: lab, folder: Lab, type: file, updateIntervalSeconds: 10, allowUiUpdates: false, options: {path: /var/lib/grafana/dashboards}}
YML
pgrep -x grafana >/dev/null || nohup grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini \
  >/var/log/grafana/stdout.log 2>&1 &

# The lab's SLO period windows for Sloth: the SRE workbook's 30-day windows divided by 120 (see slo-web-budget)
cat > /etc/sloth/windows/lab-6h.yml <<'YML'
# Sloth AlertWindows for this lab: a 6-hour SLO period, every window 1/120 of the SRE workbook's
# 30-day ones (Table 5-8 and its 1-day ticket rule), each consuming the same share of the budget.
apiVersion: sloth.slok.dev/v1
kind: AlertWindows
spec:
  sloPeriod: 6h                 # 30 days / 120
  page:
    quick:                      # workbook: 2 % of the budget in 1 hour (14.4x), short window 5 minutes
      errorBudgetPercent: 2
      shortWindow: 2s500ms
      longWindow: 30s
    slow:                       # workbook: 5 % in 6 hours (6x), short window 30 minutes
      errorBudgetPercent: 5
      shortWindow: 15s
      longWindow: 3m
  ticket:
    quick:                      # workbook's example rule: 10 % in 1 day (3x), short window 2 hours
      errorBudgetPercent: 10
      shortWindow: 1m
      longWindow: 12m
    slow:                       # workbook: 10 % in 3 days (1x), short window 6 hours
      errorBudgetPercent: 10
      shortWindow: 3m
      longWindow: 36m
YML

# prom EXPR: ask Prometheus now; one line per series, its labels then its value
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query |
  jq -r 'if .status != "success" then "error: \(.error)" else .data.result[] |
    "\(.metric | to_entries | map(select(.key != "__name__")) | map("\(.key)=\(.value)") | join(" ")) \(.value[1])" end'
SH
# prom-reload: Prometheus reads its configuration and rule files again (and says if they are wrong)
cat > /usr/local/bin/prom-reload <<'SH'
#!/bin/sh
promtool check config /etc/prometheus/prometheus.yml >/tmp/promtool.out 2>&1 || { cat /tmp/promtool.out; exit 1; }
curl -s -X POST http://127.0.0.1:9090/-/reload && echo "Prometheus reloaded"
SH
# am-reload: Alertmanager reads its configuration again, after amtool checks it
cat > /usr/local/bin/am-reload <<'SH'
#!/bin/sh
amtool check-config /etc/alertmanager/alertmanager.yml || exit 1
curl -s -X POST http://127.0.0.1:9093/-/reload && echo "Alertmanager reloaded"
SH
# pages [N]: the last N messages pager received (default 20), one line each
# pages mark TEXT: write a marker line; pages since TEXT: what arrived after the newest marker that starts with TEXT, up to the next marker
cat > /usr/local/bin/pages <<'PY'
#!/usr/bin/env python3
import json, sys, time
F = "/var/log/pages.jsonl"
a = sys.argv[1:]
if a[:1] == ["mark"]:
    with open(F, "a") as f:
        f.write(json.dumps({"t": round(time.time(), 1), "time": time.strftime("%H:%M:%S"), "mark": " ".join(a[1:])}) + "\n")
    sys.exit(0)
try:
    rows = [json.loads(x) for x in open(F) if x.strip()]
except FileNotFoundError:
    rows = []
if a[:1] == ["since"]:
    want = " ".join(a[1:])
    marks = [i for i, r in enumerate(rows) if r.get("mark", "").startswith(want)]
    if not marks:
        print(f"no mark {want!r} yet"); sys.exit(1)
    m = rows[marks[-1]]; t0 = m["t"]
    after = []
    for r in rows[marks[-1] + 1:]:   # up to the next marker
        if "mark" in r: break
        after.append(r)
    print(f"mark {m['mark']!r} at {m['time']}, {time.time() - t0:.0f} s ago")
    for to in ("page", "ticket"):
        fired = [r for r in after if r["to"] == to and r["status"] == "firing"]
        first = f", first {fired[0]['t'] - t0:.1f} s after the mark" if fired else ""
        names = sorted({r["alertname"] for r in fired})
        print(f"{to}: {len(fired)} firing{first}{' (' + ', '.join(names) + ')' if names else ''}")
    sys.exit(0)
if not rows:
    print("(nothing yet)"); sys.exit(0)
for r in rows[-int(a[0] if a else 20):]:
    if "mark" in r:
        print(f"{r['time']}  ---- {r['mark']}")
    else:
        lab = " ".join(f"{k}={v}" for k, v in r["labels"].items() if k != "alertname")
        print(f"{r['time']}  {r['to']:<6}  {r['status']:<8}  {r['alertname']}  {lab}")
PY
# am-inhibit on|off: run Alertmanager with its configuration as it is (on), or with a copy that has no
# inhibit_rules (off, /etc/alertmanager/no-inhibit.yml). For the Runs tab in slo-web-alert-design; the
# configuration file itself is never changed.
cat > /usr/local/bin/am-inhibit <<'SH'
#!/bin/sh
c=/etc/alertmanager/alertmanager.yml
case "$1" in
  on) f=$c ;;
  off) f=/etc/alertmanager/no-inhibit.yml
       python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); d.pop("inhibit_rules", None); yaml.safe_dump(d, open(sys.argv[2], "w"))' $c $f || exit 1 ;;
  *) echo "usage: am-inhibit on|off" >&2; exit 2 ;;
esac
pkill -x alertmanager; while pgrep -x alertmanager >/dev/null; do sleep 0.2; done
nohup alertmanager --config.file=$f --storage.path=/var/lib/alertmanager --web.listen-address=127.0.0.1:9093 \
  --cluster.listen-address= >>/var/log/alertmanager.log 2>&1 &
for i in $(seq 20); do curl -sf http://127.0.0.1:9093/-/ready >/dev/null && break; sleep 0.5; done
echo "Alertmanager running with $f"
SH
# The runbooks the alerts link to, served on port 8080
mkdir -p /srv/runbooks
rb() { printf '<!doctype html><title>%s</title><h1>%s</h1>\n%s\n' "$2" "$2" "$3" > /srv/runbooks/$1.html; }
rb link-down "Runbook: LinkDown" "<p>A link on web1's paths has lost its carrier.</p><ol><li>Which link? The alert's router and device labels; the topology shows its far end.</li><li>Is it down at both ends? <code>ip link show</code> on each router.</li><li>Expect BGPPeerDown and web1's SLO alerts for the same path: they are inhibited while this alert fires.</li><li>Reconnect or replace the link, then check that BGP is Established again and web1's probes from that site succeed.</li></ol>"
rb bgp-peer-down "Runbook: BGPPeerDown" "<p>A router has lost a BGP session.</p><ol><li>Is the link under it down? Look for LinkDown on the same path first.</li><li><code>show bgp summary</code> on both routers: the state, and the last reset reason in <code>show bgp neighbors</code>.</li><li>Check that the site behind it still reaches web1 (the site's probe).</li></ol>"
rb web1-availability "Runbook: Web1Availability" "<p>web1's probes are failing fast enough to spend its error budget too soon.</p><ol><li>Which site? <code>prom 'avg by (site) (avg_over_time(probe_success{job=\"blackbox-http\"}[1m]))'</code>.</li><li>One site only: its path (link, BGP, loss or delay on its router). Both sites: web1 itself (<code>systemctl status nginx</code>).</li><li>Page: act now. Ticket: the budget is going slowly; plan the fix in working hours.</li></ol>"
pgrep -f 'http.server 8080' >/dev/null || nohup python3 -m http.server 8080 -d /srv/runbooks >/dev/null 2>&1 &
chmod +x /usr/local/bin/prom /usr/local/bin/prom-reload /usr/local/bin/am-reload /usr/local/bin/pages /usr/local/bin/am-inhibit
for i in $(seq 60); do curl -sf http://127.0.0.1:9090/-/ready >/dev/null && break; sleep 1; done
true

# noc: the network operations center's host, in UTC, on a management LAN to each router (eth1-eth4) and to probe1
# (eth5). One host runs every pipeline of this area; each program's file is written here and started once:
#   rsyslog       syslog from the routers on UDP 514: names each sender, archives it, passes it to Alloy
#   snmptrapd     traps on UDP 162; its handler writes one line per trap for Alloy
#   nfcapd        IPFIX on UDP 4739 from r1; flow2loki turns each closed file into lines for Alloy
#   Alloy         ships the three kinds of lines to Loki, with the labels job and host
#   Loki          the log store (and its ruler, for rules on log lines)
#   Prometheus    scrapes the routers' exporters and probe1's probes; the SLO and network alert rules
#   Alertmanager  groups the alerts and sends them to pager, a stand-in for a paging service
#   Grafana       one dashboard for one router at a time, every signal on one time range
# What is monitored comes from one file, /etc/noc/inventory; noc-render writes every program's list from it.
# The same file starts noc in all three labs of obs-noc; LAB says which one (noc-stack starts without r4).
LAB=incident
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
for i in 1 2 3 4 5; do ip addr add 192.168.10$i.10/24 dev eth$i 2>/dev/null; done
ip route del default dev eth0 2>/dev/null || true
mkdir -p /etc/noc /etc/rsyslog.d /var/log/noc /var/log/remote /var/lib/flows /etc/loki/rules/fake /var/lib/loki /etc/alloy \
  /var/lib/alloy /etc/prometheus/targets /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager \
  /var/lib/alertmanager /etc/grafana/provisioning/datasources /etc/grafana/provisioning/dashboards \
  /var/lib/grafana/dashboards /var/log/grafana /srv/lab

# The inventory: what the noc monitors. One line per device: its name, its management address, its roles.
[ -f /etc/noc/inventory ] || cat > /etc/noc/inventory <<'INV'
# name    management address   roles
r1        192.168.101.1        router flows
r2        192.168.102.1        router
r3        192.168.103.1        router
r4        192.168.104.1        router
probe1    192.168.105.1        probe
INV
# noc-stack starts with r4 missing: its Task 1 adds it
[ "$LAB" = stack ] && [ ! -f /etc/noc/.started ] && sed -i '/^r4 /d' /etc/noc/inventory
touch /etc/noc/.started

# noc-render: write every program's list of devices from the inventory, and have each program read it again
cat > /usr/local/bin/noc-render <<'PY'
#!/usr/bin/env python3
"""noc-render: read /etc/noc/inventory and write, for every device in it,
  - Prometheus's scrape targets (/etc/prometheus/targets/*.json, read again by Prometheus on its own),
  - rsyslog's sender table (/etc/rsyslog.d/senders.json: management address -> name; rsyslog reloads it on HUP),
  - one Loki rule per router: RouterLogsQuiet, when no heartbeat line has arrived for a minute.
The trap handler and flow2loki read the inventory themselves, at each trap and each file."""
import json, os, signal, subprocess, urllib.request

devs = []
for line in open("/etc/noc/inventory"):
    f = line.split("#")[0].split()
    if len(f) >= 2:
        devs.append({"name": f[0], "addr": f[1], "roles": f[2:]})
routers = [d for d in devs if "router" in d["roles"]]

def write(path, text):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        f.write(text)
    os.replace(tmp, path)

for job, port in (("node", 9100), ("frr", 9342)):
    write(f"/etc/prometheus/targets/{job}.json", json.dumps(
        [{"targets": [f"{d['addr']}:{port}"], "labels": {"host": d["name"]}} for d in routers], indent=1) + "\n")
write("/etc/rsyslog.d/senders.json", json.dumps({"version": 1, "nomatch": "unknown", "type": "string",
      "table": [{"index": d["addr"], "value": d["name"]} for d in devs]}, indent=1) + "\n")
rules = ["# written by noc-render from /etc/noc/inventory: one rule per router", "groups:", "  - name: router-logs",
         "    interval: 10s", "    rules:"]
for d in routers:
    rules += [f"      - alert: RouterLogsQuiet",
              f"        expr: absent_over_time({{job=\"syslog\", host=\"{d['name']}\", app=\"heartbeat\"}}[1m])",
              f"        labels: {{severity: ticket, host: {d['name']}}}",
              f"        annotations: {{summary: \"no heartbeat line from {d['name']} for a minute\"}}"]
write("/etc/loki/rules/fake/router-logs.yaml", "\n".join(rules) + "\n")
try:
    os.kill(int(open("/var/run/rsyslogd.pid").read()), signal.SIGHUP)
except (OSError, ValueError):
    pass
print("inventory: " + ", ".join(d["name"] for d in devs))
print("written: Prometheus targets (node, frr), rsyslog senders, Loki RouterLogsQuiet rules for "
      + ", ".join(d["name"] for d in routers))
PY
chmod 755 /usr/local/bin/noc-render

# --- syslog: rsyslog receives RFC 3164 from the routers' BusyBox syslogd, names the sender by its address
# (BusyBox sends no host name), archives each line with both times (the router's and its own), and passes
# it to Alloy as RFC 5424 over TCP, with the router's time.
cat > /etc/rsyslog.conf <<'CONF'
# rsyslog on noc (rsyslog's own path: the VM's AppArmor profile for rsyslogd reads no other config file)
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imudp")
lookup_table(name="senders" file="/etc/rsyslog.d/senders.json")
# the archive: one line per message, the time noc received it, then the time the router wrote
template(name="archive-file" type="string" string="/var/log/remote/%$.host%.log")
template(name="archive" type="list") {
  property(name="timegenerated" dateFormat="rfc3339") constant(value=" reported=")
  property(name="timereported" dateFormat="rfc3339") constant(value=" ")
  property(name="programname") constant(value=": ")
  property(name="msg" droplastlf="on" position.from="2") constant(value="\n")
}
# to Alloy: RFC 5424 with the router's time and the sender's name
template(name="to-alloy" type="list") {
  constant(value="<") property(name="pri") constant(value=">1 ")
  property(name="timereported" dateFormat="rfc3339") constant(value=" ")
  property(name="$.host") constant(value=" ")
  property(name="programname") constant(value=" - - - ")
  property(name="msg" droplastlf="on" position.from="2")
}
ruleset(name="from-routers") {
  set $.host = lookup("senders", $fromhost-ip);
  action(type="omfile" dynaFile="archive-file" template="archive")
  action(type="omfwd" target="127.0.0.1" port="1514" protocol="tcp" TCP_Framing="octet-counted"
         template="to-alloy" queue.type="LinkedList" queue.size="20000")
}
input(type="imudp" port="514" ruleset="from-routers" rateLimit.interval="0")
CONF

# --- traps: snmptrapd accepts the community lab-trap; its handler writes one line per trap to traps.log
mkdir -p /etc/snmp
cat > /etc/snmp/snmptrapd.conf <<'CONF'
# snmptrapd on noc: log and hand every trap with the community lab-trap to trap-to-loki
authCommunity log,execute lab-trap
traphandle default /usr/local/bin/trap-to-loki
CONF
cat > /usr/local/bin/trap-to-loki <<'PY'
#!/usr/bin/env python3
"""trap-to-loki: snmptrapd's handler. snmptrapd writes the sender's name, its address, then one
"OID value" line per variable. This writes one logfmt line to /var/log/noc/traps.log: when noc received the trap
(noc's clock: a trap carries only the agent's uptime), the sender's name from the inventory, the trap's name
and what it said."""
import re, sys, datetime
lines = sys.stdin.read().splitlines()
m = re.search(r"\[([0-9.]+)\]", lines[1] if len(lines) > 1 else "")
src = m.group(1) if m else "?"
host = "unknown"
for l in open("/etc/noc/inventory"):
    f = l.split("#")[0].split()
    if len(f) >= 2 and f[1] == src:
        host = f[0]
names = {"linkDown": "linkDown", ".1.3.6.1.6.3.1.1.5.3": "linkDown", "linkUp": "linkUp",
         ".1.3.6.1.6.3.1.1.5.4": "linkUp", "mib-2.15.0.1": "bgpEstablished", "mib-2.15.0.2": "bgpBackwardTransition"}
trap, extra = "?", []
for l in lines[2:]:
    oid, _, val = l.partition(" ")
    val = val.strip().strip('"')
    if oid.endswith("snmpTrapOID.0"):
        trap = next((v for k, v in names.items() if val.endswith(k)), val)
    elif "ifName" in oid:
        extra.append(f"interface={val}")
    elif re.search(r"mib-2\.15\.3\.1\.14\.", oid):          # bgpPeerLastError: error code and subcode
        extra.append(f"peer={oid.split('15.3.1.14.')[1]} last_error=\"{val}\"")
    elif re.search(r"mib-2\.15\.3\.1\.2\.", oid):           # bgpPeerState: 1 idle .. 6 established
        extra.append(f"state={val}")
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
with open("/var/log/noc/traps.log", "a") as f:
    f.write(f"ts={now} host={host} trap={trap} " + " ".join(extra) + "\n")
PY
chmod 755 /usr/local/bin/trap-to-loki
touch /var/log/noc/traps.log

# --- flows: nfcapd writes what r1 exports to a new file every 10 s; flow2loki reads each closed file with
# nfdump and writes one logfmt line per record to flows.log, stamped with the record's end time (r1's clock)
cat > /usr/local/bin/flow2loki <<'PY'
#!/usr/bin/env python3
"""flow2loki: every 5 s, read the nfcapd files closed since last time and write one line per flow record to
/var/log/noc/flows.log: its end time, the exporter's name, the link (the interface index softflowd put in the
record, named from the exporter's side), addresses, ports, protocol, packets and bytes."""
import glob, os, subprocess, time
links = {"r1": {"4": "r1-eth4 (to r2)", "5": "r1-eth5 (to r3)"}}
done = set()
def names():
    m = {}
    for l in open("/etc/noc/inventory"):
        f = l.split("#")[0].split()
        if len(f) >= 2:
            m[f[1]] = f[0]
    return m
while True:
    for path in sorted(glob.glob("/var/lib/flows/nfcapd.2*")):
        if path in done:
            continue
        done.add(path)
        out = subprocess.run(["nfdump", "-r", path, "-q", "-N", "-o",
                              "fmt:%te|%ra|%in|%sa|%sp|%da|%dp|%pr|%pkt|%byt"],
                             capture_output=True, text=True).stdout
        who = names()
        with open("/var/log/noc/flows.log", "a") as f:
            for row in out.splitlines():
                p = [x.strip() for x in row.split("|")]
                if len(p) != 10:
                    continue
                exp = who.get(p[1], p[1])
                link = links.get(exp, {}).get(p[2], p[2])
                ts = p[0].replace(" ", "T") + "Z"
                f.write(f'ts={ts} exporter={exp} link="{link}" src={p[3]} sport={p[4]} dst={p[5]} '
                        f'dport={p[6]} proto={p[7]} packets={p[8]} bytes={p[9]}\n')
    time.sleep(5)
PY
chmod 755 /usr/local/bin/flow2loki
touch /var/log/noc/flows.log

# --- Loki: the log store, with its ruler
cat > /etc/loki/loki.yaml <<'YML'
# Loki on noc: stores the log, trap and flow lines, answers LogQL queries and runs the rules in
# /etc/loki/rules/fake/ (fake is the tenant when authentication is off). Nothing is sent outside the lab.
auth_enabled: false
server: {http_listen_address: 127.0.0.1, http_listen_port: 3100, grpc_listen_address: 127.0.0.1, grpc_listen_port: 9096, log_level: warn}
common:
  instance_addr: 127.0.0.1
  path_prefix: /var/lib/loki
  storage: {filesystem: {chunks_directory: /var/lib/loki/chunks, rules_directory: /var/lib/loki/rules}}
  replication_factor: 1
  ring: {kvstore: {store: inmemory}}
schema_config:
  configs:
    - {from: 2024-01-01, store: tsdb, object_store: filesystem, schema: v13, index: {prefix: index_, period: 24h}}
limits_config:
  reject_old_samples: true
  reject_old_samples_max_age: 168h
  allow_structured_metadata: false
  split_queries_by_interval: 24h
frontend: {max_outstanding_per_tenant: 2048}
ruler:
  storage: {type: local, local: {directory: /etc/loki/rules}}
  rule_path: /var/lib/loki/rules-temp
  alertmanager_url: http://127.0.0.1:9093
  enable_alertmanager_v2: true
  enable_api: true
  evaluation_interval: 10s
  poll_interval: 10s
  wal: {dir: /var/lib/loki/ruler-wal}
analytics: {reporting_enabled: false}   # no usage reports to Grafana Labs
YML

# --- Alloy: three pipelines, each line labeled with job and host
cat > /etc/alloy/config.alloy <<'ALLOY'
// Alloy on noc: ships syslog (from rsyslog), trap lines and flow lines to Loki. Every line gets job and host
// (for flows, the exporter), the same host names Prometheus uses. Nothing is sent outside the lab.
// Alloy wires components together: each one's forward_to names where its lines go next.

logging {
  level = "warn"
}

// syslog: rsyslog passes each router line on as RFC 5424 over TCP; keep the time the router wrote
loki.source.syslog "from_rsyslog" {
  listener {
    address                = "127.0.0.1:1514"
    protocol               = "tcp"
    idle_timeout           = "300s"
    use_incoming_timestamp = true     // the time the router wrote, not the time it arrived
    labels                 = {job = "syslog"}
  }
  relabel_rules = loki.relabel.syslog_header.rules
  forward_to    = [loki.write.to_loki.receiver]
}

// three syslog header fields become labels; Alloy drops the __syslog_ ones before sending
loki.relabel "syslog_header" {
  forward_to = []
  rule {
    source_labels = ["__syslog_message_hostname"]
    target_label  = "host"
  }
  rule {
    source_labels = ["__syslog_message_app_name"]
    target_label  = "app"
  }
  rule {
    source_labels = ["__syslog_message_severity"]
    target_label  = "severity"
  }
}

// traps: tail trap-to-loki's file; host and trap become labels, ts the line's time (noc's, at receipt)
loki.source.file "traps_log" {
  targets    = [{__path__ = "/var/log/noc/traps.log", job = "traps"}]
  forward_to = [loki.process.traps_labels.receiver]
}

loki.process "traps_labels" {
  stage.logfmt {
    mapping = {ts = "ts", host = "host", trap = "trap"}
  }
  stage.labels {
    values = {host = "", trap = ""}
  }
  stage.timestamp {
    source = "ts"
    format = "RFC3339Nano"
  }
  forward_to = [loki.write.to_loki.receiver]
}

// flows: tail flow2loki's file; the exporter becomes host, the link a label, ts the flow's end (r1's clock)
loki.source.file "flows_log" {
  targets    = [{__path__ = "/var/log/noc/flows.log", job = "flows"}]
  forward_to = [loki.process.flows_labels.receiver]
}

loki.process "flows_labels" {
  stage.logfmt {
    mapping = {ts = "ts", exporter = "exporter", link = "link"}
  }
  stage.labels {
    values = {host = "exporter", link = ""}
  }
  stage.timestamp {
    source = "ts"
    format = "RFC3339Nano"
  }
  forward_to = [loki.write.to_loki.receiver]
}

// Loki, on this host
loki.write "to_loki" {
  endpoint {
    url = "http://127.0.0.1:3100/loki/api/v1/push"
  }
}
ALLOY

# --- Prometheus: the targets come from noc-render's files; probe1 probes web1 for the SLO
cat > /etc/prometheus/prometheus.yml <<'YML'
# Prometheus on noc. Every 5 s: the routers' node_exporter (interfaces) and frr_exporter (BGP), and probe1's
# probe of web1. Each sample is stamped with Prometheus's own clock, at the scrape.
global: {scrape_interval: 5s, evaluation_interval: 5s}
alerting: {alertmanagers: [{static_configs: [{targets: ["127.0.0.1:9093"]}]}]}
rule_files: ["/etc/prometheus/rules/*.yml"]
scrape_configs:
  - job_name: node
    file_sd_configs: [{files: [/etc/prometheus/targets/node.json], refresh_interval: 10s}]
  - job_name: frr
    file_sd_configs: [{files: [/etc/prometheus/targets/frr.json], refresh_interval: 10s}]
  - job_name: probe
    metrics_path: /probe
    params: {module: [http_2xx]}
    scrape_timeout: 4s
    file_sd_configs: [{files: [/etc/prometheus/targets/probe.json], refresh_interval: 5s}]
    relabel_configs:
      - {source_labels: [__address__], target_label: __param_target}
      - {target_label: __address__, replacement: "192.168.105.1:9115"}
      - {target_label: instance, replacement: web1}
  - job_name: prometheus
    static_configs: [{targets: ["127.0.0.1:9090"]}]
YML
# The web1 probe joins Prometheus only once the path works: while BGP comes up at start-up every fetch fails,
# and those misses would fill the SLO's 5-minute window and page before any drill (#1831). Until then the probe
# job has no target; probe-ready adds it after three fetches in a row work (or after 10 minutes, regardless).
[ -s /etc/prometheus/targets/probe.json ] || echo '[]' > /etc/prometheus/targets/probe.json
cat > /usr/local/bin/probe-ready <<'SH'
#!/bin/sh
ok=0; i=0
while [ $i -lt 300 ] && [ $ok -lt 3 ]; do
  if curl -s -m 3 'http://192.168.105.1:9115/probe?module=http_2xx&target=http://203.0.113.10/' | grep -q '^probe_success 1'; then
    ok=$((ok + 1)); else ok=0; fi
  sleep 2; i=$((i + 1))
done
echo '[{"targets": ["http://203.0.113.10/"], "labels": {"service": "web1", "host": "probe1"}}]' > /etc/prometheus/targets/probe.json.tmp
mv /etc/prometheus/targets/probe.json.tmp /etc/prometheus/targets/probe.json
echo "$(date -u +%FT%TZ) web1 probe added after $((i * 2)) s" >> /var/log/noc/probe-ready.log
SH
chmod 755 /usr/local/bin/probe-ready
grep -q 203.0.113.10 /etc/prometheus/targets/probe.json || pgrep -f /usr/local/bin/probe-ready >/dev/null || \
  setsid /usr/local/bin/probe-ready >/dev/null 2>&1 < /dev/null &
cat > /etc/prometheus/rules/noc.yml <<'YML'
# The noc's alert rules.
groups:
  # web1's availability SLO: 99% of probes succeed. The burn rate is how fast errors use up the 1% budget;
  # 14.4 is the SRE workbook's page threshold for its 1 h and 5 min windows, here shrunk 12 times to 5 min
  # and 25 s, so a lab sees it in minutes.
  - name: slo-web1
    rules:
      - record: slo:probe_errors:ratio_rate25s
        expr: 1 - avg_over_time(probe_success{service="web1"}[25s])
      - record: slo:probe_errors:ratio_rate5m
        expr: 1 - avg_over_time(probe_success{service="web1"}[5m])
      - alert: SLOFastBurn
        expr: slo:probe_errors:ratio_rate5m > (14.4 * 0.01) and slo:probe_errors:ratio_rate25s > (14.4 * 0.01)
        labels: {severity: page}
        annotations: {summary: "web1 is burning its error budget 14.4 times too fast"}
  - name: network
    rules:
      - alert: LinkOutputDrops
        expr: rate(node_qdisc_drops_total[30s]) > 0
        labels: {severity: ticket}
        annotations: {summary: "{{ $labels.host }} {{ $labels.device }} drops {{ $value | printf \"%.1f\" }} packets a second on output"}
      - alert: LinkDown
        expr: node_network_up == 0
        labels: {severity: ticket}
        annotations: {summary: "{{ $labels.host }} {{ $labels.device }} is down"}
      - alert: BGPPeerDown
        expr: frr_bgp_peer_state == 0
        labels: {severity: ticket}
        annotations: {summary: "{{ $labels.host }}'s BGP session to {{ $labels.peer }} is down"}
YML

# --- Alertmanager: one receiver, pager (a stand-in for a paging service on 127.0.0.1:9099)
# written once (the alertmanager package ships its own example file, so test a marker, not the file); a learner's
# edits survive a restart of this script
[ -f /etc/noc/.alertmanager-written ] || cat > /etc/alertmanager/alertmanager.yml <<'YML'
# Alertmanager on noc: every alert goes to pager, with its resolution
route:
  receiver: pager
  group_by: [alertname, host]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
receivers:
  - name: pager
    webhook_configs: [{url: "http://127.0.0.1:9099/", send_resolved: true}]
YML
touch /etc/noc/.alertmanager-written

# pager: accepts Alertmanager's webhook POSTs and writes each alert as one line of JSON to /var/log/pager.jsonl
cat > /usr/local/bin/pager <<'PY'
#!/usr/bin/env python3
"""pager: a stand-in for a paging service. Each alert in each webhook POST becomes one JSON line in
/var/log/pager.jsonl, with the time pager received it (noc's clock)."""
import http.server, json, datetime
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
        with open("/var/log/pager.jsonl", "a") as f:
            for a in body["alerts"]:
                f.write(json.dumps({"received": now, "status": a["status"], "alertname": a["labels"].get("alertname"),
                                    "labels": a["labels"], "startsAt": a["startsAt"],
                                    "summary": a["annotations"].get("summary", "")}) + "\n")
        self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", 9099), H).serve_forever()
PY
chmod 755 /usr/local/bin/pager
touch /var/log/pager.jsonl

# --- Grafana, with Loki, Prometheus and Alertmanager, and the dashboard NOC: one router
cat > /etc/grafana/grafana.ini <<'INI'
; Grafana on noc. The admin password is a lab-only test credential. Nothing is sent to Grafana Labs.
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
cat > /etc/grafana/provisioning/datasources/noc.yaml <<'YML'
apiVersion: 1
datasources:
  - {name: Prometheus, uid: prometheus, type: prometheus, access: proxy, url: "http://127.0.0.1:9090", isDefault: true}
  - {name: Loki, uid: loki, type: loki, access: proxy, url: "http://127.0.0.1:3100"}
  - {name: Alertmanager, uid: alertmanager, type: alertmanager, access: proxy, url: "http://127.0.0.1:9093", jsonData: {implementation: prometheus}}
YML
cat > /etc/grafana/provisioning/dashboards/noc.yaml <<'YML'
apiVersion: 1
providers:
  - {name: lab, folder: NOC, type: file, updateIntervalSeconds: 10, options: {path: /var/lib/grafana/dashboards}}
YML
cat > /var/lib/grafana/dashboards/noc-router.json <<'JSON'
{
  "uid": "noc-router", "title": "NOC: one router", "schemaVersion": 39, "refresh": "10s",
  "time": {"from": "now-15m", "to": "now"},
  "templating": {"list": [
    {"name": "host", "type": "query", "datasource": {"type": "prometheus", "uid": "prometheus"},
     "query": {"query": "label_values(up{job=\"node\"}, host)", "refId": "host"}, "refresh": 2,
     "current": {"text": "r2", "value": "r2"}}
  ]},
  "panels": [
    {"id": 1, "type": "timeseries", "title": "$host: traffic out, bit/s (node_exporter)", "gridPos": {"x": 0, "y": 0, "w": 12, "h": 7},
     "datasource": {"type": "prometheus", "uid": "prometheus"}, "fieldConfig": {"defaults": {"unit": "bps"}, "overrides": []},
     "targets": [{"refId": "A", "expr": "rate(node_network_transmit_bytes_total{host=\"$host\"}[15s]) * 8", "legendFormat": "{{device}}"}]},
    {"id": 2, "type": "timeseries", "title": "$host: output drops a second (node_exporter, qdisc)", "gridPos": {"x": 12, "y": 0, "w": 12, "h": 7},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "rate(node_qdisc_drops_total{host=\"$host\"}[15s])", "legendFormat": "{{device}}"}]},
    {"id": 3, "type": "state-timeline", "title": "$host: BGP sessions, 1 = up (frr_exporter)", "gridPos": {"x": 0, "y": 7, "w": 12, "h": 5},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "frr_bgp_peer_state{host=\"$host\"}", "legendFormat": "{{peer}}"}]},
    {"id": 4, "type": "timeseries", "title": "web1 probes from probe1: errors over 25 s and 5 min (SLO)", "gridPos": {"x": 12, "y": 7, "w": 12, "h": 5},
     "datasource": {"type": "prometheus", "uid": "prometheus"}, "fieldConfig": {"defaults": {"unit": "percentunit"}, "overrides": []},
     "targets": [{"refId": "A", "expr": "slo:probe_errors:ratio_rate25s", "legendFormat": "25 s"},
                 {"refId": "B", "expr": "slo:probe_errors:ratio_rate5m", "legendFormat": "5 min"}]},
    {"id": 5, "type": "logs", "title": "$host: log lines (syslog, the router's clock)", "gridPos": {"x": 0, "y": 12, "w": 12, "h": 8},
     "datasource": {"type": "loki", "uid": "loki"},
     "targets": [{"refId": "A", "expr": "{job=\"syslog\", host=\"$host\", app!=\"heartbeat\"}"}]},
    {"id": 6, "type": "logs", "title": "$host: traps (noc's clock, at receipt)", "gridPos": {"x": 12, "y": 12, "w": 12, "h": 8},
     "datasource": {"type": "loki", "uid": "loki"},
     "targets": [{"refId": "A", "expr": "{job=\"traps\", host=\"$host\"}"}]},
    {"id": 7, "type": "timeseries", "title": "Flow records from r1: bit/s per link (r1's clock)", "gridPos": {"x": 0, "y": 20, "w": 24, "h": 7},
     "datasource": {"type": "loki", "uid": "loki"}, "fieldConfig": {"defaults": {"unit": "bps"}, "overrides": []},
     "targets": [{"refId": "A", "expr": "sum by (link) (sum_over_time({job=\"flows\"} | logfmt | unwrap bytes [30s])) * 8 / 30", "legendFormat": "{{link}}"}]}
  ]
}
JSON

# helpers: prom QUERY (ask Prometheus), lq QUERY (ask Loki), gapi PATH (Grafana's API as admin)
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --get --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query \
  | jq -r 'if .status != "success" then "error: \(.error)" else .data.result[]? | "\(.metric | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])" end'
SH
cat > /usr/local/bin/lq <<'SH'
#!/bin/sh
q=$1; shift
exec logcli --addr=http://127.0.0.1:3100 --quiet query "$q" "$@"
SH
cat > /usr/local/bin/gapi <<'SH'
#!/bin/sh
p=$1; shift
curl -s -u admin:pyite-lab -H 'Content-Type: application/json' "$@" "http://127.0.0.1:3000$p"
SH
chmod 755 /usr/local/bin/prom /usr/local/bin/lq /usr/local/bin/gapi

# timeline [MINUTES]: every source's records of the last minutes in one list, with whose clock stamped each
cat > /usr/local/bin/timeline <<'PY'
#!/usr/bin/env python3
"""timeline [MINUTES] [--all]: every source's view of the last MINUTES (default 15) in one list, ordered by
the time in each record, with whose clock that time is. The sources:
  syslog    router log lines from Loki (heartbeats left out)       the router's clock
  trap      SNMP traps from Loki, stamped when noc received them   noc's clock
  metric    changes in Prometheus series, at the scrape             noc's clock (Prometheus)
  flow      the link that carries most of r1's flow bytes, per 10 s  r1's clock (flow end times)
  alert     alerts starting and ending to fire (Prometheus ALERTS)  noc's clock (Prometheus)
  page      what pager received from Alertmanager                   noc's clock (pager)
Metric changes are read every 5 s, so a change is placed within 5 s. --all keeps repeated flow lines."""
import datetime, json, sys, urllib.parse, urllib.request

args = [a for a in sys.argv[1:] if not a.startswith("--")]
minutes = int(args[0]) if args else 15
now = datetime.datetime.now(datetime.timezone.utc)
start = now - datetime.timedelta(minutes=minutes)
rows = []

def get(url, **q):
    with urllib.request.urlopen(url + "?" + urllib.parse.urlencode(q), timeout=20) as r:
        return json.load(r)

def ts(sec):
    return datetime.datetime.fromtimestamp(float(sec), datetime.timezone.utc)

def add(t, source, clock, host, what):
    if t >= start:
        rows.append((t, source, clock, host, what))

# log lines and traps, from Loki
def loki(query, source, clock):
    d = get("http://127.0.0.1:3100/loki/api/v1/query_range", query=query, limit=2000, direction="forward",
            start=int(start.timestamp() * 1e9), end=int(now.timestamp() * 1e9))
    for s in d["data"]["result"]:
        lab = s["stream"]
        for t, line in s["values"]:
            add(ts(int(t) / 1e9), source, clock, lab.get("host", "?"), line if source == "syslog" else
                " ".join(w for w in line.split() if not w.startswith(("ts=", "host="))))
loki('{job="syslog", app!="heartbeat"}', "syslog", "router")
loki('{job="traps"}', "trap", "noc")

# changes in Prometheus series
def prom_range(query):
    return get("http://127.0.0.1:9090/api/v1/query_range", query=query, start=start.timestamp(),
               end=now.timestamp(), step="5s")["data"]["result"]

def changes(query, name, label, fmt):
    for s in prom_range(query):
        m, prev = s["metric"], None
        for t, v in s["values"]:
            v = fmt(float(v))
            if prev is not None and v != prev:
                add(ts(t), "metric", "noc", m.get("host", "?"), f"{name} {label(m)}: {prev} -> {v}")
            prev = v

changes('node_network_up', "link", lambda m: m.get("device", "?"), lambda v: "up" if v else "down")
changes('frr_bgp_peer_state', "BGP peer", lambda m: m.get("peer", "?"), lambda v: "up" if v else "down")
changes('(rate(node_qdisc_drops_total[15s]) > bool 1)', "output drops", lambda m: m.get("device", "?"),
        lambda v: "dropping" if v else "none")
changes('probe_success{service="web1"}', "web1 probe", lambda m: "from probe1", lambda v: "ok" if v else "failed")

# alerts: the ALERTS series exists while an alert is pending or firing
for s in prom_range('ALERTS{alertstate="firing"}'):
    m = s["metric"]
    vals = [float(t) for t, _ in s["values"]]
    first, last = vals[0], vals[-1]
    who = m.get("host", m.get("service", ""))
    add(ts(first), "alert", "noc", who, f"{m['alertname']} firing")
    if now.timestamp() - last > 15:
        add(ts(last + 5), "alert", "noc", who, f"{m['alertname']} no longer firing")

# flow records: which link carried most of r1's flow bytes in each 10 s
d = get("http://127.0.0.1:3100/loki/api/v1/query_range",
        query='sum by (link) (sum_over_time({job="flows"} | logfmt | unwrap bytes [10s]))',
        start=int(start.timestamp() * 1e9), end=int(now.timestamp() * 1e9), step="10s")
per = {}
for s in d["data"]["result"]:
    for t, v in s["values"]:
        per.setdefault(float(t), {})[s["metric"].get("link", "?")] = float(v)
top = None
for t in sorted(per):
    link, b = max(per[t].items(), key=lambda kv: kv[1])
    if link != top or "--all" in sys.argv:
        add(ts(t), "flow", "r1", "r1", f"most flow bytes now on {link} ({b * 8 / 10 / 1e6:.1f} Mbit/s)")
        top = link

# pages, as pager received them
try:
    for line in open("/var/log/pager.jsonl"):
        p = json.loads(line)
        add(datetime.datetime.fromisoformat(p["received"].replace("Z", "+00:00")), "page", "noc",
            p["labels"].get("host", p["labels"].get("service", "")), f"{p['alertname']} {p['status']}")
except FileNotFoundError:
    pass

print(f"{'time (UTC)':<12}  {'source':<6}  {'clock':<6}  {'host':<6}  what")
for t, source, clock, host, what in sorted(rows, key=lambda r: r[0]):
    print(f"{t.strftime('%H:%M:%S.%f')[:12]}  {source:<6}  {clock:<6}  {host:<6}  {what[:110]}")
PY
chmod 755 /usr/local/bin/timeline

# drill start|status (noc-incident): starts the lab's incident. The routers ask noc for /drill every 3 s
# (http://noc:8080/drill, on their management links); a new drill number starts it once.
if [ "$LAB" = incident ]; then
  cat > /usr/local/bin/drill <<'SH'
#!/bin/sh
case "$1" in
  start) n=$(( $(cat /srv/lab/drill 2>/dev/null | cut -d' ' -f1) + 1 ))
         echo "$n $(date -u +%FT%TZ)" > /srv/lab/drill
         echo "drill $n started at $(date -u +%T) UTC: wait for the page (Alertmanager, or tail -f /var/log/pager.jsonl)" ;;
  status) cat /srv/lab/drill 2>/dev/null || echo "no drill started yet" ;;
  *) echo "usage: drill start|status" >&2; exit 2 ;;
esac
SH
  chmod 755 /usr/local/bin/drill
  pgrep -f 'http.server 8080' >/dev/null || setsid python3 -m http.server 8080 -d /srv/lab >/dev/null 2>&1 < /dev/null &
fi

# start everything once
noc-render >/dev/null
pgrep -x rsyslogd >/dev/null || rsyslogd -f /etc/rsyslog.conf -i /var/run/rsyslogd.pid 2>/var/log/rsyslogd.err
# -n: no reverse DNS lookup per trap; -C -c: read this file only (not the default path a second time)
pgrep -x snmptrapd >/dev/null || snmptrapd -n -Lf /var/log/noc/snmptrapd.log -C -c /etc/snmp/snmptrapd.conf
pgrep -x nfcapd >/dev/null || nfcapd -D -w /var/lib/flows -p 4739 -t 10 -P /run/nfcapd.pid
pgrep -f /usr/local/bin/flow2loki >/dev/null || setsid /usr/local/bin/flow2loki >/var/log/noc/flow2loki.log 2>&1 < /dev/null &
pgrep -f /usr/local/bin/pager >/dev/null || setsid /usr/local/bin/pager >/var/log/noc/pager.log 2>&1 < /dev/null &
pgrep -x loki >/dev/null || nohup loki -config.file=/etc/loki/loki.yaml >/var/log/loki.log 2>&1 &
# Alloy: its UI and /metrics on 127.0.0.1:12345, the files' read positions under /var/lib/alloy, no usage reports
pgrep -x alloy >/dev/null || nohup alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy \
  --disable-reporting /etc/alloy/config.alloy >/var/log/alloy.log 2>&1 &
pgrep -x prometheus >/dev/null || nohup prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --web.listen-address=127.0.0.1:9090 --web.enable-lifecycle \
  >/var/log/prometheus.log 2>&1 &
pgrep -x alertmanager >/dev/null || nohup alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --web.listen-address=127.0.0.1:9093 --cluster.listen-address= \
  >/var/log/alertmanager.log 2>&1 &
pgrep -x grafana >/dev/null || nohup grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini \
  >/var/log/grafana/stdout.log 2>&1 &
for i in $(seq 60); do wget -qO- http://127.0.0.1:3100/ready 2>/dev/null | grep -q ready && break; sleep 1; done
true

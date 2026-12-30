# siem: the security information and event management (SIEM) server on the security team's LAN, in UTC, as
# the soc-triage series left it:
#   rsyslog       the collector: TCP 514, one directory per sending host under /var/log/remote
#   Alloy         ships the collector's three files to Loki, one pipeline per source (firewall, suricata, auth)
#   Loki          the log store; its ruler runs the team's alerting rules every 10 s
#   Alertmanager  the alert queue: critical alerts go to the receiver soc-oncall, the rest to soc-queue
#   Grafana       the web view of the logs and the queue
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 192.168.40.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.40.1
mkdir -p /var/log/remote /etc/rsyslog.d /etc/loki/rules/fake /var/lib/loki /etc/alertmanager \
  /var/lib/alertmanager /etc/alloy /var/lib/alloy /etc/grafana/provisioning/datasources \
  /var/lib/grafana /var/log/grafana /root/cases

# The collector (taught in security-detection-central-logging). Lines whose program is firewall or
# suricata are JSON: they are written as they came, one object a line. Messages from the auth and authpriv
# facilities go to auth.log in the traditional syslog format. Everything else goes to messages.log.
cat > /etc/rsyslog.d/collector.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imtcp")
template(name="JsonFile" type="string" string="/var/log/remote/%HOSTNAME%/%PROGRAMNAME%.json")
template(name="AuthFile" type="string" string="/var/log/remote/%HOSTNAME%/auth.log")
template(name="OtherFile" type="string" string="/var/log/remote/%HOSTNAME%/messages.log")
template(name="JsonLine" type="string" string="%msg:2:$:drop-last-lf%\n")
ruleset(name="remote") {
  if $programname == "firewall" or $programname == "suricata" then {
    action(type="omfile" dynaFile="JsonFile" template="JsonLine")
    stop
  }
  if $syslogfacility-text == "auth" or $syslogfacility-text == "authpriv" then {
    action(type="omfile" dynaFile="AuthFile" template="RSYSLOG_TraditionalFileFormat")
    stop
  }
  action(type="omfile" dynaFile="OtherFile" template="RSYSLOG_TraditionalFileFormat")
}
input(type="imtcp" port="514" ruleset="remote")
CONF
pkill -x rsyslogd 2>/dev/null; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid
rsyslogd

# Loki's configuration
cat > /etc/loki/loki.yaml <<'YML'
# Loki on siem: one process that stores log lines (the ingester), answers LogQL queries (the querier) and
# evaluates alerting rules (the ruler). Everything stays on siem's own disk; nothing is sent anywhere.
auth_enabled: false            # one tenant, called "fake" when authentication is off

server:
  http_listen_address: 127.0.0.1
  http_listen_port: 3100
  grpc_listen_address: 127.0.0.1
  grpc_listen_port: 9096
  log_level: warn

common:
  instance_addr: 127.0.0.1
  path_prefix: /var/lib/loki
  storage:
    filesystem:
      chunks_directory: /var/lib/loki/chunks
      rules_directory: /var/lib/loki/rules
  replication_factor: 1
  ring:
    kvstore:
      store: inmemory

schema_config:
  configs:
    - from: 2024-01-01
      store: tsdb
      object_store: filesystem
      schema: v13
      index:
        prefix: index_
        period: 24h

limits_config:
  reject_old_samples: true
  reject_old_samples_max_age: 168h   # lines older than a week are refused
  allow_structured_metadata: false
  split_queries_by_interval: 24h     # one small lab: no need to cut a query into 30-minute pieces

frontend:
  max_outstanding_per_tenant: 2048   # the default (100) refuses a query over a few days

# The ruler reads rule files from /etc/loki/rules/fake/ (fake is the tenant), runs each group every
# 10 s, and sends firing alerts to Alertmanager on siem. Alertmanager has only its v2 API (v1 was removed in
# 0.27); Loki uses v2 by default since 3.2, and enable_alertmanager_v2 says so here in writing.
ruler:
  storage:
    type: local
    local:
      directory: /etc/loki/rules
  rule_path: /var/lib/loki/rules-temp
  alertmanager_url: http://127.0.0.1:9093
  enable_alertmanager_v2: true
  enable_api: true
  evaluation_interval: 10s
  poll_interval: 10s

analytics:
  reporting_enabled: false     # no usage reports to Grafana Labs

# One process holds everything: the ingester answers for every time range, from memory and from the disk
ingester:
  query_store_max_look_back_period: -1
YML
# The team's alerting rules (written once, so your edits stay)
[ -f /etc/loki/rules/fake/soc.yml ] || cat > /etc/loki/rules/fake/soc.yml <<'YML'
groups:
  - name: soc
    interval: 10s
    rules:
      - alert: FirewallPortScan
        expr: count by (src_ip) (sum by (src_ip, dest_port) (count_over_time({job="firewall", src_ip!=""} |= "DROP-IN" | json dest_port [5m]))) > 10
        labels:
          severity: warning
        annotations:
          summary: "{{ $labels.src_ip }} hit more than 10 closed ports in 5 minutes"
      - alert: SSHBruteForce
        expr: sum by (src_ip) (count_over_time({job="auth", src_ip!=""} |= "Failed password" [5m])) > 5
        labels:
          severity: warning
        annotations:
          summary: "{{ $value }} failed SSH logins on srv1 from {{ $labels.src_ip }} in 5 minutes"
      - alert: IDSAlertAndSSHFailures
        expr: |
          sum by (src_ip) (count_over_time({job="suricata", src_ip!=""} [5m]))
            and on (src_ip)
          sum by (src_ip) (count_over_time({job="auth", src_ip!=""} |= "Failed password" [5m]))
        labels:
          severity: critical
        annotations:
          summary: "the IDS alerted on {{ $labels.src_ip }}, and srv1 logged failed logins from it"
YML
pgrep -x loki >/dev/null || nohup loki -config.file=/etc/loki/loki.yaml >/var/log/loki.log 2>&1 &

# Alertmanager: --cluster.listen-address= turns off clustering, which would look for peers on the network
cat > /etc/alertmanager/alertmanager.yml <<'YML'
# Alertmanager on siem: the SOC's alert queue. Critical alerts go to soc-oncall, everything else to soc-queue;
# neither sends anything on: analysts read the queue in Alertmanager's page and in Grafana.
route:
  receiver: soc-queue
  group_by: [alertname, src_ip]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
  routes:
    - matchers: ['severity="critical"']
      receiver: soc-oncall
receivers:
  - name: soc-queue
  - name: soc-oncall
YML
pgrep -x alertmanager >/dev/null || nohup alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --web.listen-address=127.0.0.1:9093 --cluster.listen-address= \
  >/var/log/alertmanager.log 2>&1 &

# Grafana, with Loki and Alertmanager as data sources
cat > /etc/grafana/grafana.ini <<'INI'
; Grafana on siem. The admin password is a lab-only test credential. Nothing is sent to Grafana Labs.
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
cat > /etc/grafana/provisioning/datasources/soc.yaml <<'YML'
# Grafana's data sources on siem: Loki for the logs, Alertmanager for the alert queue.
apiVersion: 1
datasources:
  - name: Loki
    uid: loki
    type: loki
    access: proxy
    url: http://127.0.0.1:3100
    isDefault: true
  - name: Alertmanager
    uid: alertmanager
    type: alertmanager
    access: proxy
    url: http://127.0.0.1:9093
    jsonData:
      implementation: prometheus
YML
pgrep -x grafana >/dev/null || nohup grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini \
  >/var/log/grafana/stdout.log 2>&1 &

# lnav log formats for the two JSON sources, so lnav merges them with srv1's syslog by time
# (lnav knows syslog already; ulogd's and Suricata's JSON need a format that names the timestamp field)
mkdir -p /root/.lnav/formats/installed
cat > /root/.lnav/formats/installed/pyite_soc.json <<'JSON'
{
  "$schema": "https://lnav.org/schemas/format-v1.schema.json",
  "pyite_ulogd": {
    "title": "ulogd JSON from fw1",
    "description": "One packet the firewall logged, as ulogd's JSON output writes it.",
    "json": true,
    "file-pattern": "firewall\\.json$",
    "timestamp-field": "timestamp",
    "line-format": [
      {"field": "__timestamp__"}, " fw1 ",
      {"field": "oob.prefix"}, " ",
      {"field": "src_ip"}, ":", {"field": "src_port"}, " -> ",
      {"field": "dest_ip"}, ":", {"field": "dest_port"}
    ],
    "value": {
      "oob.prefix": {"kind": "string"},
      "src_ip": {"kind": "string", "identifier": true},
      "src_port": {"kind": "integer"},
      "dest_ip": {"kind": "string", "identifier": true},
      "dest_port": {"kind": "integer"}
    }
  },
  "pyite_eve": {
    "title": "Suricata eve.json alerts from ids",
    "description": "One Suricata alert, as eve.json writes it.",
    "json": true,
    "file-pattern": "suricata\\.json$",
    "timestamp-field": "timestamp",
    "line-format": [
      {"field": "__timestamp__"}, " ids alert ",
      {"field": "src_ip"}, ":", {"field": "src_port"}, " -> ",
      {"field": "dest_ip"}, ":", {"field": "dest_port"}, " ",
      {"field": "alert/signature"}
    ],
    "value": {
      "src_ip": {"kind": "string", "identifier": true},
      "src_port": {"kind": "integer"},
      "dest_ip": {"kind": "string", "identifier": true},
      "dest_port": {"kind": "integer"},
      "alert/signature": {"kind": "string"}
    }
  }
}
JSON

# lq QUERY [logcli options]: ask the local Loki, with logcli, and print time, labels and line
cat > /usr/local/bin/lq <<'SH'
#!/bin/sh
q=$1; shift
exec logcli --addr=http://127.0.0.1:3100 --quiet query "$q" "$@"
SH
chmod +x /usr/local/bin/lq
# alloy-try SOURCE: run the lines on standard input through SOURCE's pipeline in /etc/alloy/config.alloy, in
# a second, short-lived Alloy that ends in loki.echo instead of Loki, and print what the pipeline would push.
cat > /usr/local/bin/alloy-try <<'PY'
#!/usr/bin/python3
# alloy-try SOURCE < lines: run the lines through SOURCE's pipeline in /etc/alloy/config.alloy (its
# loki.source.file targets and its loki.process stages), in a second Alloy of its own, and print what
# that pipeline would push: the time, the labels and the line. Nothing is sent to Loki: the copy ends in
# loki.echo, which only prints each entry in Alloy's log.
import os, re, shutil, subprocess, sys, tempfile, time
if len(sys.argv) != 2:
    sys.exit("usage: alloy-try SOURCE < lines   (SOURCE: the name of a loki.source.file, such as suricata)")
src = sys.argv[1]
conf = open("/etc/alloy/config.alloy").read()
def block(kind, name):
    m = re.search(r'^%s "%s" \{\n.*?^\}\n' % (re.escape(kind), re.escape(name)), conf, re.S | re.M)
    return m.group(0) if m else None
source, process = block("loki.source.file", src), block("loki.process", src)
if not source:
    sys.exit('no loki.source.file "%s" in /etc/alloy/config.alloy' % src)
lines = sys.stdin.read().splitlines()
if not lines:
    sys.exit("no lines on standard input")
t = tempfile.mkdtemp()
try:
    with open(t + "/in.log", "w") as f:
        f.write("\n".join(lines) + "\n")
    real = re.search(r'__path__\s*=\s*"([^"]*)"', source).group(1)
    source = source.replace('"%s"' % real, '"%s/in.log"' % t)
    nxt = "loki.process.%s.receiver" % src if process else "loki.echo.out.receiver"
    source = re.sub(r'forward_to\s*=\s*\[[^\]]*\]', "forward_to = [%s]" % nxt, source)
    if process:
        process = re.sub(r'forward_to\s*=\s*\[[^\]]*\]', "forward_to = [loki.echo.out.receiver]", process)
    open(t + "/try.alloy", "w").write(source + (process or "") + 'loki.echo "out" { }\n')
    log = open(t + "/alloy.log", "w")
    p = subprocess.Popen(["alloy", "run", "--server.http.listen-addr=127.0.0.1:12399",
                          "--storage.path=" + t + "/data", "--disable-reporting", t + "/try.alloy"],
                         stdout=log, stderr=subprocess.STDOUT)
    got = []
    for _ in range(75):
        time.sleep(0.2)
        got = [l for l in open(t + "/alloy.log") if "component_id=loki.echo.out" in l]
        if len(got) >= len(lines) or p.poll() is not None:
            break
    p.terminate(); p.wait()
    if not got:
        sys.stdout.write(open(t + "/alloy.log").read()[-2000:])
        sys.exit("the pipeline pushed nothing (Alloy's own log is above)")
    for l in got:
        f = dict(re.findall(r'(\w+)=("(?:[^"\\]|\\.)*"|\S+)', l))
        val = lambda k: f.get(k, "").strip('"').replace('\\"', '"')
        print("time:   " + val("entry_timestamp"))
        print("labels: " + val("labels").replace(t + "/in.log", real))
        print("line:   " + val("entry"))
finally:
    shutil.rmtree(t, ignore_errors=True)
PY
chmod +x /usr/local/bin/alloy-try
# Grafana Alloy: one loki.source.file per source, each through its own loki.process pipeline
cat > /etc/alloy/config.alloy <<'ALLOY'
// Alloy on siem: one loki.source.file per source, each through a loki.process pipeline. Each pipeline
// finds the line's own time and its source address; stage.timestamp stores the line at that time, and
// stage.labels makes the address the label src_ip.
loki.source.file "firewall" {
  targets    = [{__path__ = "/var/log/remote/fw1/firewall.json", job = "firewall", host = "fw1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.process.firewall.receiver]
}

loki.process "firewall" {
  // ulogd's JSON: take two fields out of the object
  stage.json {
    expressions = {time = "timestamp", src_ip = "src_ip"}
  }
  // the time with its offset from UTC, as Go's reference time 2006-01-02 15:04:05 -0700
  stage.timestamp {
    source = "time"
    format = "2006-01-02T15:04:05.999999-0700"
  }
  stage.labels {
    values = {src_ip = ""}
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "suricata" {
  targets    = [{__path__ = "/var/log/remote/ids/suricata.json", job = "suricata", host = "ids"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.process.suricata.receiver]
}

loki.process "suricata" {
  stage.regex {
    expression = `"timestamp":"(?P<time>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+)`
  }
  stage.json {
    expressions = {src_ip = "src_ip"}
  }
  stage.timestamp {
    source = "time"
    format = "2006-01-02T15:04:05.999999"
  }
  stage.labels {
    values = {src_ip = ""}
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "auth" {
  targets    = [{__path__ = "/var/log/remote/srv1/auth.log", job = "auth", host = "srv1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.process.auth.receiver]
}

loki.process "auth" {
  // syslog's stamp, such as "Dec 17 23:24:17": no year and no zone
  stage.regex {
    expression = `^(?P<time>[A-Z][a-z]{2} [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2}) `
  }
  stage.regex {
    expression = ` from (?P<src_ip>[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+) port `
  }
  // the zone the stamp leaves out: srv1's clock keeps Chicago time
  stage.timestamp {
    source   = "time"
    format   = "Jan _2 15:04:05"
    location = "America/Chicago"
  }
  stage.labels {
    values = {src_ip = ""}
  }
  forward_to = [loki.write.siem.receiver]
}

loki.write "siem" {
  endpoint {
    url = "http://127.0.0.1:3100/loki/api/v1/push"
  }
}
ALLOY
for i in $(seq 60); do wget -qO- http://127.0.0.1:3100/ready 2>/dev/null | grep -q ready && break; sleep 1; done
pgrep -x alloy >/dev/null || nohup alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy \
  --disable-reporting /etc/alloy/config.alloy >/var/log/alloy.log 2>&1 &
true

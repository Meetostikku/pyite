# siem: the security information and event management (SIEM) server on the security team's LAN, in UTC, as
# the soc-triage series left it:
#   rsyslog       the collector: TCP 514, one directory per sending host under /var/log/remote
#   Promtail      ships the collector's three files to Loki, one job per source (firewall, suricata, auth)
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
  /var/lib/alertmanager /etc/promtail /var/lib/promtail /etc/grafana/provisioning/datasources \
  /var/lib/grafana /var/log/grafana /root/cases

# The collector (taught in security-detection-central-logging). Lines whose program is firewall or
# suricata are JSON: they are written as they came, one object a line. Messages from the auth and authpriv
# facilities go to auth.log in the traditional syslog format. Everything else goes to messages.log.
cat > /etc/rsyslog.d/collector.conf <<'CONF'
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
# 10 s, and sends firing alerts to Alertmanager on siem. Loki 2.9 speaks Alertmanager's old v1 API unless
# told otherwise, and Alertmanager 0.27 has only v2, hence enable_alertmanager_v2.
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
# promtail-try JOB: run the lines on standard input through JOB's pipeline in /etc/promtail/promtail.yaml,
# without sending anything to Loki, and print what each stage changed (promtail --dry-run --inspect). Promtail's
# --stdin mode uses only the first job of a configuration, so this copies the one job into a file of its own.
cat > /usr/local/bin/promtail-try <<'SH'
#!/bin/sh
[ -n "$1" ] || { echo "usage: promtail-try JOB < lines" >&2; exit 2; }
t=$(mktemp)
python3 - "$1" "$t" <<'PY' || { rm -f "$t"; exit 1; }
import sys, yaml
c = yaml.safe_load(open("/etc/promtail/promtail.yaml"))
c["scrape_configs"] = [j for j in c["scrape_configs"] if j["job_name"] == sys.argv[1]]
if not c["scrape_configs"]:
    sys.exit(f"no job {sys.argv[1]} in /etc/promtail/promtail.yaml")
c["positions"] = {"filename": sys.argv[2] + ".pos"}
yaml.safe_dump(c, open(sys.argv[2], "w"))
PY
promtail -config.file="$t" --stdin --dry-run --inspect 2>&1 | sed -n '/^\[inspect/,$p'
rm -f "$t" "$t.pos"
SH
chmod +x /usr/local/bin/promtail-try
# Promtail: one job per source. Each pipeline finds the line's own time and its source address; the
# timestamp stage stores the line at that time, and the labels stage makes the address the label src_ip.
cat > /etc/promtail/promtail.yaml <<'YML'
server:
  disable: true
positions:
  filename: /var/lib/promtail/positions.yaml
clients:
  - url: http://127.0.0.1:3100/loki/api/v1/push
scrape_configs:
  - job_name: firewall
    static_configs:
      - targets: [localhost]
        labels: {job: firewall, host: fw1, __path__: /var/log/remote/fw1/firewall.json}
    pipeline_stages:
      - json:
          expressions: {time: timestamp, src_ip: src_ip}
      - timestamp:
          source: time
          format: "2006-01-02T15:04:05.999999-0700"
      - labels:
          src_ip:
  - job_name: suricata
    static_configs:
      - targets: [localhost]
        labels: {job: suricata, host: ids, __path__: /var/log/remote/ids/suricata.json}
    pipeline_stages:
      - regex:
          expression: '"timestamp":"(?P<time>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+)'
      - json:
          expressions: {src_ip: src_ip}
      - timestamp:
          source: time
          format: "2006-01-02T15:04:05.999999"
      - labels:
          src_ip:
  - job_name: auth
    static_configs:
      - targets: [localhost]
        labels: {job: auth, host: srv1, __path__: /var/log/remote/srv1/auth.log}
    pipeline_stages:
      - regex:
          expression: '^(?P<time>[A-Z][a-z]{2} [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2}) '
      - regex:
          expression: ' from (?P<src_ip>[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+) port '
      - timestamp:
          source: time
          format: "Jan _2 15:04:05"
          location: America/Chicago
      - labels:
          src_ip:
YML
for i in $(seq 60); do wget -qO- http://127.0.0.1:3100/ready 2>/dev/null | grep -q ready && break; sleep 1; done
pgrep -x promtail >/dev/null || nohup promtail -config.file=/etc/promtail/promtail.yaml >/var/log/promtail.log 2>&1 &
true

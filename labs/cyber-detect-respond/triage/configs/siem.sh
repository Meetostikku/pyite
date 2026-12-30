# siem: the security information and event management (SIEM) server on the SOC LAN, in UTC. Running at
# start: rsyslog as the collector (TCP 514, one directory per sending host), Loki (the log store, with its
# ruler), Alertmanager (the alert queue) and Grafana (the web view). Grafana Alloy, which ships files to
# Loki, is installed but has no configuration yet.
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
YML
# The team's rule file, with one rule in it (written once, so your edits stay)
[ -f /etc/loki/rules/fake/soc.yml ] || cat > /etc/loki/rules/fake/soc.yml <<'YML'
# The SOC's alerting rules for Loki's ruler. Loki reads this file again within 10 s of a change.
# One rule is already here: the team's scan rule. Each rule is a LogQL metric query; whenever its result
# has a series (one per src_ip), that series is an alert.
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
YML
pgrep -x loki >/dev/null || nohup loki -config.file=/etc/loki/loki.yaml >/var/log/loki.log 2>&1 &

# Alertmanager: --cluster.listen-address= turns off clustering, which would look for peers on the network
[ -f /etc/alertmanager/alertmanager.yml ] || cat > /etc/alertmanager/alertmanager.yml <<'YML'
# Alertmanager on siem: the SOC's alert queue. Every alert goes to the receiver "soc-queue", which sends
# nothing on: analysts read the queue in Alertmanager's page and in Grafana.
route:
  receiver: soc-queue
  group_by: [alertname, src_ip]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
receivers:
  - name: soc-queue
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
for i in $(seq 60); do wget -qO- http://127.0.0.1:3100/ready 2>/dev/null | grep -q ready && break; sleep 1; done
true

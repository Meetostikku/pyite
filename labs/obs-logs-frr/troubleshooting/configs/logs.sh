# logs: the collector and log store, in UTC. Running at start: rsyslog as the receiver (UDP 514, TCP 514 and,
# with a lab certificate, TLS 6514), Grafana Alloy (receives RFC 5424 from rsyslog and labels each line), Loki (the
# log store, with its ruler), Prometheus (metrics, and a receiver for the ruler's), Alertmanager and Grafana.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.20.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace 192.168.0.0/16 via 192.168.20.1
mkdir -p /var/log/remote /etc/loki/rules/fake /var/lib/loki /etc/alloy /var/lib/alloy /etc/prometheus \
  /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager /etc/grafana/provisioning/datasources \
  /var/lib/grafana /var/log/grafana /etc/pki/lab /srv/lab

# A lab certificate authority, made here once, and a certificate for logs signed by it. Lab-only keys, never
# used outside this lab. relay fetches the authority's certificate (not its key) from http://logs:8080/ca.pem.
if [ ! -f /etc/pki/lab/ca.pem ]; then
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 3650 -subj "/CN=PYITE lab CA" \
    -keyout /etc/pki/lab/ca.key -out /etc/pki/lab/ca.pem 2>/dev/null
  openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=logs" -addext "subjectAltName=DNS:logs" \
    -keyout /etc/pki/lab/logs.key -out /etc/pki/lab/logs.csr 2>/dev/null
  printf 'subjectAltName=DNS:logs\nextendedKeyUsage=serverAuth\n' > /etc/pki/lab/ext.txt
  openssl x509 -req -in /etc/pki/lab/logs.csr -CA /etc/pki/lab/ca.pem -CAkey /etc/pki/lab/ca.key -CAcreateserial \
    -days 3650 -extfile /etc/pki/lab/ext.txt -out /etc/pki/lab/logs.pem 2>/dev/null
  chmod 600 /etc/pki/lab/*.key
fi
cp /etc/pki/lab/ca.pem /srv/lab/ca.pem
pgrep -f 'http.server 8080' >/dev/null || nohup python3 -m http.server 8080 -d /srv/lab >/dev/null 2>&1 &

# The receiver. Every line from relay is kept as it came in /var/log/remote/<host>.log (the archive) and sent
# on to Alloy as RFC 5424 over TCP, with octet counting. Rate limiting is off: losses are the lesson.
tls=""
[ -f /usr/lib/rsyslog/lmnsd_gtls.so ] && tls=yes
{
  # rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
  # refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
  echo 'global(libcapng.enable="off")'
  echo 'module(load="imudp")'
  if [ -n "$tls" ]; then
    echo 'global(DefaultNetstreamDriverCAFile="/etc/pki/lab/ca.pem" DefaultNetstreamDriverCertFile="/etc/pki/lab/logs.pem"'
    echo '       DefaultNetstreamDriverKeyFile="/etc/pki/lab/logs.key")'
  fi
  cat <<'CONF'
module(load="imtcp" maxSessions="50")
template(name="archive" type="string" string="/var/log/remote/%hostname%.log")
# RFC 5424 as it came, minus the line feed the relay's framing carries at the end of each message: one line per
# message in the archive, and none at all in what Alloy gets (octet counting needs no end marker)
template(name="line-5424" type="string"
  string="<%PRI%>1 %TIMESTAMP:::date-rfc3339% %HOSTNAME% %APP-NAME% %PROCID% %MSGID% %STRUCTURED-DATA% %msg:::drop-last-lf%\n")
template(name="to-alloy" type="string"
  string="<%PRI%>1 %TIMESTAMP:::date-rfc3339% %HOSTNAME% %APP-NAME% %PROCID% %MSGID% %STRUCTURED-DATA% %msg:::drop-last-lf%")
ruleset(name="from-relay") {
  action(type="omfile" dynaFile="archive" template="line-5424")
  action(type="omfwd" target="127.0.0.1" port="1514" protocol="tcp" TCP_Framing="octet-counted"
         template="to-alloy" queue.type="LinkedList" queue.size="20000")
}
input(type="imudp" port="514" ruleset="from-relay" rateLimit.interval="0")
input(type="imtcp" port="514" ruleset="from-relay")
CONF
  if [ -n "$tls" ]; then
    echo '# TLS on 6514 (RFC 5425): anyone may connect (anon); the relay checks this server against the lab CA'
    echo 'input(type="imtcp" port="6514" ruleset="from-relay" streamDriver.name="gtls" streamDriver.mode="1" streamDriver.authMode="anon")'
  fi
} > /etc/rsyslog.conf   # rsyslog's own path: the VM's AppArmor profile for rsyslogd reads no other config file
pkill -x rsyslogd 2>/dev/null; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid
rsyslogd -f /etc/rsyslog.conf -i /var/run/rsyslogd.pid 2>/var/log/rsyslogd.err
# rsyslog-ctl stop|start|restart: the lab's service command for the receiver
cat > /usr/local/bin/rsyslog-ctl <<'SH'
#!/bin/sh
stop() { [ -f /var/run/rsyslogd.pid ] && kill "$(cat /var/run/rsyslogd.pid)" 2>/dev/null; while pgrep -x rsyslogd >/dev/null; do sleep 0.2; done; rm -f /var/run/rsyslogd.pid; }
start() { pgrep -x rsyslogd >/dev/null || rsyslogd -f /etc/rsyslog.conf -i /var/run/rsyslogd.pid; }
case "$1" in stop) stop ;; start) start ;; restart) stop; start ;; *) echo "usage: rsyslog-ctl stop|start|restart" >&2; exit 2 ;; esac
SH
chmod +x /usr/local/bin/rsyslog-ctl

# Loki's configuration
cat > /etc/loki/loki.yaml <<'YML'
# Loki on logs: one process that stores log lines (the ingester), answers LogQL queries (the querier),
# applies retention (the compactor) and evaluates rules (the ruler). Nothing is sent outside the lab.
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
  split_queries_by_interval: 24h

frontend:
  max_outstanding_per_tenant: 2048

# The ruler reads rule files from /etc/loki/rules/fake/ (fake is the tenant), runs each group every 10 s,
# sends alerts to Alertmanager, and writes recording rules' results to Prometheus (remote write).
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
  wal:
    dir: /var/lib/loki/ruler-wal
  remote_write:
    enabled: true
    client:
      url: http://127.0.0.1:9090/api/v1/write

analytics:
  reporting_enabled: false     # no usage reports to Grafana Labs
YML
pgrep -x loki >/dev/null || nohup loki -config.file=/etc/loki/loki.yaml >/var/log/loki.log 2>&1 &

# Grafana Alloy: listens for RFC 5424 from rsyslog on 127.0.0.1:1514 and turns four header fields into labels.
# Its own web page (a graph of its components, each one's health) and its /metrics are on 127.0.0.1:12345.
cat > /etc/alloy/config.alloy <<'ALLOY'
// Grafana Alloy on logs: receives syslog from rsyslog and pushes it to Loki. Each line's labels are its host,
// app (APP-NAME), severity and facility; the rest of the line stays text. Nothing is sent outside the lab.
// Alloy runs components wired into a pipeline: each one's forward_to names the receiver of the next.
logging {
  level = "warn"
}

// 1. Listen for RFC 5424 from rsyslog, over TCP with octet counting, on 127.0.0.1:1514
loki.source.syslog "from_rsyslog" {
  listener {
    address                = "127.0.0.1:1514"
    protocol               = "tcp"
    syslog_format          = "rfc5424"
    idle_timeout           = "300s"
    use_incoming_timestamp = true          // the time the sender wrote, not the time it arrived
    labels                 = { job = "syslog" }
  }
  relabel_rules = loki.relabel.syslog_header.rules
  forward_to    = [loki.write.local_loki.receiver]
}

// 2. Turn four RFC 5424 header fields into labels. The listener offers each field as a __syslog_message_*
//    label and drops every label that starts with __, unless a rule here copies it to a label of its own.
loki.relabel "syslog_header" {
  forward_to = []                          // only its rules are used, by the listener above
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
  rule {
    source_labels = ["__syslog_message_facility"]
    target_label  = "facility"
  }
}

// 3. Push every line to the Loki on this machine
loki.write "local_loki" {
  endpoint {
    url = "http://127.0.0.1:3100/loki/api/v1/push"
  }
}
ALLOY
# --disable-reporting: no usage reports to Grafana Labs. --storage.path: where Alloy's components keep their data.
pgrep -x alloy >/dev/null || nohup alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy \
  --disable-reporting /etc/alloy/config.alloy >/var/log/alloy.log 2>&1 &

# Prometheus: scrapes itself and Loki, accepts the ruler's results by remote write, alerts through Alertmanager
cat > /etc/prometheus/prometheus.yml <<'YML'
# Prometheus on logs. --web.enable-remote-write-receiver lets Loki's ruler write recording rules here.
global:
  scrape_interval: 15s
  evaluation_interval: 15s
alerting:
  alertmanagers:
    - static_configs: [{targets: ["127.0.0.1:9093"]}]
rule_files: ["/etc/prometheus/rules/*.yml"]
scrape_configs:
  - job_name: prometheus
    static_configs: [{targets: ["127.0.0.1:9090"]}]
  - job_name: loki
    static_configs: [{targets: ["127.0.0.1:3100"]}]
  - job_name: alloy
    static_configs: [{targets: ["127.0.0.1:12345"]}]
YML
mkdir -p /etc/prometheus/rules
pgrep -x prometheus >/dev/null || nohup prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --web.listen-address=127.0.0.1:9090 --web.enable-remote-write-receiver \
  --web.enable-lifecycle >/var/log/prometheus.log 2>&1 &

# Alertmanager: --cluster.listen-address= turns off clustering, which would look for peers on the network
[ -f /etc/alertmanager/alertmanager.yml ] || cat > /etc/alertmanager/alertmanager.yml <<'YML'
# Alertmanager on logs: the network team's alert queue. Every alert goes to the receiver "noc-queue", which
# sends nothing on: you read the queue in Alertmanager's page and in Grafana.
route:
  receiver: noc-queue
  group_by: [alertname, host]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
receivers:
  - name: noc-queue
YML
pgrep -x alertmanager >/dev/null || nohup alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --web.listen-address=127.0.0.1:9093 --cluster.listen-address= \
  >/var/log/alertmanager.log 2>&1 &

# Grafana, with Loki, Prometheus and Alertmanager as data sources
cat > /etc/grafana/grafana.ini <<'INI'
; Grafana on logs. The admin password is a lab-only test credential. Nothing is sent to Grafana Labs.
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
cat > /etc/grafana/provisioning/datasources/logs.yaml <<'YML'
# Grafana's data sources on logs.
apiVersion: 1
datasources:
  - {name: Loki, uid: loki, type: loki, access: proxy, url: "http://127.0.0.1:3100", isDefault: true}
  - {name: Prometheus, uid: prometheus, type: prometheus, access: proxy, url: "http://127.0.0.1:9090"}
  - name: Alertmanager
    uid: alertmanager
    type: alertmanager
    access: proxy
    url: http://127.0.0.1:9093
    jsonData: {implementation: prometheus}
YML
# Dashboards: Grafana loads every JSON file in /var/lib/grafana/dashboards, and looks again every 10 s
mkdir -p /etc/grafana/provisioning/dashboards /var/lib/grafana/dashboards
cat > /etc/grafana/provisioning/dashboards/logs.yaml <<'YML'
apiVersion: 1
providers:
  - {name: lab, folder: Lab, type: file, updateIntervalSeconds: 10, options: {path: /var/lib/grafana/dashboards}}
YML
pgrep -x grafana >/dev/null || nohup grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini \
  >/var/log/grafana/stdout.log 2>&1 &

# svc restart loki|alloy: stop one of the log store's programs and start it again with its configuration
cat > /usr/local/bin/svc <<'SH'
#!/bin/sh
[ "$1" = restart ] || { echo "usage: svc restart loki|alloy" >&2; exit 2; }
case "$2" in
  loki) cmd="loki -config.file=/etc/loki/loki.yaml" ;;
  alloy) cmd="alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy --disable-reporting /etc/alloy/config.alloy" ;;
  *) echo "usage: svc restart loki|alloy" >&2; exit 2 ;;
esac
pkill -x "$2"; while pgrep -x "$2" >/dev/null; do sleep 0.2; done
nohup $cmd >>/var/log/$2.log 2>&1 &
sleep 2; pgrep -x "$2" >/dev/null && echo "$2 restarted" || { echo "$2 did not start: tail /var/log/$2.log" >&2; exit 1; }
[ "$2" = loki ] && for i in $(seq 30); do wget -qO- http://127.0.0.1:3100/ready 2>/dev/null | grep -q ready && break; sleep 1; done
true
SH
chmod +x /usr/local/bin/svc

# seqcount [--settled] TAG [HOST]: how many of seqsend's numbered lines reached the archive, which are missing, which came twice
cat > /usr/local/bin/seqcount <<'SH'
#!/bin/sh
# --settled: first wait (up to 60 s) until no new line has arrived for 5 s, so a test still in flight isn't counted
if [ "$1" = --settled ]; then
  shift; f=/var/log/remote/${2:-r2}.log; last=-1; same=0
  for i in $(seq 60); do
    n=$(grep -c " ${1:?usage: seqcount [--settled] TAG [HOST]} [0-9]* of " "$f" 2>/dev/null); n=${n:-0}
    if [ "$n" = "$last" ]; then same=$((same + 1)); [ "$same" -ge 5 ] && break; else same=0; fi
    last=$n; sleep 1
  done
fi
tag=${1:?usage: seqcount [--settled] TAG [HOST]}; host=${2:-r2}; f=/var/log/remote/$host.log
grep -o " $tag [0-9]* of [0-9]*" "$f" 2>/dev/null | awk -v tag="$tag" '
  { n[$2]++; total=$4; lines++ }
  END { d=0; for (k in n) { u++; if (n[k] > 1) d += n[k] - 1 }
        printf "%s: %d lines, %d of %d numbers, %d missing, %d duplicates\n", tag, lines, u, total, total - u, d
        m=""; c=0; for (i = 1; i <= total && c < 10; i++) if (!(i in n)) { m = m " " i; c++ }
        if (c) print "first missing:" m }'
SH
chmod +x /usr/local/bin/seqcount

# lq QUERY [logcli options]: ask the local Loki with logcli; prints time, labels and line
cat > /usr/local/bin/lq <<'SH'
#!/bin/sh
q=$1; shift
exec logcli --addr=http://127.0.0.1:3100 --quiet query "$q" "$@"
SH
chmod +x /usr/local/bin/lq
for i in $(seq 60); do wget -qO- http://127.0.0.1:3100/ready 2>/dev/null | grep -q ready && break; sleep 1; done
# The site's additions: Alloy's kind label, retention, the BGP rules and the dashboard
sed -i 's/^  forward_to    = \[loki.write.local_loki.receiver\]$/  forward_to    = [loki.process.kind.receiver]/' /etc/alloy/config.alloy
cat >> /etc/alloy/config.alloy <<'ALLOY'

// 4. kind: a label with two fixed values, decided by what a BGP line says
loki.process "kind" {
  stage.match {
    selector = "{app=\"bgpd\"} |= \"bgp_update_receive\""
    stage.static_labels {
      values = { kind = "update" }
    }
  }
  stage.match {
    selector = "{app=\"bgpd\"} |~ \"%ADJCHANGE|%NOTIFICATION\""
    stage.static_labels {
      values = { kind = "session" }
    }
  }
  forward_to = [loki.write.local_loki.receiver]
}
ALLOY
sed -i 's/^  split_queries_by_interval: 24h$/  split_queries_by_interval: 24h\n  retention_period: 744h\n  retention_stream:\n    - selector: '"'"'{kind="update"}'"'"'\n      priority: 1\n      period: 24h/' /etc/loki/loki.yaml
grep -q '^compactor:' /etc/loki/loki.yaml || cat >> /etc/loki/loki.yaml <<'YML'

compactor:
  working_directory: /var/lib/loki/compactor
  compaction_interval: 10m
  retention_enabled: true
  delete_request_store: filesystem
  retention_delete_delay: 2h
YML
cat > /etc/loki/rules/fake/bgp.yaml <<'Y'
groups:
  - name: bgp-sessions
    interval: 30s
    rules:
      - record: bgp:session_changes:count5m
        expr: |
          sum by (host, state) (count_over_time({kind="session"} |= "ADJCHANGE" | regexp "in vrf \\S+ (?P<state>Up|Down)" [5m]))
      - alert: BGPSessionFlapping
        expr: |
          sum by (host, peer) (count_over_time({kind="sessions"} |= "ADJCHANGE" |= " Down" | regexp "neighbor (?P<peer>[0-9.]+)" [10m])) >= 3
        labels: {severity: warning}
        annotations:
          summary: "BGP session to {{ $labels.peer }} on {{ $labels.host }} went down {{ $value }} times in 10 minutes"
Y
svc restart alloy >/dev/null
svc restart loki >/dev/null
true

# siem: the security team's workstation and log store, as the soc-triage series left it.
#   rsyslog  collects every sender's lines on TCP 514 into /var/log/remote/<host>/
#   Alloy ships those files to Loki (labels job and host); Loki keeps them and runs the alert rules
#   Alertmanager holds the alert queue; Grafana shows the logs (Explore) in the browser
# It also holds the team's incident playbook (/root/playbooks), its cases (/root/cases), an evidence store
# (/srv/evidence) and an SSH key for the analyst account on srv1 (a lab test key, made for this lab only).
ip link set eth1 mtu 1500
ip addr add 192.168.40.10/24 dev eth1 2>/dev/null
ip route replace default via 192.168.40.1
sysctl -qw net.ipv6.conf.all.disable_ipv6=1

mkdir -p /root/.ssh /root/cases /root/playbooks /srv/evidence && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACBJaLoO/ZLbpC5hKaptmbBkucHxgTw1y1wAA6C/lcw4SwAAAKB81QsMfNUL
DAAAAAtzc2gtZWQyNTUxOQAAACBJaLoO/ZLbpC5hKaptmbBkucHxgTw1y1wAA6C/lcw4Sw
AAAEB2kxff4uATBW5hXH/Dte5DjszzaLHNORXb3KSYx7IlUUloug79ktukLmEpqm2ZsGS5
wfGBPDXLXAADoL+VzDhLAAAAG2FuYWx5c3RAc2llbSAobGFiIHRlc3Qga2V5KQEC
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
cat > /root/.ssh/config <<'CONF'
# ssh srv1 logs in as the security team's analyst account
Host srv1 192.168.20.10
  User analyst
  StrictHostKeyChecking accept-new
  ConnectTimeout 5
CONF

# rsyslog: the collector
mkdir -p /var/log/remote /etc/rsyslog.d
cat > /etc/rsyslog.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imtcp")
input(type="imtcp" port="514" ruleset="remote")
# srv1's lines keep srv1's own time stamp, with the date and year added (RFC 3339)
template(name="Line" type="string" string="%timereported:::date-rfc3339% %hostname% %syslogtag%%msg%\n")
# fw1 and ids send JSON: keep the JSON alone, one object per line
template(name="Json" type="string" string="%msg:2:$:drop-last-lf%\n")
template(name="AuthFile" type="string" string="/var/log/remote/%hostname%/auth.log")
template(name="SyslogFile" type="string" string="/var/log/remote/%hostname%/syslog.log")
ruleset(name="remote") {
  if $hostname == "fw1" then { action(type="omfile" file="/var/log/remote/fw1/firewall.log" template="Json") stop }
  if $hostname == "ids" then { action(type="omfile" file="/var/log/remote/ids/eve.log" template="Json") stop }
  if $syslogfacility-text == "auth" or $syslogfacility-text == "authpriv" then {
    action(type="omfile" dynaFile="AuthFile" template="Line") stop }
  action(type="omfile" dynaFile="SyslogFile" template="Line")
}
CONF
pgrep -x rsyslogd >/dev/null || { rm -f /var/run/rsyslogd.pid; rsyslogd; }

# Loki: a log store with its ruler; analytics reporting off, nothing leaves the lab
mkdir -p /etc/loki/rules/fake /var/lib/loki
cat > /etc/loki/loki.yaml <<'YML'
auth_enabled: false
server: {http_listen_port: 3100, grpc_listen_port: 9096, log_level: warn}
common:
  instance_addr: 127.0.0.1
  path_prefix: /var/lib/loki
  storage: {filesystem: {chunks_directory: /var/lib/loki/chunks, rules_directory: /var/lib/loki/rules}}
  replication_factor: 1
  ring: {kvstore: {store: inmemory}}
schema_config:
  configs:
    - {from: 2024-01-01, store: tsdb, object_store: filesystem, schema: v13, index: {prefix: index_, period: 24h}}
ruler:
  storage: {type: local, local: {directory: /etc/loki/rules}}
  rule_path: /var/lib/loki/rules-temp
  alertmanager_url: http://127.0.0.1:9093
  enable_alertmanager_v2: true
  enable_api: true
  evaluation_interval: 15s
  poll_interval: 10s
analytics: {reporting_enabled: false}
YML
# the alert rules the triage series wrote (tenant "fake": Loki's name for the only tenant when auth is off)
cat > /etc/loki/rules/fake/soc.yaml <<'YML'
groups:
  - name: soc
    interval: 15s
    rules:
      - alert: SSHBruteForce
        expr: 'sum by (host, src_ip) (count_over_time({job="auth"} |= "Failed password" | regexp "from (?P<src_ip>[0-9.]+) port" [5m])) >= 3'
        labels: {severity: high}
        annotations: {summary: "{{ $labels.src_ip }}: failed SSH passwords on {{ $labels.host }}"}
      - alert: IDSAlert
        expr: 'sum by (src_ip, dest_ip, signature) (count_over_time({job="suricata"} | json event_type="event_type", src_ip="src_ip", dest_ip="dest_ip", signature="alert.signature" | event_type="alert" [5m])) > 0'
        labels: {severity: medium}
        annotations: {summary: "{{ $labels.signature }}: {{ $labels.src_ip }} to {{ $labels.dest_ip }}"}
YML
pgrep -x loki >/dev/null || setsid nohup loki -config.file=/etc/loki/loki.yaml >/var/log/loki.log 2>&1 &

# Grafana Alloy: one loki.source.file for the four files, each with its job and host labels. The file_match
# block looks for each file again every 10 s, so a file the collector hasn't written yet is picked up later.
mkdir -p /etc/alloy /var/lib/alloy
cat > /etc/alloy/config.alloy <<'ALLOY'
loki.source.file "remote" {
  targets = [
    {__path__ = "/var/log/remote/srv1/auth.log",   job = "auth",     host = "srv1"},
    {__path__ = "/var/log/remote/srv1/syslog.log", job = "syslog",   host = "srv1"},
    {__path__ = "/var/log/remote/fw1/firewall.log", job = "firewall", host = "fw1"},
    {__path__ = "/var/log/remote/ids/eve.log",      job = "suricata", host = "ids"},
  ]
  file_match {
    enabled = true
  }
  forward_to = [loki.write.siem.receiver]
}

loki.write "siem" {
  endpoint {
    url = "http://127.0.0.1:3100/loki/api/v1/push"
  }
}
ALLOY
pgrep -x alloy >/dev/null || setsid nohup alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy \
  --disable-reporting /etc/alloy/config.alloy >/var/log/alloy.log 2>&1 &

# Alertmanager: the alert queue (no paging in the lab)
mkdir -p /etc/alertmanager /var/lib/alertmanager
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route: {receiver: soc-queue, group_by: [alertname, host, src_ip], group_wait: 5s, group_interval: 30s, repeat_interval: 4h}
receivers: [{name: soc-queue}]
YML
pgrep -x alertmanager >/dev/null || setsid nohup alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --web.listen-address=127.0.0.1:9093 --cluster.listen-address= \
  >/var/log/alertmanager.log 2>&1 &

# Grafana, with Loki as its data source. The admin password is a lab-only test credential.
mkdir -p /etc/grafana/provisioning/datasources /var/lib/grafana /var/log/grafana
cat > /etc/grafana/grafana.ini <<'INI'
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
cat > /etc/grafana/provisioning/datasources/loki.yaml <<'YML'
apiVersion: 1
datasources:
  - {name: Loki, type: loki, access: proxy, url: "http://127.0.0.1:3100", isDefault: true}
YML
pgrep -x grafana >/dev/null || setsid nohup grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini \
  >/var/log/grafana/stdout.log 2>&1 &

# The team's incident playbook
cat > /root/playbooks/incident.md <<'MD'
# Incident playbook (excerpt): compromised server

## Severity: pick the first row that is true

| Severity | When |
|---|---|
| 1 Critical | data confirmed stolen or destroyed, or more than one server under the attacker's control |
| 2 High | one server under the attacker's control: an administrator (root or sudo) account used by the attacker, or an active command-and-control channel |
| 3 Medium | one ordinary account used by the attacker, no administrator rights, no command and control |
| 4 Low | attempts only: failed logins, scans, nothing got in |

Severity 1 and 2: call the incident manager now; contain within 1 hour; the server owner and the
privacy officer are told the same day.

## Steps

1. Scope: which accounts, which hosts, since when. Open the incident record in /root/cases/.
2. Contain: block the attacker's addresses at fw1, isolate the server to the SOC, lock the accounts.
   Do not power off or reboot: memory and open connections are evidence.
3. Collect evidence in order of volatility into /srv/evidence/<case>/, hash it, keep the custody log.
4. Eradicate and recover: remove every piece of persistence, fix the way in, restore the service, watch.
5. Lessons learned: report within 5 working days, with actions, owners and dates.
MD

# The case the soc-triage series escalated
cat > /root/cases/SOC-1.md <<'MD'
# SOC-1: SSH password guessing against srv1

- Alert: SSHBruteForce, source 203.0.113.66, host srv1
- Disposition: true positive, escalated to incident response as IR-1
- Note: failed passwords for "deploy", then the failures stopped. A success is suspected.
MD
true

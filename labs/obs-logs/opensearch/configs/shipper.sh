# shipper: the site's log server (Alpine, rsyslog 8.2610 with its Elasticsearch output, which also writes to
# OpenSearch). It receives syslog from r1 and r2 over UDP 514 on its two log-LAN ports, names each sender,
# and keeps a copy per sender in /var/log/senders/. Task 2 adds the output to OpenSearch: it replaces
# /etc/rsyslog.d/store.conf, whose ruleset to-store from-routers calls. search (OpenSearch) is at
# 192.168.50.10, over HTTPS on port 9200.
ip addr add 192.168.41.1/24 dev eth1 2>/dev/null
ip addr add 192.168.42.1/24 dev eth2 2>/dev/null
ip addr add 192.168.50.1/24 dev eth3 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
mkdir -p /var/log/senders /etc/rsyslog.d
# os METHOD PATH [JSON]: one request to OpenSearch's REST API as the lab's admin user, printed as it came.
# -k: OpenSearch's demo certificate is self-signed (a lab only). The password is in $OS_PW (the node's env).
cat > /usr/local/bin/os <<'SH'
#!/bin/sh
m=${1:?usage: os METHOD PATH [JSON]}; p=${2:?usage: os METHOD PATH [JSON]}
if [ -n "${3:-}" ]; then
  curl -sk -u "admin:$OS_PW" -X "$m" "https://192.168.50.10:9200$p" -H 'Content-Type: application/json' -d "$3"
else
  curl -sk -u "admin:$OS_PW" -X "$m" "https://192.168.50.10:9200$p"
fi
echo
SH
chmod +x /usr/local/bin/os
# Who is who on the log LAN: BusyBox's syslogd sends no host name, so this table names each sender's address.
cat > /etc/rsyslog.d/senders.json <<'JSON'
{ "version": 1, "nomatch": "unknown", "type": "string",
  "table": [ {"index": "192.168.41.2", "value": "r1"}, {"index": "192.168.42.2", "value": "r2"} ] }
JSON
# the store's ruleset, to-store: empty until Task 2 replaces this file (modules and templates must be declared
# at the top level, outside any ruleset, so the file is included there)
[ -f /etc/rsyslog.d/store.conf ] || cat > /etc/rsyslog.d/store.conf <<'CONF'
# Task 2 replaces this file: the output to a store, as ruleset to-store
ruleset(name="to-store") { }
CONF
cat > /etc/rsyslog.conf <<'CONF'
# shipper's rsyslog: syslog from the routers on UDP 514, handled by the ruleset from-routers
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imudp")
lookup_table(name="senders" file="/etc/rsyslog.d/senders.json")
template(name="per-sender-line" type="string"
         string="%timereported:::date-rfc3339% %$.host% %programname%: %$.msg%\n")
template(name="per-sender" type="string" string="/var/log/senders/%$.host%.log")
# the output to a store: modules, templates and ruleset to-store (Task 2)
include(file="/etc/rsyslog.d/store.conf")
ruleset(name="from-routers") {
  set $.host = lookup("senders", $fromhost-ip);
  # an RFC 3164 message keeps the space after "tag:" as the first character of its text: $.msg is without it
  set $.msg = ltrim($msg);
  action(type="omfile" dynaFile="per-sender" template="per-sender-line")
  # then the store's ruleset, with the same message and its $.host and $.msg
  call to-store
}
input(type="imudp" port="514" ruleset="from-routers" rateLimit.interval="0")
CONF
# rsyslog-restart: check the configuration, then start rsyslog again with it
cat > /usr/local/bin/rsyslog-restart <<'SH'
#!/bin/sh
rsyslogd -N1 -f /etc/rsyslog.conf 2>&1 | grep -v '^rsyslogd: version' || true
pkill -x rsyslogd 2>/dev/null; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done
rsyslogd -f /etc/rsyslog.conf -i /run/rsyslogd.pid && echo "rsyslog started"
SH
chmod +x /usr/local/bin/rsyslog-restart
rsyslog-restart >/dev/null
true

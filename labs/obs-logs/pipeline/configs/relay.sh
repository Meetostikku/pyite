# relay: the site's syslog relay (Debian, rsyslog). It receives syslog from the four routers over UDP 514 on
# its four log-LAN ports, names each sender, keeps a copy per sender in /var/log/senders/, and forwards to
# logs (192.168.20.10) once you add the forwarding rule (syslog-pipeline-collect).
ip addr add 192.168.11.1/24 dev eth1 2>/dev/null
ip addr add 192.168.12.1/24 dev eth2 2>/dev/null
ip addr add 192.168.13.1/24 dev eth3 2>/dev/null
ip addr add 192.168.14.1/24 dev eth4 2>/dev/null
ip addr add 192.168.20.1/24 dev eth5 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
mkdir -p /var/log/senders /var/spool/rsyslog /etc/rsyslog.d/forward
# Who is who on the log LAN: BusyBox's syslogd sends no host name, so rsyslog would name a router by its
# address's name in /etc/hosts (r1-eth3). This table gives each sender's address its router's name.
cat > /etc/rsyslog.d/senders.json <<'JSON'
{ "version": 1, "nomatch": "unknown", "type": "string",
  "table": [ {"index": "192.168.11.2", "value": "r1"}, {"index": "192.168.12.2", "value": "r2"},
             {"index": "192.168.13.2", "value": "r3"}, {"index": "192.168.14.2", "value": "srl1"} ] }
JSON
cat > /etc/rsyslog.d/10-relay.conf <<'CONF'
# The relay's input: syslog from the routers on UDP 514, handled by the ruleset from-routers, apart from
# relay's own logs. Rate limiting is off: a router that logs a burst is the thing worth seeing.
module(load="imudp")
module(load="mmrm1stspace")
lookup_table(name="senders" file="/etc/rsyslog.d/senders.json")
# RFC 5424 out: the PRI and the time the sender reported (with its offset), the sender's name from the table,
# the program, no process ID, no message ID, no structured data, then the text.
template(name="pyite-5424" type="list") {
  constant(value="<") property(name="pri") constant(value=">1 ")
  property(name="timereported" dateFormat="rfc3339") constant(value=" ")
  property(name="$.host") constant(value=" ")
  property(name="programname") constant(value=" - - - ")
  property(name="msg" droplastlf="on")
  constant(value="\n")
}
template(name="per-sender" type="string" string="/var/log/senders/%$.host%.log")
ruleset(name="from-routers") {
  set $.host = lookup("senders", $fromhost-ip);
  # an RFC 3164 message keeps the space after "tag:" as the first character of its text; drop it
  action(type="mmrm1stspace")
  action(type="omfile" dynaFile="per-sender" template="pyite-5424")
  # the forwarding rules: every file in /etc/rsyslog.d/forward/
  include(file="/etc/rsyslog.d/forward/*.conf" mode="optional")
}
input(type="imudp" port="514" ruleset="from-routers" rateLimit.interval="0")
CONF
systemctl enable --now rsyslog >/dev/null 2>&1 || systemctl restart rsyslog
true

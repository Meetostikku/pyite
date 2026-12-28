mkdir -p /etc/rsyslog.d
cat > /etc/rsyslog.d/collector.conf <<'CONF'
# Listen for syslog over TCP on port 514
module(load="imtcp")
# One file per sending host
template(name="PerHost" type="string" string="/var/log/remote/%HOSTNAME%/messages.log")
ruleset(name="remote") {
  action(type="omfile" dynaFile="PerHost")
}
input(type="imtcp" port="514" ruleset="remote")
CONF
mkdir -p /var/log/remote
pkill -x rsyslogd 2>/dev/null; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done
rm -f /var/run/rsyslogd.pid
rsyslogd

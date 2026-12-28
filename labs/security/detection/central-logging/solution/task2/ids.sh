mkdir -p /etc/rsyslog.d /var/spool/rsyslog
cat > /etc/rsyslog.d/forward.conf <<'CONF'
# Send to the central log server over TCP; keep up to 10000 messages in memory while it's unreachable
ruleset(name="to-collector") {
  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
         queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
}
# Read Suricata's alert file line by line, as messages tagged suricata, and send each one on.
# imfile remembers how far it has read in a state file, kept in /var/spool/rsyslog.
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/suricata/fast.log" Tag="suricata" Severity="warning"
      Facility="local5" ruleset="to-collector")
CONF
pkill -x rsyslogd 2>/dev/null; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done
rm -f /var/run/rsyslogd.pid
rsyslogd

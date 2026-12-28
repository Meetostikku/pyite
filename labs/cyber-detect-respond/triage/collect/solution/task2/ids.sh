# Task 2 (ids): read Suricata's eve.json line by line, tagged suricata, and send each line to siem over TCP
mkdir -p /etc/rsyslog.d /var/spool/rsyslog
cat > /etc/rsyslog.d/forward.conf <<'CONF'
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/suricata/eve.json" Tag="suricata" Facility="local5" Severity="warning"
      ruleset="to-siem")
ruleset(name="to-siem") {
  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
         queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
}
CONF
pkill -x rsyslogd 2>/dev/null; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid
rsyslogd

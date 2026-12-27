# r2's management plane: busybox syslogd writing to a local file, and net-snmp's snmpd as the SNMP agent.
ip route del default dev eth0 2>/dev/null
syslogd -O /var/log/messages
# The agent's configuration. Left out of net-snmp's example file: its process, disk and load checks
# (defaultMonitors), which crash net-snmp 5.9.4 in these containers.
cat > /etc/snmp/snmpd.conf <<'CONF'
# r2's SNMP agent (net-snmp 5.9.4)
agentAddress  udp:127.0.0.1:161
rocommunity lab-ro 127.0.0.1
sysLocation   lab rack 1
sysContact    noc@example.net
# a fixed SNMP engine ID (net-snmp's default is random per start). It's set before any SNMPv3 user exists:
# every user's key is localized to it, so changing it later orphans them (snmp-scale-v3)
engineID      r2-agent
CONF
# snmpd-ctl stop|start|restart: the lab's service command for snmpd. stop waits until snmpd has gone:
# it holds udp/161, and it saves its persistent file, /var/lib/net-snmp/snmpd.conf, on the way out.
cat > /usr/local/bin/snmpd-ctl <<'SH'
#!/bin/sh
stop() { pkill -x snmpd; while pgrep -x snmpd >/dev/null; do sleep 0.2; done; }
start() {
  snmpd -Ls d
  sleep 1
  pgrep -x snmpd >/dev/null && echo "snmpd running" || echo "snmpd failed to start: see /var/log/messages"
}
case "$1" in
  stop) stop; echo "snmpd stopped" ;;
  start) start ;;
  restart) stop; start ;;
  *) echo "usage: snmpd-ctl stop|start|restart"; exit 1 ;;
esac
SH
chmod 755 /usr/local/bin/snmpd-ctl
snmpd-ctl start >/dev/null

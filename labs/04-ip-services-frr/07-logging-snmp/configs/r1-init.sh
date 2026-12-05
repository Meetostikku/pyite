# r1's management plane as a Linux router has it: busybox syslogd writing to a local file, and
# net-snmp's snmpd answering on 127.0.0.1 only.
ip route del default dev eth0 2>/dev/null
syslogd -O /var/log/messages

# r1's agent configuration, started from the example file net-snmp ships (/etc/snmp/snmpd.conf
# in the package): its agent address and access lines are kept exactly as shipped, the community
# "public" included. Left out: the example's process, disk and load checks with defaultMonitors,
# which crash net-snmp 5.9.4 in these containers, and its demo traps to localhost.
cat > /etc/snmp/snmpd.conf <<'CONF'
# r1's SNMP agent (net-snmp). Lines from the package's example configuration:
agentAddress  udp:127.0.0.1:161
view   systemonly  included   .1.3.6.1.2.1.1
view   systemonly  included   .1.3.6.1.2.1.25.1
 rocommunity public  default    -V systemonly
sysLocation    comms room
sysContact     noc@example.net
# The agent's own internal user, for the checks it runs on itself (link up/down notifications)
iquerySecName   internalUser
rouser          internalUser
linkUpDownNotifications  yes
CONF

# snmpd-ctl stop|start|restart: the lab's service command for snmpd (systemctl or rc-service on
# other systems). stop waits until snmpd has gone: it holds udp/161, and it saves its persistent
# file, /var/lib/net-snmp/snmpd.conf, on the way out.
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

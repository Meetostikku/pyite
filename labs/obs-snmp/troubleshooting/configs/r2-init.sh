# r2's management plane: busybox syslogd writing to a local file, and net-snmp's snmpd as the SNMP agent.
ip route del default dev eth0 2>/dev/null
syslogd -O /var/log/messages
# The agent's configuration. Left out of net-snmp's example file: its process, disk and load checks
# (defaultMonitors), which crash net-snmp 5.9.4 in these containers.
cat > /etc/snmp/snmpd.conf <<'CONF'
# r2's SNMP agent (net-snmp 5.9.4)
agentAddress  udp:161
engineID      r2-agent
sysLocation   lab rack 2
sysContact    noc@example.net
view   monView     included  .1.3.6.1.2.1.2
view   monView     included  .1.3.6.1.2.1.31
view   monView     included  .1.3.6.1.2.1.1.3
view   monView     included  .1.3.6.1.2.1.14
view   monView     included  .1.3.6.1.2.1.15
rocommunity lab-ro 192.168.2.10
group  monitoring  usm  mon
access monitoring  ""   usm  priv  exact  monView  none  none
master       agentx
agentXPerms  0660 0755 frr frr
CONF
mkdir -p /var/lib/net-snmp
echo 'createUser mon SHA-256 mon-auth-pass AES mon-priv-pass' > /var/lib/net-snmp/snmpd.conf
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
sleep 2
snmpd-ctl stop >/dev/null
sed -i 's/^engineID      r2-agent$/engineID      r2-snmp/' /etc/snmp/snmpd.conf
snmpd-ctl start >/dev/null

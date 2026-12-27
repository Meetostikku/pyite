# r1's management plane: busybox syslogd writing to a local file, and net-snmp's snmpd as the SNMP agent.
ip route del default dev eth0 2>/dev/null
syslogd -O /var/log/messages
# The agent's configuration. Left out of net-snmp's example file: its process, disk and load checks
# (defaultMonitors), which crash net-snmp 5.9.4 in these containers.
cat > /etc/snmp/snmpd.conf <<'CONF'
# r1's SNMP agent (net-snmp 5.9.4)
agentAddress  udp:161
engineID      r1-agent
sysLocation   lab rack 1
sysContact    noc@example.net
view   monView     included  .1.3.6.1.2.1.2
view   monView     included  .1.3.6.1.2.1.31
view   monView     included  .1.3.6.1.2.1.1.3
view   monView     included  .1.3.6.1.2.1.14
view   monView     included  .1.3.6.1.2.1.15
rocommunity lab-ro 192.168.2.10 -V monView
group  monitoring  usm  mon
access monitoring  ""   usm  priv  exact  monView  none  none
iquerySecName   internalUser
rouser          internalUser
notificationEvent  linkDownTrap  linkDown ifIndex ifAdminStatus ifOperStatus
notificationEvent  linkUpTrap    linkUp   ifIndex ifAdminStatus ifOperStatus
monitor  -r 5 -e linkUpTrap   "link up"   ifOperStatus != 2
monitor  -r 5 -e linkDownTrap "link down" ifOperStatus == 2
trapsess -v3 -l authPriv -u traps -a SHA-256 -A trap-auth-pass -x AES -X trap-priv-pass 192.168.2.10:162
master       agentx
agentXPerms  0660 0755 frr frr
CONF
mkdir -p /var/lib/net-snmp
cat > /var/lib/net-snmp/snmpd.conf <<'CONF'
createUser mon SHA-256 mon-auth-pass AES mon-priv-pass
createUser traps SHA-256 trap-auth-pass AES trap-priv-pass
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

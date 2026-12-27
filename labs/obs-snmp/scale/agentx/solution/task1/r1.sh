# Task 1: snmpd as master agent for FRR, the routing MIBs in monView, and agentx in FRR
if ! grep -q '^master' /etc/snmp/snmpd.conf; then
  snmpd-ctl stop
  cat >> /etc/snmp/snmpd.conf <<'CONF'
master       agentx
agentXPerms  0660 0755 frr frr
view   monView     included  .1.3.6.1.2.1.14
view   monView     included  .1.3.6.1.2.1.15
CONF
  rm -rf /var/agentx
  snmpd-ctl start
fi
vtysh -c 'configure terminal' -c 'agentx' -c 'end' -c 'write memory' >/dev/null
sleep 8

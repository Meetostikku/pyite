# Task 2: the same on r2
if ! grep -q '^master' /etc/snmp/snmpd.conf; then
  snmpd-ctl stop
  cat >> /etc/snmp/snmpd.conf <<'CONF'
master       agentx
agentXPerms  0660 0755 frr frr
CONF
  rm -rf /var/agentx
  snmpd-ctl start
fi
vtysh -c 'configure terminal' -c 'agentx' -c 'end' -c 'write memory' >/dev/null
sleep 8

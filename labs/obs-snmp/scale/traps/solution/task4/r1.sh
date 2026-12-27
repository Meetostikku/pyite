# Task 4 (sender): the user traps and an SNMPv3 trap session, then one flap of eth3
if ! grep -q '^trapsess' /etc/snmp/snmpd.conf; then
  snmpd-ctl stop
  echo 'createUser traps SHA-256 trap-auth-pass AES trap-priv-pass' >> /var/lib/net-snmp/snmpd.conf
  echo 'trapsess -v3 -l authPriv -u traps -a SHA-256 -A trap-auth-pass -x AES -X trap-priv-pass 192.168.2.10:162' >> /etc/snmp/snmpd.conf
  snmpd-ctl start
fi
sleep 6
ip link set eth3 down; sleep 12; ip link set eth3 up; sleep 6

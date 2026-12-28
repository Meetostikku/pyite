# Task 2: user audit, authNoPriv, view of the system group
grep -q '^group  auditors' /etc/snmp/snmpd.conf && exit 0
snmpd-ctl stop
cat >> /etc/snmp/snmpd.conf <<'CONF'
view   systemView  included  .1.3.6.1.2.1.1
group  auditors    usm  audit
access auditors    ""   usm  auth  exact  systemView  none  none
CONF
mkdir -p /var/lib/net-snmp
echo 'createUser audit SHA-256 audit-auth-pass' >> /var/lib/net-snmp/snmpd.conf
snmpd-ctl start

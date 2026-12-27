# Task 1: user mon, authPriv, view of the interface tables
grep -q '^group  monitoring' /etc/snmp/snmpd.conf && exit 0
snmpd-ctl stop
cat >> /etc/snmp/snmpd.conf <<'CONF'
view   monView      included  .1.3.6.1.2.1.2
view   monView      included  .1.3.6.1.2.1.31
view   monView      included  .1.3.6.1.2.1.1.3
group  monitoring  usm  mon
access monitoring  ""   usm  priv  exact  monView  none  none
CONF
mkdir -p /var/lib/net-snmp
echo 'createUser mon SHA-256 mon-auth-pass AES mon-priv-pass' >> /var/lib/net-snmp/snmpd.conf
snmpd-ctl start

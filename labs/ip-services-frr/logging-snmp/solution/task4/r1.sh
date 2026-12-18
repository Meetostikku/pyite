# Task 4: an SNMPv3 user that must sign and encrypt, and no v2c community at all.
# Stop snmpd first: it rewrites its persistent file, /var/lib/net-snmp/snmpd.conf, when it stops.
snmpd-ctl stop
sed -i '/^ *rocommunity /d' /etc/snmp/snmpd.conf
grep -q '^rouser mon ' /etc/snmp/snmpd.conf || echo 'rouser mon priv' >> /etc/snmp/snmpd.conf
mkdir -p /var/lib/net-snmp
echo 'createUser mon SHA-256 mon-auth-pass AES mon-priv-pass' >> /var/lib/net-snmp/snmpd.conf
snmpd-ctl start

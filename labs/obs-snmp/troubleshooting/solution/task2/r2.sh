# Ticket 2: the users are localized to the old engine ID; put it back (re-creating the users works too)
snmpd-ctl stop >/dev/null
sed -i 's/^engineID      r2-snmp$/engineID      r2-agent/' /etc/snmp/snmpd.conf
snmpd-ctl start

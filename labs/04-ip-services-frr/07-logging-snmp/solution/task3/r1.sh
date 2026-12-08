# Task 3: SNMPv2c traps to nms, with the community nms accepts, and link traps within 5 seconds.
# The packaged linkUpDownNotifications checks the interface table only once a minute; these four
# lines are what it stands for, with -r 5 (check every 5 s) instead; -S skips the first check at start-up.
grep -q '^trap2sink 192.168.2.10' /etc/snmp/snmpd.conf || echo 'trap2sink 192.168.2.10 lab-trap' >> /etc/snmp/snmpd.conf
sed -i '/^linkUpDownNotifications/d' /etc/snmp/snmpd.conf
grep -q '^notificationEvent linkDownTrap' /etc/snmp/snmpd.conf || cat >> /etc/snmp/snmpd.conf <<'CONF'
notificationEvent linkUpTrap   linkUp   ifIndex ifAdminStatus ifOperStatus ifName
notificationEvent linkDownTrap linkDown ifIndex ifAdminStatus ifOperStatus ifName
monitor -r 5 -S -e linkUpTrap   "link up"   ifOperStatus == 1
monitor -r 5 -S -e linkDownTrap "link down" ifOperStatus != 1
CONF
snmpd-ctl restart

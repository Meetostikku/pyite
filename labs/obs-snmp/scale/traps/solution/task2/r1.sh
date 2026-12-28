# Task 2: informs instead of traps
sed -i 's/^trap2sink       192.168.2.10 lab-trap$/informsink      192.168.2.10 lab-trap/' /etc/snmp/snmpd.conf
snmpd-ctl restart

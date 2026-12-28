# Task 3: the community sees the interface view only (needs monView from task 1)
sed -i 's/^rocommunity lab-ro 192.168.2.10$/rocommunity lab-ro 192.168.2.10 -V monView/' /etc/snmp/snmpd.conf
snmpd-ctl restart

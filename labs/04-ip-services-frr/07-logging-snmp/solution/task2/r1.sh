# Task 2: the agent listens on the operations network too, with a read-only community for nms
sed -i 's/^agentAddress .*/agentAddress  udp:127.0.0.1:161,udp:192.168.2.1:161/' /etc/snmp/snmpd.conf
grep -q '^rocommunity lab-ro' /etc/snmp/snmpd.conf || echo 'rocommunity lab-ro 192.168.2.0/24' >> /etc/snmp/snmpd.conf
snmpd-ctl restart

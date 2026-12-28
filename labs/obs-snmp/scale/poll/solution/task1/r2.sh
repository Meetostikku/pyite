# Task 1: r2's agent listens on every address and accepts lab-ro from nms only
sed -i -e 's/^agentAddress .*/agentAddress  udp:161/' \
       -e 's/^rocommunity lab-ro .*/rocommunity lab-ro 192.168.2.10/' /etc/snmp/snmpd.conf
snmpd-ctl restart

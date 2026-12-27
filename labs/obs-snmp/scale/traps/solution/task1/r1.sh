# Task 1: link monitors every 5 s and a trap destination, then one flap of eth3
grep -q '^iquerySecName' /etc/snmp/snmpd.conf || cat >> /etc/snmp/snmpd.conf <<'CONF'
iquerySecName   internalUser
rouser          internalUser
notificationEvent  linkDownTrap  linkDown ifIndex ifAdminStatus ifOperStatus
notificationEvent  linkUpTrap    linkUp   ifIndex ifAdminStatus ifOperStatus
monitor  -r 5 -e linkUpTrap   "link up"   ifOperStatus != 2
monitor  -r 5 -e linkDownTrap "link down" ifOperStatus == 2
trap2sink       192.168.2.10 lab-trap
CONF
snmpd-ctl restart
sleep 6
ip link set eth3 down; sleep 12; ip link set eth3 up; sleep 6

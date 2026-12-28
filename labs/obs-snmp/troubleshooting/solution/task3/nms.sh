# Ticket 3: the receiver needs traps's keys localized to r1's engine ID (the sender is authoritative)
sed -i 's/^createUser traps /createUser -e 0x80001F880472312D6167656E74 traps /' /etc/snmp/snmptrapd.conf
trapd-ctl restart

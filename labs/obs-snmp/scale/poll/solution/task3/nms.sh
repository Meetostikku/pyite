# Task 3: r1 eth1's input rate from two readings 30 s apart, in bits per second
[ -s /root/r1-ifxtable.txt ] || snmpbulkwalk -v2c -c lab-ro -Cr25 192.168.2.1 IF-MIB::ifXTable > /root/r1-ifxtable.txt
i=$(awk -F'[. ]' '/ifName\./ && $NF=="eth1" {print $2}' /root/r1-ifxtable.txt)
set -- $(snmpget -v2c -c lab-ro -Oqvt 192.168.2.1 sysUpTime.0 IF-MIB::ifHCInOctets.$i); t1=$1 c1=$2
sleep 30
set -- $(snmpget -v2c -c lab-ro -Oqvt 192.168.2.1 sysUpTime.0 IF-MIB::ifHCInOctets.$i); t2=$1 c2=$2
echo $(( (c2 - c1) * 8 * 100 / (t2 - t1) )) > /root/r1-eth1-bps.txt

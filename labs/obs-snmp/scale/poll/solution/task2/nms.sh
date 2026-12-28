# Task 2: r1's whole ifXTable in one GetBulk walk, 25 values per response
snmpbulkwalk -v2c -c lab-ro -Cr25 192.168.2.1 IF-MIB::ifXTable > /root/r1-ifxtable.txt

# Task 2: poll-rate reads the 64-bit counter
sed -i 's/^OID=IF-MIB::ifInOctets /OID=IF-MIB::ifHCInOctets /' /usr/local/bin/poll-rate

# Task 3: a 10-second burst at 20 Mbit/s from cli1 to srv1, across r1–r2, then wait for the SNMP job's next poll
iperf3 -c 192.168.22.10 -b 20M -t 10 | tail -3
sleep 35

# Task 3: one 10-second iperf3 transfer at 20 Mbit/s to srv1, through edge's link to isp1
( iperf3 -c 203.0.113.10 -b 20M -t 10 > /tmp/iperf-export.txt 2>&1 ) &

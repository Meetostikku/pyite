# Task 2: customer B sends to isp2's host (AS 65102) for 10 seconds
( sleep 5; iperf3 -c 198.51.100.1 -b 10M -t 10 > /tmp/iperf-analysis.txt 2>&1 ) &

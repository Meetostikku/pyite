# Task 2: customer A sends to srv1 (AS 65101) for 10 seconds
( sleep 5; iperf3 -c 203.0.113.10 -b 20M -t 10 > /tmp/iperf-analysis.txt 2>&1 ) &

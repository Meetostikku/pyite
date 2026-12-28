# Task 3: customer A sends to srv1 again, once edge has changed its path (cli1 runs before edge in this task)
( sleep 15; iperf3 -c 203.0.113.10 -b 20M -t 10 > /tmp/iperf-analysis2.txt 2>&1 ) &

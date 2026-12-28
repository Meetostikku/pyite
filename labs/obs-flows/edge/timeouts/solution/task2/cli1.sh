# Task 1's transfer, started here so it runs after task1/edge.sh: solve applies files in task order, then
# node-name order, so a task1/cli1.sh ran before edge's restart and, on a loaded machine, most of the transfer
# ran under the old timeout (#1786, #1818). Now the whole transfer runs under the 15-second active timeout:
# cuts at about 15, 30 and 45 s. task2/collector.sh then waits until the collector holds 3 records.
( sleep 2; iperf3 -c 203.0.113.10 -b 5M -t 90 > /tmp/iperf-timeouts.txt 2>&1 ) &
# Task 2: a short UDP flow, 50 packets in half a second, then nothing
flowgen 203.0.113.10 50 200 7000 100

# Task 3: a transfer of 20 MiB (-n 20M; with -b iperf3 may send a few blocks more) to web1's free iperf3 port
iperf3 -c 203.0.113.10 -p 5203 -b 10M -n 20M >/dev/null

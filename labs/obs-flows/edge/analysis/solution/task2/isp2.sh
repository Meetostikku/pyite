# Task 2: make sure isp2's iperf3 server is listening (it answers on 198.51.100.1)
pgrep -x iperf3 >/dev/null || iperf3 -s -D

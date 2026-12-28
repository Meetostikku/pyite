# isp2: an iperf3 server on 198.51.100.1, a host of isp2's customer prefix 198.51.100.0/24 (traffic to it
# crosses edge's link to isp2)
ip route del default dev eth0 2>/dev/null
pgrep -x iperf3 >/dev/null || iperf3 -s -D   # all addresses: FRR may not have put 198.51.100.1 on lo yet
true

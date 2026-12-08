sysctl -w net.ipv4.tcp_sack=0
iperf3 -c 192.168.2.10 -t 5 -b 5M >/dev/null

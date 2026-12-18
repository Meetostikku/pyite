ip addr add 192.168.3.10/24 dev eth1
ip route replace default via 192.168.3.1
# a receiver tuned to both channels
setsid nohup iperf -s -u -B 239.1.1.1 >/dev/null 2>&1 </dev/null &
setsid nohup iperf -s -u -B 239.2.2.2 >/dev/null 2>&1 </dev/null &

ip addr add 192.168.5.10/24 dev eth1
ip route replace default via 192.168.5.1
# a set-top box at the branch, tuned to the all-hands channel
setsid nohup iperf -s -u -B 239.1.1.1 >/dev/null 2>&1 </dev/null &

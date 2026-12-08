ip addr add 192.168.4.10/24 dev eth1
ip route replace default via 192.168.4.1
# a viewer that has watched channel 1 since the lab started
setsid nohup iperf -s -u -B 239.1.1.1 >/dev/null 2>&1 </dev/null &

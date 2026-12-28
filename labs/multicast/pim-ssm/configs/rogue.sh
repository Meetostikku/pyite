ip addr add 192.168.2.66/24 dev eth1
ip route replace default via 192.168.2.1
# the management network's IPv6 routes would compete with the lab's
ip -6 route del default dev eth0 2>/dev/null
ip -6 route del multicast ff00::/8 dev eth0 table local 2>/dev/null
ip -6 addr add 2001:db8:2::66/64 dev eth1
ip -6 route replace default via 2001:db8:2::1 dev eth1
# an impostor: sends its own stream to the same group as src
setsid nohup sh -c "while :; do iperf -c 232.1.1.1 -u -T 8 -b 16k -l 200 -t 600; sleep 1; done" >/dev/null 2>&1 </dev/null &

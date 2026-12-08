ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 route del default dev eth0 2>/dev/null
ip -6 route del multicast ff00::/8 dev eth0 table local 2>/dev/null
ip -6 addr add 2001:db8:2::10/64 dev eth1
ip -6 route replace default via 2001:db8:2::1 dev eth1
# a set-top box tuned to channel 1 and to the IPv6 channel
setsid nohup iperf -s -u -B 239.1.1.1 >/dev/null 2>&1 </dev/null &
setsid nohup iperf -s -u -V -B ff05::1:1 >/dev/null 2>&1 </dev/null &

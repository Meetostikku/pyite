ip addr add 192.168.3.10/24 dev eth1
ip route replace default via 192.168.3.1
# the management network's IPv6 routes would compete with the lab's
ip -6 route del default dev eth0 2>/dev/null
ip -6 route del multicast ff00::/8 dev eth0 table local 2>/dev/null
ip -6 addr add 2001:db8:3::10/64 dev eth1
ip -6 route replace default via 2001:db8:3::1 dev eth1
# a receiver that knows its source: (192.168.1.10, G) joins
setsid nohup iperf -s -u -B 232.1.1.1 -H 192.168.1.10 >/dev/null 2>&1 </dev/null &
setsid nohup iperf -s -u -B 239.232.1.1 -H 192.168.1.10 >/dev/null 2>&1 </dev/null &
setsid nohup iperf -s -u -V -B ff3e::8000:1 -H 2001:db8:1::10 >/dev/null 2>&1 </dev/null &

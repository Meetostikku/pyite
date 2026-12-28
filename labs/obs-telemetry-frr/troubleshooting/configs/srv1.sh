# srv1: the server on r2's LAN, an iperf3 server on TCP 5201
ip addr add 192.168.22.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
ip route replace 10.0.0.0/8 via 192.168.22.1
ip route replace 192.168.0.0/16 via 192.168.22.1
pgrep -x iperf3 >/dev/null || (iperf3 -s >/var/log/iperf3.log 2>&1 &)
true

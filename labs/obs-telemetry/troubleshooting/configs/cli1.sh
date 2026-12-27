# cli1: a host on srl1's LAN, 192.168.1.10/24; iperf3 to srv1 makes the traffic the counters count
ip addr add 192.168.1.10/24 dev eth1 2>/dev/null
# SR Linux routes IP packets of up to 1500 bytes (its ip-mtu); the veth's 9500 would stall TCP
ip link set eth1 mtu 1500
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.1.1
true

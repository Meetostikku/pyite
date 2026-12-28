# srv1: a server on srl2's LAN, 192.168.2.10/24, with an iperf3 server
ip addr add 192.168.2.10/24 dev eth1 2>/dev/null
# SR Linux routes IP packets of up to 1500 bytes (its ip-mtu); the veth's 9500 would stall TCP
ip link set eth1 mtu 1500
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.2.1
iperf3 -s -D
true

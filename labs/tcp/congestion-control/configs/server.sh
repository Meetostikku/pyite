ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# a second iperf3 server, so both clients can upload at once
iperf3 -s -D -p 5202 --server-bitrate-limit 50M/2 >/dev/null 2>&1

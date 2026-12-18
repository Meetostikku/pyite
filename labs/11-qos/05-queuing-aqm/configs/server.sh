ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# more iperf3 servers, so several transfers can run at once
for p in 5202 5203; do iperf3 -s -p $p -D --server-bitrate-limit 50M/2 >/dev/null 2>&1; done

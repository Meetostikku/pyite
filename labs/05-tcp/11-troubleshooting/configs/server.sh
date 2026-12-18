ip link set eth1 mtu 1500
ip addr add 192.168.20.10/24 dev eth1
ip route replace default via 192.168.20.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# the file the office downloads (the web server serves /srv on port 80)
head -c 8000000 /dev/urandom > /srv/data.bin
# iperf3 for uploads
iperf3 -s -D

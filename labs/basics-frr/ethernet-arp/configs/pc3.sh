ip link set eth1 mtu 1500
# set up by copying pc2's settings
ip addr add 192.168.10.12/24 dev eth1
ip route replace default via 192.168.10.1
mkdir -p /root/answers

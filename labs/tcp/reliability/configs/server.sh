ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# a sink on TCP 9000: it reads whatever arrives and throws it away
setsid nohup socat -u TCP4-LISTEN:9000,reuseaddr,fork CREATE:/dev/null >/dev/null 2>&1 </dev/null &

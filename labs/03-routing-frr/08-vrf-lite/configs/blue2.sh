ip addr add 192.168.2.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.2.1
ip route replace 192.168.0.0/16 via 192.168.2.1
mkdir -p /srv && echo "hello from blue2" > /srv/index.html

# srv: a host on 10.0.0.0/24, its edge router is 10.0.0.1
ip addr add 10.0.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.0.0.1
# head office's file server: a 2 MB report, served by the host's web server on port 80
mkdir -p /srv && head -c 2000000 /dev/urandom > /srv/report.bin

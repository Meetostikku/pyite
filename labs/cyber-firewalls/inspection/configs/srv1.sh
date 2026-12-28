# srv1: the application server on the servers LAN, behind rb and the transparent bridge br1.
# HTTP on 80, a database port (TCP 5432) and SSH-like port 22 (the image's listeners, NF_LISTEN).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.30.10/24 dev eth1
ip route add default via 192.168.30.1
# finished checksums on the way out, for br1's inline IPS (as on rb)
ethtool -K eth1 tx off >/dev/null 2>&1 || true

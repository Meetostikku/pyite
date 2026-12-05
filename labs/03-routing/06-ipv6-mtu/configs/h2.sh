# east office web server, IPv6 only, a standard 1500-byte Ethernet MTU
ip link set eth1 mtu 1500
ip -6 addr add 2001:db8:2::10/64 dev eth1
ip -6 route del default dev eth0 2>/dev/null     # the management network's IPv6 default route
ip -6 route add default via 2001:db8:2::1 dev eth1
# a 200 kB file to download, on port 8080
mkdir -p /srv/www && head -c 200000 /dev/urandom > /srv/www/big.bin && echo "hello from h2" > /srv/www/index.html
(cd /srv/www && python3 -m http.server 8080 --bind :: >/dev/null 2>&1 &)
# the "hardened" firewall: let ping and neighbor discovery in, drop every ICMPv6 error message
tc qdisc add dev eth1 clsact
for t in 1 2 3 4; do
  tc filter add dev eth1 ingress pref $t protocol ipv6 flower ip_proto icmpv6 type $t action drop
done

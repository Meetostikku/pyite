# shop: the shop's application server, on the shop's own network behind waf. It runs OWASP Juice Shop 20.5.0
# (pyite/webapp), a deliberately insecure web shop, which serves plain HTTP on port 3000 on every address and has
# no TLS listener of its own. Only waf reaches this network.
#   eth1 192.168.20.10/24, gateway waf
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.20.10/24 dev eth1
ip route add default via 192.168.20.1
grep -q 'shop.pyite.lab' /etc/hosts || printf '192.168.10.10 shop.pyite.lab\n192.168.3.10 ca.pyite.lab\n' >> /etc/hosts
systemctl start juice-shop

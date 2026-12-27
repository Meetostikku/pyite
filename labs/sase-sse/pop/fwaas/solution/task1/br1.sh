# Task 1: branch 1 sends all its Internet traffic down a WireGuard tunnel to pop1, and keeps no NAT of its own
ip link add wg-pop1 type wireguard 2>/dev/null
wg set wg-pop1 private-key /etc/wireguard/private.key listen-port 51820 \
  peer k1PWz5RMatrvv8TULMS6ot2jRV6TI+vJsDPD/pgGP3E= endpoint 198.51.100.2:51821 allowed-ips 0.0.0.0/0 persistent-keepalive 25
ip addr replace 10.250.0.3/31 dev wg-pop1
ip link set wg-pop1 mtu 1420 up
ip route replace 198.51.100.2/32 via 203.0.113.1
ip route replace default dev wg-pop1
nft delete table ip branch 2>/dev/null; true

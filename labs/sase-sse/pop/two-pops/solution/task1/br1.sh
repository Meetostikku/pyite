# Task 1: a second tunnel, to the far PoP pop2, ready but not used yet
ip link add wg-pop2 type wireguard 2>/dev/null
wg set wg-pop2 private-key /etc/wireguard/private.key listen-port 51830 \
  peer ht3+0VmHjV6nqLmMhWHskiu6L/+5atAHBrgR5e9Objc= endpoint 198.51.100.6:51821 allowed-ips 0.0.0.0/0 persistent-keepalive 25
ip addr replace 10.250.1.3/31 dev wg-pop2
ip link set wg-pop2 mtu 1420 up
ip route replace 198.51.100.6/32 via 203.0.113.1

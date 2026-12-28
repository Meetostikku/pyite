# laptop: one peer, the hub, for every network behind it. persistent-keepalive keeps any NAT or
# firewall on the way open, so hq can reach the laptop even when the laptop is idle.
ip link add wg0 type wireguard 2>/dev/null
wg set wg0 private-key /etc/wireguard/private.key \
  peer HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0= endpoint 198.51.100.2:51820 allowed-ips 10.99.0.0/24,10.1.0.0/24,10.2.0.0/24 persistent-keepalive 25
ip addr replace 10.99.0.3/24 dev wg0
ip link set wg0 up

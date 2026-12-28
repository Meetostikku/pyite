# branch: the mirror image, with hq as its one peer.
ip link add wg0 type wireguard 2>/dev/null
wg set wg0 listen-port 51820 private-key /etc/wireguard/private.key \
  peer HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0= endpoint 198.51.100.2:51820 allowed-ips 10.99.0.1/32
ip addr replace 10.99.0.2/24 dev wg0
ip link set wg0 up

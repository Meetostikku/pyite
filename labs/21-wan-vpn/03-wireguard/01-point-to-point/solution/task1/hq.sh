# hq: a WireGuard interface with hq's private key, listening on UDP 51820, and one peer: branch,
# known by its public key, reachable at 203.0.113.2:51820, allowed to use 10.99.0.2 inside.
ip link add wg0 type wireguard 2>/dev/null
wg set wg0 listen-port 51820 private-key /etc/wireguard/private.key \
  peer j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ= endpoint 203.0.113.2:51820 allowed-ips 10.99.0.2/32
ip addr replace 10.99.0.1/24 dev wg0
ip link set wg0 up

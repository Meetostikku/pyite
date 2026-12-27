# br2: branch 2's edge, a shop that can't set a proxy on its tills. Everything bound for the Internet goes down a
# WireGuard tunnel to the near PoP, pop1, which is the branch's way out (the PoP NATs it). Only the tunnel's own
# packets leave on the broadband. Its WireGuard key is a test value for this lab only.
ip route del default dev eth0 2>/dev/null
for _ in $(seq 60); do ip link show eth2 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500; ip link set eth2 mtu 1500
mkdir -p /etc/wireguard && (umask 077; echo 'IGPZJwbTc7mJ8XukLGQkmjiuMnKhvqu/y831QxR0V0o=' > /etc/wireguard/private.key)
ip link add wg-pop1 type wireguard 2>/dev/null
wg set wg-pop1 private-key /etc/wireguard/private.key listen-port 51820 \
  peer k1PWz5RMatrvv8TULMS6ot2jRV6TI+vJsDPD/pgGP3E= endpoint 198.51.100.2:51822 allowed-ips 0.0.0.0/0 persistent-keepalive 25
ip addr replace 10.250.0.5/31 dev wg-pop1
ip link set wg-pop1 mtu 1420 up
# FRR sets the interface addresses from start.conf; a route via a gateway needs them, so wait for them
for _ in $(seq 120); do ip -4 addr show eth2 | grep -q 'inet 203\.0\.113\.6/' && break; sleep 0.5; done
ip addr add 203.0.113.6/30 dev eth2 2>/dev/null   # the same address FRR sets: in place even if FRR is late
ip route replace 198.51.100.2/32 via 203.0.113.5
ip route replace default dev wg-pop1

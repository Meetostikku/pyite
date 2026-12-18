# laptop: the home Wi-Fi goes away. The floating default route via the hotspot takes over, and the
# next WireGuard packet leaves from 192.0.2.6.
ip link set eth1 down
sleep 2
ping -c2 -W1 -I 10.99.0.3 10.1.0.10 >/dev/null 2>&1 || true

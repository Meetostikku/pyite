ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# the management network's IPv6 routes would compete with the lab's
ip -6 route del default dev eth0 2>/dev/null
ip -6 route del multicast ff00::/8 dev eth0 table local 2>/dev/null
# nodad: usable at once. While it is still tentative (duplicate address detection, about a second)
# a sender started below takes the link-local address as its source and keeps it for its whole run,
# and routers don't forward a link-local source (Gitea #558)
ip -6 addr add 2001:db8:1::10/64 dev eth1 nodad
ip -6 route replace default via 2001:db8:1::1 dev eth1
# three channels, always on, 16 kbit/s each (10 small packets a second)
for g in 232.1.1.1 239.232.1.1; do
  setsid nohup sh -c "while :; do iperf -c $g -u -T 8 -b 16k -l 200 -t 600; sleep 1; done" >/dev/null 2>&1 </dev/null &
done
setsid nohup sh -c "while :; do iperf -c ff3e::8000:1 -V -u -T 8 -b 16k -l 200 -t 600; sleep 1; done" >/dev/null 2>&1 </dev/null &

# FRR 10.4 updates a route's RPKI state when the VRP changes but doesn't re-run the inbound route-map,
# so 203.0.113.0/24, dropped while it was invalid, stays out until a soft reset (#626). Wait for
# cust-a's session (it comes up after cust-a's ttl-security fix), then ask it to send its routes again.
for i in $(seq 1 30); do
  vtysh -c 'show bgp neighbors 10.0.1.1 json' | grep -q '"bgpState":"Established"' && break
  sleep 2
done
vtysh -c 'clear bgp ipv4 unicast 10.0.1.1 soft in'

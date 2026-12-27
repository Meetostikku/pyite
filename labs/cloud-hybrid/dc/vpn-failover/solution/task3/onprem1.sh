#!/bin/sh
# Task 3: BGP keepalives every 3 s and a hold time of 9 s on both tunnels. A hold time is agreed when a session
# opens (the lower of the two ends' values), so each session is reset, one at a time, to agree on 9 s.
vtysh -c 'configure terminal' -c 'router bgp 65010' \
  -c 'neighbor 169.254.10.1 timers 3 9' -c 'neighbor 169.254.10.5 timers 3 9' -c 'end'
for n in 169.254.10.5 169.254.10.1; do
  vtysh -c "show bgp neighbors $n json" | grep -q '"bgpTimerHoldTimeMsecs":9000' && continue
  vtysh -c "clear ip bgp $n" >/dev/null
  for i in $(seq 30); do
    vtysh -c "show bgp neighbors $n json" | grep -q '"bgpState":"Established"' && break
    sleep 1
  done
done

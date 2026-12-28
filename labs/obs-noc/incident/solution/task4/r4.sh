# Task 4: fix r4's side too, and wait (up to 60 s) for the session to come back
tc qdisc del dev eth1 root 2>/dev/null || true
for i in $(seq 30); do vtysh -c 'show bgp neighbors 10.0.24.0 json' | grep -q '"bgpState":"Established"' && break; sleep 2; done

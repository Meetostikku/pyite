# Task 4: wait (up to 60 s) for r2's session to r4 to drop, give Alertmanager 30 s to hold it back, then fix
end=$(( $(date +%s) + 60 ))
while [ "$(date +%s)" -lt "$end" ]; do
  vtysh -c 'show bgp neighbors 10.0.24.1 json' | grep -q '"bgpState":"Established"' || break; sleep 2
done
sleep 30
tc qdisc del dev eth2 root 2>/dev/null || true

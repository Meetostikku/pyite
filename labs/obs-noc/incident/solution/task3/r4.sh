# Task 3: and on r4's side (eth1); then wait (up to 100 s) for the session to r2
tc qdisc del dev eth1 root 2>/dev/null || true
end=$(( $(date +%s) + 100 ))
while [ "$(date +%s)" -lt "$end" ]; do
  vtysh -c 'show bgp neighbors 10.0.24.0 json' | grep -q '"bgpState":"Established"' && break; sleep 2
done

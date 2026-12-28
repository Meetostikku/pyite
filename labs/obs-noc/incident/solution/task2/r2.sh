# Task 2, continued: let the drill reach its second stage, until r2's session to r4 drops (up to 100 s more)
end=$(( $(date +%s) + 100 ))
while [ "$(date +%s)" -lt "$end" ]; do
  vtysh -c 'show bgp neighbors 10.0.24.1 json' | grep -q '"bgpState":"Established"' || break; sleep 2
done

# Task 4, continued: the drill runs on (its 30% stage lasts 3 minutes) until r1's traffic to web1 moves to r3,
# up to 110 s more; the page comes during that time
end=$(( $(date +%s) + 110 ))
while [ "$(date +%s)" -lt "$end" ]; do
  vtysh -c 'show ip route 203.0.113.0/24' | grep -q '10.0.13.1, via eth5' && break; sleep 2
done

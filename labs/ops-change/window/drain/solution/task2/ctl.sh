# Task 2: undrain core2, wait until edge2 sends web1's traffic through core2 again, save the snapshot
set -euo pipefail
echo "solution: chg-window-drain task2: Task 2: undrain core2, wait until edge2 sends web1's traffic through core2 again, save the snapshot"
D=/root/changes/core2-drain; mkdir -p $D
ssh -n core2 'configure terminal
router ospf
 no max-metric router-lsa administrative'
for i in $(seq 30); do ssh -n edge2 'show ip route 198.51.100.10' | grep -q '10.0.0.3, via eth5' && break; sleep 1; done
grep -q "drained: none" $D/restored.txt 2>/dev/null || chg-check show > $D/restored.txt
c=$(ssh -n core2 'show running-config')
if grep -q '^ max-metric router-lsa administrative' <<<"$c"; then echo "solution: core2 still runs max-metric router-lsa administrative"; exit 1; fi
r=$(ssh -n edge2 'show ip route 198.51.100.10')
grep -q '10.0.0.3, via eth5' <<<"$r" ||
  { echo "solution: edge2 doesn't reach web1 through core2 (10.0.0.3, eth5) after 30 s:"; echo "$r"; exit 1; }
grep -q "drained: none" $D/restored.txt ||
  { echo "solution: the snapshot in $D/restored.txt doesn't say drained: none:"; cat $D/restored.txt; exit 1; }

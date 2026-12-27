# Task 1: drain core2 with max-metric, wait until edge2 sends web1's traffic through edge1, save the snapshot
set -euo pipefail
echo "solution: chg-window-drain task1: Task 1: drain core2 with max-metric, wait until edge2 sends web1's traffic through edge1, save the s"
D=/root/changes/core2-drain; mkdir -p $D
grep -q "drained: core2" $D/drained.txt 2>/dev/null && exit 0
ssh -n core2 'configure terminal
router ospf
 max-metric router-lsa administrative'
for i in $(seq 30); do ssh -n edge2 'show ip route 198.51.100.10' | grep -q '10.0.0.6, via eth4' && break; sleep 1; done
chg-check show > $D/drained.txt
grep -q "drained: core2 (ospf max-metric)" $D/drained.txt ||
  { echo "solution: the snapshot in $D/drained.txt doesn't show core2 drained:"; cat $D/drained.txt; exit 1; }

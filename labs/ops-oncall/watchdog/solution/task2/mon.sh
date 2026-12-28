# Task 2: a silence for isp2's planned change, by you, with a comment and a duration, matching only BGPPeerDown on
# edge2; the change runs under it; the silence is expired by hand once the session is back.
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: watchdog task2"
id=$(amtool silence add alertname=BGPPeerDown node=edge2 --author=you \
  --comment="isp2 maintenance (jo's handover, #1): edge2's session to isp2 goes down" --duration=15m)
amtool silence query alertname=BGPPeerDown
oncall-change isp2 30
sleep 12
amtool alert query --silenced alertname=BGPPeerDown
sleep 30
for i in $(seq 30); do   # the session is back and the alert has ended: nothing left to hide
  amtool alert query --active --silenced alertname=BGPPeerDown node=edge2 | grep -q BGPPeerDown || break
  sleep 1
done
amtool silence expire "$id"
amtool silence query --expired alertname=BGPPeerDown

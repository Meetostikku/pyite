# Task 4: the same drill again, with the inhibition rule in place. First wait (up to 100 s; each solution step must
# end within 120 s) until pager has received run A's page as resolved: while Alertmanager still holds it as
# firing, a new run's page is the same alert to it, and nothing new is sent. r1.sh waits on for the drill.
end=$(( $(date +%s) + 100 ))
while [ "$(date +%s)" -lt "$end" ]; do
  python3 - <<'PY' && break
import json, sys
last = None
for l in open("/var/log/pager.jsonl"):
    p = json.loads(l)
    if p["alertname"] == "SLOFastBurn":
        last = p["status"]
sys.exit(0 if last == "resolved" else 1)
PY
  sleep 2
done
drill start

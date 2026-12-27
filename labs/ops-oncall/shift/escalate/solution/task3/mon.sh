# Task 3: the handover note, an issue in netops/ops as you, labeled handover (once: safe to repeat)
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: escalate task3"
G=http://192.168.0.11:3000/api/v1
U=you:you-lab-pw1   # the lab's test account for you
if ! curl --max-time 20 --retry 3 -sf -u $U "$G/repos/netops/ops/issues?type=issues&state=all&labels=handover&created_by=you&limit=50" | jq -e 'length > 0' >/dev/null; then
  lid=$(curl --max-time 20 --retry 3 -sf -u $U "$G/repos/netops/ops/labels?limit=50" | jq '[.[] | select(.name == "handover") | .id]')
  body=$(printf '## Open\n- %s\n- the escalation drill page: escalated to jo, still unacknowledged\n\n## Watch\n- edge2 to isp2: a BGPPeerDown is a ticket, not a page\n\n## Done this shift\n- routes by severity, escalation to jo then lee\n' \
    "$(curl --max-time 20 --retry 3 -sf -u $U "$G/repos/netops/ops/issues?type=issues&state=open&labels=alert&limit=1" | jq -r '.[0] | if . then "#\(.number) \(.title)" else "no open alert tickets" end')")
  curl --max-time 20 --retry 3 -sf -u $U -H 'Content-Type: application/json' -X POST "$G/repos/netops/ops/issues" \
    -d "$(jq -n --arg b "$body" --argjson l "$lid" '{title: "Handover: you to jo", body: $b, labels: $l}')" | jq -r '"#\(.number) \(.title)"'
fi

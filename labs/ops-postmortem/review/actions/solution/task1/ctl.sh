#!/bin/bash
# Reference solution, task 1 of pm-review-actions: the postmortem's actions as issues in netops/ops, each with the
# label action and one kind: label, an assignee, a due date and the postmortem's number. Safe to run twice: an
# action whose title is already there is not opened again.
echo "solution: pm-review-actions, task 1/3 (ctl.sh on ctl)"
set -euo pipefail
T=$(cat /root/.config/gitea/token)
api() {  # one Gitea API call; a refused call (HTTP 400 or more) prints the reply and fails
  local m=$1 p=$2 out code; shift 2
  out=$(curl -sS --max-time 20 --retry 3 -w "\n%{http_code}" -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "http://git:3000/api/v1/repos/netops/ops$p" "$@") || { echo "api $m $p: no answer from Gitea" >&2; return 1; }
  code=${out##*$'\n'}; out=${out%$'\n'*}
  [ "$code" -lt 400 ] || { echo "api $m $p: HTTP $code: $out" >&2; return 1; }
  printf "%s\n" "$out"
}
for i in $(seq 200); do pm=$(api GET "/issues?type=issues&state=all&labels=postmortem" 2>/dev/null | jq -r '.[0].number // empty') || true; [ -n "$pm" ] && break; [ $i = 200 ] && { echo "solution: gave up waiting after about 400 s (see the line above)" >&2; exit 1; }; sleep 2; done
id() { api GET "/labels?limit=50" | jq "[.[] | select(.name == \"$1\" or .name == \"$2\") | .id]"; }
due=$(date -u -d '+14 days' +%Y-%m-%dT00:00:00Z)
open() { # open TITLE KIND ASSIGNEE BODY
  api GET "/issues?type=issues&state=all&labels=action&limit=50" | jq -e --arg t "$1" 'any(.[]; .title == $t)' >/dev/null && return
  api POST /issues -d "$(jq -n --arg t "$1" --argjson l "$(id action "kind:$2")" --arg a "$3" --arg d "$due" --arg b "$4 From the postmortem #$pm." \
    '{title: $t, body: $b, labels: $l, assignees: [$a], due_date: $d}')" | jq -r '"#\(.number) \(.title)"'
}
open "Probe from cust1 in every change's checks and rollback trigger" detect you \
  "checks/change-checks.yaml probes only cust2. Add cust1 to precheck, postcheck and rollback_trigger; done when a rehearsal of CHG-1014 rolls back."
open "Refuse a static route to a prefix Copperleaf doesn't own" prevent sam \
  "A check on pull requests to netops/network: a route in routers/*.conf outside 198.51.100.0/24 and the ISP links fails. Done when CHG-1014's diff fails it."
open "No edge changes during peak shopping hours" process lee \
  "A change window rule in the change request template; done when the template and the deploy window say it."

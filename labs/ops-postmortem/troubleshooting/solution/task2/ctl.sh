#!/bin/bash
# Reference solution, ticket 2: the action "Probe from cust1 in the change checks' pre-check and post-check" was closed
# with nothing changed. Reopen it, make the change by a pull request (main of netops/network is protected), rehearse
# CHG-1019 against main's checks to see them stop it, close the action with a comment naming the merged pull request. Safe to run twice: nothing happens when it is already done.
# wait for the lab: the replay closes the second incident last (about eight minutes after the start)
echo "solution: pm-troubleshooting, task 2/3 (ctl.sh on ctl)"
set -euo pipefail
for i in $(seq 600); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && [ -d /root/ops/.git ] && curl -sf --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.config/gitea/token)" "http://git:3000/api/v1/repos/netops/ops/issues?type=issues&state=closed&labels=incident&limit=50" | jq -e 'any(.[]; .title == "Shop down for customers behind isp1, again")' >/dev/null && break; [ $i = 600 ] && { echo "solution: gave up waiting after about 1200 s (see the line above)" >&2; exit 1; }; sleep 2; done
T=$(cat /root/.config/gitea/token)
api() {  # one Gitea API call; a refused call (HTTP 400 or more) prints the reply and fails
  local m=$1 p=$2 out code; shift 2
  out=$(curl -sS --max-time 20 --retry 3 -w "\n%{http_code}" -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "http://git:3000/api/v1/repos/netops/$p" "$@") || { echo "api $m $p: no answer from Gitea" >&2; return 1; }
  code=${out##*$'\n'}; out=${out%$'\n'*}
  [ "$code" -lt 400 ] || { echo "api $m $p: HTTP $code: $out" >&2; return 1; }
  printf "%s\n" "$out"
}
rehearse() {  # the action's end, seen: CHG-1019's merge, rehearsed against main's checks, is stopped and rolled back
  local m
  m=$(git -C /root/network log origin/main --format='%H %s' | awk '/Merge pull request .CHG-1019/ {print $1; exit}')
  netops-deploy edge1 --ref "$m" --rehearse --ticket CHG-1019 || true
}
a=$(api GET "ops/issues?type=issues&state=all&labels=action&limit=50" | jq -r '.[] | select(.title | test("cust1.*pre-check")) | .number' | head -1)
cd /root/network && git checkout -q main && git pull -q
if ! grep -q 'probes: \[cust2, cust1\]' <(sed -n '/^precheck:/,/^rollback_trigger:/p' checks/change-checks.yaml); then
  api PATCH "ops/issues/$a" -d '{"state": "open"}' >/dev/null
  git checkout -q -B you/checks-cust1
  sed -i '/^precheck:/,/^rollback_trigger:/s/probes: \[cust2\]/probes: [cust2, cust1]/' checks/change-checks.yaml
  git commit -qam "checks: probe from cust1 too, in the pre-check and the post-check (netops/ops#$a)"
  git push -q -f -u origin you/checks-cust1
  n=$(api POST network/pulls -d "{\"title\": \"checks: probe from cust1 too\", \"head\": \"you/checks-cust1\", \"base\": \"main\", \"body\": \"Does netops/ops#$a.\"}" | jq -r .number)
  api POST "network/pulls/$n/merge" -d '{"Do": "merge"}' >/dev/null
  git checkout -q main && git pull -q
  rehearse
  api POST "ops/issues/$a/comments" -d "{\"body\": \"Done in netops/network#$n: cust1 is in the pre-check and the post-check on main.\"}" >/dev/null
  api PATCH "ops/issues/$a" -d '{"state": "closed"}' >/dev/null
fi
pm-rehearsed | grep -q '^correct' || rehearse
# the result: both lists before rollback_trigger name cust1, and the rehearsal was stopped
sed -n '/^precheck:/,/^rollback_trigger:/p' checks/change-checks.yaml | tee /dev/stderr | grep -c 'probes: \[cust2, cust1\]' | grep -qx 2
pm-rehearsed | tee /dev/stderr | grep -q '^correct'

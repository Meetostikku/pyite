#!/bin/bash
# Reference solution, task 2: cust1 in the pre-check, the post-check and the rollback trigger, by a pull request
# (main of netops/network is protected). Safe to run twice: nothing happens when main already has it.
echo "solution: pm-review-actions, task 2/3 (ctl.sh on ctl)"
set -euo pipefail
T=$(cat /root/.config/gitea/token)
api() {  # one Gitea API call; a refused call (HTTP 400 or more) prints the reply and fails
  local m=$1 p=$2 out code; shift 2
  out=$(curl -sS --max-time 20 --retry 3 -w "\n%{http_code}" -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "http://git:3000/api/v1/repos/netops/network$p" "$@") || { echo "api $m $p: no answer from Gitea" >&2; return 1; }
  code=${out##*$'\n'}; out=${out%$'\n'*}
  [ "$code" -lt 400 ] || { echo "api $m $p: HTTP $code: $out" >&2; return 1; }
  printf "%s\n" "$out"
}
cd /root/network && git checkout -q main && git pull -q
grep -q 'probes: \[cust2, cust1\]' checks/change-checks.yaml && exit 0
git checkout -q -B you/checks-cust1
sed -i 's/probes: \[cust2\]/probes: [cust2, cust1]/' checks/change-checks.yaml
git commit -qam "checks: probe from cust1 too, in the pre-check, the post-check and the rollback trigger"
git push -q -f -u origin you/checks-cust1
n=$(api POST /pulls -d '{"title": "checks: probe from cust1 too", "head": "you/checks-cust1", "base": "main", "body": "An action of the CHG-1014 postmortem: the checks only probed from cust2."}' | jq -r .number)
api POST "/pulls/$n/merge" -d '{"Do": "merge"}' >/dev/null
git checkout -q main && git pull -q && grep -n cust1 checks/change-checks.yaml

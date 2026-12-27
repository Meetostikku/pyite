#!/bin/bash
# Reference solution, ticket 3: tracker.yaml still selects the retired label action-item; the actions carry action.
# Add action to its labels (action-item stays, for the old ones), push to netops/ops main as you, run the tracker.
# Safe to run twice: nothing changes when action is already there.
# wait for the lab: the replay closes the second incident last (about eight minutes after the start)
echo "solution: pm-troubleshooting, task 3/3 (ctl.sh on ctl)"
set -euo pipefail
for i in $(seq 600); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && [ -d /root/ops/.git ] && curl -sf --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.config/gitea/token)" "http://git:3000/api/v1/repos/netops/ops/issues?type=issues&state=closed&labels=incident&limit=50" | jq -e 'any(.[]; .title == "Shop down for customers behind isp1, again")' >/dev/null && break; [ $i = 600 ] && { echo "solution: gave up waiting after about 1200 s (see the line above)" >&2; exit 1; }; sleep 2; done
cd /root/ops && git checkout -q main && git pull -q
if ! grep -q '^labels: \[.*\baction\b[],]' tracker.yaml; then
  sed -i 's/^labels: \[action-item\]/labels: [action, action-item]/' tracker.yaml
  git commit -qam "tracker: select action, the label the actions carry since the rename (action-item stays for old ones)"
  git push -q origin main
fi
# the result: the tracker lists at least one open action
tools/action-tracker.py | tee /dev/stderr | grep -Eq '^open actions .*: [1-9]'

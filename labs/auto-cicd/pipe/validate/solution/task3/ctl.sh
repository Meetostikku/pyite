# Task 3: main needs validate too; a prefix FRR rejects is stopped by validate
R=/root/routers; for i in $(seq 180); do [ -d $R/.git ] && break; sleep 1; done; cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/routers
api() { m=$1; p=$2; shift 2; curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@"; }
rule='{"rule_name": "main", "enable_push": false, "enable_force_push": false, "required_approvals": 1,
  "dismiss_stale_approvals": true, "block_on_rejected_reviews": true,
  "enable_status_check": true, "status_check_contexts": ["pipeline / lint (pull_request)", "pipeline / validate (pull_request)"]}'
api POST /branch_protections -d "$rule" >/dev/null
api PATCH /branch_protections/main -d "$rule" >/dev/null
git fetch -q origin; git switch -q -C r1-bad-prefix origin/main
sed -i "0,/originate: \[\]/s//originate:\n      - 10.1.1.0\/33/" network.yaml
git commit -qam "r1: announce 10.1.1.0/33"; git push -q -f -u origin r1-bad-prefix
[ -n "$(api GET "/pulls?state=open&limit=50" | jq -r '.[] | select(.head.label == "r1-bad-prefix") | .number')" ] || pr open
git switch -q main

# Task 2: protect main through Gitea's API (a second run changes the existing rule instead)
T=$(cat /root/.config/gitea/token)
rule='{"rule_name": "main", "enable_push": false, "enable_force_push": false, "required_approvals": 1,
       "dismiss_stale_approvals": true, "block_on_rejected_reviews": true}'
curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X POST \
  http://git:3000/api/v1/repos/netops/routers/branch_protections -d "$rule"
curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH \
  http://git:3000/api/v1/repos/netops/routers/branch_protections/main -d "$rule"

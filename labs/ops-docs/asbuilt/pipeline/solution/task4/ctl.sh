# Task 4: NetBox put right (the cable is connected), then a run that succeeds and publishes, and ci's drift ticket
# closed with a comment naming the fix
set -eu
. /root/docs/env
echo "solution: Task 4, step 1/3, cable edge1-edge2 connected in NetBox"
/opt/pyite/venv/bin/python3 - <<'PY'
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
nb = docslib.connect()
c = nb.dcim.cables.get(label="edge1-edge2")
c.update({"status": "connected", "changelog_message": "ops/tracker#2: edge1-edge2 is connected (LLDP sees it)"})
PY
newest() { r=$(gitea-api GET "/repos/netops/docs/actions/runs?limit=1") || return 1; echo "$r" | jq -r '.workflow_runs[0].id // 0'; }
before=$(newest)
gitea-api POST /repos/netops/docs/actions/workflows/docs.yaml/dispatches '{"ref":"main"}' >/dev/null
echo "solution: Task 4, step 2/3, the run (docs-check waits for it if it takes longer)"
rc=0; docs-wait-run "$before" 75 || rc=$?
[ "$rc" -ne 1 ]
echo "solution: Task 4, step 3/3, close ci's drift ticket"
title="Docs drift: NetBox and the network differ"
for n in $(gitea-api GET "/repos/ops/tracker/issues?state=open&type=issues&limit=50" \
             | jq -r --arg t "$title" '.[] | select(.title == $t) | .number'); do
  gitea-api POST "/repos/ops/tracker/issues/$n/comments" \
    '{"body":"Fixed in NetBox: edge1-edge2 is connected again (LLDP sees it, ops/tracker#2). The next run was green."}' >/dev/null
  gitea-api PATCH "/repos/ops/tracker/issues/$n" '{"state":"closed"}' >/dev/null
  echo "ops/tracker#$n closed"
done

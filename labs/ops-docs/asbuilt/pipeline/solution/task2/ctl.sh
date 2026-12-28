# Task 2: a cable changed in NetBox without the network: edge1-edge2 marked planned. The next run must fail.
set -eu
. /root/docs/env
echo "solution: Task 2, step 1/2, cable edge1-edge2 planned in NetBox"
/opt/pyite/venv/bin/python3 - <<'PY'
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
nb = docslib.connect()
c = nb.dcim.cables.get(label="edge1-edge2")
c.update({"status": "planned", "changelog_message": "ops/tracker#2: drill: edge1-edge2 marked planned in NetBox only"})
PY
newest() { r=$(gitea-api GET "/repos/netops/docs/actions/runs?limit=1") || return 1; echo "$r" | jq -r '.workflow_runs[0].id // 0'; }
before=$(newest)
gitea-api POST /repos/netops/docs/actions/workflows/docs.yaml/dispatches '{"ref":"main"}' >/dev/null
echo "solution: Task 2, step 2/2, the run (docs-check waits for it if it takes longer)"
rc=0; docs-wait-run "$before" 90 || rc=$?
[ "$rc" -ne 0 ]   # this run must fail: NetBox and the network disagree

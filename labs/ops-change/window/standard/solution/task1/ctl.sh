# Task 1: CHG-1005, the normal change that makes the edge drain a standard change; /ready, priya approves
set -euo pipefail
echo "solution: chg-window-standard task1: Task 1: CHG-1005, the normal change that makes the edge drain a standard change; /ready, priya appro"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); G=http://git:3000/api/v1/repos
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$G$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
state() { api GET "/ops/tracker/issues/$1" | jq -r .state; }
has() { local r; r=$(api GET "/ops/tracker/issues/$1") || exit 1; jq -e --arg l "$2" '[.labels[].name] | index($l) != null' <<<"$r" >/dev/null; }
# deployed SHA: wait until the deploy job of commit SHA on main has finished
deployed() {
  case ${1:-null} in null) echo "solution: no merge commit to wait for"; exit 1 ;; esac
  for i in $(seq 90); do
    st=$(api GET "/netops/network/commits/$1/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / deploy (push)")] | sort_by(-.id) | .[0].status // "none"') || true
    case $st in success|failure|error) break ;; esac; sleep 3
  done
  [ "$st" = success ] || echo "solution: the deploy of ${1:0:10} ended as ${st:-nothing} (pr runs 2 shows it)"
}
n=$(chg number CHG-1005)
if [ -z "$n" ]; then
  mkdir -p /root/changes/CHG-1005 && cat > /root/changes/CHG-1005/request.md <<'EOF_REQ'
### Why

Every provider maintenance needs an edge drained and restored (OPS-311 was one). The edge-drain workflow does it the same way each time; a full review each time adds nothing.

### What changes

ops/tracker: a second issue form, .gitea/ISSUE_TEMPLATE/standard.yaml (Standard change: edge drain), labels change and chg:standard. netops/network: tools/ticket-approved.py accepts an open ticket labeled chg:standard.

### Risk

low

### Blast radius

shop (web1 and web2, owner priya): a drain moves its traffic to the other edge. The workflow can only drain or restore edge1 or edge2.

### Window

today, outside the shop's busy hours (12:00-14:00 America/Chicago)

### Plan

1. Push the form to ops/tracker
2. Pull request: ticket-approved.py accepts chg:standard; merge
3. Close CHG-1005

### Pre-check

pr checks on the pull request: the gate finds CHG-1005 approved.

### Rollback trigger

Any edge-drain run refused or failed after the change, or probe loss over 5 % for 30 s from cust1 or cust2 (chg-watch).

### Rollback plan

Revert the pull request's merge commit through the pipeline, and remove the form from ops/tracker.

### Post-check

A dry run of edge-drain on a chg:standard ticket prints its plan; the real run passes its approval step.

### Communication

priya and sam on this request.
EOF_REQ
  chg open "CHG-1005 edge drain: a standard change" /root/changes/CHG-1005/request.md change
  sleep 8; n=$(chg number CHG-1005)
fi
[ -n "$n" ] || { echo "solution: no CHG-1005 in ops/tracker"; exit 1; }
if ! has "$n" chg:approved; then
  api GET "/ops/tracker/issues/$n/comments?limit=50" | jq -e 'any(.[]; .user.login == "you" and (.body | test("^/ready\\s*$"; "m")))' >/dev/null || chg comment "$n" /ready
  for i in $(seq 30); do has "$n" chg:approved && break; sleep 2; done
fi
has "$n" change && has "$n" chg:approved ||
  { echo "solution: CHG-1005 (#$n) isn't labeled change and chg:approved after 60 s (is pyite-bots running on git?)"; exit 1; }

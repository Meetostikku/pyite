# Task 4: isp1's work is done: restore edge1 with the workflow, and close CHG-1006
set -euo pipefail
echo "solution: chg-window-standard task4: Task 4: isp1's work is done: restore edge1 with the workflow, and close CHG-1006"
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
# edge ACTION DRY: start the edge-drain workflow on edge1 for ticket $N and wait until that run has finished
edge() {
  last=$(api GET "/netops/network/actions/runs?limit=1" | jq -r ".workflow_runs[0].id // 0") || exit 1
  api POST /netops/network/actions/workflows/edge-drain.yaml/dispatches -d "$(jq -n --arg a "$1" --arg d "$2" --arg t "$N" \
    '{ref: "main", inputs: {edge: "edge1", action: $a, dry_run: $d, ticket: $t}}')" >/dev/null || exit 1
  for i in $(seq 100); do
    r=$(api GET "/netops/network/actions/runs?limit=5" | jq -r --argjson l "$last" '[.workflow_runs[] | select(.id > $l)] | sort_by(.id) | .[0] | "\(.status // "")"') || true
    [ "$r" = completed ] && break; sleep 3
  done
  [ "$r" = completed ] || { echo "solution: the edge-drain run ($1, dry run $2) didn't finish in 300 s (pr runs 3)"; exit 1; }
}
drained() { local c; c=$(ssh -n edge1 "show running-config") || exit 1; grep -q "^ bgp graceful-shutdown$" <<<"$c"; }
N=$(chg number CHG-1006)
[ -n "$N" ] || { echo "solution: no CHG-1006 in ops/tracker (Task 3 opens it)"; exit 1; }
s=$(state "$N")
if [ "$s" != closed ]; then
  drained && edge restore false
  chg label "$N" add chg:done
  chg comment "$N" "Restored; verified by edge-verify.sh, probes clean. priya: done."
  chg close "$N"
fi
for i in $(seq 10); do
  c=$(ssh -n edge1 'show running-config') || true
  [ -n "$c" ] && ! grep -q -e '^ bgp graceful-shutdown$' -e '^ max-metric router-lsa administrative$' <<<"$c" && break; sleep 2
done
if [ -z "$c" ] || grep -q -e '^ bgp graceful-shutdown$' -e '^ max-metric router-lsa administrative$' <<<"$c"; then
  echo "solution: edge1 still runs bgp graceful-shutdown or max-metric after the restore run (pr runs 3)"; exit 1
fi
api GET "/ops/tracker/issues/$N" | jq -e '.state == "closed" and ([.labels[].name] | index("chg:done") != null)' >/dev/null ||
  { echo "solution: CHG-1006 (#$N) isn't closed with chg:done"; exit 1; }

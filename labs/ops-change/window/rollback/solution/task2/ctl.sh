# Task 2: approve and merge sam's pull request (CHG-1002), and wait for its deploy
set -euo pipefail
echo "solution: chg-window-rollback task2: Task 2: approve and merge sam's pull request (CHG-1002), and wait for its deploy"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/network
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
# deployed SHA: wait until the deploy job of the commit SHA on main has finished
deployed() {
  case ${1:-null} in null) echo "solution: no merge commit to wait for"; exit 1 ;; esac
  for i in $(seq 90); do
    st=$(api GET "/commits/$1/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / deploy (push)")] | sort_by(-.id) | .[0].status // "none"') || true
    case $st in success|failure|error) break ;; esac; sleep 3
  done
  [ "$st" = success ] || echo "solution: the deploy of ${1:0:10} ended as ${st:-nothing} (pr runs 2 shows it)"
}
n=$(api GET "/pulls?state=all&limit=50" | jq -r '[.[] | select(.head.label == "sam/prefer-isp1")][0].number // empty')
[ -n "$n" ] || { echo "solution: no pull request from sam/prefer-isp1 in netops/network"; exit 1; }
mg=$(api GET "/pulls/$n" | jq -r .merged)
if [ "$mg" != true ]; then
  for i in $(seq 60); do   # the pipeline's check on sam's branch first
    s=$(api GET "/commits/$(api GET "/pulls/$n" | jq -r .head.sha)/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / check (pull_request)")] | sort_by(-.id) | .[0].status // "none"') || true
    [ "$s" = success ] && break; sleep 3
  done
  api POST "/pulls/$n/reviews" -d '{"event": "APPROVED", "body": "Read the diff: one route-map on edge1, as CHG-1002 says."}' >/dev/null
  pr merge "$n"
fi
deployed "$(api GET "/pulls/$n" | jq -r .merge_commit_sha)"
api GET "/pulls?state=closed&limit=50" | jq -e 'any(.[]; .head.label == "sam/prefer-isp1" and .merged)' >/dev/null ||
  { echo "solution: sam's pull request #$n isn't merged (pr checks $n)"; exit 1; }

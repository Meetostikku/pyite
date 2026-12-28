# Task 1: the pre-check of CHG-1001: a snapshot of the network before the work, posted on the change request
set -euo pipefail
echo "solution: chg-window-precheck task1: Task 1: the pre-check of CHG-1001: a snapshot of the network before the work, posted on the change r"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
num() { api GET "/issues?state=all&type=issues&limit=50" | jq -r --arg p "$1" '[.[] | select(.title | startswith($p))][0].number // empty'; }
said() { local r; r=$(api GET "/issues/$1/comments?limit=50") || exit 1; jq -e --arg re "$2" 'any(.[]; .user.login == "you" and (.body | test($re)))' <<<"$r" >/dev/null; }
n=$(num CHG-1001); [ -n "$n" ] || { echo "solution: no CHG-1001 in ops/tracker"; exit 1; }
# once only: taken again after the fix (Task 4), it would no longer show the fault this task is about
said $n '^\*\*pre-check\*\*' || chg-check pre CHG-1001
chg-watch --once || true   # exit 3: over the trigger, which cust2 is in this task
ssh -n edge2 'show bgp summary'
r=$(api GET "/issues/$n/comments?limit=50")
jq -e 'any(.[]; .user.login == "you" and (.body | startswith("**pre-check**")) and (.body | contains("100.64.2.0 (isp2)")))' <<<"$r" >/dev/null ||
  { echo "solution: no pre-check of yours on #$n that shows edge2's session to 100.64.2.0 (isp2) not Established"; exit 1; }

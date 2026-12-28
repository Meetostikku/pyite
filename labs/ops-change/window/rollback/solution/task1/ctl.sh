# Task 1: CHG-1002's pre-check, /go, and the window open (chg:in-progress)
set -euo pipefail
echo "solution: chg-window-rollback task1: Task 1: CHG-1002's pre-check, /go, and the window open (chg:in-progress)"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
n=$(chg number CHG-1002); [ -n "$n" ] || { echo "solution: no CHG-1002 in ops/tracker"; exit 1; }
[ -s /root/changes/CHG-1002/pre.json ] || chg-check pre CHG-1002
api GET "/issues/$n/comments?limit=50" | jq -e 'any(.[]; .user.login == "you" and (.body | test("^/go\\b"; "m")))' >/dev/null ||
  chg comment "$n" "/go: pre-check clean (pre.json attached). Merging sam's pull request now; watching chg-watch."
st=$(api GET "/issues/$n" | jq -r .state)
if [ "$st" = open ]; then chg label "$n" add chg:in-progress; fi
[ -s /root/changes/CHG-1002/pre.json ] || { echo "solution: no pre-check (/root/changes/CHG-1002/pre.json)"; exit 1; }
api GET "/issues/$n/comments?limit=50" | jq -e 'any(.[]; .user.login == "you" and (.body | test("^/go\\b"; "m")))' >/dev/null ||
  { echo "solution: no /go of yours on #$n"; exit 1; }

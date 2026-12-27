# Task 2: no-go, with the reason, on CHG-1001
set -euo pipefail
echo "solution: chg-window-precheck task2: Task 2: no-go, with the reason, on CHG-1001"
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
said $n '^/no-go\s' || chg comment $n "/no-go edge2's BGP session to isp2 is down (Idle, Admin) and cust2 loses probes: a fault from before CHG-1001. Fixing it under its own ticket first."
said $n '^/no-go\s+\S' || { echo "solution: no /no-go of yours, with a reason, on #$n"; exit 1; }

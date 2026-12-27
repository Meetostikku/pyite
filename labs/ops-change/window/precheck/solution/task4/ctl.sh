# Task 4: a clean pre-check once the customers have had a minute without loss, then go
set -euo pipefail
echo "solution: chg-window-precheck task4: Task 4: a clean pre-check once the customers have had a minute without loss, then go"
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
for i in $(seq 30); do chg-watch --for 60 --once && break; sleep 5; done
jq -e 'all(.bgp[]; .state == "Established") and all(.ospf[]; .state == "Full")' /root/changes/CHG-1001/pre.json >/dev/null 2>&1 || chg-check pre CHG-1001
said $n '^/go\b' || chg comment $n "/go pre-check clean (OPS-312 fixed edge2's session to isp2). Starting CHG-1001 in its window."
jq -e '(.bgp | length) >= 4 and all(.bgp[]; .state == "Established") and all(.ospf[]; .state == "Full")' /root/changes/CHG-1001/pre.json >/dev/null || {
  echo "solution: the saved pre-check isn't clean (BGP sessions not Established, OSPF adjacencies not Full):"
  jq -c '[.bgp[] | select(.state != "Established")], [.ospf[] | select(.state != "Full")]' /root/changes/CHG-1001/pre.json; exit 1; }
said $n '^/go\b' || { echo "solution: no /go of yours on #$n"; exit 1; }

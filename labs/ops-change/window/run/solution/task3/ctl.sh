# Task 3: restore core2 (undrain), wait for the traffic and a minute under the trigger, then the post-check
set -euo pipefail
echo "solution: chg-window-run task3: Task 3: restore core2 (undrain), wait for the traffic and a minute under the trigger, then the post-check"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
num() { api GET "/issues?state=all&type=issues&limit=50" | jq -r --arg p "$1" '[.[] | select(.title | startswith($p))][0].number // empty'; }
has() { local r; r=$(api GET "/issues/$1") || exit 1; jq -e --arg l "$2" '[.labels[].name] | index($l) != null' <<<"$r" >/dev/null; }
said() { local r; r=$(api GET "/issues/$1/comments?limit=50") || exit 1; jq -e --arg re "$2" 'any(.[]; .user.login == "you" and (.body | test($re)))' <<<"$r" >/dev/null; }
drained() { local c; c=$(ssh -n core2 "show running-config") || exit 1; grep -q "^ max-metric router-lsa administrative$" <<<"$c"; }
# hop: edge2's next-hop interface for web1's LAN
hop() { ssh -n edge2 "show ip route 198.51.100.0/26 json" | jq -r '[."198.51.100.0/26"[]? | select(.selected) | .nexthops[] | select(.active) | .interfaceName] | join(",")'; }
n=$(num CHG-1001); D=/root/changes/CHG-1001; mkdir -p $D
[ -n "$n" ] || { echo "solution: no CHG-1001 in ops/tracker"; exit 1; }
st=$(api GET /issues/$n | jq -r .state)
drained && ssh -n core2 'configure terminal
router ospf
 no max-metric router-lsa administrative
end'
for i in $(seq 30); do [ "$(hop)" = eth5 ] && break; sleep 1; done
ssh -n edge2 'show ip route 198.51.100.0/26'
for i in $(seq 30); do chg-watch --for 60 --once && break; sleep 5; done
jq -e 'any(.ospf[]; .router == "core2" and .neighbor == "10.255.0.2" and .interface == "eth5") and (.drained.core2 | length == 0)' $D/post.json >/dev/null 2>&1 ||
  chg-check post CHG-1001
if drained; then echo "solution: core2 still runs max-metric router-lsa administrative"; exit 1; fi
jq -e 'any(.ospf[]; .router == "core2" and .neighbor == "10.255.0.2" and .interface == "eth5" and .state == "Full") and (.drained.core2 | length == 0)' $D/post.json >/dev/null ||
  { echo "solution: the post-check in $D/post.json doesn't show core2's adjacency to edge2 Full on eth5 with core2 undrained"; exit 1; }

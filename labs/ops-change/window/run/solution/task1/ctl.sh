# Task 1: open the window (chg:in-progress, priya told), drain core2, wait until edge2 sends web1's traffic via edge1, record it
set -euo pipefail
echo "solution: chg-window-run task1: Task 1: open the window (chg:in-progress, priya told), drain core2, wait until edge2 sends web1's tr"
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
# once the window is over (post-check taken, or CHG-1001 closed) this step must not drain core2 again
if [ "$st" = open ] && [ ! -s $D/post.json ]; then
  has $n chg:in-progress || chg label $n add chg:in-progress
  said $n '^Window open' || chg comment $n "Window open: draining core2 now. priya, I'll tell you when it closes."
  ssh -n edge2 'show ip route 198.51.100.0/26'
  drained || ssh -n core2 'configure terminal
router ospf
 max-metric router-lsa administrative
end'
  for i in $(seq 30); do [ "$(hop)" = eth4 ] && break; sleep 1; done
  ssh -n edge2 'show ip route 198.51.100.0/26'
  grep -q '^- drained: .*core2 (ospf max-metric' $D/drained.txt 2>/dev/null || chg-check show | tee $D/drained.txt
  chg-watch --once || true   # exit 3: over the trigger; the next tasks watch it
fi
grep -q '^- drained: .*core2 (ospf max-metric' $D/drained.txt 2>/dev/null ||
  { echo "solution: no snapshot with core2 drained in $D/drained.txt"; exit 1; }
api GET "/issues/$n/timeline?limit=100" | jq -e 'any(.[]; .type == "label" and .label.name == "chg:in-progress")' >/dev/null ||
  { echo "solution: #$n was never labeled chg:in-progress"; exit 1; }

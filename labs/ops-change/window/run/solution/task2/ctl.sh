# Task 2: the edge2-core2 link on eth5 at both ends, through a pull request for CHG-1001; wait for the adjacency
set -euo pipefail
echo "solution: chg-window-run task2: Task 2: the edge2-core2 link on eth5 at both ends, through a pull request for CHG-1001; wait for the"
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
G=http://git:3000/api/v1/repos/netops/network
gapi() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$G$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
cd /root/network && git switch -q main && git fetch -q origin && git reset -q --hard origin/main
if ! grep -q '^interface eth5$' routers/core2.conf; then
  b=chg-1001-core2-eth5
  git switch -q -C $b origin/main
  python3 - <<'PY'
import re
from pathlib import Path
def sub1(s, old, new, f):
    # replace the block that starts at the beginning of a line, exactly once: a plain replace would also hit
    # longer lines such as " passive-interface eth4" (#1687)
    out, n = re.subn("^" + re.escape(old), lambda m: new, s, count=1, flags=re.M)
    if n != 1: raise SystemExit(f"solution: {f}: no line starting {old.splitlines()[0]!r}")
    return out
ospf = " ip ospf network point-to-point\n ip ospf hello-interval 1\n ip ospf dead-interval 4\n ip ospf area 0\n"
c = Path("routers/core2.conf"); s = c.read_text()
s = sub1(s, "interface eth2\n description edge2\n ip address 10.0.0.3/31\n" + ospf,
         "interface eth2\n description retired by CHG-1001: facilities pull the optic\n", c)
s = sub1(s, "interface eth4\n", "interface eth5\n description edge2 (CHG-1001)\n ip address 10.0.0.3/31\n" + ospf + "!\ninterface eth4\n", c)
c.write_text(s)
e = Path("routers/edge2.conf"); s = e.read_text()
s = sub1(s, "interface eth3\n description core2\n ip address 10.0.0.2/31\n" + ospf,
         "interface eth3\n description retired by CHG-1001: facilities pull the optic\n", e)
s = sub1(s, "interface eth5\n description spare: second port to core2 (patched for CHG-1001)\n",
         "!\ninterface eth5\n description core2 (CHG-1001)\n ip address 10.0.0.2/31\n" + ospf, e)
e.write_text(s)
PY
  git diff --stat
  git commit -qam "core2, edge2: the edge2-core2 link on eth5 (CHG-1001)"
  p=$(gapi GET "/pulls?state=open&limit=50" | jq -r --arg b $b '[.[] | select(.head.ref == $b)][0].number // empty')
  if [ -n "$p" ]; then git push -q -f origin $b; else p=$(pr open "core2: uplink to edge2 on eth5 (CHG-1001)" $n | sed -n 's/^#\([0-9]*\).*/\1/p'); fi
  pr checks $p
  pr merge $p
  git switch -q main && git fetch -q origin && git reset -q --hard origin/main
fi
# the push run deploys edge2 and core2; wait for the adjacency on eth5
for i in $(seq 90); do
  ssh -n core2 'show ip ospf neighbor json' | jq -e '[.neighbors["10.255.0.2"][]? | select((.ifaceName // "" | startswith("eth5")) and (.nbrState // "" | startswith("Full")))] | length > 0' >/dev/null && break
  sleep 2
done
pr runs 2
ssh -n core2 'show ip ospf neighbor'
ssh -n core2 'show ip ospf neighbor json' | jq -e '[.neighbors["10.255.0.2"][]? | select((.ifaceName // "" | startswith("eth5")) and (.nbrState // "" | startswith("Full")))] | length > 0' >/dev/null ||
  { echo "solution: core2's neighbor edge2 (10.255.0.2) isn't Full on eth5 after 180 s (pr runs 2: did the deploy succeed?)"; exit 1; }
c=$(ssh -n edge2 'show running-config')
if awk '/^interface eth3$/ {f = 1; next} f && /^(exit|!|interface )/ {f = 0} f' <<<"$c" | grep 'ip address' >/dev/null; then
  echo "solution: edge2 eth3 still has an address"; exit 1
fi

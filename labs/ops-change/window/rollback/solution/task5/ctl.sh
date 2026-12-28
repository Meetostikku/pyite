# Task 5: CHG-1004 (the shop's two /26s to isp1) approved, pre-check and /go, merged and deployed; the trigger fires
set -euo pipefail
echo "solution: chg-window-rollback task5: Task 5: CHG-1004 approved, pre-check and /go, merged and deployed; the trigger fires"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); A=http://git:3000/api/v1/repos
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$A$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
deployed() {
  case ${1:-null} in null) echo "solution: no merge commit to wait for"; exit 1 ;; esac
  for i in $(seq 40); do
    st=$(api GET "/netops/network/commits/$1/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / deploy (push)")] | sort_by(-.id) | .[0].status // "none"') || true
    case $st in success|failure|error) break ;; esac; sleep 2
  done
  [ "$st" = success ] || echo "solution: the deploy of ${1:0:10} ended as ${st:-nothing} (pr runs 2 shows it)"
}
D=/root/changes/CHG-1004; mkdir -p $D
n=$(chg number CHG-1004)
if [ -z "$n" ]; then
  W="$(date -u +%F) $(date -u +%H):00-$(date -u -d '+1 hour' +%H):00 UTC"
  cat > $D/request.md <<EOF_REQ
### Why

isp1's transit is the cheaper one (lee, contract review), and CHG-1002 showed that moving the replies is not the way. This moves the traffic coming in: the rest of the Internet follows the longest match, so the shop's two /26s announced to isp1 only draw the traffic toward the shop through isp1.

### What changes

edge1: network 198.51.100.0/26 and 198.51.100.64/26 in BGP, and ISP-OUT permits 198.51.100.0/24 le 26, so edge1 announces the /24 and the two /26s to isp1. edge2 and isp2 are unchanged. routers/edge1.conf in netops/network, deployed by the pipeline.

### Risk

low

### Blast radius

shop (web1 and web2, owner priya): its traffic from the Internet comes in by edge1.

### Window

$W

### Plan

1. chg-check pre CHG-1004; /go only if it is clean
2. Pull request: the two network lines and ISP-OUT on edge1; merge; the pipeline deploys edge1
3. Watch chg-watch and chg-check show for 2 minutes
4. chg-check post CHG-1004

### Pre-check

chg-check pre: every OSPF adjacency Full, every BGP session Established, probe loss 0 % from cust1 and cust2.

### Rollback trigger

Probe loss over 5 % for 30 s from cust1 or cust2 (chg-watch), or any BGP session to an ISP down (chg-check show).

### Rollback plan

Revert the pull request's merge commit through the pipeline (about 2 minutes), then chg-check post again.

### Post-check

chg-check post: the same sessions and adjacencies as the pre-check; isp1 sends the shop's traffic to edge1.

### Communication

priya before the window, at go and at the end; the shop team's channel if it rolls back.
EOF_REQ
  chg open "CHG-1004 edge1: announce the shop's two /26s to isp1" $D/request.md change
  sleep 8; n=$(chg number CHG-1004)
fi
[ -n "$n" ] || { echo "solution: no CHG-1004 in ops/tracker"; exit 1; }
lab() { api GET "/ops/tracker/issues/$n" | jq -e --arg l "$1" '[.labels[].name] | index($l) != null' >/dev/null; }
if ! lab chg:approved; then
  api GET "/ops/tracker/issues/$n/comments?limit=50" | jq -e 'any(.[]; .user.login == "you" and (.body | test("^/ready\\s*$"; "m")))' >/dev/null || chg comment "$n" /ready
  for i in $(seq 30); do lab chg:approved && break; sleep 2; done
fi
lab chg:approved || { echo "solution: priya didn't approve CHG-1004 (#$n) within 60 s"; exit 1; }
st=$(api GET "/ops/tracker/issues/$n" | jq -r .state)
[ "$st" = open ] || { echo "solution: CHG-1004 (#$n) is closed already"; exit 0; }
[ -s $D/pre.json ] || chg-check pre CHG-1004
api GET "/ops/tracker/issues/$n/comments?limit=50" | jq -e 'any(.[]; .user.login == "you" and (.body | test("^/go\\b"; "m")))' >/dev/null ||
  chg comment "$n" "/go: pre-check clean (pre.json attached). Merging the pull request now; watching chg-watch and chg-check show."
lab chg:in-progress || chg label "$n" add chg:in-progress
cd /root/network && git switch -q main && git fetch -q origin && git reset -q --hard origin/main
b=chg-1004-site-prefixes
m=$(api GET "/netops/network/pulls?state=closed&limit=50" | jq -r --arg b $b '[.[] | select(.head.ref == $b and .merged)][0].merge_commit_sha // empty')
if [ -z "$m" ]; then
  git switch -q -C $b origin/main
  python3 - <<'PY'
import re
from pathlib import Path
p = Path("routers/edge1.conf"); s = p.read_text()
def sub1(s, old, new):
    out, k = re.subn("^" + re.escape(old), lambda m: new, s, count=1, flags=re.M)
    if k != 1: raise SystemExit(f"solution: edge1.conf: no line starting {old!r}")
    return out
s = sub1(s, "ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24\n", "ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24 le 26\n")
s = sub1(s, "  network 198.51.100.0/24\n", "  network 198.51.100.0/24\n  network 198.51.100.0/26\n  network 198.51.100.64/26\n")
p.write_text(s)
PY
  git commit -qam "edge1: announce the shop's two /26s to isp1 (CHG-1004)"
  p=$(api GET "/netops/network/pulls?state=open&limit=50" | jq -r --arg b $b '[.[] | select(.head.ref == $b)][0].number // empty')
  if [ -n "$p" ]; then git push -q -f origin $b; else p=$(pr open "edge1: the shop's two /26s to isp1 (CHG-1004)" "$n" | sed -n 's/^#\([0-9]*\).*/\1/p'); fi
  pr merge "$p"
  git switch -q main && git fetch -q origin && git reset -q --hard origin/main
  m=$(api GET "/netops/network/pulls/$p" | jq -r .merge_commit_sha)
  deployed "$m"
fi
for i in $(seq 20); do
  s=$(ssh -n edge1 'show bgp summary json' | jq -r '.ipv4Unicast.peers["100.64.1.0"].state // "none"') || true
  [ "$s" != Established ] && break; sleep 2
done
chg-check show || true
ssh -n edge1 'show bgp neighbor 100.64.1.0' | grep -i -e 'BGP state' -e 'Last reset' || true

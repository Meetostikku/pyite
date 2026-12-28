# Task 7: CHG-1008 (isp2's maintenance, a standard change) and CHG-1009 (edge2 eth2's description) in overlapping
# windows; CHG-1009's pull request, which the change gate refuses
set -euo pipefail
echo "solution: chg-window-standard task7: Task 7: CHG-1008 and CHG-1009 in overlapping windows; the gate refuses CHG-1009's pull request"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); A=http://git:3000/api/v1/repos
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$A$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
# check P: the newest state of the pipeline's check on pull request P's head, once it has finished (or "none" after 90 s)
check() {
  local h s; h=$(api GET "/netops/network/pulls/$1" | jq -r .head.sha)
  for i in $(seq 45); do
    s=$(api GET "/netops/network/commits/$h/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / check (pull_request)")] | sort_by(-.id) | .[0].status // "none"') || true
    case $s in success|failure|error) break ;; esac; sleep 2
  done
  echo "${s:-none}"
}
D=$(date -u -d tomorrow +%F); mkdir -p /root/changes/CHG-1009
e=$(chg number CHG-1008)
if [ -z "$e" ]; then
  printf '### Edge\n\nedge2\n\n### Why\n\nisp2 maintenance on the edge2 circuit (their notice: tomorrow 02:00-04:00 UTC).\n\n### Window\n\n%s 02:00-04:00 UTC\n\n### Rollback trigger\n\nProbe loss over 5 %% for 30 s from cust1 or cust2 (chg-watch): restore at once.\n' "$D" > /root/changes/CHG-1008.md
  chg open "CHG-1008 edge2: drain for isp2's maintenance" /root/changes/CHG-1008.md change chg:standard
fi
n=$(chg number CHG-1009)
if [ -z "$n" ]; then
  cat > /root/changes/CHG-1009/request.md <<EOF_REQ
### Why

lee's naming scheme: every interface that faces a circuit names the circuit. edge2 eth2 is the isp2 circuit ISP2-7781.

### What changes

edge2: the description of eth2, to "isp2 (AS64512) - circuit ISP2-7781". Nothing else: no address, no BGP line. routers/edge2.conf in netops/network.

### Risk

low

### Blast radius

shop (web1 and web2, owner priya): edge2 is in its depends_on. A description has no effect on forwarding; the diff is read for anything else.

### Window

$D 03:00-04:00 UTC

### Plan

1. Pull request: the one description line; merge in the window; the pipeline deploys edge2
2. ssh edge2 'show interface eth2' shows the new description

### Pre-check

chg-check show: every BGP session Established.

### Rollback trigger

Probe loss over 5 % for 30 s from cust1 or cust2 (chg-watch), or any BGP session to an ISP down (chg-check show).

### Rollback plan

Revert the merge commit through the pipeline.

### Post-check

The description on edge2 eth2; chg-check show as before.

### Communication

priya on this request.
EOF_REQ
  chg open "CHG-1009 edge2: the isp2 circuit id on eth2" /root/changes/CHG-1009/request.md change
  sleep 8; n=$(chg number CHG-1009)
fi
[ -n "$n" ] || { echo "solution: no CHG-1009 in ops/tracker"; exit 1; }
lab() { api GET "/ops/tracker/issues/$n" | jq -e --arg l "$1" '[.labels[].name] | index($l) != null' >/dev/null; }
if ! lab chg:approved; then
  api GET "/ops/tracker/issues/$n/comments?limit=50" | jq -e 'any(.[]; .user.login == "you" and (.body | test("^/ready\\s*$"; "m")))' >/dev/null || chg comment "$n" /ready
  for i in $(seq 30); do lab chg:approved && break; sleep 2; done
fi
lab chg:approved || { echo "solution: priya didn't approve CHG-1009 (#$n) within 60 s"; exit 1; }
b=chg-1009-edge2-eth2
p=$(api GET "/netops/network/pulls?state=all&limit=50" | jq -r --arg b $b '[.[] | select(.head.ref == $b)][0].number // empty')
if [ -z "$p" ]; then
  cd /root/network && git switch -q main && git fetch -q origin && git reset -q --hard origin/main
  git switch -q -C $b origin/main
  sed -i 's|^ description isp2 (AS64512)$| description isp2 (AS64512) - circuit ISP2-7781|' routers/edge2.conf
  grep -q 'circuit ISP2-7781' routers/edge2.conf || { echo "solution: edge2.conf: no description isp2 (AS64512) line"; exit 1; }
  git commit -qam "edge2: the isp2 circuit id on eth2 (CHG-1009)"
  p=$(pr open "edge2: the isp2 circuit id on eth2 (CHG-1009)" "$n" | sed -n 's/^#\([0-9]*\) .*/\1/p')
  git switch -q main
fi
s=$(check "$p"); echo "pull request #$p: check $s"
pr checks "$p"

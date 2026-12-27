# Ticket 2 (OPS-421): the freeze calendar fixed through its own approved change request (CHG-1013), then
set -euo pipefail
echo "solution: chg-troubleshooting task2: Ticket 2 (OPS-421): the freeze calendar fixed through its own approved change request (CHG-1013), th"
# sam's CHG-1012 pull request brought up to date with main, reviewed by you and merged
R=/root/network; for i in $(seq 180); do [ -d $R/.git ] && [ -s ~/.config/gitea/token ] && break; sleep 1; done
[ -d $R/.git ] && [ -s ~/.config/gitea/token ] || { echo "solution: no $R clone or Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/network
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
# ship MESSAGE CHG#: commit the change on this branch, push it, open (or reuse) its pull request into main naming
# the change request, merge it once sam approved it and the check is green
ship() {
  b=$(git rev-parse --abbrev-ref HEAD); git add -A
  git diff --cached --quiet || git commit -qm "$1"
  if [ "$(git rev-list --count origin/main..HEAD)" -gt 0 ]; then
    git push -q -f -u origin "$b"
    pn=$(api GET "/pulls?state=open&limit=50" | jq -r --arg b "$b" '[.[] | select(.head.ref == $b)][0].number // empty')
    [ -n "$pn" ] || pn=$(pr open "$1" "$2" | sed -n 's/^#\([0-9]*\).*/\1/p')
    pr merge "$pn"
  fi
  git switch -q main; git fetch -q origin; git reset -q --hard origin/main
}
# 1. CHG-1013: a change request for the calendar fix; sam reads it, /ready, priya approves it
n=$(chg number CHG-1013)
if [ -z "$n" ]; then
  cat > /tmp/chg-1013.md <<'MD'
### Why

The gate refuses every approved change (CHG-1012 first): change/freeze.yaml holds last week's Holiday sale week freeze with an end date a year too late, so the gate thinks the freeze is still on.

### What changes

netops/network change/freeze.yaml: the end of the Holiday sale week freeze gets its year back. No router changes.

### Risk

low

### Blast radius

The pipeline's change gate, for every change; no service's traffic. The Year-end peak freeze stays as it is.

### Window

Now, outside the shop's busy hours (12:00-14:00 America/Chicago)

### Plan

1. A pull request with the corrected end date (Change: this request)
2. Its check: the gate passes on the corrected calendar; sam reviews it
3. Merge; the deploy run's gate passes

### Pre-check

pr checks on CHG-1012's pull request: REFUSED by the Holiday sale week freeze.

### Rollback trigger

The gate lets a normal change through inside the Year-end peak freeze, or a router changes on the deploy (0 lines changed expected): revert the pull request.

### Rollback plan

Revert the merge commit through the pipeline.

### Post-check

The freeze calendar on main has no freeze on now; CHG-1012's pull request passes the gate once it is up to date with main.

### Communication

sam (OPS-421) and lee, who keeps the calendar.
MD
  chg open "CHG-1013 netops/network: the Holiday sale week freeze's end date" /tmp/chg-1013.md change >/dev/null
  n=$(chg number CHG-1013)
fi
[ -n "$n" ] || { echo "solution: no CHG-1013 in ops/tracker"; exit 1; }
A="Authorization: token $T"; TR=http://git:3000/api/v1/repos/ops/tracker
# tapi: api, for ops/tracker
tapi() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$TR$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
approved() { local r; r=$(tapi GET "/issues/$n") || exit 1; jq -e '[.labels[].name] | index("chg:approved")' <<<"$r" >/dev/null; }
if ! approved; then
  sleep 8; chg comment "$n" "/ready" >/dev/null
  for i in $(seq 60); do approved && break; sleep 2; done
fi
approved || { echo "solution: priya never approved CHG-1013 (#$n): is pyite-bots running on git? journalctl -u pyite-bots"; exit 1; }
# 2. the fix: the end of the freeze that is a year longer than it can be gets its year back
git fetch -q origin; git switch -q -C fix-freeze-end origin/main
python3 - <<'PY'
import datetime, re
p = "change/freeze.yaml"
s = open(p).read()
def t(v):
    return datetime.datetime.fromisoformat(v.replace("Z", "+00:00"))
def fix(m):
    start, end = m.group(2), m.group(4)
    if t(end) - t(start) > datetime.timedelta(days=300):
        end = str(int(end[:4]) - 1) + end[4:]
    return m.group(1) + start + m.group(3) + end + m.group(5)
s = re.sub(r'(start: ")([^"]+)("\n\s*end: ")([^"]+)(")', fix, s)
open(p, "w").write(s)
PY
ship "freeze: the Holiday sale week freeze ends in its own year" "$n"
# 3. sam's pull request: up to date with main (its check reads that commit's calendar), approved by you, merged
p=$(api GET "/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.ref == "sam/edge2-circuit-id")][0].number // empty')
if [ -n "$p" ]; then
  git fetch -q origin
  git merge-base --is-ancestor origin/main origin/sam/edge2-circuit-id || api POST "/pulls/$p/update?style=merge" >/dev/null
  sleep 3
  api POST "/pulls/$p/reviews" -d '{"event": "APPROVED", "body": "Read the diff: a description on edge2 eth2, as CHG-1012 says. Approved."}' >/dev/null
  pr merge "$p"
fi
for i in $(seq 90); do ssh -n edge2 'show running-config' | grep -q 'circuit ISP2-MB-40117' && break; sleep 2; done
git fetch -q origin
git show origin/main:change/freeze.yaml | grep 'Year-end peak' >/dev/null || { echo "solution: main's change/freeze.yaml has no Year-end peak freeze"; exit 1; }
api GET "/pulls?state=closed&limit=50" | jq -e '[.[] | select(.head.ref == "sam/edge2-circuit-id" and .merged)] | length > 0' >/dev/null ||
  { echo "solution: sam's pull request (sam/edge2-circuit-id) isn't merged"; exit 1; }
c=$(ssh -n edge2 'show running-config')
grep -F ' description isp2 (AS64512) - circuit ISP2-MB-40117' <<<"$c" >/dev/null ||
  { echo "solution: edge2 doesn't run CHG-1012's description 180 s after the merge (pr runs: did its deploy pass the gate?)"; exit 1; }
# 4. OPS-421: sam's answer, then close it
o=$(chg number OPS-421); [ -n "$o" ] || { echo "solution: no OPS-421 in ops/tracker"; exit 1; }
if [ "$(tapi GET "/issues/$o" | jq -r .state)" = open ]; then
  chg comment "$o" "Found it: the gate read change/freeze.yaml on your branch and found the Holiday sale week freeze still on, because its end date was a year late. Fixed through CHG-1013 (its own pull request, reviewed and approved), then brought your branch up to date with main so its check read the fixed calendar. Reviewed and merged your pull request; the deploy put the circuit id on edge2 eth2. The Year-end peak freeze is unchanged." >/dev/null
  chg close "$o" >/dev/null
fi

# Ticket 3 (OPS-422): CHG-1011's rollback finished: its remaining commit reverted through the pipeline, a post-check,
set -euo pipefail
echo "solution: chg-troubleshooting task3: Ticket 3 (OPS-422): CHG-1011's rollback finished: its remaining commit reverted through the pipeline"
# CHG-1011 closed as rolled back, and priya's answer on OPS-422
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
n=$(chg number CHG-1011); [ -n "$n" ] || { echo "solution: no CHG-1011 in ops/tracker"; exit 1; }
A="Authorization: token $T"; TR=http://git:3000/api/v1/repos/ops/tracker
# tapi: api, for ops/tracker
tapi() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$TR$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
st=$(tapi GET "/issues/$n" | jq -r .state)
if [ "$st" = open ]; then
  git fetch -q origin; git switch -q -C rollback-chg-1011 origin/main
  if grep -q 'local-preference 200' routers/edge1.conf; then
    c=$(git log --format=%H --grep='^edge1: prefer isp1 for outbound traffic' -1 origin/main)
    git revert --no-edit "$c" >/dev/null
  fi
  ship "Revert CHG-1011's route-map on edge1 (the rest of its rollback)" "$n"
  for i in $(seq 90); do
    c=$(ssh -n edge1 'show running-config') || true
    [ -n "$c" ] && ! grep -q 'local-preference 200' <<<"$c" && break; sleep 2
  done
  for i in $(seq 30); do
    h=$(ssh -n edge2 'show ip route 192.0.2.0/24 json' | jq -r '."192.0.2.0/24"[0].nexthops[0].ip // empty') || true
    [ "$h" = 100.64.2.0 ] && break; sleep 2
  done
  chg-check post CHG-1011 </dev/null >/dev/null
  chg comment "$n" "Rollback finished: both of CHG-1011's commits are reverted on main and deployed (OPS-422). edge1 runs without the route-map; cust2's answers leave through edge2 again. Post-check attached." >/dev/null
  chg label "$n" rm chg:in-progress >/dev/null
  chg label "$n" add chg:rolled-back >/dev/null
  chg close "$n" >/dev/null
fi
c=$(ssh -n edge1 'show running-config')
if grep -q 'local-preference 200' <<<"$c"; then echo "solution: edge1 still runs local-preference 200 (pr runs: did the revert's deploy succeed?)"; exit 1; fi
for i in $(seq 30); do
  h=$(ssh -n edge2 'show ip route 192.0.2.0/24 json' | jq -r '."192.0.2.0/24"[0].nexthops[0].ip // empty') || true
  [ "$h" = 100.64.2.0 ] && break; sleep 2
done
[ "$h" = 100.64.2.0 ] || { echo "solution: edge2's best route to 192.0.2.0/24 goes via ${h:-nothing}, not isp2 (100.64.2.0), after 60 s"; exit 1; }
git fetch -q origin
if git show origin/main:routers/edge1.conf | grep 'local-preference 200' >/dev/null; then echo "solution: main's routers/edge1.conf still has local-preference 200"; exit 1; fi
tapi GET "/issues/$n" | jq -e '.state == "closed" and ([.labels[].name] | index("chg:rolled-back") != null)' >/dev/null ||
  { echo "solution: CHG-1011 (#$n) isn't closed with chg:rolled-back"; exit 1; }
o=$(chg number OPS-422); [ -n "$o" ] || { echo "solution: no OPS-422 in ops/tracker"; exit 1; }
if ! tapi GET "/issues/$o/comments" | jq -e 'any(.[]; .user.login == "you")' >/dev/null; then
  chg comment "$o" "CHG-1011 wasn't fully gone: yesterday's rollback undid one of its two commits, and edge1 still preferred isp1 for everything, so the shop's answers to isp2's customers left through edge1. Reverted the other commit through the pipeline (sam reviewed it); edge2 sends cust2's answers through isp2 again, and the post-check is on CHG-1011. CHG-1011 is closed as rolled back." >/dev/null
fi

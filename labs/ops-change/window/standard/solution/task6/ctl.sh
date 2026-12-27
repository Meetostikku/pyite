# Task 6: CHG-1007, an emergency change: revert jo's merge through the pipeline; close it, CHG-1003 and the incident
set -euo pipefail
echo "solution: chg-window-standard task6: Task 6: CHG-1007, an emergency change: revert jo's merge through the pipeline; close it, CHG-1003 an"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); G=http://git:3000/api/v1/repos
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$G$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
state() { api GET "/ops/tracker/issues/$1" | jq -r .state; }
has() { local r; r=$(api GET "/ops/tracker/issues/$1") || exit 1; jq -e --arg l "$2" '[.labels[].name] | index($l) != null' <<<"$r" >/dev/null; }
# deployed SHA: wait until the deploy job of commit SHA on main has finished
deployed() {
  case ${1:-null} in null) echo "solution: no merge commit to wait for"; exit 1 ;; esac
  for i in $(seq 90); do
    st=$(api GET "/netops/network/commits/$1/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / deploy (push)")] | sort_by(-.id) | .[0].status // "none"') || true
    case $st in success|failure|error) break ;; esac; sleep 3
  done
  [ "$st" = success ] || echo "solution: the deploy of ${1:0:10} ended as ${st:-nothing} (pr runs 2 shows it)"
}
I=$(api GET "/ops/tracker/issues?state=all&type=issues&labels=incident&limit=10" | jq -r 'sort_by(.number) | .[0].number // empty')
E=$(chg number CHG-1007)
if [ -z "$E" ]; then
  printf '### Why\n\nIncident ops/tracker#%s: web2 unreachable since CHG-1003 changed core2 eth4 to 198.51.100.165/26.\n\n### What changes\n\nRevert the merge of CHG-1003: core2 eth4 back to 198.51.100.65/26.\n\n### Rollback plan\n\nRevert this revert.\n' "$I" > /root/changes/CHG-1007.md
  chg open "CHG-1007 core2: revert CHG-1003 (emergency)" /root/changes/CHG-1007.md change chg:emergency
  E=$(chg number CHG-1007)
fi
m=$(api GET "/netops/network/pulls?state=closed&limit=50" | jq -r '[.[] | select(.head.label == "jo/core2-shop-lan" and .merged)][0].merge_commit_sha // empty')
cd /root/network && git fetch -q origin
[ -n "$E" ] || { echo "solution: no CHG-1007 in ops/tracker"; exit 1; }
se=$(state "$E")
if [ -n "$m" ] && [ "$se" = open ] && ! git log --format=%B origin/main | grep "This reverts commit $m" >/dev/null; then
  p=$(api GET "/netops/network/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.label == "revert-chg-1003")][0].number // empty')
  if [ -z "$p" ]; then
    git switch -q -C revert-chg-1003 origin/main
    git revert --no-edit -m 1 "$m"
    git push -q -f -u origin revert-chg-1003
    p=$(pr open "Emergency: revert CHG-1003, web2's gateway" "$E" | sed -n 's/^#\([0-9]*\) .*/\1/p')
  fi
  pr merge "$p"
  git switch -q main; git fetch -q origin; git reset -q --hard origin/main
  deployed "$(api GET "/netops/network/pulls/$p" | jq -r .merge_commit_sha)"
fi
se=$(state "$E")
if [ "$se" = open ]; then chg close "$E"; fi
J=$(chg number CHG-1003)
sj=; [ -z "$J" ] || sj=$(state "$J")
if [ "$sj" = open ]; then
  chg label "$J" add chg:rolled-back
  chg comment "$J" "Rolled back by CHG-1007: the commit also changed core2 eth4's address."
  chg close "$J"
fi
si=; [ -z "$I" ] || si=$(state "$I")
if [ "$si" = open ]; then
  chg comment "$I" "Fixed by CHG-1007 (emergency revert of CHG-1003); web2 answers again."
  chg close "$I"
fi
for i in $(seq 20); do has "$E" chg:reviewed && break; sleep 2; done
[ -n "$m" ] || { echo "solution: jo's pull request isn't merged (Task 5), nothing to revert"; exit 1; }
git fetch -q origin
git log --format=%B origin/main | grep "This reverts commit $m" >/dev/null || { echo "solution: main has no revert of jo's merge ${m:0:10}"; exit 1; }
for i in $(seq 30); do
  c=$(ssh -n core2 'show running-config') || true
  grep -A3 '^interface eth4' <<<"$c" | grep '^ ip address 198.51.100.65/26$' >/dev/null && break; sleep 3
done
grep -A3 '^interface eth4' <<<"$c" | grep '^ ip address 198.51.100.65/26$' >/dev/null ||
  { echo "solution: core2 eth4 isn't 198.51.100.65/26 90 s after the revert (pr runs 2: did its deploy succeed?)"; exit 1; }
api GET "/ops/tracker/issues?state=closed&type=issues&labels=chg:emergency&limit=10" | jq -e 'any(.[]; [.labels[].name] | index("chg:reviewed") != null)' >/dev/null ||
  { echo "solution: no closed emergency change with chg:reviewed (sam adds it a few seconds after CHG-1007 closes)"; exit 1; }

# Task 3: the trigger fired: revert sam's merge on a branch, through a pull request that names CHG-1002, and deploy it
set -euo pipefail
echo "solution: chg-window-rollback task3: Task 3: the trigger fired: revert sam's merge on a branch, through a pull request that names CHG-100"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/network
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
deployed() {
  case ${1:-null} in null) echo "solution: no merge commit to wait for"; exit 1 ;; esac
  for i in $(seq 90); do
    st=$(api GET "/commits/$1/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / deploy (push)")] | sort_by(-.id) | .[0].status // "none"') || true
    case $st in success|failure|error) break ;; esac; sleep 3
  done
  [ "$st" = success ] || echo "solution: the deploy of ${1:0:10} ended as ${st:-nothing} (pr runs 2 shows it)"
}
c=$(chg number CHG-1002); [ -n "$c" ] || { echo "solution: no CHG-1002 in ops/tracker"; exit 1; }
m=$(api GET "/pulls?state=closed&limit=50" | jq -r '[.[] | select(.head.label == "sam/prefer-isp1" and .merged)][0].merge_commit_sha // empty')
[ -n "$m" ] || { echo "solution: sam's pull request isn't merged (Task 2), nothing to revert"; exit 1; }
chg show "$c" | grep '^Rollback trigger fired' >/dev/null ||
  chg comment "$c" "Rollback trigger fired (chg-watch: cust2 over 1 % for 30 s). Rolling back now: reverting the merge through the pipeline."
cd /root/network && git fetch -q origin
if ! git log --format=%B origin/main | grep "This reverts commit $m" >/dev/null; then
  n=$(api GET "/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.label == "revert-chg-1002")][0].number // empty')
  if [ -z "$n" ]; then
    git switch -q -C revert-chg-1002 origin/main
    git revert --no-edit -m 1 "$m"
    git push -q -f -u origin revert-chg-1002
    n=$(pr open "Revert CHG-1002: edge1 prefers isp1 (rollback trigger fired)" "$c" | sed -n 's/^#\([0-9]*\) .*/\1/p')
  fi
  pr merge "$n"
  git switch -q main; git fetch -q origin; git reset -q --hard origin/main
  deployed "$(api GET "/pulls/$n" | jq -r .merge_commit_sha)"
fi
git fetch -q origin
git log --format=%B origin/main | grep "This reverts commit $m" >/dev/null || { echo "solution: main has no revert of sam's merge ${m:0:10}"; exit 1; }
for i in $(seq 30); do
  cf=$(ssh -n edge1 'show running-config') || true
  [ -n "$cf" ] && ! grep -q -e 'route-map FROM-ISP1' -e 'set local-preference 200' <<<"$cf" && break; sleep 3
done
if [ -z "$cf" ] || grep -q -e 'route-map FROM-ISP1' -e 'set local-preference 200' <<<"$cf"; then
  echo "solution: edge1 still runs route-map FROM-ISP1 90 s after the revert (pr runs 2: did its deploy succeed?)"; exit 1
fi

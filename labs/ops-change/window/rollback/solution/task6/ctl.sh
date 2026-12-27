# Task 6: revert CHG-1004 through the pipeline, post-check, close it as failed, open the follow-up for isp1
set -euo pipefail
echo "solution: chg-window-rollback task6: Task 6: revert CHG-1004, post-check, close it as failed, open the follow-up for isp1"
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
n=$(chg number CHG-1004); [ -n "$n" ] || { echo "solution: no CHG-1004 in ops/tracker (Task 5)"; exit 1; }
m=$(api GET "/netops/network/pulls?state=closed&limit=50" | jq -r '[.[] | select(.head.ref == "chg-1004-site-prefixes" and .merged)][0].merge_commit_sha // empty')
[ -n "$m" ] || { echo "solution: CHG-1004's pull request isn't merged (Task 5)"; exit 1; }
st=$(api GET "/ops/tracker/issues/$n" | jq -r .state)
if [ "$st" = open ]; then
  chg show "$n" | grep '^Rollback trigger fired' >/dev/null ||
    chg comment "$n" "Rollback trigger fired (chg-check show: edge1's session to isp1 is down). Rolling back now: reverting the merge through the pipeline."
  cd /root/network && git fetch -q origin
  if ! git log --format=%B origin/main | grep "This reverts commit $m" >/dev/null; then
    p=$(api GET "/netops/network/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.ref == "revert-chg-1004")][0].number // empty')
    if [ -z "$p" ]; then
      git switch -q -C revert-chg-1004 origin/main
      git revert --no-edit -m 1 "$m"
      git push -q -f -u origin revert-chg-1004
      p=$(pr open "Revert CHG-1004: edge1's /26s to isp1 (rollback trigger fired)" "$n" | sed -n 's/^#\([0-9]*\) .*/\1/p')
    fi
    pr merge "$p"
    git switch -q main; git fetch -q origin; git reset -q --hard origin/main
    deployed "$(api GET "/netops/network/pulls/$p" | jq -r .merge_commit_sha)"
  fi
  for i in $(seq 15); do ssh -n edge1 'show running-config' | grep -q '^  network 198.51.100.0/26$' || break; sleep 2; done
  sleep 10
  [ -s /root/changes/CHG-1004/post.json ] || chg-check post CHG-1004
  printf 'After CHG-1004 (ops/tracker#%s), isp1 closed its BGP session to edge1 with a NOTIFICATION: Cease, Maximum Number of Prefixes Reached. edge1 sent three prefixes; the session takes at most two. CHG-1004 is reverted (edge1 sends the /24 alone again), but isp1 keeps the session down.\n\nAsk: isp1 NOC, please clear the session to 100.64.1.1 (AS 64500) at your end, and tell us the limit on it. Until then Copperleaf reaches the Internet through isp2 only.\n' "$n" > /root/changes/CHG-1004/ops-313.md
  t=$(chg number OPS-313)
  [ -n "$t" ] || t=$(chg open "OPS-313 isp1: clear the BGP session to edge1 (max-prefix, after CHG-1004)" /root/changes/CHG-1004/ops-313.md ticket | sed -n 's/^#\([0-9]*\) .*/\1/p')
  chg label "$n" rm chg:in-progress || true
  chg label "$n" add chg:failed
  chg comment "$n" "Failed: the revert is deployed, but the post-check doesn't match the pre-check: edge1's session to isp1 stays down, held by isp1's max-prefix limit. Follow-up: OPS-313 (#$t) asks isp1 to clear it. priya: the shop answers through isp2 alone until then. Announcing the /26s needs a new request, after isp1 raises the limit."
  chg close "$n"
fi

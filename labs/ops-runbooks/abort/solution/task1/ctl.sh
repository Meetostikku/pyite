# Task 1: find what jo's run left on edge2, put edge2 back by the runbook's Rollback (steps 6 and 7), and say so on
# ticket 2
set -eu
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 95 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget, under 100 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
R=/root/network; wait_for 90 1 "the clone of netops/network in $R" '[ -d $R/.git ]' || exit 1; cd $R
T=$(cat ~/.config/gitea/token); G=http://git:3000/api/v1; U=/repos/netops/network
# api METHOD PATH [CURL ARGS]: Gitea's reply on stdout; a refused call (HTTP 400 or more) prints it on stderr and fails
api() {
  local m=$1 p=$2 r; shift 2
  r=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$G$p" -w '\n%{http_code}' "$@") || return 1
  code=${r##*$'\n'}; r=${r%$'\n'*}
  [ "$code" -lt 400 ] 2>/dev/null || { echo "solution: $m $p refused (HTTP $code): $r" >&2; return 1; }
  printf '%s' "$r"
}
# replayed: jo's run has ended and jo's note is on ticket 2 (configs/git.sh replays the evening at the lab's start)
replayed() { api GET "/repos/ops/tracker/issues/2/comments?limit=50" 2>/dev/null | jq -e 'any(.[]; .user.login == "jo")' >/dev/null 2>&1; }
wait_for 60 1 "jo's note on ticket 2 (the replay of jo's run)" replayed || exit 1
echo "solution: step 1/3, what edge2 has now"
ssh -n edge2 'show running-config' | grep -E 'graceful-shutdown|max-metric|default-information' || true
echo "solution: step 2/3, the runbook's Rollback: step 6 (OSPF), then step 7 (BGP)"
ssh -n edge2 'configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always'
ssh -n edge2 'configure terminal
router bgp 64500
 no bgp graceful-shutdown'
ssh -n edge2 'show running-config' | grep -E 'graceful-shutdown|max-metric|default-information' || true
echo "solution: step 3/3, a note on ticket 2"
body='Read run 1 and edge2. The run job sent the BGP half (bgp graceful-shutdown, rc 0 in the command log), then FRR refused the OSPF half at its first line, default-information originate always metric 16777215 (the metric is 0-16777214): no max-metric, default still at metric 1. edge2 was half drained: graceful shutdown on, OSPF untouched. Put it back with the runbook'"'"'s Rollback, steps 6 and 7: neither line now, isp2 uses edge2 directly again.'
api POST /repos/ops/tracker/issues/2/comments -d "$(jq -n --arg b "$body" '{body: $b}')" >/dev/null
echo "solution: done"

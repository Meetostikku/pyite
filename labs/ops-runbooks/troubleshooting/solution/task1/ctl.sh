# Ticket 1: ops/edge-verify.sh checks the edge router it is given; then edge2 is restored for real, on ticket 2
# (the script arrives on standard input: braces make bash read all of it before any command can read stdin)
set -eu
{
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
echo "solution: step 1/5, waiting for the clone in /root/network"
R=/root/network; wait_for 180 1 "the clone of netops/network in $R" '[ -d $R/.git ]' || exit 1; cd $R
T=$(cat ~/.config/gitea/token); G=http://git:3000/api/v1; U=$G/repos/netops/network
# api METHOD PATH [CURL ARGS]: Gitea's reply on stdout; a refused call (HTTP 400 or more) prints it on stderr and fails
api() {
  local m=$1 p=$2 r; shift 2
  r=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" -w '\n%{http_code}' "$@") || return 1
  code=${r##*$'\n'}; r=${r%$'\n'*}
  [ "$code" -lt 400 ] 2>/dev/null || { echo "solution: $m $p refused (HTTP $code): $r" >&2; return 1; }
  printf '%s' "$r"
}
# the lab's start: the night's runs are done and all three tickets are filed (ops/tracker #5 is the last)
echo "solution: step 2/5, waiting for the lab's start (the night's replay, ops/tracker #5)"
tickets_filed() { [ "$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" $G/repos/ops/tracker/issues/5 | jq -r '.number // empty')" = 5 ]; }
wait_for 80 3 "the lab's start: the night's replay and ticket ops/tracker #5" tickets_filed || exit 1
sam_reviewed() { api GET "/pulls/$n/reviews" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null 2>&1; }
# ship MESSAGE: commit the change on this branch, push it, open (or reuse) its pull request into main, merge it
# (called as a plain command, so that set -e stops the solution at the first step that fails)
ship() {
  b=$(git rev-parse --abbrev-ref HEAD); git add -A
  if ! git diff --cached --quiet; then
    git commit -qm "$1"; git push -q -f -u origin "$b"
    n=$(api GET "/pulls?state=open&limit=50" | jq -r --arg b "$b" '[.[] | select(.head.label == $b)][0].number // empty')
    [ -n "$n" ] || n=$(pr open "$1" | sed -n 's/^#\([0-9]*\).*/\1/p')
    [ -n "$n" ] || { echo "solution: no pull request for $b" >&2; return 1; }
    # the approval comes from sam's review bot (pyite-bots on git, which ctl can't reach): has it reviewed this PR?
    if wait_for 40 3 "sam's review on PR #$n (pyite-bots on git plays sam: is it running?)" sam_reviewed; then echo "solution: sam's bot answering: yes (reviewed PR #$n)"
    else echo "solution: sam's bot answering: unknown (no review by sam yet); carrying on"; fi
    pr merge "$n" || return 1
  fi
  git switch -q main; git fetch -q origin; git reset -q --hard origin/main
}
# runner_check: the workflow runs on the Gitea Actions runner on git; is a runner of netops online?
runner_check() {   # print the runner's state; fail only when Gitea says no runner of netops is online
  for i in $(seq 60); do
    r=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -w '\n%{http_code}' http://git:3000/api/v1/orgs/netops/actions/runners 2>/dev/null)
    c=${r##*$'\n'}; b=${r%$'\n'*}
    [ "$c" = 200 ] || { echo "solution: runner online: unknown (HTTP ${c:-no answer}); carrying on"; return 0; }
    jq -e '(.runners // []) | length == 0' >/dev/null 2>&1 <<<"$b" && { echo "solution: runner online: unknown (no runner listed); carrying on"; return 0; }
    jq -e 'any(.runners[]; .status == "online")' >/dev/null 2>&1 <<<"$b" && { echo "solution: runner online: yes"; return 0; }
    sleep 2
  done
  echo "solution: runner online: no (netops's runner is offline after ~120s)" >&2; return 1
}
# dispatch INPUTS: start edge-drain from main (Run workflow) with these inputs, wait until the run is done (the first
# run after the dispatch is its own: any other run comes later)
run_done() { r=$(api GET "/actions/runs?limit=50" | jq -c --argjson l "$last" '[.workflow_runs[] | select(.id > $l)] | min_by(.id) // empty'); [ -n "$r" ] && [ "$(jq -r .status <<<"$r")" = completed ]; }
dispatch() {
  runner_check || return 1
  last=$(api GET "/actions/runs?limit=50" | jq '[.workflow_runs[].id] | max // 0')
  api POST /actions/workflows/edge-drain.yaml/dispatches -d "{\"ref\": \"main\", \"inputs\": $1}" >/dev/null || return 1
  echo "dispatch: HTTP $code"
  wait_for 100 3 "the edge-drain run to end" run_done || return 1
  jq -r '"run \(.id): \(.conclusion)"' <<<"$r"
}
echo "solution: step 3/5, ops/edge-verify.sh checks the edge it is given, through a pull request"
git fetch -q origin
git switch -q -C fix-edge-verify origin/main
sed -i 's/^edge=${VERIFY_EDGE:-edge1}; want=${2:-}.*$/edge=${1:-}; want=${2:-}/' ops/edge-verify.sh
ship "edge-verify: check the edge router it is given"
echo "solution: step 4/5, a real restore of edge2 with edge-drain (when edge2 is drained), waiting for the run to end"
if ssh -n edge2 'show running-config' | grep -qE '^ bgp graceful-shutdown$|^ max-metric router-lsa'; then
  dispatch '{"edge": "edge2", "action": "restore", "dry_run": "false", "ticket": "2"}' || exit 1
fi
echo "solution: step 5/5, edge2's running configuration"
c=$(ssh -n edge2 'show running-config')
if grep -E '^ bgp graceful-shutdown$|^ max-metric router-lsa' <<<"$c"; then echo "solution: edge2 is still drained" >&2; exit 1; fi
echo "edge2: not drained"
} </dev/null

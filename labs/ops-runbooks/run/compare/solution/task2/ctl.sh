# Task 2: the same drain and restore of edge2 with the edge-drain workflow, started from ctl with the API
set -eu
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
echo "solution: step 1/4, waiting for the clone in /root/network"
R=/root/network; wait_for 180 1 "the clone of netops/network in $R" '[ -d $R/.git ]' || exit 1; cd $R
T=$(cat ~/.config/gitea/token); G=http://git:3000/api/v1; U=/repos/netops/network
# api METHOD PATH [CURL ARGS]: Gitea's reply on stdout; a refused call (HTTP 400 or more) prints it on stderr and fails
api() {
  local m=$1 p=$2 r; shift 2
  r=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$G$p" -w '\n%{http_code}' "$@") || return 1
  code=${r##*$'\n'}; r=${r%$'\n'*}
  [ "$code" -lt 400 ] 2>/dev/null || { echo "solution: $m $p refused (HTTP $code): $r" >&2; return 1; }
  printf '%s' "$r"
}
sam_reviewed() { api GET "$U/pulls/$n/reviews" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null 2>&1; }
# ship MESSAGE: commit the change on this branch, push it, open (or reuse) its pull request into main, merge it
# (called as a plain command, so that set -e stops the solution at the first step that fails)
ship() {
  b=$(git rev-parse --abbrev-ref HEAD); git add -A
  if ! git diff --cached --quiet; then
    git commit -qm "$1"; git push -q -f -u origin "$b"
    n=$(api GET "$U/pulls?state=open&limit=50" | jq -r --arg b "$b" '[.[] | select(.head.label == $b)][0].number // empty')
    [ -n "$n" ] || n=$(pr open "$1" | sed -n 's/^#\([0-9]*\).*/\1/p')
    [ -n "$n" ] || { echo "solution: no pull request for $b" >&2; return 1; }
    # the approval comes from sam's review bot (pyite-bots on git, which ctl can't reach): has it reviewed this PR?
    if wait_for 40 3 "sam's review on PR #$n (pyite-bots on git plays sam: is it running?)" sam_reviewed; then echo "solution: sam's bot answering: yes (reviewed PR #$n)"
    else echo "solution: sam's bot answering: unknown (no review by sam yet); carrying on"; fi
    pr merge "$n" || return 1
  fi
  git switch -q main; git fetch -q origin; git reset -q --hard origin/main
}
# ticket: the change ticket for the drain in ops/tracker (opened once, by you); prints its number
ticket() {
  title="Drain edge2 for isp2's circuit maintenance"
  n=$(api GET "/repos/ops/tracker/issues?state=open&type=issues&limit=50" | jq -r --arg t "$title" '[.[] | select(.title == $t)][0].number // empty')
  [ -n "$n" ] || n=$(api POST /repos/ops/tracker/issues -d "$(jq -n --arg t "$title" '{title: $t, body: "isp2 works on the edge2 circuit tonight. Drain edge2 first (BGP graceful shutdown, OSPF max-metric), restore it after their all-clear. Runbook: netops/network runbooks/edge-drain.md; workflow edge-drain."}')" | jq -r .number)
  echo "$n"
}
# typed: run the commands on stdin in an interactive bash (its prompt hook logs each one), as root in /root
# (its exit code is the last typed command's: the solution's own checks after it decide)
# the session's rcfile (not typed, not logged) makes each ssh leave stdin alone: without -n it would read the typed lines after it
typed() { (cd /root && HOME=/root bash --rcfile <(printf '%s\n' '. /etc/bash.bashrc' '[ -f ~/.bashrc ] && . ~/.bashrc' 'alias ssh="ssh -n"') -i >/dev/null 2>&1) || true; }
# dispatch EDGE ACTION DRY_RUN TICKET: type the curl from rb-run-automate on ctl (so the command log records it, as
# yours would be), then wait until the new run has ended and print "run ID (...): STATUS CONCLUSION"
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
new_run() { id=$(api GET "$U/actions/runs?limit=1" | jq -r --argjson l "$last" '.workflow_runs[0] | select(.id > $l) | .id // empty'); [ -n "$id" ]; }
run_done() { st=$(api GET "$U/actions/runs/$id" | jq -r '"\(.status) \(.conclusion // "")"'); [ "${st%% *}" = completed ]; }
dispatch() {
  wait_for 60 2 "edge-drain.yaml on main" 'api GET "$U/contents/.gitea/workflows/edge-drain.yaml?ref=main" 2>/dev/null | jq -e .sha >/dev/null 2>&1' || return 1
  runner_check || return 1
  last=$(api GET "$U/actions/runs?limit=1" | jq -r '.workflow_runs[0].id // 0')
  typed <<TYPED
T=\$(cat ~/.config/gitea/token)
curl -sS --max-time 20 --retry 3 -X POST -H "Authorization: token \$T" -H "Content-Type: application/json" "http://git:3000/api/v1/repos/netops/network/actions/workflows/edge-drain.yaml/dispatches?return_run_details=true" -d '{"ref": "main", "inputs": {"edge": "$1", "action": "$2", "dry_run": "$3", "ticket": "$4"}}'
TYPED
  id=
  wait_for 30 1 "a new run of edge-drain ($*)" new_run || { echo "solution: dispatch $*: refused" >&2; return 1; }
  wait_for 180 2 "run $id ($*) to end" run_done || return 1
  echo "run $id ($*): $st"
}
# succeeded ARGS: the run dispatch just waited for ended in success (ARGS only name it in the message)
succeeded() { [ "$st" = "completed success" ] || { echo "solution: run $id ($*) ended \"$st\", not in success" >&2; return 1; }; }
echo "solution: step 2/4, checking that sam's bot answers; the change ticket in ops/tracker"
# sam approves each plan on the ticket (pyite-bots on git, which ctl can't reach): his review of the newest pull
# request of netops/network shows the bot answers
sam_alive() { p=$(api GET "$U/pulls?state=all&sort=recentupdate&limit=1" | jq -r '.[0].number // empty'); [ -n "$p" ] && api GET "$U/pulls/$p/reviews" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null 2>&1; }
if wait_for 40 3 "sam's review on the newest pull request of netops/network (pyite-bots on git plays sam: is it running?)" sam_alive; then echo "solution: sam's bot answering: yes (reviewed PR #$p)"
else echo "solution: sam's bot answering: unknown (no review by sam yet); carrying on"; fi
n=$(ticket); [ -n "$n" ] || { echo "solution: no change ticket in ops/tracker" >&2; exit 1; }
echo "solution: step 3/4, a real drain of edge2 with edge-drain, waiting for the run to end"
dispatch edge2 drain false "$n" || exit 1
succeeded edge2 drain false
sleep 10   # the maintenance window
echo "solution: step 4/4, a real restore of edge2 with edge-drain, waiting for the run to end"
dispatch edge2 restore false "$n" || exit 1
succeeded edge2 restore false

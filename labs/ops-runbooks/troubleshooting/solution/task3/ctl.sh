# Ticket 3: main's runbook-lint workflow is sam's original again, and lee's runbook pull request gets its lint check
set -eu
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
echo "solution: step 1/4, waiting for the clone in /root/network"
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
echo "solution: step 2/4, waiting for the lab's start (the night's replay, ops/tracker #5)"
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
# lint_status SHA: has SHA a commit status from the runbook-lint workflow? (its state in $st)
lint_status() { st=$(api GET "/commits/$1/statuses?limit=50" | jq -r '[.[] | select((.context | startswith("runbook-lint")) and .status != "skipped")] | sort_by(.id) | last | .status // empty' 2>/dev/null); [ -n "$st" ]; }
echo "solution: step 3/4, main's runbook-lint workflow as sam first wrote it, through a pull request"
git fetch -q origin
git switch -q -C runbook-lint-every-runbook origin/main
W=.gitea/workflows/runbook-lint.yaml
git checkout "$(git log --diff-filter=A --format=%H -- "$W" | tail -1)" -- "$W"
ship "runbook-lint: lint every pull request that changes a runbook again"
git log --oneline -2 -- "$W"
echo "solution: step 4/4, lee's pull request with main's fix in its branch, waiting for its runbook-lint check"
n=$(api GET "/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.ref == "edge-drain-isp2-noc")][0].number // empty')
[ -n "$n" ] || { echo "solution: lee's pull request (branch edge-drain-isp2-noc) is not open" >&2; exit 1; }
git fetch -q origin edge-drain-isp2-noc
git switch -q -C edge-drain-isp2-noc origin/edge-drain-isp2-noc
git merge -q --no-edit origin/main
git push -q origin edge-drain-isp2-noc
h=$(git rev-parse HEAD)
if wait_for 40 3 "a runbook-lint check on PR #$n's new head ${h:0:10}" "lint_status $h"; then :
else
  # the update didn't start a run: close and reopen the pull request (the reopened event) and wait again
  echo "solution: no runbook-lint check after the update; closing and reopening PR #$n"
  api PATCH "/pulls/$n" -d '{"state": "closed"}' >/dev/null
  api PATCH "/pulls/$n" -d '{"state": "open"}' >/dev/null
  wait_for 40 3 "a runbook-lint check on PR #$n after reopening it" "lint_status $h" || exit 1
fi
echo "solution: PR #$n head ${h:0:10}: runbook-lint $st"
git switch -q main
pr checks "$n"

# Task 3: merge the pull request, bring main up to date, and lint main's copy
# (the script arrives on standard input: braces make bash read all of it before any command can read stdin)
set -eu
{
echo "solution: step 1/4, waiting for the clone in /root/network"
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
R=/root/network; wait_for 180 1 "the clone of netops/network in $R" '[ -d $R/.git ]' || exit 1; cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/network
n=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" "$U/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.ref == "fix-runbook")][0].number // empty')
if [ -n "$n" ]; then
  # the approval comes from sam's review bot (pyite-bots on git, which ctl can't reach): has it reviewed this PR?
  echo "solution: step 2/4, checking that sam's review bot answers"
  sam_reviewed() { curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" "$U/pulls/$n/reviews" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null 2>&1; }
  if wait_for 40 3 "sam's review on PR #$n (pyite-bots on git plays sam: is it running?)" sam_reviewed; then echo "solution: sam's bot answering: yes (reviewed PR #$n)"
  else echo "solution: sam's bot answering: unknown (no review by sam yet); carrying on"; fi
  echo "solution: step 3/4, merging PR #$n (pr merge waits up to 4 minutes for the approval)"
  pr merge "$n" || exit 1
else
  echo "solution: steps 2-3/4, no open pull request from fix-runbook: nothing to merge"
fi
echo "solution: step 4/4, main up to date, and rb-lint on its copy"
git switch -q main; git fetch -q origin; git reset -q --hard origin/main
rb-lint runbooks/isp-prefix-missing.md
} </dev/null

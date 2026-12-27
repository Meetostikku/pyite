# Task 4: merge the pull request once sam has approved its head (pr merge waits for the approval), then bring
# your main up to date. Safe to run twice: a merged pull request is left alone.
set -eu
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/network
n=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" "$U/pulls?state=all&limit=50" | jq -r '[.[] | select(.head.ref == "edge-drain")] | sort_by(.number) | last | .number // empty')
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
[ -n "$n" ] || { echo "solution: no pull request from edge-drain (Task 2 opens it)" >&2; exit 1; }
if [ "$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" "$U/pulls/$n" | jq -r .merged)" = true ]; then
  echo "solution: steps 1-2/3, PR #$n is merged already"
else
  # the approval comes from sam's review bot (pyite-bots on git, which ctl can't reach): has it reviewed this PR?
  echo "solution: step 1/3, checking that sam's review bot answers"
  sam_reviewed() { curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" "$U/pulls/$n/reviews" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null 2>&1; }
  if wait_for 40 3 "sam's review on PR #$n (pyite-bots on git plays sam: is it running?)" sam_reviewed; then echo "solution: sam's bot answering: yes (reviewed PR #$n)"
  else echo "solution: sam's bot answering: unknown (no review by sam yet); carrying on"; fi
  echo "solution: step 2/3, merging PR #$n (pr merge waits up to 4 minutes for the approval)"
  pr merge "$n" || exit 1
fi
echo "solution: step 3/3, your main up to date"
cd /root/network && git fetch -q origin && git switch -q main && git merge -q --ff-only origin/main

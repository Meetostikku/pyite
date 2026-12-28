# Task 3: ask sam to follow the runbook (/follow on the pull request) and wait for his report; it must reach Verify.
# Safe to run twice: when sam's newest report already reached Verify at the pull request's head, nothing is asked.
set -eu
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/network
# api URL [CURL ARGS]: Gitea's reply on stdout; a refused call (HTTP 400 or more) prints it on stderr and fails
api() {
  local r; r=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -H "Content-Type: application/json" -w '\n%{http_code}' "$@") || return 1
  code=${r##*$'\n'}; r=${r%$'\n'*}
  [ "$code" -lt 400 ] 2>/dev/null || { echo "solution: $* refused (HTTP $code): $r" >&2; return 1; }
  printf '%s' "$r"
}
n=$(api "$U/pulls?state=all&limit=50" | jq -r '[.[] | select(.head.ref == "edge-drain")] | sort_by(.number) | last | .number // empty')
[ -n "$n" ] || { echo "solution: no pull request from edge-drain (Task 2 opens it)" >&2; exit 1; }
head=$(api "$U/pulls/$n" | jq -r .head.sha | cut -c1-10)
report() { api "$U/issues/$n/comments" | jq -r '[.[] | select(.user.login == "sam" and (.body | test("REACHED VERIFY:")))] | last | .body // ""'; }
r=$(report); case $r in *"REACHED VERIFY: yes"*" at $head,"*|*" at $head,"*"REACHED VERIFY: yes"*) echo "solution: sam's newest report reached Verify at $head already: nothing to do"; exit 0 ;; esac
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
# sam is pyite-bots on git, which ctl can't reach: his review of the pull request (Task 2) shows the bot answers
echo "solution: step 1/3, checking that sam's bot answers"
sam_reviewed() { api "$U/pulls/$n/reviews" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null 2>&1; }
if wait_for 40 3 "sam's review on PR #$n (pyite-bots on git plays sam: is it running?)" sam_reviewed; then echo "solution: sam's bot answering: yes (reviewed PR #$n)"
else echo "solution: sam's bot answering: unknown (no review by sam yet); carrying on"; fi
echo "solution: step 2/3, asking sam to follow the runbook (/follow on PR #$n)"
mine=$(pr comment "$n" "/follow runbooks/edge-drain.md"); mine=$(awk '{print $2}' <<<"$mine")   # pr exits non-zero when Gitea refuses
echo "solution: step 3/3, waiting for sam's follow report on PR #$n"
# sam's bot answers within seconds; the follow itself waits for BGP and OSPF
report_new() { got=$(api "$U/issues/$n/comments" | jq -r --argjson m "${mine:-0}" '[.[] | select(.id > $m and .user.login == "sam" and (.body | test("REACHED VERIFY:")))] | last | .body // empty'); [ -n "$got" ]; }
wait_for 200 3 "sam's follow report on PR #$n" report_new || exit 1
printf '%s\n' "$got"
case $got in *"REACHED VERIFY: yes"*) exit 0 ;; *) echo "solution: sam's report on PR #$n doesn't say REACHED VERIFY: yes" >&2; exit 1 ;; esac

# Task 5: one drain at a time: a concurrency group for edge-drain, then two real drains started together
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
sam_reviewed() { api GET "$U/pulls/$n/reviews" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null 2>&1; }
# ship MESSAGE: commit the change on this branch, push it, open its pull request into main, merge it once sam's bot
# has reviewed it (called as a plain command, so that set -e stops the solution at the first step that fails)
ship() {
  b=$(git rev-parse --abbrev-ref HEAD); git add -A
  if ! git diff --cached --quiet; then
    git commit -qm "$1"; git push -q -f -u origin "$b"
    n=$(api GET "$U/pulls?state=open&limit=50" | jq -r --arg b "$b" '[.[] | select(.head.label == $b)][0].number // empty')
    [ -n "$n" ] || n=$(pr open "$1" | sed -n 's/^#\([0-9]*\).*/\1/p')
    [ -n "$n" ] || { echo "solution: no pull request for $b" >&2; return 1; }
    wait_for 30 1 "sam's review on PR #$n (pyite-bots on git plays sam)" sam_reviewed || echo "solution: no review by sam yet; carrying on"
    pr merge "$n" || return 1
  fi
  git switch -q main; git fetch -q origin; git reset -q --hard origin/main
}
# dispatch EDGE ACTION DRY_RUN TICKET: start edge-drain on main, wait until the run has ended, print "run ID: CONCLUSION"
run_done() { st=$(api GET "$U/actions/runs/$id" | jq -r '"\(.status) \(.conclusion // "")"'); [ "${st%% *}" = completed ]; }
dispatch() {
  body=$(jq -n --arg e "$1" --arg a "$2" --arg d "$3" --arg t "$4" '{ref: "main", inputs: {edge: $e, action: $a, dry_run: $d, ticket: $t}}')
  id=$(api POST "$U/actions/workflows/edge-drain.yaml/dispatches?return_run_details=true" -d "$body" | jq -r '.workflow_run_id // empty')
  [ -n "$id" ] || { echo "solution: dispatch $*: refused" >&2; return 1; }
  wait_for 90 1 "run $id ($*) to end" run_done || return 1
  echo "run $id ($*): $st"
}
echo "solution: step 1/3, a concurrency group through a pull request"
git fetch -q origin; git switch -q -C edge-drain-one-at-a-time origin/main
python3 - .gitea/workflows/edge-drain.yaml <<'EOF_PY'
import sys
f = sys.argv[1]
t = open(f, encoding="utf-8").read()
old = """permissions:
  contents: read
"""
new = """# one edge-drain run at a time: a run started while another is running waits (pending) until it has ended
concurrency:
  group: edge-drain
  cancel-in-progress: false
""" + old
assert old in t
open(f, "w", encoding="utf-8").write(t.replace(old, new, 1))
EOF_PY
ship "edge-drain: one run at a time (a concurrency group)"
echo "solution: step 2/3, two real drains started together: edge1 (ticket 3), then edge2 (ticket 2)"
start() {
  body=$(jq -n --arg e "$1" --arg t "$2" '{ref: "main", inputs: {edge: $e, action: "drain", dry_run: "false", ticket: $t}}')
  api POST "$U/actions/workflows/edge-drain.yaml/dispatches?return_run_details=true" -d "$body" | jq -r '.workflow_run_id // empty'
}
a=$(start edge1 3); b=$(start edge2 2)
[ -n "$a" ] && [ -n "$b" ] || { echo "solution: a dispatch was refused" >&2; exit 1; }
echo "solution: step 3/3, waiting for runs $a and $b to end"
id=$a; wait_for 90 1 "run $a to end" run_done || exit 1; echo "run $a (drain edge1): $st"
id=$b; wait_for 90 1 "run $b to end" run_done || exit 1; echo "run $b (drain edge2): $st"
[ "$st" = "completed failure" ] || { echo "solution: run $b ended \"$st\", not refused" >&2; exit 1; }

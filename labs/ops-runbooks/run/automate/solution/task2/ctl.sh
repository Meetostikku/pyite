# Task 2: the approval, run and verify jobs; a real drain of edge2, then a real restore
set -eu
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
echo "solution: step 1/5, waiting for the clone in /root/network"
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
# dispatch EDGE ACTION DRY_RUN TICKET: start edge-drain on main, wait until the run has ended, print "run ID: CONCLUSION"
run_done() { st=$(api GET "$U/actions/runs/$id" | jq -r '"\(.status) \(.conclusion // "")"'); [ "${st%% *}" = completed ]; }
dispatch() {
  wait_for 60 2 "edge-drain.yaml on main" 'api GET "$U/contents/.gitea/workflows/edge-drain.yaml?ref=main" 2>/dev/null | jq -e .sha >/dev/null 2>&1' || return 1
  runner_check || return 1
  body=$(jq -n --arg e "$1" --arg a "$2" --arg d "$3" --arg t "$4" '{ref: "main", inputs: {edge: $e, action: $a, dry_run: $d, ticket: $t}}')
  id=$(api POST "$U/actions/workflows/edge-drain.yaml/dispatches?return_run_details=true" -d "$body" | jq -r '.workflow_run_id // empty')
  [ -n "$id" ] || { echo "solution: dispatch $*: refused" >&2; return 1; }
  wait_for 180 2 "run $id ($*) to end" run_done || return 1
  echo "run $id ($*): $st"
}
# succeeded ARGS: the run dispatch just waited for ended in success (ARGS only name it in the message)
succeeded() { [ "$st" = "completed success" ] || { echo "solution: run $id ($*) ended \"$st\", not in success" >&2; return 1; }; }
echo "solution: step 2/5, approval, run and verify jobs through a pull request"
git fetch -q origin; git switch -q -C edge-drain-run origin/main
mkdir -p .gitea/workflows
cat > .gitea/workflows/edge-drain.yaml <<'EOF_WF'
# edge-drain: drain an edge router before work on it or its ISP circuit, or restore it afterward, the way
# runbooks/edge-drain.md does by hand. It runs only when someone starts it (workflow_dispatch), with four inputs.
# Guard rails, in order: the inputs are checked before any router is touched; the plan (the commands it would
# send) goes on the change ticket, and a dry run ends there; a real run waits for the label approved on the
# ticket, added after this plan by someone other than the person who started the run; verify is the last step.
# Only run: steps, so nothing is fetched from outside the lab.
name: edge-drain
run-name: "${{ inputs.action }} ${{ inputs.edge }}, ticket ${{ inputs.ticket }}, dry run ${{ inputs.dry_run }}"
on:
  workflow_dispatch:
    inputs:
      edge:
        description: Edge router
        type: choice
        options: [edge1, edge2]
        required: true
      action:
        description: Drain or restore
        type: choice
        options: [drain, restore]
        required: true
      dry_run:
        description: Dry run (print the plan, change nothing)
        type: boolean
        default: true
      ticket:
        description: Change ticket in ops/tracker
        type: number
        required: true
permissions:
  contents: read
# the inputs reach the scripts as environment variables, never pasted into a run: script
env:
  EDGE: ${{ inputs.edge }}
  ACTION: ${{ inputs.action }}
  DRY_RUN: ${{ inputs.dry_run }}
  TICKET: ${{ inputs.ticket }}
  TRACKER: http://git:3000/api/v1/repos/ops/tracker
jobs:
  inputs:
    runs-on: pyite
    steps:
      - name: Refuse anything but the values the form offers
        run: |
          bad=
          case "$EDGE" in edge1|edge2) ;; *) echo "refused: edge is edge1 or edge2, not '$EDGE'"; bad=1 ;; esac
          case "$ACTION" in drain|restore) ;; *) echo "refused: action is drain or restore, not '$ACTION'"; bad=1 ;; esac
          case "$DRY_RUN" in true|false) ;; *) echo "refused: dry_run is true or false, not '$DRY_RUN'"; bad=1 ;; esac
          [[ $TICKET =~ ^[1-9][0-9]{0,5}$ ]] || { echo "refused: ticket is a ticket number, not '$TICKET'"; bad=1; }
          [ -z "$bad" ] || exit 1
          echo "inputs: $ACTION $EDGE, ticket $TICKET, dry run $DRY_RUN"
      - name: The ticket is an open issue in ops/tracker
        env:
          CI_TOKEN: ${{ secrets.CI_TOKEN }}
        run: |
          t=$(curl -sS -H "Authorization: token $CI_TOKEN" "$TRACKER/issues/$TICKET")
          if [ "$(jq -r '.state // empty' <<<"$t")" != open ] || [ "$(jq -r '.pull_request // empty' <<<"$t")" != "" ]; then
            echo "refused: ticket $TICKET is not an open issue in ops/tracker"; exit 1
          fi
          echo "ticket #$TICKET: $(jq -r .title <<<"$t")"

  plan:
    needs: inputs
    runs-on: pyite
    outputs:
      comment: ${{ steps.post.outputs.comment }}
    steps:
      - name: Check out the commit the run was started on
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: The commands it would send
        run: |
          set -o pipefail
          ops/edge-drain.sh "$EDGE" "$ACTION" --dry-run | tee plan.txt
      - name: The plan on the ticket (a new plan takes away an earlier approval)
        id: post
        env:
          CI_TOKEN: ${{ secrets.CI_TOKEN }}
          RUN: ${{ gitea.run_number }}
          ACTOR: ${{ gitea.actor }}
        run: |
          api() { curl -sS -H "Authorization: token $CI_TOKEN" -H "Content-Type: application/json" "$@"; }
          id=$(api "$TRACKER/labels" | jq -r '.[] | select(.name == "approved") | .id')
          api -o /dev/null -X DELETE "$TRACKER/issues/$TICKET/labels/$id"
          [ "$DRY_RUN" = true ] && kind="dry run" || kind="real run, waiting for an approval"
          body=$(printf 'Plan for %s %s (edge-drain run %s, %s, started by %s):\n\n```text\n%s\n```\n' \
                 "$ACTION" "$EDGE" "$RUN" "$kind" "$ACTOR" "$(cat plan.txt)")
          c=$(api -X POST "$TRACKER/issues/$TICKET/comments" -d "$(jq -n --arg b "$body" '{body: $b}')" | jq -r '.id // empty')
          [ -n "$c" ] || { echo "could not comment on ticket $TICKET"; exit 1; }
          echo "plan posted on ticket #$TICKET (comment $c)"
          echo "comment=$c" >> "$GITHUB_OUTPUT"

  approval:
    needs: plan
    if: ${{ inputs.dry_run == false }}
    runs-on: pyite
    steps:
      - name: approved on the ticket, after this plan, by someone other than who started the run
        env:
          CI_TOKEN: ${{ secrets.CI_TOKEN }}
          PLAN: ${{ needs.plan.outputs.comment }}
          ACTOR: ${{ gitea.actor }}
        run: |
          # the ticket's timeline lists every comment and event in order; a label added is
          # {"type": "label", "body": "1", "label": {"name": ...}, "user": {"login": ...}}, a label taken away has body ""
          for i in $(seq 60); do
            ev=$(curl -sS -H "Authorization: token $CI_TOKEN" "$TRACKER/issues/$TICKET/timeline?limit=50&page=1" |
                 jq -c --argjson plan "$PLAN" '[.[] | select(.id > $plan and .type == "label" and .label.name == "approved")] | last // empty')
            [ -n "$ev" ] && [ "$(jq -r .body <<<"$ev")" = 1 ] && break
            ev=; sleep 3
          done
          [ -n "$ev" ] || { echo "refused: no label approved on ticket $TICKET after the plan (comment $PLAN) within 3 minutes"; exit 1; }
          who=$(jq -r .user.login <<<"$ev")
          if [ "$who" = "$ACTOR" ] || [ "$who" = ci ]; then
            echo "refused: approved was added by $who, who started this run (or is the pipeline itself)"; exit 1
          fi
          echo "approved by $who at $(jq -r .created_at <<<"$ev"), after the plan (comment $PLAN); started by $ACTOR"

  run:
    needs: approval
    runs-on: pyite
    steps:
      - name: Check out the commit the run was started on
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: The runbook's steps, each command logged
        run: ops/edge-drain.sh "$EDGE" "$ACTION"

  verify:
    needs: run
    runs-on: pyite
    steps:
      - name: Check out the commit the run was started on
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: Verify, the last step
        run: ops/edge-verify.sh "$EDGE" "$([ "$ACTION" = drain ] && echo drained || echo restored)"
EOF_WF
ship "edge-drain: approval on the ticket, the run, and verify last"
echo "solution: step 3/5, the change ticket in ops/tracker"
n=$(ticket); [ -n "$n" ] || { echo "solution: no change ticket in ops/tracker" >&2; exit 1; }
echo "solution: step 4/5, a real drain of edge2, waiting for the run to end (sam approves the plan on the ticket)"
dispatch edge2 drain false "$n" || exit 1
succeeded edge2 drain false
echo "solution: step 5/5, a real restore of edge2, waiting for the run to end"
dispatch edge2 restore false "$n" || exit 1
succeeded edge2 restore false

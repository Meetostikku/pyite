# Automate the drain: a manual workflow with guard rails

## Introduction

**Where the module stands.** `rb-primer` told the module's story. In `rb-run-write` you wrote the drain
runbook for edge2, and sam followed it literally to Verify. It works, but it is still a page of commands a
person types, one typo away from a router.

**The problem this lab is about.** A runbook that is proven, frequent and the same every time is a
candidate for automation, and automation repeats a mistake faster than a person. So the workflow you build
keeps what the careful person did: it checks its inputs, shows its plan before it changes anything, waits
for a second person's yes, and ends by checking the result from the customer's side.

**Where the tool came from.** Gitea Actions was built to be compatible with GitHub Actions' workflow format,
with a runner "based on nektos/act" ([Gitea blog, Feature Preview: Gitea
Actions](https://blog.gitea.com/feature-preview-gitea-actions/); `rb-primer` has the story). That is why the
GitHub documentation cited in this lab describes Gitea's workflow files too.

**Where this lab fits.** This is the fourth of five labs in the `rb-run` series, after `rb-run-write`.
Next, `rb-run-compare` measures one drain by hand and one by this workflow, and `rb-abort` asks what
happens when the workflow stops between the drain's two halves.

## Before you start

- `rb-run-write`: the drain runbook `runbooks/edge-drain.md`, what each of its steps does to edge2, and what sam's literal follow showed. Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own branches, pull requests and files from the earlier labs are replaced by the reference ones.
- `rb-primer`, "From runbook to automation, with guard rails": why each part of a runbook becomes a check in the automation. This lab builds those checks; it doesn't repeat the why.
- `cicd-reading-workflows`: how a workflow file reads (`on:`, `jobs:`, `runs-on:`, `needs:`, `run:`, the `gitea` and `secrets` contexts, the checkout as a `git fetch`). This lab uses all of it and adds one new trigger, `workflow_dispatch`.

## Scenario

isp2 works on the edge2 circuit tonight, and edge2 has to be drained first (Border Gateway Protocol (BGP) graceful shutdown, then Open Shortest Path First (OSPF) max-metric, as in `rb-run-write`) and restored after their all-clear. The runbook works: sam followed it literally in `rb-run-write` and reached Verify. But it is a page of commands to type at 3 a.m., and a typo goes straight to a router.

sam asks for the same steps as a workflow that anyone on the team can start, that shows its plan before it changes anything, that waits for a second person's yes, and that ends by checking the result. You build it in `netops/network`, through a pull request as always (main is protected: one approval, which sam gives when nothing in the pull request breaks the runbook lint).

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: Gitea user `you`, the command log | `192.168.0.10` |
| `git` | Gitea 28.5 with Actions; its runner (label `pyite`, account `ci`); the colleagues' bots | `192.168.0.11`, `http://git:3000` |
| `edge1`, `edge2` | edge routers, FRRouting (FRR) 10.4, autonomous system (AS) 64500, to isp1 and isp2 | `192.168.0.1`, `.2` |
| `core1`, `core2` | core routers, a shop web server behind each | `192.168.0.3`, `.4` |
| `cust1`, `cust2` | a customer of each Internet Service Provider (ISP); `ops-probe` asks the shop every second | `192.168.0.41`, `.42` |

The scripts the workflow calls are already in the repository, written by sam in November: `ops/edge-drain.sh EDGE drain|restore [--dry-run]` and `ops/edge-verify.sh EDGE drained|restored`. They run the runbook's commands over Secure Shell (SSH) as `netops`, and `ops/lib.sh` logs each command to `/var/log/pyite/workflow-commands.jsonl` on git. The runner's account `ci` holds a key the routers trust, and the Actions secret `CI_TOKEN` is the Gitea token of user `ci`, which may comment on and label tickets in `ops/tracker`.

## Concepts for this lab

### A workflow someone starts: workflow_dispatch

Every workflow so far ran because something happened in Git: a push, a pull request. A drain must not run because someone pushed. It runs when a person decides, for a ticket, with values that person chooses. That is the **`workflow_dispatch`** event: Gitea Actions supports it since version 1.23, "enabling users to manually trigger workflows on demand", with inputs entered in the web page (Gitea 1.23 release notes).

Gitea follows GitHub's syntax here, by design (Introduction).

Under `on: workflow_dispatch:`, `inputs:` declares each value the person gives, with:

| Key | What it does |
|---|---|
| `description` | the label next to the field in the form |
| `type` | one of `boolean`, `choice`, `number`, `environment` or `string` (GitHub Docs, workflow syntax); Gitea's form draws `choice` as a drop-down list, `boolean` as a check box, `number` as a number field and anything else as a text field (Gitea's template `workflow_dispatch_inputs.tmpl`) |
| `options` | for `choice` only: the values in the list |
| `default` | what the field holds when the form opens, and the value used when a run is started without it |
| `required` | the form won't submit the field empty |

In the jobs, `${{ inputs.edge }}` is the value. In the `inputs` context a boolean is a true Boolean and every other type, number included, is a string; in `github.event.inputs` (Gitea: `gitea.event.inputs`) all of them are strings (GitHub Docs). Gitea's own code does the same: it turns a boolean input into a Boolean and passes the rest as text (`services/actions/workflow.go`, `coerceDispatchInputTypes`).

Two facts shape the guard rails:

- **The form is not a check.** The web form only offers `edge1` and `edge2`. But the application programming interface (API) that starts a workflow takes `inputs` as "additional string properties" (Gitea API docs) and passes each one through as given: Gitea 28.5 doesn't compare a value with a choice's `options`, nor require a `required` input (`routers/api/v1/repo/action.go`, the dispatch handler). Anything that starts the workflow through the API can send `edge3`, or nothing. So the workflow checks its own inputs.
- **An input is untrusted text.** Pasted straight into a `run:` script, `${{ inputs.edge }}` becomes part of the script before bash reads it, and a value with a `;` in it would run as a command. GitHub's advice is to "set the value of the expression to an intermediate environment variable" (GitHub Docs, Secure use reference). The workflow sets `EDGE`, `ACTION`, `DRY_RUN` and `TICKET` once, under `env:`, and the scripts only ever read `"$EDGE"`.

### The four guard rails, and what each one stops

| Job | What it does | What it stops |
|---|---|---|
| `inputs` | each input is one of the values the form offers; the ticket is an open issue in `ops/tracker` | a typo or a blank reaching a router; a change no ticket explains |
| `plan` | prints the commands `ops/edge-drain.sh --dry-run` would send and posts them on the ticket; a dry run ends here | a change nobody has read before it happens |
| `approval` | a real run only: the ticket must carry the label `approved`, added after this run's plan by someone other than the person who started the run | one person's mistake going straight to the network |
| `run` | `ops/edge-drain.sh EDGE ACTION`, the runbook's commands, each logged | a step done from memory, or skipped |
| `verify` | `ops/edge-verify.sh` as the last step: the run is green only if edge2 is in the state asked for | a "success" that left the network half-drained |

Four of these five jobs are the guard rails; the other one, run, does the work they guard.

Each job `needs:` the one before it, so a failed job stops everything after it: Gitea doesn't start a job whose `needs` failed. A guard rail is only as good as its position: the inputs check is worth something because it runs before the first SSH session, not after.

### An approval from the ticket: labels and the timeline

`cicd-primer` showed that Gitea Actions has no approval for a job (it ignores `environment:`), and `cicd-pipe-deploy` built one from a protected branch. A drain changes no file, so there is no pull request to approve. The approval here is the change ticket's: the label `approved` (its description says it: "set by someone other than who runs it").

A label alone says only that it is there, not who put it there or when. Gitea's **timeline** of an issue does: `GET /repos/{owner}/{repo}/issues/{index}/timeline` "List all comments and events on an issue" (Gitea API docs), each with its `type`, `user` and `created_at`, and for a label event the `label`. In Gitea's code a label added is written as a comment of type `label` whose content is `"1"`, and a label taken away the same with no content (`models/issues/issue_label.go`), so in the API the event's `body` is `"1"` or `""`.

The approval job reads the timeline and takes the last `approved` event after this run's plan comment: it must be an addition, and its `user` must be neither the person who started the run (`gitea.actor`) nor `ci`, the workflow's own account.

Two more details make it honest:

- **A new plan takes the approval away.** The plan job removes `approved` before it posts the plan. An approval left on the ticket from yesterday's plan can't approve tonight's commands; whoever approves has seen this plan.
- **What it can't tell.** The timeline proves who added the label and when. It can't prove that person read the plan, and Gitea lets anyone with write access on `ops/tracker` add a label: there is no list of approvers for a label, as there is for a protected branch. Here that is the team (sam, priya, jo, lee) and `ci`, which the check refuses. In production you would add a check that the approver is in a team of change approvers (`GET /orgs/{org}/teams/{id}/members/{user}`).

In this lab sam's bot reads each "Plan for" comment that `ci` posts on a ticket and adds `approved` with a comment "Plan read: approved, go ahead."

## Part 1 — Inputs and the plan

### The idea

A dry run first: the workflow prints exactly what it would send to edge2, and stops. It takes the runbook's own commands from `ops/edge-drain.sh`, which prints them with `--dry-run`:

```show
title: "The plan: what a dry run prints"
text: "ops/edge-drain.sh run with --dry-run by the runner's account ci on git: the two configuration commands a drain sends to edge2, nothing sent."
simplifies: "One command; the plan job posts the same lines on the ticket."
scene: {type: terminal, host: "ci@git: netops/network", prompt: "$", from: "rb-run trial on the Yoga, Dec 23, FRR 10.4.1 (rb-trial-outputs t6)"}
simulate:
  - caption: "The dry run prints the plan and changes nothing: the first command turns on BGP graceful shutdown on edge2."
    run:
      cmd: ops/edge-drain.sh edge2 drain --dry-run
      out: |
        Plan for drain edge2 (dry run: nothing is changed):
        ssh edge2 'configure terminal
        router bgp 64500
         bgp graceful-shutdown'
      hl: {"dry run: nothing is changed": info, " bgp graceful-shutdown": warn}
  - caption: "The second makes edge2 the last resort in OSPF and offers its default route at metric 1000, so the cores leave by edge1."
    run:
      out: |
        ssh edge2 'configure terminal
        router ospf
         max-metric router-lsa administrative
         default-information originate always metric 1000'
      hl: {" max-metric router-lsa administrative": warn, "metric 1000": warn}
```

**Predict.** The form offers `edge1` and `edge2` in a list. Why does the `inputs` job still check that `EDGE` is one of them?

**Task 1.** Open the change ticket, then add the workflow with its inputs and its first two jobs, and start a dry run from the web page.

The change ticket first. In Gitea, open **ops/tracker** → **Issues** → **New Issue**, titled `Drain edge2 for isp2's circuit maintenance`, and say what and when in the body. Note the number Gitea gives it (`#N` in the page's title); the workflow's `ticket` input is that number.

Then the workflow, on a branch:

```bash on:ctl
cd /root/network && git switch main && git pull -q && git switch -c edge-drain-plan
mkdir -p .gitea/workflows && nano .gitea/workflows/edge-drain.yaml
```

```yaml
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
```

| Part | What it does |
|---|---|
| `on: workflow_dispatch: inputs:` | the only trigger: a person starts it, from the form or the API; four inputs, as in the Concepts table |
| `run-name:` | the run's title in the run list, built from the inputs: `drain edge2, ticket 2, dry run true` reads better than the last commit's message, and the checks read it |
| `env:` at the top | every job gets the four inputs as variables; the scripts quote them (`"$EDGE"`) and never contain `${{ inputs.… }}` |
| `case "$EDGE" in edge1\|edge2)` | an allow-list: the values that are right, everything else refused (not a list of what is wrong) |
| `[[ $TICKET =~ ^[1-9][0-9]{0,5}$ ]]` | the ticket is a whole number, so it can't change the Uniform Resource Locator (URL) it is put into |
| `GET $TRACKER/issues/$TICKET` | the ticket exists and is open; an issue, not a pull request (`pull_request` empty) |
| `needs: inputs` | plan runs only after inputs succeeded |
| `set -o pipefail` | the runner runs each step as `bash -e {0}` (the job log prints that line), and a pipeline's exit status is its last command's, here `tee`'s (Bash Reference Manual, Pipelines). Without `pipefail` a dry run that edge-drain.sh refuses would still leave the step green and post the refusal as the plan; with it, the step fails and the run stops there |
| `outputs: comment:` | the job hands the plan comment's id to later jobs, from `echo "comment=…" >> "$GITHUB_OUTPUT"` in the step with `id: post` |
| `DELETE …/labels/$id` | takes `approved` off the ticket: a new plan needs a new approval (Gitea's API takes the label's id, looked up by name) |
| `POST …/issues/$TICKET/comments` | the plan, as `ci` with `CI_TOKEN`; the body starts with `Plan for`, which is what sam's bot reads |

Commit it, open the pull request and merge it once sam has approved:

```bash on:ctl
git add .gitea/workflows/edge-drain.yaml
git commit -m "edge-drain: a manual workflow: inputs checked, the plan on the ticket"
pr open
pr merge <number pr open printed>
```

Now start a dry run from the web page. In Gitea, open **netops/network** → **Actions**, and pick **edge-drain.yaml** in the list of workflows on the left.

Above the runs Gitea says "This workflow has a workflow_dispatch event trigger." with a **Run Workflow** button. It opens the form: **Use workflow from** (the branch, `main`), then one field per input, labeled with its `description`: **Edge router** and **Drain or restore** as lists, **Dry run (print the plan, change nothing)** as a ticked check box (its `default: true`), **Change ticket in ops/tracker** as a number. Pick `edge2` and `drain`, leave the box ticked, type the ticket's number, and press **Run Workflow** at the bottom of the form.

### What happened

From a run of this lab (Dec 24, 2026), `pr runs 1` on ctl after the dry run. The title is the one `run-name` builds; the run's number counts the pull requests' lint runs too:

```text
run 4: workflow_dispatch main, 5ac4fd2ce8 drain edge2, ticket 2, dry run true: completed success
    job 4 inputs: completed success
    job 5 plan: completed success
```

`pr log 4`, the inputs job, cut to the inputs and the two checks' answers:

```text
…
::group::Inputs
action: drain
dry_run: true
edge: edge2
ticket: 2
::endgroup::
…
inputs: drain edge2, ticket 2, dry run true
…
ticket #2: Drain edge2 for isp2's circuit maintenance
Cleaning up container for job inputs
Job succeeded
```

The ticket's comments in that run, three seconds apart: ci's plan, then sam's answer.

```text
--- ci, 2026-12-24T20:19:41Z:
Plan for drain edge2 (edge-drain run 4, dry run, started by you):
…
Plan for drain edge2 (dry run: nothing is changed):
ssh edge2 'configure terminal
router bgp 64500
 bgp graceful-shutdown'
ssh edge2 'configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000'
…

--- sam, 2026-12-24T20:19:44Z:
Plan read: approved, go ahead.
```

The plan on the ticket is what a reviewer reads. It is the dry run's output, not a description written by hand, so it can't drift from what the run would do.

The Predict: because the form isn't the only way in. The API takes any text for a choice (Part 3), and the check costs one `case` line.

```quiz
question: "The workflow sets EDGE: ${{ inputs.edge }} under env: and its scripts read \"$EDGE\". Why not write ${{ inputs.edge }} straight into the run: script?"
choices:
  - text: "The expression is pasted into the script's text before bash reads it, so a value with a ; in it would run as a command"
    correct: true
    why: "Through env: the value reaches bash as data in a variable, and quoted it stays one word. GitHub's secure-use advice is exactly this: an intermediate environment variable."
  - text: "Because ${{ inputs.edge }} is empty inside a run: script"
    why: "It isn't empty; it is substituted into the text, which is the danger."
  - text: "Because env: checks the value against the choice's options"
    why: "Nothing checks options for an API dispatch, env: included: that is the inputs job's case line."
```

```quiz
question: "The plan job takes the label approved off the ticket before it posts the plan. What would go wrong without that?"
choices:
  - text: "An approval left from an earlier plan, a dry run's say, could let a later real run through without anyone reading its plan"
    correct: true
    why: "The approval job only counts an addition after this run's plan comment; removing the label first makes the ticket show that, too. Whoever approves has seen this plan."
  - text: "Gitea would refuse to add the same label twice"
    why: "Gitea would simply keep the label; the problem is what an old label means, not an error."
  - text: "The dry run would change edge2"
    why: "A dry run ends after plan whatever the ticket says: approval has if: inputs.dry_run == false, and run and verify need approval."
```

## Part 2 — The approval, the run, and verify last

### The idea

A real run goes on past the plan: it waits for the approval, runs the runbook's commands, and checks. The verify step is what turns "the commands returned 0" into "edge2 is drained": it asks edge2 for its configuration, edge1 for its best path to isp2's customers and core2 for its default route.

```show
title: "The run and verify jobs, as the runner runs them"
text: "ops/edge-drain.sh and ops/edge-verify.sh run by the runner's account ci on git: the drain of edge2, then the check that it is drained."
simplifies: "The two scripts on their own; in the workflow each is a job's step, after inputs, plan and approval."
scene: {type: terminal, host: "ci@git: netops/network", prompt: "$", from: "rb-run trial on the Yoga, Dec 23, FRR 10.4.1 (rb-trial-outputs t6)"}
simulate:
  - caption: "run: graceful shutdown first (each command printed with + as ops/lib.sh logs it), then it waits until edge1 reaches isp2's customers through isp1."
    run:
      cmd: ops/edge-drain.sh edge2 drain
      out: |
        + ssh edge2 configure terminal
        router bgp 64500
         bgp graceful-shutdown
        waiting until edge1 reaches 192.0.2.0/24 through its own ISP (100.64.1.0)
      hl: {"waiting until edge1 reaches 192.0.2.0/24 through its own ISP (100.64.1.0)": info}
  - caption: "Only then the OSPF half. The whole drain took about 4 seconds in the trial."
    run:
      out: |
        + ssh edge2 configure terminal
        router ospf
         max-metric router-lsa administrative
         default-information originate always metric 1000
        drain edge2: done
      hl: {"drain edge2: done": ok}
  - caption: "verify: the configuration has both lines, edge1 uses isp1 (100.64.1.0), core2 leaves by core1 (10.0.0.4). Exit 0: the job is green."
    run:
      cmd: ops/edge-verify.sh edge2 drained
      out: |
        edge2: bgp graceful-shutdown on, ospf max-metric on
        edge1: best path to 192.0.2.0/24 via 100.64.1.0
        core2: default route via 10.0.0.4
        verify: edge2 is drained
      hl: {"via 100.64.1.0": ok, "via 10.0.0.4": ok, "verify: edge2 is drained": ok}
```

**Predict.** You start a real run yourself. sam's bot adds `approved` after the plan. Would the approval job pass if *you* had added the label instead? And if the label was still on the ticket from the dry run?

**Task 2.** Add the `approval`, `run` and `verify` jobs, merge, then drain edge2 for real from ctl with the API, and restore it.

Append to `.gitea/workflows/edge-drain.yaml`, on a new branch from main:

```yaml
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
```

| Part | What it does |
|---|---|
| `if: ${{ inputs.dry_run == false }}` | a dry run skips approval, and with it run and verify, which need it; `inputs.dry_run` is a Boolean, so it is compared with `false`, not `'false'` |
| `PLAN: ${{ needs.plan.outputs.comment }}` | the plan comment's id from the plan job: only events after it count |
| `…/issues/$TICKET/timeline` | every comment and event on the ticket, oldest first, with `id`, `type`, `user`, `body`, `label`, `created_at` |
| `select(.id > $plan and .type == "label" and .label.name == "approved") \| last` | the newest `approved` event after the plan; `body` `"1"` is an addition |
| `for i in $(seq 60)` … `sleep 3` | waits up to 3 minutes for a reviewer, then refuses: a run never waits forever |
| `"$who" = "$ACTOR"` | `gitea.actor` is who started the run; the approver must be someone else, and not `ci` |
| `needs: approval` | no approval, no run: `run` never starts |
| `ops/edge-verify.sh …` | the last step of the last job: the run's color is the network's state, not the scripts' exit codes |

Commit, `pr open`, `pr merge` as in Task 1. Then start a real drain from ctl, through Gitea's API:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -sS -X POST \
  -H "Authorization: token $T" \
  -H "Content-Type: application/json" \
  "http://git:3000/api/v1/repos/netops/network/actions/workflows/edge-drain.yaml/dispatches?return_run_details=true" \
  -d '{"ref": "main", "inputs": {"edge": "edge2", "action": "drain", "dry_run": "false", "ticket": "<the ticket number>"}}'
```

| Argument | What it does |
|---|---|
| `T=$(cat ~/.config/gitea/token)` | your Gitea token (ctl's setup made it: scopes `write:repository`, `write:issue`, ...); starting a workflow needs write access to the repository |
| `-sS` | silent, but still show an error |
| `-X POST` | the method: `POST /repos/{owner}/{repo}/actions/workflows/{workflow_id}/dispatches`, "Create a workflow dispatch event" (Gitea API docs) |
| `-H "Authorization: token $T"` | who you are: the run's actor is `you`, as from the web page |
| `-H "Content-Type: application/json"` | the body is JavaScript Object Notation (JSON) (the API also takes a form) |
| `…/workflows/edge-drain.yaml/…` | the workflow's id is its file name under `.gitea/workflows/` |
| `?return_run_details=true` | answer with the new run's id and links (`workflow_run_id`, `html_url`) instead of an empty 204 No Content |
| `"ref": "main"` | required: the branch whose copy of the workflow (and of `ops/`) runs |
| `"inputs": {…}` | the four inputs, every value a string, even `"false"` and the ticket number; Gitea turns `dry_run` into a Boolean itself |

Follow it with `pr runs 1`, and the ticket's comments in Gitea. When verify has passed, restore with the same call and `"action": "restore"`.

### What happened

The curl answers with one line of JSON: the new run's `workflow_run_id`, `run_url` and `html_url` (Task 3 shows one). From a run of this lab (Dec 24, 2026), `pr runs 2` after the drain and the restore:

```text
run 6: workflow_dispatch main, ec3f2de6ee restore edge2, ticket 2, dry run false: completed success
    job 11 inputs: completed success
    job 12 plan: completed success
    job 13 approval: completed success
    job 14 run: completed success
    job 15 verify: completed success
run 5: workflow_dispatch main, ec3f2de6ee drain edge2, ticket 2, dry run false: completed success
    job 6 inputs: completed success
    job 7 plan: completed success
    job 8 approval: completed success
    job 9 run: completed success
    job 10 verify: completed success
```

The drain's three last jobs, each cut to what its step printed. `pr log 8` (approval), `pr log 9` (run) and `pr log 10` (verify):

```text
approved by sam at 2026-12-24T20:23:05Z, after the plan (comment 23); started by you
```

```text
+ ssh edge2 configure terminal
router bgp 64500
 bgp graceful-shutdown
waiting until edge1 reaches 192.0.2.0/24 through its own ISP (100.64.1.0)
+ ssh edge2 configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000
drain edge2: done
```

```text
edge2: bgp graceful-shutdown on, ospf max-metric on
edge1: best path to 192.0.2.0/24 via 100.64.1.0
core2: default route via 10.0.0.4
verify: edge2 is drained
```

The ticket's timeline in Gitea holds the whole exchange. Here it is as its API lists it, one line per event (id, time, type, who), from the dry run of Task 1 to the restore:

```text
16 2026-12-24T20:19:41Z comment by ci: Plan for drain edge2 (edge-drain run 4, dry run, started by you):
17 2026-12-24T20:19:44Z label by sam: label approved added
18 2026-12-24T20:19:44Z comment by sam: Plan read: approved, go ahead.
22 2026-12-24T20:23:03Z label by ci: label approved removed
23 2026-12-24T20:23:03Z comment by ci: Plan for drain edge2 (edge-drain run 5, real run, waiting for an approval, started by you):
24 2026-12-24T20:23:05Z label by sam: label approved added
25 2026-12-24T20:23:05Z comment by sam: Plan read: approved, go ahead.
26 2026-12-24T20:23:16Z label by ci: label approved removed
27 2026-12-24T20:23:16Z comment by ci: Plan for restore edge2 (edge-drain run 6, real run, waiting for an approval, started by you):
28 2026-12-24T20:23:17Z label by sam: label approved added
29 2026-12-24T20:23:18Z comment by sam: Plan read: approved, go ahead.
```

The approval job of run 5 waited for an event after comment 23, its own plan: event 24, sam's label. The label from the dry run (17) had been taken away by event 22.

The restore runs the same jobs: its own plan (the two `no` lines, OSPF first, then BGP), a fresh approval, then verify `restored`: edge1 back to `10.255.0.2`, core2 to `10.0.0.2`.

```show
title: "One real run, job by job"
text: "The real drain of edge2 in Task 2 and the typo run of Task 3, as Gitea ran their five jobs."
simplifies: "The jobs and their result; each job's log is in the Actions page."
scene:
  type: lanes
  lanes: [{good: "drain edge2"}, {typo: "drain edge3"}]
  slots: [inputs, plan, approval, run, verify]
  from: "rb-run-automate capture on the Mac, Dec 24 2026 (pr runs 3: runs 5 and 7)"
simulate:
  - caption: "Both runs start with inputs. edge2 is on the list and the ticket is open; edge3 isn't: that job fails, before any SSH session."
    pins: {now: inputs}
    mark: {good.inputs: {text: success, tone: ok}, typo.inputs: {text: failure, tone: bad}}
  - caption: "Nothing after a failed job starts: the typo run's plan, approval, run and verify are skipped. No router was touched."
    mark: {typo.plan: {text: skipped, tone: muted}, typo.approval: {text: skipped, tone: muted}, typo.run: {text: skipped, tone: muted}, typo.verify: {text: skipped, tone: muted}}
  - caption: "The good run's plan job takes approved off the ticket and posts the plan as ci."
    pins: {now: plan}
    mark: {good.plan: {text: plan posted, tone: info}}
  - caption: "approval waits until approved appears after the plan, added by sam, not by you who started it."
    pins: {now: approval}
    mark: {good.approval: {text: approved by sam, tone: ok}}
  - caption: "run sends the runbook's commands to edge2, graceful shutdown first, and waits for edge1 to move to isp1."
    pins: {now: run}
    mark: {good.run: {text: success, tone: ok}}
  - caption: "verify, the last step: edge2 drained, edge1 via isp1, core2 via core1. Only now is the run green."
    pins: {now: verify}
    mark: {good.verify: {text: success, tone: ok}}
```

The Predict: no to both. Your own label is refused by name (`approved was added by you, who started this run`), and the dry run's label is gone, because the real run's plan job took it away before posting the new plan; only an addition after that plan counts.

```quiz
question: "In a real run, every command of the run job exits with 0, but ops/edge-verify.sh finds edge1 still reaching isp2's customers through edge2. What does Gitea show?"
choices:
  - text: "The run fails: verify is the last job, so the run's color is edge2's state, not the scripts' exit codes"
    correct: true
    why: "A command that exits 0 says the router took it. Verify asks edge2, edge1 and core2 what the network does now; only then is the run green."
  - text: "The run succeeds, because the router accepted every command"
    why: "That is what the run job proves, and why verify comes after it: accepted isn't the same as drained."
  - text: "Gitea runs the run job again until verify passes"
    why: "Nothing retries: a failed job ends the run, and a person reads why."
```

```quiz
question: "The curl call sends \"dry_run\": \"false\" as a string, yet the approval job's if: inputs.dry_run == false lets it run. Why?"
choices:
  - text: "Gitea turns a boolean input into a Boolean in the inputs context, whatever text the API sent"
    correct: true
    why: "Gitea's coerceDispatchInputTypes converts boolean inputs; the rest stay strings. In gitea.event.inputs all of them are strings, so there the comparison would be with 'false'."
  - text: "Because a non-empty string always equals false"
    why: "The comparison works because Gitea converted the value before the expression read it, not because of how a string compares."
  - text: "Because the form, not the API, sets the type"
    why: "The run came from the API, not the form; the conversion happens in Gitea's dispatch code for both."
```

## Part 3 — The bad day: a typo

### The idea

The web form can't send `edge3`. The API can, and so can a script, a chat bot or a colleague's alias that starts the workflow for them. A typo by hand, in the runbook, goes into the router as typed. In the workflow it meets the `inputs` job first. The scripts have their own check too: `ops/edge-drain.sh` refuses an unknown edge before it opens an SSH session (exit code 2).

The workflow doesn't rely on that: a check in the first job stops the run before the plan is posted, the ticket is touched or the approval is asked for.

```show
title: "The script's own check, one layer down"
text: "ops/edge-drain.sh given edge3 by the runner's account ci on git: it prints its usage and exits 2, without opening an SSH session."
simplifies: "The script on its own; in the workflow the inputs job refuses edge3 before this script is ever called."
scene: {type: terminal, host: "ci@git: netops/network", prompt: "$", from: "rb-run trial on the Yoga, Dec 23, FRR 10.4.1 (rb-trial-outputs t6)"}
simulate:
  - caption: "edge3 isn't edge1 or edge2: the script stops at its first line of checks. No command reaches a router."
    run:
      cmd: ops/edge-drain.sh edge3 drain
      out: |
        usage: ops/edge-drain.sh edge1|edge2 drain|restore [--dry-run]
      hl: {"edge1|edge2": warn}
  - caption: "Its exit code is 2, so a job that called it would fail. The inputs job fails earlier, with a reason a person can read."
    run:
      cmd: echo $?
      out: |
        2
      hl: {"2": bad}
```

**Predict.** You start a run with `"edge": "edge3"`. Which jobs of the run end in failure, which never start, and does the ticket get a comment?

**Task 3.** Start the workflow from ctl with a typo in the edge, as a real run, and read what it did.

```bash on:ctl
curl -sS -X POST -H "Authorization: token $T" -H "Content-Type: application/json" \
  "http://git:3000/api/v1/repos/netops/network/actions/workflows/edge-drain.yaml/dispatches?return_run_details=true" \
  -d '{"ref": "main", "inputs": {"edge": "edge3", "action": "drain", "dry_run": "false", "ticket": "<the ticket number>"}}'
sleep 15; pr runs 1
pr log <the inputs job's number>
ssh edge2 'show running-config' | grep -E 'graceful-shutdown|max-metric' || echo "edge2: not drained"
```

### What happened

Gitea answers the curl as it did for edge2: a `workflow_run_id` and the run's links, no error. In a run of this lab (Dec 24, 2026), the same call made once more after Task 3 (so its run is 8, one past yours) got:

```text
{"workflow_run_id":8,"run_url":"http://git:3000/api/v1/repos/netops/network/actions/runs/8","html_url":"http://git:3000/netops/network/actions/runs/8"}
```

In the same run, `pr runs 1` after Task 3's typo run, then `pr log 16`, its inputs job, cut to the inputs and the end:

```text
run 7: workflow_dispatch main, ec3f2de6ee drain edge3, ticket 2, dry run false: completed failure
    job 16 inputs: completed failure
    job 17 plan: completed skipped
    job 18 approval: completed skipped
    job 19 run: completed skipped
    job 20 verify: completed skipped
```

```text
…
::group::Inputs
action: drain
dry_run: false
edge: edge3
ticket: 2
::endgroup::
…
refused: edge is edge1 or edge2, not 'edge3'
##[error]Process completed with exit code 1.
Cleaning up container for job inputs
Job failed
job 'inputs' failed
```

Gitea marks the four jobs after the failed one `skipped`. The ticket's newest comment was still sam's answer to the restore's plan, from before the typo run, and the check on edge2:

```text
edge2: not drained
```

Gitea took `edge3` without a word: the API checks that `ref` is there, not what an input holds. The inputs job refused it with the reason. The plan was never printed, so no comment went to the ticket, sam had nothing to approve, and no SSH session was opened. That last point is what the job order buys: the cheapest check runs first, before anything has a side effect.

```quiz
question: "A teammate moves the edge check from the inputs job into the run job, just before ops/edge-drain.sh. A run with edge3 still fails. What is lost?"
choices:
  - text: "The plan for edge3 is posted on the ticket and the approval is asked for before the typo is found"
    correct: true
    why: "The check still stops the router change, but only after side effects: a plan comment for a router that doesn't exist, an approval spent on it. A guard rail belongs before the first thing it protects."
  - text: "Nothing: the run fails either way"
    why: "The color is the same; what happened before the failure isn't. The ticket now holds a plan and an approval for edge3."
  - text: "The approval job lets edge3 through, because sam approved it"
    why: "The approval says someone read a plan; it doesn't check the inputs. The run job's check still refuses edge3."
```

## Summary

- You turned the drain runbook into a workflow that runs only when a person starts it, from the web form or the API, with four inputs.
- The form is not a check, because the API passes any value through, so the first job tests every input against a list of what is right.
- An input is untrusted text: it reaches the scripts as a quoted environment variable, never pasted into a script.
- A dry run posts the script's own plan on the ticket and stops, so the reviewer reads exactly the commands a real run would send.
- The approval is a label added after this run's plan by someone other than the person who started the run; each new plan takes an old approval away.
- You drained and restored edge2 for real, and the run turned green only after verify had asked the routers what state they were in.
- A run with edge3 failed in the first job, before any plan, approval or SSH session: a guard rail belongs before the first thing it protects.
- The label shows who approved and when, not that they read the plan.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| workflow_dispatch | the event that starts a workflow because a person asked for it | A workflow someone starts: workflow_dispatch |
| Input | a value the person gives when starting the run; untrusted text until it is checked | A workflow someone starts: workflow_dispatch |
| Allow-list | a check that accepts only the values known to be right and refuses everything else | Part 1 — Inputs and the plan |
| Guard rail | a check that stops the workflow before it does something unsafe | The four guard rails, and what each one stops |
| Plan | the commands a run would send, printed by a dry run and posted on the ticket | The four guard rails, and what each one stops |
| Timeline | Gitea's list of every comment and event on an issue, with who did it and when | An approval from the ticket: labels and the timeline |
| Approval | the label a second person adds to the ticket after this run's plan | An approval from the ticket: labels and the timeline |
| Actor | the user who started the run, who may not approve it | An approval from the ticket: labels and the timeline |
| Verify job | the last job, which asks the routers for their state, so the run's color is the network's state | Part 2 — The approval, the run, and verify last |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check rb-run-automate
```

## Security lens

- `CI_TOKEN` can comment on and label every ticket in `ops/tracker`. Every workflow in `netops/network` can read it, and so can anyone who can push a workflow change that reaches the runner; protecting main is part of protecting the token.
- The runner's account `ci` holds a key every router trusts, and every workflow on that runner can use it. A pull request's workflow runs on the same runner: only `runbook-lint` runs on pull requests here, and it calls no router, but the review of main is what keeps it that way.
- The approval is a label any write user of `ops/tracker` can add. The workflow refuses the actor (whoever started the run) and its own account; a team of approvers checked by the job would narrow it further.
- Every command the workflow sends is logged twice: in the job's log in Gitea and in `/var/log/pyite/workflow-commands.jsonl` on git. A router change with no matching run is a change made outside the workflow.
- Inputs reach the scripts through `env:` and quoted variables, never through `${{ }}` inside a script, so a crafted input can't become a command.

## Further consideration

1. The workflow drains one edge. What would you add before letting it drain edge1 while edge2 is already drained?
2. The approval job waits 3 minutes. What should happen to a drain approved at 23:00 and started at 03:00?
3. The bot approves every plan it sees. What would a real reviewer check in the plan that a bot can't?

## Reference

- [Gitea blog, Feature Preview: Gitea Actions (xinyu, December 19, 2022)](https://blog.gitea.com/feature-preview-gitea-actions/): "compatible with GitHub Actions" in its workflow format, a runner "based on nektos/act" (Introduction)
- [Gitea 1.23.0 release notes](https://blog.gitea.com/release-of-1.23.0): Actions support the `workflow_dispatch` event, "enabling users to manually trigger workflows on demand", with inputs from the UI (Concepts)
- [GitHub Docs, Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/writing-workflows/workflow-syntax-for-github-actions): `on.workflow_dispatch.inputs`, its types, `required`, `default`, `options`; boolean inputs are Booleans in the `inputs` context and strings in `github.event.inputs` (Concepts, Part 1)
- [Bash Reference Manual, Pipelines](https://www.gnu.org/software/bash/manual/html_node/Pipelines.html): a pipeline's return status is the last command's unless `pipefail` is set (Part 1)
- [GitHub Docs, Secure use reference](https://docs.github.com/en/actions/reference/security/secure-use): an intermediate environment variable for an expression used in a script (Concepts, Security lens)
- [Gitea API, Create a workflow dispatch event](https://docs.gitea.com/api/1.24/operations/actions-dispatch-workflow/): `POST /repos/{owner}/{repo}/actions/workflows/{workflow_id}/dispatches`, `ref` required, `inputs` as string properties (Part 2)
- [Gitea API, List all comments and events on an issue](https://docs.gitea.com/api/1.24/operations/issue-get-comments-and-timeline/): `GET /repos/{owner}/{repo}/issues/{index}/timeline`, each with `type`, `user`, `label`, `created_at` (Concepts, Part 2)
- Gitea v28.5.0 source: [routers/api/v1/repo/action.go](https://github.com/go-gitea/gitea/blob/v28.5.0/routers/api/v1/repo/action.go) (the dispatch handler passes inputs through, `return_run_details`), [services/actions/workflow.go](https://github.com/go-gitea/gitea/blob/v28.5.0/services/actions/workflow.go) (booleans coerced, the rest strings), [models/issues/issue_label.go](https://github.com/go-gitea/gitea/blob/v28.5.0/models/issues/issue_label.go) (a label added is a comment with content "1"), [templates/repo/actions/workflow_dispatch_inputs.tmpl](https://github.com/go-gitea/gitea/blob/v28.5.0/templates/repo/actions/workflow_dispatch_inputs.tmpl) (the form's fields per type) (Concepts, Parts 1–3)
- `rb-primer`: guard rails, and what automation breaks faster; `cicd-reading-workflows`: the workflow file; `cicd-primer`: no approval for a job in Gitea Actions

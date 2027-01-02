# Standard and emergency changes: the edge drain, an incident, a collision

## Introduction

**What standard and emergency changes are, and the problem they solve.** Not every change needs the same review. A
**standard change** is a routine change done the same way every time, approved once as a kind, so each use doesn't
wait for a reviewer who would approve it anyway. An **emergency change** is made during an incident, when the
normal path would take longer than the damage can wait; its review moves from before the change to after it.
Both are shortcuts, and both need a record, or the next change on the same router is planned blind.

**Where it came from.** `chg-primer` tells where change management came from, ITIL (formerly the Information
Technology Infrastructure Library) and the guides of the National Institute of Standards and Technology (NIST)
included. The three kinds of change, standard, normal and emergency, are in both: the Concepts below quote NIST's
Special Publication (SP) 800-128 and ITIL side by side.

**Where this lab fits.** This is the last lab of the window series in `ops-change`, after `chg-window-drain`
measured the drain. You make the edge drain a standard change, use it for a provider's maintenance, make an
emergency change during a short incident, and meet two changes that collide on one router. The canary lab,
`chg-canary`, follows the series.

## Before you start

- `chg-window-drain`: the edge drain's steps, Border Gateway Protocol (BGP) graceful shutdown first, then Open
  Shortest Path First (OSPF) max-metric. This lab runs them as a standard change.
- `chg-primer`: the three kinds of change, standard, normal and emergency.
- `chg-window-rollback`: a revert of a merge through the pipeline. Here you do one in an emergency.
- Next lab starts each lab of this series from the reference state: it redeploys the network and applies the earlier
  labs' solutions, so the issue and pull request numbers this workbook names are the ones you get.

## Scenario

`isp1` has announced maintenance on `edge1`'s circuit tonight, and it won't be the last: providers do this every few
weeks. Each time, someone drains the edge with the `edge-drain` workflow and restores it after, the same steps every
time. sam suggests making that a standard change, approved once as a kind. Then jo's change from yesterday, CHG-1003, is
still waiting for whoever is on to merge it "after the drain work". It is approved, and it is only a description. Or so
the request says.

| Node | Role | Addresses |
|---|---|---|
| `edge1` | Internet edge, autonomous system (AS) 64500, to `isp1` (AS 64511) | lo `10.255.0.1`, eth2 `100.64.1.1/31` |
| `edge2` | Internet edge, AS 64500, to `isp2` (AS 64512) | lo `10.255.0.2`, eth2 `100.64.2.1/31` |
| `core1`, `core2` | the site cores, OSPF area 0 | `core2` eth4 `198.51.100.65/26`: `web2`'s gateway |
| `web1`, `web2` | the shop | `198.51.100.10`, `198.51.100.74` |
| `cust1`, `cust2` | customers behind `isp1` and `isp2`, probing `web1`, `web2` and the shop every second | `203.0.113.10`, `192.0.2.10` |
| `ctl`, `git` | your workstation, Gitea with the pipeline's runner | `192.168.0.10`, `.11` |

## Concepts for this lab

### Three kinds of change, three ways to approve

A **standard change** is a routine change done the same way every time, approved once as a kind. The National
Institute of Standards and Technology (NIST) Special Publication (SP) 800-128 calls these "preapproved (i.e., changes
that are not sent to the CCB for approval)", the CCB being the configuration control board, and adds: "Preapproved
changes are still tested and documented prior to implementation." So each use still gets a change request. It just
doesn't wait for a review.

The idea is not NIST's alone. ITIL (formerly the Information Technology Infrastructure Library), a framework of
practices for running IT services, "defines three types of changes": standard, normal and emergency. Its standard kind
is "low-risk, commonly repeated, and pre-approved", and the reason it can skip review each time is that its process,
"presumably", "has already gone through change management's risk assessment and approval process once". Atlassian's
guide adds that, for many companies, standard changes "are a prime opportunity for automation" ([Atlassian, IT change
management](https://www.atlassian.com/itsm/change-management)), which is exactly what the edge-drain workflow is.

An **emergency change** is made during an incident, when the normal path would take longer than the damage can wait.
SP 800-128 again: "unscheduled changes are still managed and controlled", and they are "reviewed/resolved by the CCB as
soon as is practical after unscheduled changes are made". The review moves from before the change to after it.

### Where each approval lives at Copperleaf

The pipeline's gate, `tools/change-gate.py`, lets a commit through for an open change request labeled `chg:approved`,
`chg:standard` or `chg:emergency`. The edge drain is not a commit: it runs from the `edge-drain` workflow by hand, and
its approval step, `tools/ticket-approved.py`, wants a ticket labeled `approved` by someone other than whoever runs it.
For the drain to be standard, that step must accept `chg:standard`, and the form for standard requests must exist.
Both are changes, so making a kind standard is itself a normal change, reviewed and approved once.

## Part 1 — Approve the kind once

### Why

The review of a standard change happens when the kind is defined. What sam and priya approve now is the workflow: it
can only drain or restore `edge1` or `edge2`, prints its plan on the ticket first, and checks its own result. Later uses
can't do anything else, which is what makes approving them in advance safe.

```show
title: "Three kinds of change at Copperleaf"
text: "Who approves each, when, and what lets the work run."
simplifies: "The labels as ops/tracker's README defines them, and the two places that read them."
scene: {type: table, from: "ops/tracker README; netops/network tools/change-gate.py and tools/ticket-approved.py"}
tables:
  "kinds of change":
    columns: [kind, label, approved, reviewed]
    rows:
      - [normal, chg:approved, "priya, each one", "sam, before"]
      - [standard, chg:standard, "once, as a kind", "when the kind is made"]
      - [emergency, chg:emergency, nobody waits, "sam, after it closes"]
simulate:
  - caption: "Normal: sam reviews each request and priya approves it, before the window. CHG-1001 and CHG-1002 were normal."
    mark: {"kinds of change": {normal: info}}
  - caption: "Standard: approved once as a kind. Each use is opened with chg:standard and goes straight to its window."
    mark: {"kinds of change": {normal: null, standard: ok}}
  - caption: "Emergency: made during an incident, labeled chg:emergency, and reviewed by sam once it is closed."
    mark: {"kinds of change": {standard: null, emergency: warn}}
```

**Task 1.** Open CHG-1005, the normal change that makes the edge drain standard, and comment `/ready`:

```bash on:ctl
mkdir -p ~/changes/CHG-1005 && cat > ~/changes/CHG-1005/request.md <<'EOF'
### Why

Every provider maintenance needs an edge drained and restored (OPS-311 was one). The edge-drain workflow does it the same way each time; a full review each time adds nothing.

### What changes

ops/tracker: a second issue form, .gitea/ISSUE_TEMPLATE/standard.yaml (Standard change: edge drain), labels change and chg:standard. netops/network: tools/ticket-approved.py accepts an open ticket labeled chg:standard.

### Risk

low

### Blast radius

shop (web1 and web2, owner priya): a drain moves its traffic to the other edge. The workflow can only drain or restore edge1 or edge2.

### Window

today, outside the shop's busy hours (12:00-14:00 America/Chicago)

### Plan

1. Push the form to ops/tracker
2. Pull request: ticket-approved.py accepts chg:standard; merge
3. Close CHG-1005

### Pre-check

pr checks on the pull request: the gate finds CHG-1005 approved.

### Rollback trigger

Any edge-drain run refused or failed after the change, or probe loss over 5 % for 30 s from cust1 or cust2 (chg-watch).

### Rollback plan

Revert the pull request's merge commit through the pipeline, and remove the form from ops/tracker.

### Post-check

A dry run of edge-drain on a chg:standard ticket prints its plan; the real run passes its approval step.

### Communication

priya and sam on this request.
EOF
chg open "CHG-1005 edge drain: a standard change" ~/changes/CHG-1005/request.md change
N=$(chg number CHG-1005); sleep 10; chg comment "$N" /ready
sleep 10; chg show "$N" | head -n 3
```

### What happened

sam reads the request when it opens, and priya approves it on `/ready`, because its trigger names a number: the same
normal path as CHG-1001. The approval is for the kind: the form and the approval step, not for any one drain.

**Task 2.** Add the form to `ops/tracker`, change the approval step through the pipeline, and close CHG-1005:

```bash on:ctl
cd /root && git clone -q http://git:3000/ops/tracker.git 2>/dev/null; cd /root/tracker && git pull -q
cat > .gitea/ISSUE_TEMPLATE/standard.yaml <<'EOF'
name: "Standard change: edge drain"
about: "Drain and restore edge1 or edge2 for a provider's maintenance, with the edge-drain workflow. Pre-approved (CHG-1005)."
title: "CHG-"
labels: ["change", "chg:standard"]
body:
  - type: markdown
    attributes:
      value: "Pre-approved as a kind by CHG-1005: run netops/network's edge-drain workflow, dry run first, then drain, verify, restore. Anything else is a normal change."
  - type: dropdown
    id: edge
    attributes:
      label: Edge
      options: ["edge1", "edge2"]
    validations:
      required: true
  - type: textarea
    id: why
    attributes:
      label: Why
      description: The provider's maintenance, with its ticket or notice.
    validations:
      required: true
  - type: input
    id: window
    attributes:
      label: Window
      description: Start and end, in UTC.
    validations:
      required: true
  - type: textarea
    id: trigger
    attributes:
      label: Rollback trigger
      value: "Probe loss over 5 % for 30 s from cust1 or cust2 (chg-watch): restore at once."
    validations:
      required: true
EOF
git add .gitea/ISSUE_TEMPLATE/standard.yaml && git commit -qm "Standard change form: edge drain (CHG-1005)" && git push -q
cd /root/network && git switch main && git pull -q && git switch -c standard-edge-drain
python3 - <<'PY'
p = "tools/ticket-approved.py"
s = open(p).read()
s = s.replace('if "approved" not in labels:',
              'if "chg:standard" in labels:\n'
              '    print(f"ok: ops/tracker#{n} is a standard change (chg:standard), approved as a kind; run by {actor}")\n'
              '    sys.exit(0)\n'
              'if "approved" not in labels:', 1)
open(p, "w").write(s)
PY
git diff
git commit -qam "edge-drain: a chg:standard ticket is approved as a kind (CHG-1005)"
N=$(chg number CHG-1005)
P=$(pr open "edge-drain: accept standard changes" "$N" | sed -n 's/^#\([0-9]*\) .*/\1/p'); echo "$P"
pr merge "$P"
sleep 45; pr runs 1
chg label "$N" add chg:done && chg close "$N"
```

| Part | Meaning |
|---|---|
| `labels: ["change", "chg:standard"]` | the labels the form sets on every request opened from it (Gitea docs, issue templates) |
| `type: dropdown`, `input`, `textarea`; `validations: required` | the form's fields; a required one can't be left empty |
| `value:` | the field starts filled in: the trigger is part of the approved kind |
| `if "chg:standard" in labels:` | the new rule, placed after the check that the ticket is open, before the `approved` rule |
| `pr open TITLE "$N"` | the pull request's description names CHG-1005, so the gate finds an approved request |

In [Gitea](web:git:3000), `ops/tracker` → **Issues** → **New issue** now offers two forms.

### What happened

The pull request passed the gate on CHG-1005's approval, sam approved the diff, and the deploy job ran. Nothing on the
routers changed: the approval step is read by the workflow from `main` each time it runs. CHG-1005 is closed only after
the deploy, because the gate refuses a closed request.

```quiz
question: "Anyone with write access to ops/tracker can add the label chg:standard to any issue. What stops someone from using it to deploy an unreviewed router change?"
choices:
  - text: "Nothing in the approval step itself: change-gate.py accepts chg:standard for any pull request, so the label is only as safe as who may set it"
    correct: true
    why: "The kind is defined by the workflow, but the gate trusts the label. Who can label issues, and an audit of who did, is part of the control."
  - text: "Gitea refuses chg:standard on issues not opened from the standard form"
    why: "A form only sets its labels when an issue is opened from it; anyone with write access can add the same label to any issue later."
  - text: "sam reviews every chg:standard request when it opens"
    why: "He doesn't, by design: a standard change is pre-approved."
```

## Part 2 — Use it: drain edge1 for isp1's maintenance

### Why

`isp1` works on its side of `edge1`'s circuit, so `edge1` is the one to drain: its session to `isp1` may drop at any
moment during the work. After the drain, `isp1` and `edge2` already prefer other paths, so a drop loses nothing.

### How

The `edge-drain` workflow runs four jobs: **inputs** checks the values, **plan** comments the commands on the ticket,
**approval** (skipped on a dry run) runs `ticket-approved.py`, and **run** drains or restores, then verifies with
`ops/edge-verify.sh`. You start it from Gitea's **Actions** page (**Run workflow**), or with the application
programming interface (API) call "Create a workflow dispatch event":
`POST /repos/{owner}/{repo}/actions/workflows/{workflow_id}/dispatches` with `ref` and `inputs` (Gitea API).

```show
title: "edge-drain, dry run and real run"
text: "Which jobs run, in order, for each of the two runs you start."
simplifies: "The jobs of .gitea/workflows/edge-drain.yaml; the approval job's condition skips it when dry_run is true."
scene:
  type: lanes
  from: "netops/network .gitea/workflows/edge-drain.yaml"
  lanes: [{dry: "dry run"}, {real: "real run"}]
  slots: [{inputs: inputs}, {plan: plan}, {appr: approval}, {run: run}]
simulate:
  - caption: "Both runs check the inputs first: edge1, drain, a ticket number."
    pins: {now: inputs}
    mark: {dry.inputs: {text: ok, tone: ok}, real.inputs: {text: ok, tone: ok}}
  - caption: "Both comment the plan on the ticket. The dry run ends here: nothing on the routers changed."
    pins: {now: plan}
    mark: {dry.plan: {text: plan on ticket, tone: info}, real.plan: {text: plan on ticket, tone: info}}
  - caption: "The real run asks ticket-approved.py. The ticket carries chg:standard, so it is approved as a kind."
    pins: {now: appr}
    mark: {dry.appr: {text: not run, tone: muted}, real.appr: {text: chg:standard, tone: ok}}
  - caption: "Then edge-drain.sh drains edge1, waiting between graceful shutdown and max-metric, and edge-verify.sh checks it."
    pins: {now: run}
    mark: {real.run: {text: "drained, verified", tone: ok}}
```

**Task 3.** Open CHG-1006 from the standard form, run the dry run, read the plan, then drain `edge1` for real. In
[Gitea](web:git:3000) choose **Standard change: edge drain** and title it `CHG-1006 edge1: drain for isp1's
maintenance`, or send the same from `ctl`:

```bash on:ctl
printf '### Edge\n\nedge1\n\n### Why\n\nisp1 maintenance on the edge1 circuit tonight.\n\n### Window\n\n%s 22:00-23:00 UTC\n\n### Rollback trigger\n\nProbe loss over 5 %% for 30 s from cust1 or cust2 (chg-watch): restore at once.\n' "$(date -u +%F)" > ~/changes/CHG-1006.md
chg open "CHG-1006 edge1: drain for isp1's maintenance" ~/changes/CHG-1006.md change chg:standard
N=$(chg number CHG-1006); T=$(cat ~/.config/gitea/token)
run() { curl -sS -o /dev/null -w '%{http_code}\n' -H "Authorization: token $T" -H "Content-Type: application/json" -X POST \
  http://git:3000/api/v1/repos/netops/network/actions/workflows/edge-drain.yaml/dispatches \
  -d "{\"ref\": \"main\", \"inputs\": {\"edge\": \"edge1\", \"action\": \"$1\", \"dry_run\": \"$2\", \"ticket\": \"$N\"}}"; }
run drain true; sleep 30; chg show "$N" | tail -n 12
chg comment "$N" "/go: standard change, draining edge1 for isp1's maintenance."
run drain false; sleep 60; pr runs 1
chg-check show; chg-watch --once
```

| Part | Meaning |
|---|---|
| `chg open … change chg:standard` | the two labels the standard form sets |
| `…/workflows/edge-drain.yaml/dispatches` | start the workflow file `edge-drain.yaml` by hand; `ref` is the branch it runs from |
| `inputs` | the workflow's four inputs, each as a string; `dry_run` `true` only prints the plan |
| `run drain false` | the real drain: the approval job runs, then `edge-drain.sh` and `edge-verify.sh` |

```show
title: "The plan on CHG-1006, and edge1 drained"
text: "ci's comment from the dry run, the real run's jobs, and the snapshot after it."
simplifies: "chg show's tail cut to the dry run's comment, without the code fence around the commands; pr runs 1 to the newest run, its title cut (…)."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-standard, PYITE run 2026-12-25"}
simulate:
  - caption: "The dry run's comment on the ticket: the commands, nothing run."
    run:
      cmd: "chg show \"$N\" | tail -n 30"
      out: |
        --- ci, 2026-12-25T22:39:04Z
        Plan for drain edge1 (run 15 by you):
        ssh edge1 'configure terminal
        router bgp 64500
         bgp graceful-shutdown'
        ssh edge1 'configure terminal
        router ospf
         max-metric router-lsa administrative
         default-information originate always metric 1000'
      hl: {"Plan for drain edge1 (run 15 by you)": info}
  - caption: "The real run: four jobs, the approval among them."
    run:
      cmd: pr runs 1
      out: |
        run 16: workflow_dispatch main, d5b5c2c2b5 Merge pull request 'edge-drain: accept standard …
            job 33 inputs: completed success
            job 34 plan: completed success
            job 35 approval: completed success
            job 36 run: completed success
      hl: {"job 35 approval: completed success": ok, "job 36 run: completed success": ok}
  - caption: "The snapshot: edge1 drained with both settings, every session still up."
    run:
      cmd: chg-check show
      out: |
        Snapshot 2026-12-25T22:43:01Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: none
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: edge1 (ospf max-metric, bgp graceful-shutdown)
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
      hl: {"drained: edge1 (ospf max-metric, bgp graceful-shutdown)": warn, "not Established: none": ok}
```

### What happened

Nobody reviewed CHG-1006 and nobody had to: `ticket-approved.py` found `chg:standard` on an open ticket. The plan on the
ticket is the record of what was going to run; `/var/log/pyite/workflow-commands.jsonl` on `git` is the record of what
ran. `edge1`'s session to `isp1` is still up, but nothing depends on it: `isp1` reaches the shop through `isp2`, and the
cores leave by `edge2`.

**Task 4.** `isp1` reports its work done. Restore `edge1` and close CHG-1006:

```bash on:ctl
run restore false; sleep 60; pr runs 1
chg-check show; chg-watch --once
chg label "$N" add chg:done && chg comment "$N" "Restored; verified by edge-verify.sh, probes clean. priya: done." && chg close "$N"
```

If the shell is new, set `N`, `T` and `run` again first, as in Task 3.

```quiz
question: "During isp1's work, the drain on edge1 is on and the probes are clean. A colleague wants to use the same window to change edge1's prefix-lists. Is that still the standard change?"
choices:
  - text: "No: the prefix-list change isn't the pre-approved kind, so it needs its own normal request"
    correct: true
    why: "Pre-approval covers what the workflow does and nothing else. Riding along skips the review the other change needs."
  - text: "Yes: the window is already open"
    why: "The window was approved for the drain; a different change is a different risk."
  - text: "Yes, if it is labeled chg:standard"
    why: "That is the label misused; the kind was defined by CHG-1005."
```

## Part 3 — An emergency change, reviewed after

### Why

jo's CHG-1003 changes "the description of eth4", and its blast radius says "none expected". sam approved the diff.
Google's Site Reliability Engineering (SRE) book tells of a configuration change whose canary, a trial on a small part
of the system first, was less careful because the change wasn't considered risky, and the lesson its authors drew:
"the need for thorough canarying, regardless of the perceived risk". Merge it, then look at more than the shop as a
whole.

### How

The shop probe counts a request as answered when `web1` or `web2` answers, so it hides one server being down. `chg-check
show` lists each customer's loss for `web1` and `web2` too. When something is broken for users now, the team opens an
**incident** (label `incident`), and a fix that can't wait for a review is an **emergency change** linked to it.

```show
title: "From jo's merge to sam's review"
text: "Who acts, in order, in Tasks 5 and 6."
simplifies: "The order of events; lee and sam are the lab's colleagues (bots.yaml rules), their words shortened."
scene:
  type: ladder
  from: "chg-window-standard, Tasks 5 and 6; bots.yaml: lee-incident, sam-reviews-emergency"
  parties: [{me: you}, {pipe: pipeline}, {c2: core2}, {trk: ops/tracker}, {team: "lee, sam"}]
simulate:
  - caption: "You merge jo's pull request. The deploy job applies core2's configuration from main."
    send: [{from: me, to: pipe, label: "merge #2"}, {from: pipe, to: c2, label: "apply core2.conf", at: 0.6}]
  - caption: "chg-check show: web2 fails for both customers. The shop as a whole still answers, through web1."
    mark: {c2: {text: web2 unreachable, tone: bad}}
  - caption: "You open an incident. lee answers: stop the damage first, with an emergency change if a fix can't wait."
    send: [{from: me, to: trk, label: "incident"}, {from: team, to: trk, label: "lee: emergency change"}]
  - caption: "CHG-1007, chg:emergency: revert jo's merge through the pipeline. The gate lets it through without an approval."
    send: [{from: me, to: pipe, label: "merge the revert"}, {from: pipe, to: c2, label: "apply core2.conf", at: 0.6}]
    mark: {c2: {text: gateway back, tone: ok}}
  - caption: "You close CHG-1007. sam reviews it after the fact and adds chg:reviewed."
    send: [{from: me, to: trk, label: "close CHG-1007"}, {from: team, to: trk, label: "sam: chg:reviewed"}]
```

**Predict.** After the merge, will `chg-watch` fire its trigger?

**Task 5.** Merge jo's pull request, check each web server, and open an incident when one fails:

```bash on:ctl
pr checks 2
pr merge 2
sleep 45; pr runs 1
chg-watch --once
sleep 30; chg-check show
printf 'Since the merge of CHG-1003 (netops/network #2), web2 gets no answer from cust1 or cust2 (chg-check show). The shop still answers through web1.\n' > ~/changes/incident.md
chg open "Incident: web2 doesn't answer customers" ~/changes/incident.md incident
```

```show
title: "The shop answers; web2 doesn't"
text: "chg-watch and chg-check show after jo's merge was deployed."
simplifies: "chg-check show trimmed to its summary and loss lines."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-standard, PYITE run 2026-12-24"}
simulate:
  - caption: "chg-watch reads the shop probe: web1 or web2 answering. Neither customer loses anything, so the trigger doesn't fire."
    run:
      cmd: chg-watch --once
      out: "01:52:19Z  shop loss over the last 30s: cust1   0.0% (0/30)   cust2   0.0% (0/30)"
      hl: {"cust1   0.0%": ok, "cust2   0.0%": ok}
  - caption: "chg-check show lists each web server: web2 answers neither customer. The shop still answers through web1."
    run:
      cmd: chg-check show
      out: |
        Snapshot 2026-12-25T01:52:34Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: none
        - drained: none
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 100.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 100.0%
      hl: {"web2 100.0%": bad, "shop 0.0%": ok}
```

### What happened

The Predict: no. The trigger watches the shop, and the shop still answers through `web1`. Only the per-server lines show
the damage.

`cd /root/network && git pull -q && git show HEAD^2` shows why: besides the description, jo's commit changed
`core2 eth4` to `198.51.100.165/26`, an address in another /26. `core2` no longer has an address on `web2`'s network
(`198.51.100.64/26`), so OSPF stops announcing that network and no router has a route to `web2`; its gateway `.65` is gone
too. lee answers on the incident within seconds.

**Task 6.** Open the emergency change, revert jo's merge through the pipeline, then close everything with its record:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
I=$(curl -sS -H "Authorization: token $T" "http://git:3000/api/v1/repos/ops/tracker/issues?state=open&labels=incident&limit=5" | jq -r '.[0].number')
printf '### Why\n\nIncident ops/tracker#%s: web2 unreachable since CHG-1003 changed core2 eth4 to 198.51.100.165/26.\n\n### What changes\n\nRevert the merge of CHG-1003 (netops/network #2): core2 eth4 back to 198.51.100.65/26.\n\n### Rollback plan\n\nRevert this revert.\n' "$I" > ~/changes/CHG-1007.md
chg open "CHG-1007 core2: revert CHG-1003 (emergency)" ~/changes/CHG-1007.md change chg:emergency
E=$(chg number CHG-1007)
cd /root/network && git switch main && git pull -q
M=$(git log --format=%H --merges -1 --grep 'jo/core2-shop-lan')
git switch -c revert-chg-1003 && git revert --no-edit -m 1 "$M"
P=$(pr open "Emergency: revert CHG-1003, web2's gateway" "$E" | sed -n 's/^#\([0-9]*\) .*/\1/p'); pr merge "$P"
sleep 45; pr runs 1; ssh -n core2 'show running-config' | grep -A2 '^interface eth4'
chg close "$E"
J=$(chg number CHG-1003); chg label "$J" add chg:rolled-back && chg comment "$J" "Rolled back by CHG-1007: the commit also changed core2 eth4's address." && chg close "$J"
chg comment "$I" "Fixed by CHG-1007 (emergency revert of CHG-1003); web2 answers again." && chg close "$I"
sleep 15; chg show "$E" | head -n 3
```

| Part | Meaning |
|---|---|
| `labels=incident` | the open incident's number, for the emergency change's link |
| `change chg:emergency` | the gate accepts it without an approval, even in a freeze; sam reviews it after |
| `--grep 'jo/core2-shop-lan'` | the merge commit of jo's branch |
| `chg close "$E"` after the deploy | the gate reads the request when the revert is pushed: it must still be open |

### What happened

The revert put `198.51.100.65/26` back on `core2 eth4`, and `web2` answers again. When CHG-1007 closed, sam reviewed it
and added `chg:reviewed`: the review came after, as SP 800-128 asks. The record now holds the incident, the emergency
change that stopped it, and CHG-1003 closed as rolled back. In the terms of the DevOps Research and Assessment (DORA)
program, CHG-1007 is rework: a deployment "unplanned but happen[ing] as a result of an incident in production".

```quiz
question: "What would have caught CHG-1003 before customers saw it?"
choices:
  - text: "A post-check that compares each server's reachability, and a diff read against what the request says"
    correct: true
    why: "The request said description only; the diff also changed an address. A per-server check after the deploy would have shown web2 at once."
  - text: "Its rollback trigger, as written"
    why: "It watches the shop as a whole, which web1 kept answering."
  - text: "Nothing: it was approved"
    why: "Approval says the request was acceptable; only checking the change itself shows what it did."
```

## Part 4 — Two changes, one router: a collision

### Why

Each change so far had the network to itself. On a real calendar they pile up: a provider's maintenance, a colleague's
cleanup, a fix. Two changes on the same router in the same hour are a problem even when each is safe alone. If the
first one's drain is on when the second deploys, nobody planned for that state. If something breaks, nobody can say
which change did it, and two rollbacks may undo each other.

Change tools check for this before the window, not in it. ServiceNow's change management, for one, flags a conflict
when the devices a change names are "already scheduled at the given date and time" (ServiceNow docs, Conflict
detection).

### How

Copperleaf's gate has a fourth rule. Besides an open, approved change and no freeze, it reads every other open change
request in `ops/tracker`. If one has a window that overlaps this one's and touches a router this one also touches, the
gate refuses with `REFUSED:` and names it. The routers a change touches are the ones named in its **What changes**
field, or a standard change's **Edge** field. Sharing a router means sharing its blast radius: both changes can hurt
whatever depends on it.

The gate can only compare a window written the way the form asks, in Coordinated Universal Time (UTC):
`YYYY-MM-DD HH:MM-HH:MM UTC`. "After CHG-1001, the same day" (CHG-1002) or "any time outside a freeze" (CHG-1003) is
fine for a person to read, but a machine can't put it on a calendar, so the gate skips those and says so in its log.
An emergency change is never compared: like a freeze, the calendar doesn't stop an incident fix.

```show
title: "Tomorrow on edge2"
text: "The two changes on the calendar, before and after you move one."
simplifies: "The windows of Task 7 and Task 8 on one line of hours, tomorrow in UTC; the times are the ones the workbook's commands write."
scene:
  type: lanes
  from: "chg-window-standard Tasks 7-8: the Window fields of CHG-1008 and CHG-1009"
  lanes: [{c8: "CHG-1008 drain"}, {c9: "CHG-1009"}]
  slots: [{h2: "02:00"}, {h3: "03:00"}, {h4: "04:00"}, {h5: "05:00"}]
simulate:
  - caption: "isp2 works on edge2's circuit from 02:00 to 04:00. CHG-1008, the standard drain, holds edge2 for those two hours."
    mark: {c8.h2: {text: edge2 drained, tone: info}, c8.h3: {text: edge2 drained, tone: info}}
  - caption: "lee's CHG-1009 asks for 03:00-04:00 on edge2 too. The hour overlaps, and the router is the same: the gate refuses the pull request."
    mark: {c9.h3: {text: "edge2: collision", tone: bad}}
  - caption: "You move CHG-1009 to 05:00-06:00, after isp2's work. Nothing overlaps; the gate lets it through."
    mark: {c9.h3: null, c9.h5: {text: edge2, tone: ok}}
```

**Predict.** CHG-1009 changes only a description. Will the gate still refuse it?

**Task 7.** Put isp2's maintenance on the calendar as CHG-1008, open lee's CHG-1009 for an hour inside it, and open its
pull request:

```bash on:ctl
D=$(date -u -d tomorrow +%F); mkdir -p ~/changes/CHG-1009
printf '### Edge\n\nedge2\n\n### Why\n\nisp2 maintenance on the edge2 circuit (their notice: tomorrow 02:00-04:00 UTC).\n\n### Window\n\n%s 02:00-04:00 UTC\n\n### Rollback trigger\n\nProbe loss over 5 %% for 30 s from cust1 or cust2 (chg-watch): restore at once.\n' "$D" > ~/changes/CHG-1008.md
chg open "CHG-1008 edge2: drain for isp2's maintenance" ~/changes/CHG-1008.md change chg:standard
cat > ~/changes/CHG-1009/request.md <<EOF
### Why

lee's naming scheme: every interface that faces a circuit names the circuit. edge2 eth2 is the isp2 circuit ISP2-7781.

### What changes

edge2: the description of eth2, to "isp2 (AS64512) - circuit ISP2-7781". Nothing else: no address, no BGP line. routers/edge2.conf in netops/network.

### Risk

low

### Blast radius

shop (web1 and web2, owner priya): edge2 is in its depends_on. A description has no effect on forwarding; the diff is read for anything else.

### Window

$D 03:00-04:00 UTC

### Plan

1. Pull request: the one description line; merge in the window; the pipeline deploys edge2
2. ssh edge2 'show interface eth2' shows the new description

### Pre-check

chg-check show: every BGP session Established.

### Rollback trigger

Probe loss over 5 % for 30 s from cust1 or cust2 (chg-watch), or any BGP session to an ISP down (chg-check show).

### Rollback plan

Revert the merge commit through the pipeline.

### Post-check

The description on edge2 eth2; chg-check show as before.

### Communication

priya on this request.
EOF
chg open "CHG-1009 edge2: the isp2 circuit id on eth2" ~/changes/CHG-1009/request.md change
C=$(chg number CHG-1009); sleep 10; chg comment "$C" /ready
sleep 10; chg show "$C" | head -n 3
cd /root/network && git switch main && git pull -q && git switch -c chg-1009-edge2-eth2
sed -i 's|^ description isp2 (AS64512)$| description isp2 (AS64512) - circuit ISP2-7781|' routers/edge2.conf
git diff
git commit -qam "edge2: the isp2 circuit id on eth2 (CHG-1009)"
P=$(pr open "edge2: the isp2 circuit id on eth2 (CHG-1009)" "$C" | sed -n 's/^#\([0-9]*\) .*/\1/p'); echo "$P"
sleep 30; pr checks "$P"
J=$(pr runs 1 | sed -n 's/.*job \([0-9]*\) check.*/\1/p' | head -1); pr log "$J" | grep -v '^::' | grep -e REFUSED -e '^window' -e 'change request' -e 'Job '
```

| Part | Meaning |
|---|---|
| `date -u -d tomorrow +%F` | tomorrow's date in UTC, for both windows |
| `change chg:standard` | CHG-1008 is the standard drain kind CHG-1005 approved; it waits for isp2's hours, nothing runs now |
| `### Edge` and `### What changes` | where the gate reads which routers a change touches |
| `pr log "$J" \| grep …` | the check job's log, cut to the gate's lines: the request it read, the window, its verdict |

```show
title: "The gate refuses CHG-1009"
text: "The two open changes, the pull request's failed check, and the gate's own words in the check job's log."
simplifies: "pr log cut by Task 7's grep to the gate's lines and the job's end; the request line cut after its state, and the REFUSED line, one line in the log, folded in two with CHG-1008's title cut (…)."
scene: {type: terminal, host: "root@ctl: /root/network", prompt: "#", from: "captured: chg-window-standard, PYITE run 2026-12-25"}
simulate:
  - caption: "Two open changes on the calendar: the standard drain and lee's description."
    run:
      cmd: chg list
      out: |
        #14 [open] CHG-1009 edge2: the isp2 circuit id on eth2  {change, chg:approved}
        #13 [open] CHG-1008 edge2: drain for isp2's maintenance  {change, chg:standard}
      hl: {"chg:approved": ok}
  - caption: "sam's review and priya's approval came as usual. The check failed."
    run:
      cmd: pr checks "$P"
      out: |
        pull request #9, head be9d2b18a2:
          check  pipeline / check (pull_request): failure (Failing after 1s)
          check  pipeline / deploy (pull_request): skipped (Skipped)
          review sam: APPROVED on be9d2b18a2
      hl: {"failure (Failing after 1s)": bad}
  - caption: "The gate read CHG-1009, its window and the router it touches, and found CHG-1008 open on edge2 in an overlapping window."
    run:
      cmd: "pr log \"$J\" | grep -v '^::' | grep -e REFUSED -e '^window' -e 'change request' -e 'Job '"
      out: |
        change request ops/tracker#14: CHG-1009 edge2: the isp2 circuit id on eth2 [open] …
        window 2026-12-26 03:00-04:00 UTC, touches edge2
        REFUSED: ops/tracker#14's window (2026-12-26 03:00-04:00 UTC) overlaps ops/tracker#13 (CHG-1008 …
          … 2026-12-26 02:00-04:00 UTC), open, which also touches edge2: move one of the two windows
        Job failed
      hl: {"REFUSED:": bad, "touches edge2": warn}
```

### What happened

The Predict: yes. The gate doesn't judge how risky a change is: it reads the calendar. CHG-1009 is approved and no
freeze is on, but its hour lies inside CHG-1008's two, on the same router. The check job failed with the gate's
`REFUSED:` line, which names CHG-1008 and the router they share, so the pull request can't be merged. Nothing has
reached `edge2`.

```quiz
question: "Why refuse CHG-1009 when it only changes a description?"
choices:
  - text: "Because edge2 will be drained for isp2's work in that hour, and a second change on the same router at the same time makes any trouble hard to pin on one change and hard to roll back"
    correct: true
    why: "The rule is about the router's calendar, not the change's size. CHG-1003 was 'only a description' too."
  - text: "Because description changes need an emergency label"
    why: "A description is a normal change here; the label has nothing to do with the refusal."
  - text: "Because CHG-1008 is a standard change, and standard changes block everything"
    why: "Any open change with a window on edge2 would block it; the kind doesn't matter."
```

**Task 8.** Move CHG-1009 to 05:00-06:00 UTC, after isp2's work, tell priya, and ask the gate again with an empty commit
on the branch:

```bash on:ctl
D=$(date -u -d tomorrow +%F); C=$(chg number CHG-1009); T=$(cat ~/.config/gitea/token)
sed -i "/^### Window$/,/^### Plan$/s|^$D 03:00-04:00 UTC$|$D 05:00-06:00 UTC|" ~/changes/CHG-1009/request.md
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH \
  "http://git:3000/api/v1/repos/ops/tracker/issues/$C" \
  -d "$(jq -n --rawfile b ~/changes/CHG-1009/request.md '{body: $b}')" | jq -r '"#\(.number) edited"'
chg comment "$C" "Window moved to $D 05:00-06:00 UTC: the first one overlapped CHG-1008, isp2's maintenance on edge2 (02:00-04:00). priya, the approval was for a window outside the busy hours; this one is too."
cd /root/network && git switch chg-1009-edge2-eth2
git commit -q --allow-empty -m "Ask the change gate again: CHG-1009's window moved (no file changes)" && git push -q
P=$(pr list | sed -n 's/^#\([0-9]*\) you: .*CHG-1009.*/\1/p'); sleep 30; pr checks "$P"
J=$(pr runs 1 | sed -n 's/.*job \([0-9]*\) check.*/\1/p' | head -1); pr log "$J" | grep -v '^::' | grep -e OK -e '^window' -e 'change request' -e 'Job '
```

| Part | Meaning |
|---|---|
| `sed -i "/^### Window$/,/^### Plan$/s\|…\|…\|"` | the new window, only between the Window and Plan headings |
| `-X PATCH …/issues/$C` | the request's text replaced, as in `chg-window-request` |
| `git commit --allow-empty` | a commit with no file change: pushing it runs the pull request's check again, and the gate reads the request as it is now |
| `pr list \| sed …` | the number of your open pull request for CHG-1009 |

```show
title: "CHG-1009 moved; the gate lets it through"
text: "The new window, and the check run by the empty commit."
simplifies: "chg show cut to the Window field; pr log cut by Task 8's grep, its setup lines that contain OK (the job's token names) left out and the request line cut after its state (…)."
scene: {type: terminal, host: "root@ctl: /root/network", prompt: "#", from: "captured: chg-window-standard, PYITE run 2026-12-25"}
simulate:
  - caption: "The request now names 05:00-06:00, after isp2's work."
    run:
      cmd: "chg show \"$C\" | grep -A2 '^### Window'"
      out: |
        ### Window

        2026-12-26 05:00-06:00 UTC
      hl: {"05:00-06:00 UTC": ok}
  - caption: "The empty commit's check passed, and sam approved the new head."
    run:
      cmd: pr checks "$P"
      out: |
        pull request #9, head 0648c52b22:
          check  pipeline / check (pull_request): success (Successful in 3s)
          check  pipeline / deploy (pull_request): skipped (Skipped)
          review sam: APPROVED on be9d2b18a2
          review sam: APPROVED on 0648c52b22
      hl: {"success (Successful in 3s)": ok}
  - caption: "The gate's lines: the same request, the new window, and OK."
    run:
      cmd: "pr log \"$J\" | grep -v '^::' | grep -e OK -e '^window' -e 'change request' -e 'Job '"
      out: |
        …
        change request ops/tracker#14: CHG-1009 edge2: the isp2 circuit id on eth2 [open] …
        window 2026-12-26 05:00-06:00 UTC, touches edge2
        OK: ops/tracker#14 is chg:approved, no freeze stops it, and no open change collides with it
        …
        Job succeeded
      hl: {"no open change collides with it": ok}
```

### What happened

The gate read CHG-1009 again, found 05:00-06:00 clear of CHG-1008, and the check passed; sam approved the update. The
pull request now waits, approved and green, for its window, the way jo's waited for hers. Moving the window was the
cheap fix. The alternative, moving isp2's maintenance, isn't Copperleaf's to make. Another one, closing CHG-1008 to get
past the gate, would have hidden a planned drain from everyone reading the calendar.

```quiz
question: "A colleague gets past the refusal by removing edge2 from CHG-1009's What changes field. What is wrong with that?"
choices:
  - text: "The field is now false: the gate trusts it, so the collision is still there and nobody can see it"
    correct: true
    why: "The gate reads the request, not the diff. A request that lies about what it touches defeats the check and misleads the reviewer."
  - text: "Nothing: the gate passed"
    why: "Passing the gate was never the goal; avoiding two changes on edge2 at once was."
  - text: "The pull request would fail its dry run"
    why: "The dry run checks FRR's syntax, not the request; it would pass."
```

## Summary

- You made the edge drain a standard change through a normal one: the review happens once, when the kind is defined.
- Each use still gets a request, a dry run that puts the plan on the ticket, and a verify step; only the wait for approval is gone.
- You drained and restored edge1 for isp1's maintenance with the pre-approved workflow, and the probes stayed clean.
- jo's "description only" change took web2 off the network, and the shop-wide probe hid it because web1 kept answering.
- You stopped the damage with an emergency change that reverted jo's merge; sam reviewed it after it closed.
- The gate refuses two open changes that touch the same router in overlapping windows, even when each is safe alone, and moving one window resolved it.
- The gate trusts labels and fields in the request, so who may set them, and whether they are true, is part of the control.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Standard change | a routine change done the same way every time, approved once as a kind | Three kinds of change, three ways to approve |
| Normal change | a planned change that sam reviews and priya approves before its window | Part 1 — Approve the kind once |
| Emergency change | a change made during an incident and reviewed after it | Three kinds of change, three ways to approve |
| Change gate | the pipeline step that lets a commit through only for an open, approved change request | Where each approval lives at Copperleaf |
| Dry run | a run that puts the plan on the ticket and changes nothing | Part 2 — Use it: drain edge1 for isp1's maintenance |
| Incident | something broken for users now, recorded under its own label | Part 3 — An emergency change, reviewed after |
| Rework | an unplanned deployment made because of an incident in production | Part 3 — An emergency change, reviewed after |
| Collision | two open changes that touch the same router in overlapping windows | Part 4 — Two changes, one router: a collision |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check chg-window-standard
```

## Security lens

- A standard change moves the approval from each use to the definition of the kind. Protect the definition: the form
  in `ops/tracker` and `ticket-approved.py` in `netops/network` decide what runs without review, so changes to them are
  normal changes, as CHG-1005 was.
- `chg:emergency` bypasses approval and the freeze. Its safeguard is the after-the-fact review: list closed emergency
  changes without `chg:reviewed` (`chg list all`) and ask about each.
- What ran is in `/var/log/pyite/workflow-commands.jsonl` on `git`, one line per command with who ran it; what was
  planned is on the ticket. An audit compares the two.

## Further consideration

1. The shop probe hid `web2`'s outage. Should a rollback trigger watch each server, the service as a whole, or both,
   and what does each choice cost?
2. Which other routine changes at Copperleaf could become standard, and what would each need first: a workflow that can
   only do that one thing, a dry run, a verify step?


## Reference

- [NIST SP 800-128](https://csrc.nist.gov/pubs/sp/800/128/upd1/final) ([PDF](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-128.pdf)): §3.1.1 preapproved changes, "still tested and documented prior to implementation"; §3.3.2 unscheduled changes, still managed and controlled, reviewed by the CCB as soon as practical after (Concepts, Parts 1, 3)
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), CM-3 and CM-3(1), via [NIST's OSCAL catalog](https://github.com/usnistgov/oscal-content): review and approve changes; prohibit changes until designated approvals are received (Concepts)
- [Gitea docs, Issue and pull request templates](https://docs.gitea.com/usage/issue-pull-request-templates): issue forms in `.gitea/ISSUE_TEMPLATE/`, one per file in the chooser; `name`, `about`, `title`, `labels`, `body`; `dropdown`, `input`, `textarea`, `markdown`, `value`, `validations: required` (Part 1)
- [Gitea API, Create a workflow dispatch event](https://docs.gitea.com/api/next/operations/actions-dispatch-workflow/): `POST /repos/{owner}/{repo}/actions/workflows/{workflow_id}/dispatches`, `ref` and `inputs` (Part 2)
- [ServiceNow docs, Conflict detection](https://www.servicenow.com/docs/r/Mr7qUatbFXax1_h~z60rmA/Fx8E7NaFiAjAPQNcOC9vZA) (Zurich release): a change conflicts when its configuration items "are already scheduled at the given date and time" (Part 4)
- [Atlassian, IT change management: ITIL framework and best practices](https://www.atlassian.com/itsm/change-management): ITIL's three types of change (Introduction); standard changes low-risk, commonly repeated and pre-approved, presumably assessed and approved once; for many companies a prime opportunity for automation (Concepts)
- [What is the IT Infrastructure Library, vendor page](https://www.ibm.com/think/topics/it-infrastructure-library): the name's expansion, which ITIL no longer stands for since 2013 (Concepts)
- [Google SRE book, Emergency Response](https://sre.google/sre-book/emergency-response/): the change-induced emergency and "thorough canarying, regardless of the perceived risk" (Part 3)
- [DORA, software delivery performance metrics](https://dora.dev/guides/dora-metrics/): deployment rework rate (Part 3)
- Copperleaf's `netops/network` (`.gitea/workflows/edge-drain.yaml`, `ops/edge-drain.sh`, `ops/edge-verify.sh`, `tools/change-gate.py`, `tools/ticket-approved.py`) and `ops/tracker` (README, labels) in this series (Concepts, Parts 1–4)

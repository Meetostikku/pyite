# Roll back when the trigger fires: CHG-1002, then CHG-1004

## Introduction

**What a rollback is, and the problem it solves.** A **rollback** puts the network back the way it was before a
change. The hard part isn't the revert; it's deciding to do it in the middle of a window, with a change that looked
fine in review. So the decision is made in advance: the rollback trigger, a measured condition written into the
change request. When it fires, nobody has to argue; the person running the change rolls back, then tells the
reviewer and the service owner.

**Where it came from.** `chg-primer` tells where change management came from, and `chg-reading-window` explains why
you roll back first and investigate second. Rolling back is written into the guides too: the National Institute of Standards and Technology (NIST) Special
Publication (SP) 800-128 lists,
among the things change procedures include, "Requirements for rollback of changes in the event that problems occur"
(§3.1.1). The Concepts below tell one of the Site Reliability Engineering (SRE) book's cases, where a swift rollback
shortened an outage.

**Where this lab fits.** This is the fourth lab of the window series in `ops-change`, after `chg-window-run` closed
CHG-1001. You run CHG-1002's window, watch its trigger fire, roll back through the pipeline and close the request
as rolled back; Part 5 is a second change, CHG-1004. `chg-window-drain` then measures what a drain is worth.

## Before you start

- `chg-window-run`: the window for CHG-1001, from pre-check to close. This lab runs a second change the same way, and
  it goes wrong.
- `chg-reading-window`: who decides a rollback, and why rolling back comes before finding the cause.
- `cicd-pipe-rollback` (optional): `git revert -m 1` of a merge commit, taught in depth there. Here you use it.
- Assumed: a Border Gateway Protocol (BGP) router picks one best route when it knows several. How local preference decides is explained below.
- Next lab starts each lab of this series from the reference state: it redeploys the network and applies the earlier
  labs' solutions, so the issue and pull request numbers this workbook names are the ones you get.

## Scenario

CHG-1001 is closed: `core2`'s uplink runs on `eth5`, and the edges' sessions to both providers are up. sam's change is
next in the queue. CHG-1002 (`ops/tracker` #3) makes `edge1` prefer `isp1` for all outbound traffic, because lee, the
IT operations manager, found that `isp1`'s transit, the service of carrying Copperleaf's traffic to the rest of the
Internet, is cheaper. It is one route-map, a rule that alters routes as they arrive, reviewed and approved, with the
team's usual rollback trigger. You run its window. Halfway through, the customers' probes cross the trigger.

| Node | Role | Addresses |
|---|---|---|
| `edge1` | Internet edge, autonomous system (AS) 64500, external Border Gateway Protocol (eBGP) to `isp1` (AS 64511) | lo `10.255.0.1`, eth2 `100.64.1.1/31` |
| `edge2` | Internet edge, AS 64500, eBGP to `isp2` (AS 64512) | lo `10.255.0.2`, eth2 `100.64.2.1/31`, eth5 `10.0.0.2/31` → core2 |
| `core1`, `core2` | the two site cores, Open Shortest Path First (OSPF) area 0 | lo `10.255.0.3`, `10.255.0.4` |
| `web1`, `web2` | the shop | `198.51.100.10`, `198.51.100.74` |
| `isp1`, `isp2` | the two providers, peering with each other on `100.64.0.0/31` | lo `10.255.1.1`, `10.255.1.2` |
| `cust1`, `cust2` | customers behind `isp1` and `isp2`, probing the shop every second | `203.0.113.10`, `192.0.2.10` |
| `ctl`, `git` | your workstation (`chg`, `chg-check`, `chg-watch`, `pr`), Gitea | `192.168.0.10`, `.11` |

## Concepts for this lab

### Local preference: one setting that moves every reply

A router running BGP often has two or more paths to the same destination and must pick one. FRRouting (FRR), the
routing software on Copperleaf's routers, compares paths in a fixed order, and near the top of it: "Prefer higher
local preference routes to lower" (FRR docs, BGP, route selection). Only when the local preferences tie does it go on
to "Prefer shortest hop-count AS_PATHs", the list of networks a route has crossed.

Today `edge1` and `edge2` both run at the default local preference, 100. For `192.0.2.0/24`, `cust2`'s network behind
`isp2`, the shortest path is `edge2`'s own session to `isp2`, so replies to `cust2` leave by `edge2`. CHG-1002 sets 200
on every route `edge1` learns from `isp1`. `isp1` offers `192.0.2.0/24` too, through its peering with `isp2`, and that
route now wins on `edge1`. Internal BGP (iBGP), the session between the two edges, carries the local preference, so
`edge2` prefers it as well. CHG-1002's own Blast radius says it: answers to customers "leave Copperleaf by edge1".

### A rollback trigger decides for you

CHG-1002's trigger, written before the window: probe loss over 5 % for 30 s from `cust1` or `cust2`, or any BGP
session to an Internet service provider (ISP) down. `chg-watch` measures the first half every 5 seconds and prints
`TRIGGER` when a customer's loss over the last 30 seconds crosses the threshold. When it does, there is nothing left
to decide. The person running the change rolls back, then tells the reviewer and the service owner.

Google's Site Reliability Engineering (SRE) book tells one such case: a configuration change to the abuse-protection
infrastructure, pushed globally on a Friday, made the externally facing systems crash-loop (start, crash and start
again), and the engineer "rolled back the change almost immediately". The review credits that: "Had this swift
rollback not occurred, the outage could have lasted considerably longer". A rollback goes to a state you have a
snapshot of; a quick fix goes to a state nobody has tested.

Writing the number down before the window is the same move the SRE book makes for error budgets. Decisions about
risk, it says, shouldn't "be driven by politics, fear, or hope", and it quotes Google SRE's unofficial motto,
"Hope is not a strategy"; the goal is "an objective metric, agreed upon by both sides" ([Google SRE book,
Embracing Risk: Motivation for Error Budgets](https://sre.google/sre-book/embracing-risk/)). A trigger is that
metric for one change: sam and priya agreed it in review, so nobody has to hope during the window.

## Part 1 — The pre-check and go

### Why

CHG-1002 starts like every change: read the approved request again, take the snapshot of "before", and decide go or
no-go. The snapshot is what the rollback will be measured against later, so it has to be taken before anything moves.

```show
title: "CHG-1002's window, as planned"
text: "The request's own plan, read as who acts when."
simplifies: "CHG-1002's Plan field as sam wrote it; the rollback column is the request's Rollback plan, used only if the trigger fires."
scene:
  type: lanes
  from: "ops/tracker #3, CHG-1002: Plan, Rollback trigger and Rollback plan (tracker-seed/chg-1002.md)"
  lanes: [{me: you}, {pipe: pipeline}, {edge: edge1}]
  slots: [{pre: pre-check}, {merge: merge}, {watch: watch}, {back: rollback}, {post: post-check}]
simulate:
  - caption: "Step 1: chg-check pre CHG-1002. The snapshot goes on the request as pre.json."
    pins: {now: pre}
    mark: {me.pre: {text: snapshot, tone: info}}
  - caption: "Step 2: approve and merge sam's pull request. The pipeline deploys edge1's new route-map."
    pins: {now: merge}
    mark: {me.merge: {text: "approve, merge", tone: info}, pipe.merge: {text: deploy, tone: info}, edge.merge: {text: route-map in, tone: warn}}
  - caption: "Step 3: watch chg-watch for 2 minutes. This is where the trigger is checked."
    pins: {now: watch}
    mark: {me.watch: {text: chg-watch, tone: warn}}
  - caption: "Only if the trigger fires: revert the merge commit through the pipeline."
    pins: {now: back}
    mark: {me.back: {text: revert, tone: bad}, pipe.back: {text: deploy revert, tone: info}}
  - caption: "Step 4: chg-check post CHG-1002, compared with the snapshot."
    pins: {now: post}
    mark: {me.post: {text: compare, tone: ok}}
```

**Task 1.** Read CHG-1002, take the pre-check, give go and open the window:

```bash on:ctl
chg show 3
chg-check pre CHG-1002
chg comment 3 "/go: pre-check clean (pre.json attached). Merging sam's pull request now; watching chg-watch."
chg label 3 add chg:in-progress
```

| Part | Meaning |
|---|---|
| `chg show 3` | the request: its fields, labels and comments (priya's approval is the first comment) |
| `chg-check pre CHG-1002` | the snapshot, saved as `~/changes/CHG-1002/pre.json`, attached to the request with a summary |
| `/go` | the team's word for "the window is open"; priya answers it |
| `chg:in-progress` | the request's state while the window is open |

```show
title: "The pre-check of CHG-1002"
text: "The snapshot's summary, as chg-check prints it and comments it on the request."
simplifies: "The whole output of one run; pre.json itself holds every adjacency, session and route behind these counts."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-rollback, PYITE run 2026-12-24"}
simulate:
  - caption: "Every adjacency Full and every session Established, nothing drained."
    run:
      cmd: chg-check pre CHG-1002
      out: |
        attached pre.json to #3 (http://git:3000/attachments/9925ad52-4388-40f7-9a40-46adf2e5d71b)
        Snapshot 2026-12-25T00:47:00Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: none
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: none
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        saved /root/changes/CHG-1002/pre.json
      hl: {"not Full: none": ok, "not Established: none": ok, "drained: none": ok}
  - caption: "The last two lines: each customer's probe loss over the last 60 s. The trigger will be read against these."
    run:
      hl: {"shop 0.0%, web1 0.0%, web2 0.0%": info}
```

### What happened

The pre-check is clean, so the answer is go. priya acknowledges and tells the shop team. The request is now in
progress, and `pre.json` is attached to it: whatever happens next is compared with that file, not with anyone's memory.

```quiz
question: "Why is the pre-check taken after the go decision is near, and not the day before?"
choices:
  - text: "The snapshot defines 'back to normal' for this window; a day-old one may miss a fault that came since"
    correct: true
    why: "The pre-check answers whether the network is healthy now. Yesterday's answer can't tell you that, and it can't show what the rollback must return to."
  - text: "chg-check can only run inside a window"
    why: "It runs any time; chg-check show takes a snapshot without saving it. The timing is about what the snapshot means."
  - text: "Gitea refuses an attachment older than a day"
    why: "There is no such rule. The point is that the snapshot describes the network just before the change."
```

## Part 2 — The change, and the trigger

### Why

CHG-1002 was reviewed by two people and passes the pipeline's gate. Neither the review nor the gate can see what
`isp1` does with traffic after it leaves Copperleaf. Only measuring what customers see does that, and the trigger is
that measurement written down in advance.

### How

The route-map changes which edge the replies leave by. `isp1`'s peering with `isp2` is congested, so traffic that
crosses it toward `isp2`'s customers loses packets on the way. Copperleaf can't see inside `isp1`; it sees the result
in `cust2`'s probes.

```show
title: "Which way the replies to cust2 go"
text: "Before CHG-1002 and after it: the providers' side of the path."
simplifies: "Only the hops outside Copperleaf; the cores' part of the path is left out."
simulate:
  - caption: "Before: edge2's own session to isp2 is the shortest path to 192.0.2.0/24. Replies go straight to cust2's provider."
    send: [{path: [edge2, isp2, cust2], label: "reply", color: "#c2255c"}]
  - caption: "After: edge1 sets local preference 200 on what isp1 offers, and edge2 learns that route from edge1. Replies leave by edge1."
    send: [{path: [edge1, isp1], label: "reply", color: "#c2255c"}]
  - caption: "isp1 reaches cust2 only through its peering with isp2. That link is congested: some replies are lost on it."
    send: [{path: [isp1, isp2, cust2], label: "reply", color: "#c2255c"}, {path: [isp1, isp2], label: "reply", color: "#c92a2a", drop: "congested peering", at: 0.8}]
```

**Predict.** Which customer's loss will rise: `cust1`, `cust2`, or both?

**Task 2.** Approve and merge sam's pull request, then watch the trigger:

```bash on:ctl
pr list
pr checks 1
T=$(cat ~/.config/gitea/token)
curl -sS -o /dev/null -w '%{http_code}\n' -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X POST http://git:3000/api/v1/repos/netops/network/pulls/1/reviews \
  -d '{"event": "APPROVED", "body": "Read the diff: one route-map on edge1, as CHG-1002 says."}'
pr merge 1
sleep 45; pr runs 1
chg-watch
```

| Part | Meaning |
|---|---|
| `pr checks 1` | the pipeline's check on sam's pull request #1: the gate found CHG-1002 approved |
| `POST …/pulls/1/reviews` with `"event": "APPROVED"` | your review: `main` needs one approval from someone other than the author (Gitea application programming interface (API), Create a review) |
| `pr merge 1` | a merge commit on `main`; the push starts the deploy job |
| `chg-watch` | each customer's loss over the last 30 s, every 5 s; Ctrl-C ends it |

```show
title: "chg-watch, after the deploy"
text: "The trigger as it fires: each customer's loss of the shop over the last 30 s."
simplifies: "Two loops of three chg-watch --once readings, 5 s apart, after the deploy; the loop before them, still under the trigger (0.0 to 3.3 %), is left out; each line cut after the time (…) to fit."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-rollback, PYITE run 2026-12-27"}
simulate:
  - caption: "edge1 runs the route-map. Two of cust2's last 30 probes are lost, over 5 %, and chg-watch prints TRIGGER with the value and the time. One lost probe, 3.3 %, stays under it."
    run:
      cmd: "for i in 1 2 3; do chg-watch --once; sleep 5; done"
      out: |
        04:23:05Z  … cust1   0.0% (0/31)   cust2   6.7% (2/30)   TRIGGER: over 5.0% (cust2 6.7%)
        04:23:10Z  … cust1   0.0% (0/30)   cust2   6.7% (2/30)   TRIGGER: over 5.0% (cust2 6.7%)
        04:23:15Z  … cust1   0.0% (0/30)   cust2   3.3% (1/30)
      hl: {"TRIGGER: over 5.0% (cust2 6.7%)": bad}
  - caption: "It doesn't settle: half a minute later cust2 is over the trigger again, 6.5 to 6.9 %. cust1 stays at 0.0 %."
    run:
      cmd: "for i in 1 2 3; do chg-watch --once; sleep 5; done"
      out: |
        04:23:41Z  … cust1   0.0% (0/30)   cust2   6.7% (2/30)   TRIGGER: over 5.0% (cust2 6.7%)
        04:23:46Z  … cust1   0.0% (0/30)   cust2   6.9% (2/29)   TRIGGER: over 5.0% (cust2 6.9%)
        04:23:51Z  … cust1   0.0% (0/30)   cust2   6.5% (2/31)   TRIGGER: over 5.0% (cust2 6.5%)
      hl: {"cust2   6.9%": bad, "cust1   0.0%": ok}
```

```show
title: "The replies to cust2, leaving by edge1"
text: "Live, after Task 2: on edge1 eth2, the circuit to isp1, only the shop's answers to isp2's customers (192.0.2.0/24). Before the merge there were none here: they left by edge2."
live:
  link: edge1:eth2
  filter: "tcp src port 80 and dst net 192.0.2.0/24"
  after: 2
simulate:
  - caption: "web1 answers cust2's probe. edge1 holds the best route to 192.0.2.0/24 now (local preference 200, through isp1), so the answer leaves on eth2."
    send: [{path: [web1, core1, edge1, isp1], label: "HTTP 200 to cust2", color: "#c2255c"}]
    ports: {edge1:eth2: {text: "to 192.0.2.10", tone: warn}}
  - caption: "isp1 sends it on across the congested peering to isp2; about one in four is lost there."
    send: [{path: [isp1, isp2, cust2], label: "HTTP 200", color: "#c2255c"}]
```

### What happened

The Predict: `cust2`. Its requests still arrive through `isp2` and `edge2`, but the replies now leave by `edge1` and
cross the congested peering. `cust1`'s replies always went out through `isp1`, so it sees no change. `chg-watch`
prints `TRIGGER` with the value and the time. That line is the evidence. You don't need to know why it broke to act
on it, and the cause above is something you find after the customers are safe.

```quiz
question: "The trigger fires. sam says the route-map only needs an exception for 192.0.2.0/24, and he can push it in a minute. What do you do?"
choices:
  - text: "Roll back first; the exception becomes a new change request, reviewed like any other"
    correct: true
    why: "The revert goes to the snapshot you took; the exception goes to a state nobody has tested, under pressure."
  - text: "Let sam push the exception: it is faster than a revert"
    why: "If it's wrong, the window holds two bad changes and no known state to return to."
  - text: "Wait two more minutes in case the loss is noise"
    why: "The agreed point to act is loss over 5 % in the last 30 s, and it has been crossed. Waiting past it reopens the argument the review settled."
```

## Part 3 — Roll back through the pipeline

### Why

The fastest-looking rollback is to log in to `edge1` and remove the route-map. Then `main` still holds CHG-1002, and the
next deploy puts it back. The rollback plan says what to do instead: revert the merge commit and let the pipeline
deploy the revert, so the routers and `main` agree again.

### How

`git revert -m 1 M` makes a new commit that undoes what merge commit `M` brought in, measured against its first parent,
`main` before the merge (git docs, git-revert). The pull request names the same change request, `Change: ops/tracker#3`,
so the gate lets it through while CHG-1002 is still open. That is why the request is closed only after the revert is
deployed.

```show
title: "From TRIGGER to the old policy on edge1"
text: "Who acts between the trigger firing and the revert reaching edge1."
simplifies: "The order of events in Task 3; the times are your run's."
scene:
  type: ladder
  from: "chg-window-rollback, Task 3; CHG-1002's Rollback plan"
  parties: [{watch: chg-watch}, {me: you}, {trk: "ops/tracker #3"}, {pipe: pipeline}, {edge: edge1}]
simulate:
  - caption: "chg-watch prints TRIGGER: cust2's loss over 5 % for 30 s."
    send: [{from: watch, to: me, label: "TRIGGER"}]
  - caption: "You say so on the request at once, with the line: priya and sam are told, not asked."
    send: [{from: me, to: trk, label: "trigger fired: rolling back"}]
  - caption: "The revert goes through a pull request that names CHG-1002. sam approves it, you merge it."
    send: [{from: me, to: pipe, label: "merge the revert"}]
  - caption: "The deploy job runs the gate again (CHG-1002 is still open) and applies edge1's configuration without the route-map."
    send: [{from: pipe, to: edge, label: "apply: no route-map"}]
    mark: {edge: {text: old policy, tone: ok}}
  - caption: "chg-watch's 30 s window empties of losses: the trigger stops firing."
    send: [{from: watch, to: me, label: "loss back under 5 %"}]
```

**Task 3.** Record the trigger, revert sam's merge on a branch, and take the revert through the pipeline:

```bash on:ctl
chg comment 3 "Rollback trigger fired (chg-watch: cust2 over 5 % for 30 s). Rolling back now: reverting the merge through the pipeline."
cd /root/network && git switch main && git pull -q
M=$(git log --format=%H --merges -1 --grep 'sam/prefer-isp1')
git switch -c revert-chg-1002
git revert --no-edit -m 1 "$M"
git show --stat HEAD
N=$(pr open "Revert CHG-1002: edge1 prefers isp1 (rollback trigger fired)" 3 | sed -n 's/^#\([0-9]*\) .*/\1/p'); echo "$N"
pr merge "$N"
sleep 45; pr runs 1
chg-watch
```

| Part | Meaning |
|---|---|
| `--merges -1 --grep 'sam/prefer-isp1'` | the newest merge commit whose message names sam's branch |
| `-m 1` | undo the merge relative to its first parent (git docs) |
| `--no-edit` | keep Git's message: `Revert "…"` and `This reverts commit <M>` |
| `pr open TITLE 3` | push the branch and open a pull request whose description is `Change: ops/tracker#3`; it prints `#N` |

Paste the `TRIGGER` line from Part 2 into the first comment if you still have it: the request should carry the value.

### What happened

`git show --stat` lists one file, `routers/edge1.conf`, with the route-map's lines removed. sam approved the pull
request, the check passed the gate, and the deploy job applied `edge1`'s old configuration. Once the route-map is gone
the replies leave by `edge2` again, and after 30 s the losses fall out of `chg-watch`'s window. CHG-1002's merge is
still in `main`'s history, and so is its undo, each with who did it and why.

```quiz
question: "Why does CHG-1002 stay open until the revert is deployed?"
choices:
  - text: "The pipeline's gate deploys a commit only for an open, approved change request, and the revert names CHG-1002"
    correct: true
    why: "change-gate.py refuses a closed request: \"a closed change can't deploy anything more\". Closing first would block the rollback."
  - text: "Gitea can't close an issue while a pull request names it"
    why: "Gitea would close it. The gate on the deploy job is what needs it open."
  - text: "It doesn't matter when it closes"
    why: "It does here: the deploy job checks the request again when the revert is pushed to main."
```

## Part 4 — Post-check and close as rolled back

### Why

A rollback is done when the network is back at its pre-check state, measured, not when the revert is merged. Then
the request is closed with its honest outcome: **rolled back**. That is the record the change fail rate in
`chg-primer` is counted from, so it must not say done.

```show
title: "CHG-1002, closed"
text: "What the closed request holds."
simplifies: "The parts the lab's check reads, and the comments it expects; the values are your run's."
scene: {type: table, from: "chg-window-rollback, Task 4: what CHG-1002 holds when closed"}
tables:
  "CHG-1002":
    columns: [part, what it holds]
    rows:
      - [pre-check, pre.json and its summary]
      - [trigger, "the TRIGGER line, in a comment"]
      - [rollback, the revert pull request]
      - [post-check, "post.json vs pre.json"]
      - [outcome, chg:rolled-back]
simulate:
  - caption: "The snapshot from before the change, and the trigger's value and time from chg-watch."
    mark: {"CHG-1002": {pre-check: info, trigger: warn}}
  - caption: "The way back it took: the revert, through the pipeline."
    mark: {"CHG-1002": {pre-check: null, trigger: null, rollback: info}}
  - caption: "The post-check, compared with the snapshot: the only differences should be ones the comparison knows are harmless."
    mark: {"CHG-1002": {rollback: null, post-check: ok}}
  - caption: "And the outcome label. The fix for the cheaper transit is a new request, written with what this window taught."
    mark: {"CHG-1002": {post-check: null, outcome: warn}}
```

**Task 4.** Wait until a full minute of probes is under the trigger, post-check, then close CHG-1002 as rolled back:

```bash on:ctl
chg-watch --once --for 60
chg-check post CHG-1002
chg label 3 rm chg:in-progress
chg label 3 add chg:rolled-back
chg comment 3 "Rolled back: the post-check matches the pre-check. priya: the shop is back as before. Cause: replies to isp2's customers left by isp1 and crossed its congested peering. The cheaper transit needs a new request."
chg close 3
```

`--for 60` widens `chg-watch`'s window to the 60 s the snapshot reads; `--once` prints one line and exits 0 when no
customer is over the trigger. If it exits 3, wait and run it again.

```show
title: "The post-check of CHG-1002"
text: "The same snapshot again, compared with pre.json."
simplifies: "The whole output of one run, after the revert was deployed."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-rollback, PYITE run 2026-12-24"}
simulate:
  - caption: "The summary: sessions, adjacencies and the customers' loss over the last minute. cust2's 3.3 % to web1 is left over from before the revert, still inside the 60 s window."
    run:
      cmd: chg-check post CHG-1002
      out: |
        attached post.json to #3 (http://git:3000/attachments/b9e3e895-9fd6-41f7-b280-b6fe0d801510)
        Snapshot 2026-12-25T00:52:33Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: none
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: none
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 3.3%, web2 0.0%
        saved /root/changes/CHG-1002/post.json
      hl: {"routes selected: edge1 22, edge2 22, core1 18, core2 18": info}
  - caption: "The comparison with the pre-check, router by router: nothing differs."
    run:
      out: "Compared with the pre-check: no difference"
      hl: {"no difference": ok}
```

### What happened

The comparison holds the sessions, the adjacencies and the routes each router selected, before and after. With the
revert deployed they match, so the rollback really returned to the snapshot. CHG-1002 closes as rolled back, with its
evidence on it. In the terms of the DevOps Research and Assessment (DORA) program, it is one of the deployments that
"require immediate intervention following a deployment": the change fail rate counts it.

```quiz
question: "After the revert, the post-check shows one difference: a best path on edge2 now points the other way between two equal routes. Is the rollback incomplete?"
choices:
  - text: "No, if both paths are there, every session is up and the probes are clean: which of two equal paths wins can differ after a restore"
    correct: true
    why: "chg-reading-window showed it: the older of two tied routes wins, so a restore can leave a harmless difference. The post-check must tell those from real ones."
  - text: "Yes: any difference means the rollback failed"
    why: "Then many clean rollbacks would count as failures. What matters is what the service needs."
  - text: "Yes: revert the revert"
    why: "That would put CHG-1002 back, with its loss."
```

## Part 5 — A revert that doesn't bring it back: CHG-1004

### Why

CHG-1002's goal still stands: `isp1`'s transit is cheaper. lee's next idea moves the traffic coming *in* instead of
the replies going out. Routers use "the most specific matching route (the longest matching network prefix)" (Request for
Comments (RFC) 1812, §2.2.5.2). So if `edge1` announces the shop's two /26s to `isp1` next to the /24, the rest of the
Internet sends the shop's traffic toward `isp1`, which holds the more specific routes. It becomes CHG-1004, the same
kind of normal change as the others, with the team's usual trigger. You open it and run it.

Every rollback so far ended where it started, because the revert undid everything the change did. That holds only for
what lives in `main`. A change can also move something that isn't Copperleaf's to move back.

### How

`isp1` protects its routers from a customer that sends more routes than agreed. RFC 7454, a guide from the Internet
Engineering Task Force (IETF) to BGP operations and security, recommends it: "It is RECOMMENDED to configure a limit on the
number of routes to be accepted from a peer" (§8).

In FRR the setting is `neighbor PEER maximum-prefix NUMBER`: "If
this number is exceeded, the BGP session will be destroyed" (FRR docs, BGP). RFC 4486 names the message the router
sends as it does so: a NOTIFICATION with the error code Cease and the subcode "Maximum Number of Prefixes Reached"
(§4). Copperleaf's order form with `isp1` lists one prefix, the /24. Nobody wrote the limit on CHG-1004.

The labels say how a change ended. `chg:rolled-back` means it was undone and the post-check matches the pre-check.
`chg:failed` means "neither done nor cleanly undone" (`ops/tracker`'s README): the change is out, but the network is
not back where the snapshot says it was. Whatever is left over gets a follow-up of its own, with an owner.

```show
title: "CHG-1004: three prefixes where isp1 takes two"
text: "What edge1 sends isp1 after the deploy, and what each side does next."
simplifies: "The messages in order; edge1's other sessions and the cores are left out. The limit is isp1's (configs: isp1.conf, neighbor 100.64.1.1 maximum-prefix 2)."
scene:
  type: ladder
  from: "chg-window configs: edge1.conf and CHG-1004's diff, isp1.conf; RFC 4486 §4"
  parties: [{e1: edge1}, {isp: isp1}, {e2: edge2}]
simulate:
  - caption: "Before: edge1 announces one prefix to isp1, the shop's /24. isp1 counts 1 of at most 2."
    send: [{from: e1, to: isp, label: "UPDATE 198.51.100.0/24"}]
  - caption: "The deploy adds the two /26s. isp1 now counts 3 prefixes from edge1, over its limit of 2."
    send: [{from: e1, to: isp, label: "UPDATE two /26s"}]
    mark: {isp: {text: "3 > 2", tone: bad}}
  - caption: "isp1 sends a NOTIFICATION, Cease: Maximum Number of Prefixes Reached, and closes the session. It stays down at isp1's end."
    send: [{from: isp, to: e1, label: "NOTIFICATION Cease/1", color: "#c92a2a"}]
    mark: {e1: {text: "isp1 session down", tone: bad}}
  - caption: "edge1 still reaches the Internet through edge2 and isp2, so the probes stay clean. The trigger's second half fires: a session to an ISP is down."
    send: [{from: e1, to: e2, label: "traffic via isp2"}]
  - caption: "The revert takes the /26s off edge1. isp1 doesn't open the session again: only isp1 can clear it."
    mark: {e1: {text: "back to one prefix", tone: ok}, isp: {text: "session still down", tone: bad}}
```

**Predict.** The trigger fires and you revert CHG-1004 through the pipeline, as you did CHG-1002. When the revert is
deployed, does `edge1`'s session to `isp1` come back?

**Task 5.** Open CHG-1004, get it approved, take the pre-check and give go, then merge its pull request and read the
trigger in `chg-check show`:

```bash on:ctl
mkdir -p ~/changes/CHG-1004
W="$(date -u +%F) $(date -u +%H):00-$(date -u -d '+1 hour' +%H):00 UTC"
cat > ~/changes/CHG-1004/request.md <<EOF
### Why

isp1's transit is the cheaper one (lee, contract review), and CHG-1002 showed that moving the replies is not the way. This moves the traffic coming in: the rest of the Internet follows the longest match, so the shop's two /26s announced to isp1 only draw the traffic toward the shop through isp1.

### What changes

edge1: network 198.51.100.0/26 and 198.51.100.64/26 in BGP, and ISP-OUT permits 198.51.100.0/24 le 26, so edge1 announces the /24 and the two /26s to isp1. edge2 and isp2 are unchanged. routers/edge1.conf in netops/network, deployed by the pipeline.

### Risk

low

### Blast radius

shop (web1 and web2, owner priya): its traffic from the Internet comes in by edge1.

### Window

$W

### Plan

1. chg-check pre CHG-1004; /go only if it is clean
2. Pull request: the two network lines and ISP-OUT on edge1; merge; the pipeline deploys edge1
3. Watch chg-watch and chg-check show for 2 minutes
4. chg-check post CHG-1004

### Pre-check

chg-check pre: every OSPF adjacency Full, every BGP session Established, probe loss 0 % from cust1 and cust2.

### Rollback trigger

Probe loss over 5 % for 30 s from cust1 or cust2 (chg-watch), or any BGP session to an ISP down (chg-check show).

### Rollback plan

Revert the pull request's merge commit through the pipeline (about 2 minutes), then chg-check post again.

### Post-check

chg-check post: the same sessions and adjacencies as the pre-check; isp1 sends the shop's traffic to edge1.

### Communication

priya before the window, at go and at the end; the shop team's channel if it rolls back.
EOF
chg open "CHG-1004 edge1: announce the shop's two /26s to isp1" ~/changes/CHG-1004/request.md change
N=$(chg number CHG-1004); sleep 10; chg comment "$N" /ready
sleep 10; chg show "$N" | head -n 3
chg-check pre CHG-1004
chg comment "$N" "/go: pre-check clean (pre.json attached). Merging the pull request now; watching chg-watch and chg-check show."
chg label "$N" add chg:in-progress
cd /root/network && git switch main && git pull -q && git switch -c chg-1004-site-prefixes
sed -i -e 's|^ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24$|& le 26|' \
  -e 's|^  network 198.51.100.0/24$|&\n  network 198.51.100.0/26\n  network 198.51.100.64/26|' routers/edge1.conf
git diff
git commit -qam "edge1: announce the shop's two /26s to isp1 (CHG-1004)"
P=$(pr open "edge1: the shop's two /26s to isp1 (CHG-1004)" "$N" | sed -n 's/^#\([0-9]*\) .*/\1/p'); echo "$P"
pr merge "$P"
sleep 45; pr runs 1
chg-check show
ssh -n edge1 'show bgp neighbor 100.64.1.0' | grep -e 'BGP state' -e 'Last reset' -e 'Notification'
```

| Part | Meaning |
|---|---|
| `W="$(date -u +%F) …"` | this hour and the next in Coordinated Universal Time (UTC), written the way the form asks: `YYYY-MM-DD HH:MM-HH:MM UTC` |
| `sed … 's\|…/24$\|& le 26\|'` | `&` is the matched line: `ISP-OUT` now permits the /24 and any prefix inside it up to /26 |
| `&\n  network …` | two `network` lines after the /24's: BGP announces a prefix that is in the routing table (the cores' /26s are, from OSPF) |
| `show bgp neighbor 100.64.1.0` | one session in detail: its state, and the last reset with the NOTIFICATION that caused it |

```show
title: "CHG-1004 deployed, and edge1's session to isp1 gone"
text: "The change's diff, the pipeline's two runs, and what the trigger reads after the deploy, on both sides of the circuit."
simplifies: "Task 5's outputs, trimmed: pr runs 2's titles cut (…), git diff to its changed lines; isp1's show bgp neighbor cut to its state and limit lines, read on isp1's console (Copperleaf has no login there)."
scene: {type: terminal, host: "root@ctl: /root/network", prompt: "#", from: "captured: chg-window-rollback, PYITE run 2026-12-25"}
simulate:
  - caption: "The diff: ISP-OUT now lets through prefixes up to /26 inside the /24, and two network lines put the shop's /26s into BGP."
    run:
      cmd: "git diff"
      out: |
        -ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24
        +ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24 le 26
        …
           network 198.51.100.0/24
        +  network 198.51.100.0/26
        +  network 198.51.100.64/26
      hl: {"le 26": warn, "+  network 198.51.100.0/26": warn}
  - caption: "The pipeline found nothing wrong: the pull request's check passed, and the merge's deploy succeeded."
    run:
      cmd: pr runs 2
      out: |
        run 10: push main, b185d91a60 Merge pull request 'edge1: the shop's two /26s …: completed success
            job 19 check: completed skipped
            job 20 deploy: completed success
        run 9: pull_request , 45742ef68d edge1: announce the shop's two /26s to isp1 …: completed success
            job 17 check: completed success
            job 18 deploy: completed skipped
      hl: {"job 20 deploy: completed success": ok}
  - caption: "The snapshot: one BGP session is not Established, edge1's to isp1. The probes lose nothing."
    run:
      cmd: chg-check show
      out: |
        Snapshot 2026-12-25T22:06:58Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: edge1→100.64.1.0 (isp1) Active
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: none
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
      hl: {"not Established: edge1→100.64.1.0 (isp1) Active": bad, "cust1 probe loss, last 60 s: shop 0.0%": ok}
  - caption: "chg-watch, the trigger's first half, stays quiet."
    run:
      cmd: chg-watch --once
      out: "22:07:40Z  shop loss over the last 30s: cust1   0.0% (0/30)   cust2   0.0% (0/30)"
      hl: {"cust1   0.0%": ok}
  - caption: "edge1 says why: isp1 sent it a NOTIFICATION, Cease: Maximum Number of Prefixes Reached. edge1 keeps trying (Active)."
    run:
      cmd: "ssh -n edge1 'show bgp neighbor 100.64.1.0' | grep -e 'BGP state' -e 'Last reset' -e 'Notification'"
      out: |
          BGP state = Active
            Notifications:          0          2
          Last reset 00:07:04,  Notification received (Cease/Maximum Number of Prefixes Reached/Hard Reset)
      hl: {"Cease/Maximum Number of Prefixes Reached": bad}
  - caption: "On isp1's console, its side: Idle, limit 2, and FRR's own advice for whoever runs isp1."
    run:
      cmd: "vtysh -c 'show bgp neighbor 100.64.1.1'"
      out: |
        BGP neighbor is 100.64.1.1, remote AS 64500, local AS 64511, external link
        …
          BGP state = Idle
        …
          Maximum prefixes allowed 2
        …
          Last reset 00:07:38,  Notification sent (Cease/Maximum Number of Prefixes Reached/Hard Reset)
        …
          Peer had exceeded the max. no. of prefixes configured.
          Reduce the no. of prefix and clear ip bgp 100.64.1.1 to restore peering
      hl: {"BGP state = Idle": bad, "Maximum prefixes allowed 2": warn, "clear ip bgp 100.64.1.1 to restore peering": info}
```

### What happened

The pipeline did its job: the gate found CHG-1004 approved, FRR accepted the configuration, and the deploy succeeded.
Once the deploy applied it, `isp1` counted three prefixes from `edge1` and closed the session. `chg-watch` stays
quiet, because `isp1` still reaches the shop through `isp2`, and `edge1` sends its traffic out through `edge2`. The
trigger fires on its second half: a BGP session to an ISP is down. Without that half written into the request, this
window would have looked clean.

```quiz
question: "chg-watch shows no loss after CHG-1004, but chg-check show lists edge1's session to isp1 as not Established. Has the rollback trigger fired?"
choices:
  - text: "Yes: the trigger is probe loss over 5 % for 30 s or any BGP session to an ISP down, and the second is true"
    correct: true
    why: "The trigger was written with two conditions so that a lost provider counts even when the customers see nothing yet: the shop is now single-homed."
  - text: "No: the customers see nothing, so the change is fine"
    why: "The probes are clean only because isp2 carries everything. One more failure and the shop is offline."
  - text: "Only if the session stays down for 30 s"
    why: "The 30 s belong to the loss condition. A session down is its own condition, with no duration."
```

**Task 6.** Roll CHG-1004 back through the pipeline, take the post-check, and close it with its honest outcome and a
follow-up for `isp1`:

```bash on:ctl
chg comment "$N" "Rollback trigger fired (chg-check show: edge1's session to isp1 is down). Rolling back now: reverting the merge through the pipeline."
cd /root/network && git switch main && git pull -q
M=$(git log --format=%H --merges -1 --grep 'chg-1004-site-prefixes')
git switch -c revert-chg-1004 && git revert --no-edit -m 1 "$M"
R=$(pr open "Revert CHG-1004: edge1's /26s to isp1 (rollback trigger fired)" "$N" | sed -n 's/^#\([0-9]*\) .*/\1/p'); pr merge "$R"
sleep 45; pr runs 1
sleep 15; ssh -n edge1 'show bgp summary'
chg-check post CHG-1004
```

If the shell is new, set `N` again first: `N=$(chg number CHG-1004)`.

```show
title: "The revert is in; the session isn't back"
text: "The revert's deploy, edge1's sessions, and the post-check against CHG-1004's pre-check."
simplifies: "Task 6's outputs: pr runs 1 with its title cut (…), show bgp summary cut to its table without the message and table-version columns (…); the post-check without its adjacency, route-count and drain lines (all as before) and the blank line before the comparison. The last step is a try the workbook doesn't ask for, a clear from edge1's side, run in the same capture."
scene: {type: terminal, host: "root@ctl: /root/network", prompt: "#", from: "captured: chg-window-rollback, PYITE run 2026-12-25"}
simulate:
  - caption: "The revert's merge deployed: edge1 runs its old configuration."
    run:
      cmd: pr runs 1
      out: |
        run 12: push main, b4641d2e34 Merge pull request 'Revert CHG-1004: …: completed success
            job 23 check: completed skipped
            job 24 deploy: completed success
      hl: {"job 24 deploy: completed success": ok}
  - caption: "A minute later, edge1's session to isp1 is still Active, with nothing received."
    run:
      cmd: "ssh -n edge1 'show bgp summary'"
      out: |
        Neighbor        V         AS … Up/Down State/PfxRcd   PfxSnt Desc
        10.255.0.2      4      64500 … 00:21:31            3        1 edge2
        100.64.1.0      4      64511 … 00:11:54       Active        0 isp1
      hl: {"Active        0 isp1": bad}
  - caption: "The post-check names the difference: the session, and the routes to isp1's customers that now go round through edge2 and isp2."
    run:
      cmd: chg-check post CHG-1004
      out: |
        attached post.json to #7 (http://git:3000/attachments/c3f77a2a-3c67-44f9-9827-a8bffb8adc72)
        Snapshot 2026-12-25T22:13:30Z
        - BGP sessions: 4, not Established: edge1→100.64.1.0 (isp1) Active
        …
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        saved /root/changes/CHG-1004/post.json
        Compared with the pre-check:
          bgp: edge1→100.64.1.0 state Established → Active
          route: edge1 203.0.113.0/24: bgp via 100.64.1.0%eth2 → bgp via 10.0.0.7%eth4, 10.255.0.2%
          route: edge2 203.0.113.0/24: bgp via 10.0.0.6%eth4, 10.255.0.1% → bgp via 100.64.2.0%eth2
      hl: {"state Established → Active": bad}
  - caption: "Clearing the session from edge1's side changes nothing: isp1 still refuses it."
    run:
      cmd: "ssh -n edge1 'clear bgp 100.64.1.0'; sleep 20; ssh -n edge1 'show bgp summary'"
      out: |
        Neighbor        V         AS … Up/Down State/PfxRcd   PfxSnt Desc
        10.255.0.2      4      64500 … 00:23:50            3        1 edge2
        100.64.1.0      4      64511 … 00:14:13       Active        0 isp1
      hl: {"Active        0 isp1": bad}
```

The post-check doesn't match, and nothing in `main` can fix that: the session is down at `isp1`'s end. Close CHG-1004
as failed, and give what is left its own ticket:

```bash on:ctl
cat > ~/changes/CHG-1004/ops-313.md <<EOF
After CHG-1004 (ops/tracker#$N), isp1 closed its BGP session to edge1 with a NOTIFICATION: Cease, Maximum Number of Prefixes Reached. edge1 sent three prefixes; the session takes at most two. CHG-1004 is reverted (edge1 sends the /24 alone again), but isp1 keeps the session down.

Ask: isp1 NOC, please clear the session to 100.64.1.1 (AS 64500) at your end, and tell us the limit on it. Until then Copperleaf reaches the Internet through isp2 only.
EOF
chg open "OPS-313 isp1: clear the BGP session to edge1 (max-prefix, after CHG-1004)" ~/changes/CHG-1004/ops-313.md ticket
chg label "$N" rm chg:in-progress
chg label "$N" add chg:failed
chg comment "$N" "Failed: the revert is deployed, but the post-check doesn't match the pre-check: edge1's session to isp1 stays down, held by isp1's max-prefix limit. Follow-up: OPS-313 asks isp1 to clear it. priya: the shop answers through isp2 alone until then. Announcing the /26s needs a new request, after isp1 raises the limit."
chg close "$N"
```

`isp1`'s network operations center (NOC) answers OPS-313 by clearing the session at its end. PYITE gives you `isp1`'s
console, so you play their part for this one step. Open a terminal on `isp1`:

```on:isp1
show bgp neighbor 100.64.1.1
clear bgp 100.64.1.1
```

```show
title: "isp1 clears it"
text: "The clear on isp1's console, then edge1's sessions and the snapshot."
simplifies: "edge1's show bgp summary cut to its table, without the message and table-version columns (…)."
scene: {type: terminal, host: "isp1", prompt: "#", from: "captured: chg-window-rollback, PYITE run 2026-12-25"}
simulate:
  - caption: "On isp1, the clear its own message asked for. It prints nothing."
    run:
      cmd: "vtysh -c 'clear bgp 100.64.1.1'"
      out: ""
  - caption: "15 s later, from ctl: edge1's session to isp1 is up, and isp1 receives one prefix again."
    run:
      cmd: "ssh -n edge1 'show bgp summary'"
      out: |
        Neighbor        V         AS … Up/Down State/PfxRcd   PfxSnt Desc
        10.255.0.2      4      64500 … 00:25:26            2        2 edge2
        100.64.1.0      4      64511 … 00:00:44            2        1 isp1
      hl: {"00:00:44            2        1 isp1": ok}
  - caption: "The snapshot matches the pre-check again. OPS-313 records how it got there."
    run:
      cmd: chg-check show
      out: |
        Snapshot 2026-12-25T22:17:31Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: none
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: none
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
      hl: {"not Established: none": ok}
```

| Part | Meaning |
|---|---|
| `chg:failed` | the outcome: the change is out, but the network is not back at its pre-check |
| `ticket` | OPS-313 is work for the network team (and here for `isp1`), not a change: it changes nothing of Copperleaf's |
| `show bgp neighbor 100.64.1.1` | on `isp1`: the session to `edge1`, and why it is down |
| `clear bgp 100.64.1.1` | reset the session to that peer (FRR docs, BGP: "Clear peers with address of X.X.X.X"); after it, `isp1` lets the session start again |

### What happened

The Predict: no. The revert took the /26s off `edge1`, and `edge1` went back to one prefix, but `isp1` keeps the
session down after its limit closed it. The post-check shows the difference, so the honest label is `chg:failed`, not
`chg:rolled-back`. OPS-313 carries what is left: who must act (`isp1`), what to ask, and the risk until it is done (the
shop on one provider). Once `isp1` clears the session, `edge1` is back to its pre-check state, and OPS-313, not CHG-1004,
records that.

DORA's change fail rate counts CHG-1004 like CHG-1002: both needed "immediate intervention following a
deployment". The difference is in the record: one went back cleanly, one needed someone outside the team.

```quiz
question: "Once isp1 clears the session, the network matches CHG-1004's pre-check again. Should you relabel CHG-1004 as rolled back?"
choices:
  - text: "No: the revert alone didn't restore the network, and the record should say so; OPS-313 records the rest"
    correct: true
    why: "chg:failed means not cleanly undone by the change's own rollback. The next request that touches isp1 should find that, and why."
  - text: "Yes: the end state is what counts"
    why: "Then the record hides that the rollback plan was not enough, which is the lesson for the next change on isp1's session."
  - text: "Yes, and close OPS-313 as a duplicate"
    why: "OPS-313 is the work for someone else, with its own owner and answer; it isn't the change."
```

```quiz
question: "What would have kept CHG-1004 from failing?"
choices:
  - text: "Asking isp1 for its prefix limit before the window, and writing it into the request's risk and pre-check"
    correct: true
    why: "The limit lives at isp1; only isp1 could say it. A change that sends a provider more routes needs that answer first."
  - text: "A faster revert"
    why: "The session closed seconds after the deploy. No revert is fast enough to beat a limit that acts on the first update."
  - text: "A dry run in the pipeline"
    why: "The dry run checks that edge1's FRR accepts the configuration. isp1's limit is on isp1's router, which the pipeline doesn't touch."
```

## Summary

- You ran CHG-1002 after a clean pre-check, and cust2's probe loss crossed the trigger once the route-map was deployed.
- One local preference on edge1 moved every reply to cust2 onto isp1's congested peering, because internal BGP carried it to edge2 as well.
- Neither the review nor the pipeline could see the harm; only measuring what customers see did.
- When the trigger fires you roll back at once and inform the others; the cause can wait until the customers are safe.
- You rolled back by reverting the merge through the pipeline, so the routers and Git agree, and kept the request open until the revert was deployed.
- CHG-1002 closed as rolled back because its post-check matched the pre-check.
- CHG-1004 closed as failed: the revert was deployed, but isp1's prefix limit kept the session down, and only isp1 could clear it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Local preference | BGP's first choice between routes here: the higher value wins, before AS path length is compared | Local preference: one setting that moves every reply |
| AS path | the list of networks a route has crossed | Local preference: one setting that moves every reply |
| Rollback trigger | the measured condition, written before the window, that means roll back now | A rollback trigger decides for you |
| Revert of a merge | a new commit that undoes what the merge brought in, measured against its first parent, main before the merge | Part 3 — Roll back through the pipeline |
| Rolled back | the change was undone and the post-check matches the pre-check | Part 4 — Post-check and close as rolled back |
| Failed | neither done nor cleanly undone; what is left over gets its own follow-up | Part 5 — A revert that doesn't bring it back: CHG-1004 |
| Longest match | routers use the most specific route that covers a destination | Part 5 — A revert that doesn't bring it back: CHG-1004 |
| Prefix limit | the most routes a router accepts from a peer before it closes the session | Part 5 — A revert that doesn't bring it back: CHG-1004 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check chg-window-rollback
```

## Security lens

- A route-map that moves traffic to another provider changes who can see it on the way. A change request's blast
  radius should name the providers a change sends traffic through, not only the routers it touches.
- The rollback went through the same review and gate as the change. A hand fix on `edge1` would have left no review
  and no record; `/var/log/netapply.log` on each router and `pr runs` show what was deployed, when, and from which commit.
- `chg-watch` reads the probes from `probe-history` on `ctl`. Whoever can edit `/var/log/probe-history.jsonl` can hide
  a trigger; the record belongs where only the probes write.

## Further consideration

1. The trigger caught the loss, but no check before the merge could have. What measurement, taken before CHG-1002,
   would have shown that `isp1`'s path to `isp2`'s customers was worse than `isp2`'s own?
2. CHG-1004 tried the cheaper transit for incoming traffic and failed on `isp1`'s limit. Once `isp1` raises it, what
   would you add to the new request's pre-check and rollback plan, knowing that its revert may again not be enough?
3. Copperleaf's labels give a change one outcome. A change that was rolled back cleanly but hurt customers for two
   minutes, and one that failed but hurt nobody: which is worse for the change fail rate, and which for the customers?

## Reference

- [FRR docs, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): route selection, higher local preference before shorter AS_PATH (Concepts)
- [Google SRE book, Emergency Response](https://sre.google/sre-book/emergency-response/): the change-induced emergency, the swift rollback and what it saved (Introduction, Concepts)
- [Google SRE book, ch. 3 Embracing Risk, "Motivation for Error Budgets"](https://sre.google/sre-book/embracing-risk/): decisions not driven by politics, fear or hope; "Hope is not a strategy"; an objective metric agreed by both sides (Concepts)
- [RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html) §2.2.5.2: routers use the most specific matching route, the longest matching prefix (Part 5)
- [RFC 7454](https://www.rfc-editor.org/rfc/rfc7454.html) §8: "It is RECOMMENDED to configure a limit on the number of routes to be accepted from a peer" (Part 5)
- [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486.html) §4: the Cease subcode "Maximum Number of Prefixes Reached", sent when a neighbor exceeds the configured upper bound (Part 5)
- [FRR docs, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `neighbor PEER maximum-prefix NUMBER`, "If this number is exceeded, the BGP session will be destroyed"; `clear bgp` (Part 5)
- [git-revert documentation](https://git-scm.com/docs/git-revert): a new commit that undoes one, `-m parent-number` for merges (Part 3)
- [Gitea API, Create a review](https://docs.gitea.com/api/next/operations/repo-create-pull-review/): `event: APPROVED` (Part 2)
- [NIST SP 800-128](https://csrc.nist.gov/pubs/sp/800/128/upd1/final) ([PDF](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-128.pdf)) §3.1.1: change procedures include "Requirements for rollback of changes in the event that problems occur" (Introduction, Part 3)
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), CM-3 discussion, via [NIST's OSCAL catalog](https://github.com/usnistgov/oscal-content): auditing of changes includes activities before and after changes are made (Parts 1, 4)
- [DORA, software delivery performance metrics](https://dora.dev/guides/dora-metrics/): change fail rate, "The ratio of deployments that require immediate intervention following a deployment" (Part 4)
- Copperleaf's tracker and tools in this series: CHG-1002's fields (`ops/tracker` #3), `chg-watch` and `chg-check` (`/opt/copperleaf/tools` on `ctl`), `change-gate.py` in `netops/network`, the labels in `ops/tracker`'s README, `isp1`'s limit in `configs/isp1.conf` (Parts 1–5)

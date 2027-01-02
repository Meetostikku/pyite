# Handover: a new commander, the rollback and the close

## Introduction

**What it is, and the problem it solves.** An incident can outlast the person running it. A tired commander
makes worse decisions, and a shift that ends without a clear handover leaves a moment when nobody, or two
people, think they are in charge. Once command has passed, the mitigation that got customers back still has to
be undone safely, and the incident has to end on a check, not a feeling. This lab is that last stretch: hand
command over in writing, roll the suspect change back through the normal pipeline, resolve, open the
postmortem and close.

**Where it came from.** `inc-primer` tells how incident command came from fire crews to computers. The
handover is a rule in that world too: the National Incident Management System (NIMS) of the United States
Federal Emergency Management Agency (FEMA), which the Incident Command System (ICS) is part of, asks that a transfer of command include a briefing for whoever
carries on ([FEMA, NIMS, third edition](https://www.fema.gov/sites/default/files/2020-07/fema_nims_doctrine-2017.pdf)).
`inc-primer`'s section on handing over command compares it with the software teams' version.

**Where this lab fits.** This is the last of the four labs of the drill series `inc-drill` in module
`ops-incident`. It follows `inc-drill-comms` on the same network and the same incident. After it,
`inc-escalate` runs an incident that gets bigger, and `pm-primer` (module `ops-postmortem`) reviews this one.

## Before you start

- `inc-drill-comms`: priya and the status page are up to date; customers are served through edge2.
- `inc-primer`: what a handover contains, when command actually changes, and resolved against closed.
- `ops-change`: changes go through a pull request, a review and the deploy pipeline, rollbacks included.
- `chg-window-standard` (ops-change): standard and emergency changes, and the review an emergency change gets afterward.
- Git basics: what a commit, a branch and a merge are.

## Scenario

The incident has run long, and your shift is ending. jo, your on-call partner, is fresh and will take command.
After the handover, the cause still has to be dealt with: last night's change CHG-1014 is the suspect, and edge1
is still drained. Then the incident can be resolved, a postmortem opened, and the ticket closed.

The nodes are the same as in `inc-drill-declare`.

### What's real here, and what isn't

- **jo is a rule.** jo takes command only from a handover comment that has the state, the open questions and the
  roles, and says so in the ticket. A real colleague would ask questions; this one says what is missing.
- **The rollback is real.** `/sam roll back CHG-1014` makes sam revert the change's merge on a branch, open a pull
  request in `netops/network`, wait for jo's approval, merge it, and wait for the deploy that the merge starts.
  The deploy really changes edge1.
- **lee's reply is a rule too.** When the incident closes, lee says the postmortem is blameless. `ops-postmortem`
  reviews this incident.

## Concepts for this lab

### Handing over command

People tire, and shifts end. The Site Reliability Engineering (SRE) book's chapter on managing incidents lists a
clear, live handover as a best practice, and PagerDuty's incident commander guide says plainly that "handovers are
encouraged", fatigue being the first reason it lists. A handover moves the whole picture, not just the title:

| Part | What it says |
|---|---|
| State | the severity, the impact now, what has been done (the mitigation) |
| Open questions | what is not known yet, and what was about to be decided |
| Roles | who holds which role after the handover, including you |

Command changes when the new commander **acknowledges** it, not when you post the note. Until then, you are still
commander: there is never a moment with no commander, and never two. In the SRE book's example the outgoing
commander asks the incoming one to confirm, and waits for the confirmation.

The book gives the reason for all this ceremony in one phrase: the handoff is clear and live "so that it's
clear who is leading the incident management efforts at all times" ([SRE book ch. 14](https://sre.google/sre-book/managing-incidents/)).
Fatigue is not the only cause. PagerDuty's guide also lists a change in the incident's complexity, a
change of command needed for effectiveness or efficiency, and a personal emergency
([PagerDuty: Incident Commander](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander)).

```show
title: "When command changes"
text: "Step through a handover in the ticket, and who is commander at each moment."
simplifies: "Three comments; the timeline entries are left out."
scene: {type: table, from: "SRE book ch. 14, Managing Incidents (clear, live handoff); PagerDuty incident commander guide"}
tables:
  command:
    columns: [moment, commander]
    rows:
      - [before, ""]
      - [handover posted, ""]
      - [jo confirms, ""]
simulate:
  - caption: "Before: you are commander, and the record says so."
    tables: {command: {set: [[before, you]]}}
    mark: {command: {before: info}}
  - caption: "You post the handover: state, open questions, roles. You are still commander: jo hasn't said yes."
    tables: {command: {set: [[handover posted, "still you"]]}}
    mark: {command: {handover posted: warn}}
  - caption: "jo confirms in the ticket that she has command, from that time. Now jo is commander, and you stay on with the roles the handover gave you."
    tables: {command: {set: [[jo confirms, jo]]}}
    mark: {command: {jo confirms: ok}}
```

### The rollback, through the pipeline

The rollback is a change like any other: it goes through `netops/network`'s pull request, review and deploy
(`ops-change`). That is slower than editing edge1 by hand, but it keeps main and the routers the same: a hand
edit would be undone by the next deploy, and the next person reading main would see a change that isn't on the
router. A revert of a merge (`git revert -m 1`) makes one new commit that undoes everything the merge brought in.

The drain is such a hand edit: sam typed it into edge1, and main doesn't have it. A deploy writes the routers'
files from main, so the revert's deploy takes out the reverted change and the drain together, and edge1 carries
traffic again.

If edge1 is still drained after the deploy, `/sam restore edge1` undoes the drain. Either way, the
drain must not end before the repair is deployed: that would bring the outage back.

In change-management terms the drain was an **emergency change**: made during the incident without a change ticket
or a review, because the damage couldn't wait, and reviewed afterward (`chg-window-standard`, Part 3, has the
emergency change and its review). The rollback can wait the few minutes a review takes, so it takes the normal path.

### Resolved, closed, reviewed

| Step | When | What goes in the record |
|---|---|---|
| resolved | the exit criteria written at the declaration hold (here: both customer probes clean for 60 s after the last change), and the cause is dealt with | a timeline entry `resolved`, and a last status page update (resolved) |
| postmortem opened | before closing, while memories are fresh | an issue with the label `postmortem`, linked from the incident |
| closed | when the record is complete | the ticket closed; lee's note |

### Your tools

| Comment or command (on `ctl`) | What it does |
|---|---|
| `/handover @jo` with lines `State:`, `Open questions:`, `Roles:` | hands command to jo; jo answers with the time she took command, or with what is missing |
| `/sam roll back CHG-<number>` | sam starts the revert through the pipeline, then reports `Rolled back:` or `The rollback did not finish:` once it is deployed |
| `/sam restore edge1` | sam undoes the drain and verifies it (needed only if edge1 is still drained) |
| `pr runs` | the deploy workflow's last runs in `netops/network` |
| `inc close` | closes the incident ticket |

## Part 1 — Hand command to jo

### See it

A handover is a comment that names the new commander and carries the three parts:

```console
inc say "$(printf '/handover @jo\nState: …\nOpen questions: …\nRoles: …')"
```

| Line | What goes in it |
|---|---|
| `/handover @jo` | to whom |
| `State:` | severity, impact now, what has been done |
| `Open questions:` | what isn't known, what is waiting for a decision |
| `Roles:` | who holds which role from now on, including you |

```show
title: "A handover, read by jo"
text: "Step through what jo checks in your handover before she takes command."
simplifies: "jo is a rule that checks the three parts; a real colleague would also ask questions."
scene: {type: table, from: "SRE book ch. 14 (clear, live handoff); this drill's rule jo-takes-command"}
tables:
  check:
    columns: [part, jo needs]
    rows:
      - [State, ""]
      - [Open questions, ""]
      - [Roles, ""]
simulate:
  - caption: "State: SEV-2, mitigated by the drain, customers fine since. jo knows where things stand."
    tables: {check: {set: [[State, "where we are"]]}}
    mark: {check: {State: ok}}
  - caption: "Open questions: is CHG-1014 the cause, and when does edge1 come back? jo knows what to decide next."
    tables: {check: {set: [[Open questions, "what to decide"]]}}
    mark: {check: {Open questions: ok}}
  - caption: "Roles: jo commands from now; you stay scribe and communications lead. With all three, jo says she has command, and only then does she."
    tables: {check: {set: [[Roles, "who does what"]]}}
    mark: {check: {Roles: ok}}
```

### Do it

**Task 1.** Hand command to jo with a written handover, and wait for her answer.

When it's done, jo has said in the ticket that she is commander, from a time. The **Checks** panel tests it.

### What happened

Your handover and jo's answer, in a run of this lab:

```text
--- you, 2026-12-25T22:13:46Z:
/handover @jo
State: SEV-2. Customers behind isp1 could not load the shop; mitigated by draining edge1 (all traffic through edge2); both customer probes clean since.
Open questions: is CHG-1014 (edge1, deployed in today's window) the cause? When do we restore edge1?
Roles: commander jo (from now), operations lead sam, communications lead and scribe: me.

--- jo, 2026-12-25T22:13:51Z:
jo: I'm now the incident commander, from 2026-12-25T22:13:51.904Z. I have the state, the open questions and the roles
from your handover; you stay on as scribe and communications lead. My first call: we find out whether
the change is the cause, and once customers are fine without the drain, we resolve.
```

The handover is complete only when jo says she has command, with the time: from then on, decisions are hers.
Nothing was said aloud; everyone who reads the ticket later sees who was in command when.

```quiz
question: "You posted the handover a minute ago. jo hasn't answered yet. Who is commander?"
choices:
  - text: "jo, because the handover is in the record"
    why: "A note nobody has read hands nothing over. Command changes when the new commander acknowledges it."
  - text: "Nobody, until jo answers"
    why: "There is never a moment with no commander: the outgoing one keeps command until the incoming one says yes."
  - text: "Still you, until jo confirms she has it"
    correct: true
    why: "The handover moves when jo acknowledges it, with the time; until then the decisions are still yours."
```

```quiz
question: "Which line of the handover tells jo what she has to decide next?"
choices:
  - text: "Open questions: what isn't known, and what is waiting for a decision"
    correct: true
    why: "jo inherits the decisions that are still open, such as whether the suspect is the cause and when edge1 comes back."
  - text: "State: the severity, the impact and the mitigation"
    why: "State says where things stand. It doesn't say which decision is waiting."
  - text: "Roles: who holds which role from now on"
    why: "Roles say who does what. They don't say what is still open."
```

## Part 2 — Roll the change back, then restore edge1

### The idea

With jo in command, the suspect change goes: through the pipeline, so main and edge1 agree. The drain ends only
when the blackhole route is gone. The order matters.

```show
title: "Rollback first, then restore"
text: "Step through the end of the outage's cause, and what edge1 does at each step."
simplifies: "The review and the deploy are one step each here; ops-change shows them in full."
stage:
  nodes:
    sam: {at: [70, 140], icon: "🛠", label: "sam"}
    pr: {at: [260, 60], icon: "🔀", label: "revert PR"}
    jo: {at: [450, 60], icon: "✅", label: "jo approves"}
    deploy: {at: [450, 220], icon: "🚀", label: "deploy"}
    edge1: {at: [640, 140], icon: "🚧", label: "edge1"}
  links:
    - sam-pr
    - pr-jo
    - jo-deploy
    - deploy-edge1
    - sam-edge1
simulate:
  - caption: "sam reverts CHG-1014's merge on a branch and opens a pull request."
    send: [{from: sam, to: pr, label: "revert", color: "#1c7ed6"}]
  - caption: "jo reviews it: it undoes exactly the change. Approved, merged."
    send: [{from: pr, to: jo, label: "review", color: "#2f9e44"}]
  - caption: "The merge starts the deploy: edge1 gets main's file, without the blackhole route. The drain was a hand edit that main never had, so the deploy takes it out too."
    send: [{from: jo, to: deploy, label: "merge", color: "#2f9e44"}, {from: deploy, to: edge1, label: "apply", color: "#e8590c"}]
  - caption: "Traffic comes back to edge1, and the probes stay clean: the route that dropped it is gone. sam's restore is needed only if edge1 were still drained. Ending the drain before the rollback would have brought the outage back."
    send: [{from: sam, to: edge1, label: "restore", color: "#2f9e44"}]
```

### Do it

**Predict.** What would the customer probes show if sam restored edge1 before the rollback was deployed?

**Task 2.** Have CHG-1014 rolled back through the pipeline, and edge1 restored, with both customers still reaching
the shop.

When it's done, CHG-1014 is reverted on main and on edge1, edge1 is no longer drained, and both customers reach
the shop. The **Checks** panel tests it.

### What happened

The routers' side of the rollback, in a run of this lab. edge1's own log (`cat /var/log/frr-apply.log` on edge1)
has one line per configuration line a deploy changed:

```text
2026-12-25T21:49:21Z edge1 commit=e2dcea530b applied: + ip route 203.0.113.0/24 blackhole
2026-12-25T22:18:21Z edge1 commit=87d27d920f applied: - ip route 203.0.113.0/24 blackhole
2026-12-25T22:18:21Z edge1 commit=87d27d920f applied: -  bgp graceful-shutdown
2026-12-25T22:18:21Z edge1 commit=87d27d920f applied: -  max-metric router-lsa administrative
```

The first line is today's deploy window putting CHG-1014 on edge1 (`+`, added). The other three are the revert's
deploy, commit `87d27d9`: it took the blackhole route out (`-`, removed), and with it the two drain lines, which
sam had typed into edge1 and main never had. The deploy log on `git` (`tail -n 8 /var/log/pyite/deploy.log`) shows
that each deploy changed edge1 only:

```text
2026-12-25T21:49:21Z deploy commit=e2dcea530b edge1: edge1: applied
2026-12-25T21:49:29Z deploy commit=e2dcea530b edge2: edge2: no change
2026-12-25T21:49:38Z deploy commit=e2dcea530b core1: core1: no change
2026-12-25T21:49:45Z deploy commit=e2dcea530b core2: core2: no change
2026-12-25T22:18:21Z deploy commit=87d27d920f edge1: edge1: applied
2026-12-25T22:18:28Z deploy commit=87d27d920f edge2: edge2: no change
2026-12-25T22:18:36Z deploy commit=87d27d920f core1: core1: no change
2026-12-25T22:18:44Z deploy commit=87d27d920f core2: core2: no change
```

The change was undone the way it was made: a commit, a review by someone else (jo), a merge and a deploy, so the
record of both is in the same place. edge1 was no longer drained once the deploy finished, so here sam had nothing
left to restore.

```quiz
question: "Why does the repair go through the pipeline, slower than a hand edit on the router?"
choices:
  - text: "So main and the router agree, and the repair gets a review like any change"
    correct: true
    why: "A deploy makes the router match main. A hand edit would be undone by the next deploy, and nobody would have reviewed it."
  - text: "Because sam has no access to the router during an incident"
    why: "sam changed the router by hand for the drain, on the commander's word; access isn't what decides the path."
  - text: "Because jo's approval ends the incident"
    why: "An approval lets a pull request merge. The incident ends when the exit criteria hold and the record is complete."
```

```quiz
question: "sam drained edge1 without a change ticket or a review. In change-management terms, what was it?"
choices:
  - text: "A standard change, because the drain script is well known"
    why: "A standard change is preapproved and still gets its own change request. The drain got neither; it was made under the incident's authority."
  - text: "An unauthorized change that should be undone at once"
    why: "The commander authorized it, in the ticket. Undoing it at once would bring the outage back before the repair is in place."
  - text: "An emergency change: made because the damage couldn't wait, and reviewed afterward"
    correct: true
    why: "The review moves from before the change to after it (chg-window-standard, Part 3). The rollback could wait for a review, so it took the normal path."
```

## Part 3 — Resolve, open the postmortem, close

### The idea

Resolve when the exit criteria hold; close when the record is complete. The ticket's **Exit criteria** field, written
in `inc-drill-declare`, says what must be true: both customer probes answering without a failure for 60 seconds
after the incident's last change. Here the last change is the revert's deploy (or sam's restore of edge1, if one was
needed), so the clock starts at sam's last report. A deploy that went out a second ago hasn't proved anything yet;
the soak is what turns "it looks fine" into "it stayed fine".

Before closing: a postmortem issue (label `postmortem`), a `resolved` timeline entry that links it, and the last
status page update.

```show
title: "The record at the close"
text: "Step through what the record holds when the ticket closes."
simplifies: "The entries are this incident's; times left out."
scene: {type: table, from: "inc-primer (resolved, closed, reviewed); ops/tracker README (closing)"}
tables:
  close:
    columns: [item, where]
    rows:
      - [postmortem issue, ""]
      - [resolved entry, ""]
      - [last status, ""]
      - [closed, ""]
simulate:
  - caption: "A postmortem issue, labeled postmortem, opened while memories are fresh."
    tables: {close: {set: [[postmortem issue, "ops/tracker, label postmortem"]]}}
    mark: {close: {postmortem issue: ok}}
  - caption: "A timeline entry 'resolved', with a link to the postmortem."
    tables: {close: {set: [[resolved entry, "timeline, links #…"]]}}
    mark: {close: {resolved entry: ok}}
  - caption: "The last status page update: resolved."
    tables: {close: {set: [[last status, "/status resolved: …"]]}}
    mark: {close: {last status: ok}}
  - caption: "Then the ticket closes. lee's note says the review is blameless."
    tables: {close: {set: [[closed, "inc close"]]}}
    mark: {close: {closed: ok}}
```

### Do it

**Task 3.** Once the exit criteria hold, resolve and close the incident with the record complete: the postmortem
issue, the resolved entry linking it, the final status update.

When it's done, the ticket is closed with a resolved entry written at least 60 seconds after sam's last report, with
clean probes in between, a final status update and a link to a postmortem issue. The **Checks** panel tests it.

### What happened

The end of the ticket (`inc show 2`: `inc show` takes the ticket's number once it is closed), in the same run:

```text
--- you, 2026-12-25T22:17:58Z:
/sam roll back CHG-1014

--- sam, 2026-12-25T22:18:00Z:
Rolling back CHG-1014 through the pipeline: a revert pull request in netops/network, jo's review, the merge and the deploy. I'll report here when it's done.

--- sam, 2026-12-25T22:18:49Z:
Rolled back: CHG-1014, 2026-12-25T22:18:49Z.

remote: 
remote: Create a new pull request for 'revert-chg-1014':        
remote:   http://git:3000/netops/network/pulls/new/revert-chg-1014        
remote: 
revert of CHG-1014 (e2dcea5) pushed to revert-chg-1014
pull request #1 opened; waiting for jo's approval
merged #1 as 87d27d9; waiting for the deploy
deploy: completed success

--- you, 2026-12-25T22:18:54Z:
2026-12-25T22:18:54Z rolled back CHG-1014 through the pipeline (revert deployed), edge1 restored; both customer probes clean

--- you, 2026-12-25T22:19:53Z:
2026-12-25T22:19:53Z resolved: exit criteria met (both customer probes clean for 60 s after the rollback and the restore); cause rolled back (CHG-1014). Postmortem: #3

--- you, 2026-12-25T22:19:55Z:
/status resolved: The issue is resolved: every customer can load the shop. We are sorry for the trouble, and we will review what happened.

--- statuspage, 2026-12-25T22:19:56Z:
Status page updated (2026-12-25T22:19:55Z, shown as "operational"): Resolved: The issue is resolved: every customer can load the shop. We are sorry for the trouble, and we will review what happened.

--- lee, 2026-12-25T22:20:13Z:
lee: thanks, everyone. The postmortem is blameless: we look at how the system let this happen, not at who.
```

sam's answers are text blocks in the ticket, shown here without their fences. The `remote:` lines are Git's own
message from the push of the revert branch; the pull request was opened by sam right after.

The record now tells the whole story in order: the rollback asked for, started, deployed; the
timeline's rolled-back and resolved entries, the second linking the postmortem issue (#3); the last status update
(shown as operational); and lee's note once the ticket was closed.

The resolved entry (22:19:53) came 64 seconds
after sam's report of the rollback (22:18:49): the soak the exit criteria ask for, with both probes clean
throughout, which the check reads from Prometheus.

```quiz
question: "sam reports the rollback deployed, and both probes are clean. When may you write the resolved entry?"
choices:
  - text: "At once: the probes are clean now, and that is all customers need"
    why: "Clean now isn't clean for long. The exit criteria ask for 60 s without a single failure after the last change."
  - text: "Once the probes have been clean for 60 s since sam's report, with no failure in between"
    correct: true
    why: "That is the exit criteria written in the ticket when you declared; the check reads the probes for the whole soak."
  - text: "Only after the postmortem has been written and lee has reviewed it"
    why: "The postmortem comes after the incident; the ticket links it when it is opened, and it is written later."
```

```quiz
question: "What is the difference between resolved and closed?"
choices:
  - text: "None: they are two names for the same moment in the ticket"
    why: "They answer different questions: is the impact over, and is the record complete. Here they are a few seconds apart; they needn't be."
  - text: "Resolved means the postmortem is done; closed means the ticket is archived"
    why: "The postmortem is opened before the close and done later, in ops-postmortem."
  - text: "Resolved: the impact is over and the exit criteria held; closed: the record is complete"
    correct: true
    why: "Resolve when customers are fine and the criteria hold; close once the resolved entry, the final status and the postmortem link are in."
```

## Summary

- A handover moves the whole picture: the state, the open questions and the roles.
- Command changes when the new commander acknowledges it, so there is never a moment with no commander, and never two.
- Handovers are encouraged. Fatigue is one reason; the incident's complexity, effectiveness and a personal emergency are others.
- A rollback is a change like any other. It goes through the pull request, the review and the deploy, so main and the routers stay the same.
- A mitigation made by hand is an emergency change, reviewed afterward. It must not end before the repair is deployed.
- Resolved means the exit criteria hold. Closed means the record is complete.
- The postmortem is opened before the close, while memories are fresh, and linked from the incident.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Handover | a note that gives the new commander the state, the open questions and the roles | Handing over command |
| Acknowledgment | the new commander's yes, the moment command changes | Handing over command |
| Rollback | undoing a change, here through the same pipeline that made it | The rollback, through the pipeline |
| Revert of a merge | one new commit that undoes everything the merge brought in | The rollback, through the pipeline |
| Emergency change | a change made without a ticket or a review because the damage couldn't wait, and reviewed afterward | The rollback, through the pipeline |
| Resolved | the exit criteria hold and the cause is dealt with | Resolved, closed, reviewed |
| Closed | the record is complete and the ticket is shut | Resolved, closed, reviewed |
| Blameless | looking at how the system let it happen, not at who | Part 3 — Resolve, open the postmortem, close |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check inc-drill-handover
```

## Security lens

- A rollback through the pipeline keeps the review even in a hurry: jo reads the revert before it reaches the
  router. A hand edit during an incident has no reviewer, and leaves main and the router disagreeing.
- The postmortem will read this record. Write it so it can be shared: facts and times, no blame, no secrets.

## Further consideration

1. jo approved the revert while she was also commander. Should the commander review changes during an incident,
   or delegate that too?
2. The rollback removed the scanner block CHG-1014 meant to add. What happens to that need now, and who owns it?

## Reference

- [SRE book, ch. 14, Managing Incidents](https://sre.google/sre-book/managing-incidents/): clear, live handoff, "so that it's clear who is leading the incident management efforts at all times" (Concepts, Part 1)
- [PagerDuty incident response guide: Incident Commander](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander): transfer of command, "handovers are encouraged", the four reasons for a transfer (Concepts)
- [SRE book, Appendix C, Example Incident State Document](https://sre.google/sre-book/incident-document/): the record at the close (Part 3)
- [FEMA, National Incident Management System, third edition (2017)](https://www.fema.gov/sites/default/files/2020-07/fema_nims_doctrine-2017.pdf): transfer of command with a briefing (Introduction)
- [git-revert(1)](https://git-scm.com/docs/git-revert): `-m` for a merge commit (Concepts)

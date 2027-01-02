# Runbooks: written steps, and when they become automation

## Introduction

**What a runbook is.** A runbook is the written steps for one operations task, with the output each
step should show, so that someone other than the person who usually does the task can do it the same
way and check every step as they go. Many teams call it a playbook. When a task comes back often enough
and is the same every time, its runbook can become **automation**: a program that runs the same steps,
with checks that stop it before it does damage.

**The problem it solves.** In a small team, how to do a routine task often lives in one person's head.
That works until the person is on holiday, or asleep on the night the task is needed. Written steps let a
colleague do the task, and the expected output tells them when the network isn't what the steps assume.
Work that comes back again and again, done by hand each time, has a cost of its own: this lesson calls
it **toil**. Automating it gives people their time back, but a machine also repeats a mistake faster than a
person, so the automation needs guard rails.

**Where it came from.** Most of the ideas this module leans on, playbooks, toil and automation with
checks, are taken from one book, Google's *Site Reliability Engineering* (SRE). Its introduction is
written by Benjamin Treynor Sloss, whom the book describes as the founder of Google SRE. He joined Google
in 2003 and was given a "Production Team" of seven engineers to run, the team that grew into Google's SRE
organization (all this is the book's own account: [SRE book,
Introduction](https://sre.google/sre-book/introduction/)).

The book itself, edited by Betsy Beyer, Chris Jones, Jennifer Petoff and Niall Richard Murphy ([Google
SRE books](https://sre.google/books/)), was published by O'Reilly in 2016 ([Google
Research](https://research.google/pubs/site-reliability-engineering-how-google-runs-production-systems/));
the copyright page of the online edition reads 2017 ([SRE
book](https://sre.google/sre-book/table-of-contents/)).

Each chapter names its own authors. The chapter on toil is written by Vivek Rau ([SRE book, ch.
5](https://sre.google/sre-book/eliminating-toil/)), and the one on automation at Google by Niall Murphy
with John Looney and Michael Kacirek ([SRE book, ch.
7](https://sre.google/sre-book/automation-at-google/)).

**Where it's used today.** Runbooks are part of on-call work. Google's SRE Workbook asks for one per alert: "Each
alert should have a corresponding playbook entry" ([SRE Workbook, ch. 8](https://sre.google/workbook/on-call/)),
and Prometheus gives its alerting rules annotations for longer information "such as alert descriptions or
runbook links", so the page carries the link ([Prometheus, Alerting
rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)). Runbooks that run
themselves have servers of their own: "Rundeck by PagerDuty", in its README's words, is "an open source
runbook automation service" ([Rundeck README](https://github.com/rundeck/rundeck)). `rb-reading-safety`
sets it next to StackStorm and AWX.

**Where this lesson fits.** This is the first lesson of the runbooks module in the IT operations area. It
comes after the documentation module (`docs-primer`), because a runbook is written from the documents
that describe the network. It is a reading with nothing to run. The second reading, `rb-reading-safety`,
keeps runbooks true and automation safe. Then the `rb-run` series works through one runbook's life:
`rb-run-follow`, `rb-run-fix`, `rb-run-write`, `rb-run-automate` and `rb-run-compare`. `rb-abort` and
`rb-troubleshooting` close the module.

## Before you start

- `docs-primer`: the four types of documentation and why operations runs on documents. A runbook is one of
  them, a how-to guide. This lesson builds on that and doesn't teach the four types again.
- `soc-primer`: playbooks in security work, a written procedure for one kind of alert. The idea is the
  same here, for routine operations work instead of alerts.
- `cicd-primer` and `cicd-reading-workflows`: pipelines, workflows, jobs, steps and runners in Gitea Actions.
  The last part of this lesson turns a runbook into one.
- `bash-git`: the shell and Git the labs use to run commands and change the runbooks.
- `ans-play` (optional): Ansible playbooks, another way to write steps a machine follows.
- Basic routing: what a Border Gateway Protocol (BGP) session between two networks is for. The labs that
  follow explain the router commands; here they only serve as examples.

## The big picture

Copperleaf Outfitters is a small online shop. Its network has two Internet edges, `edge1` and `edge2`,
each with a Border Gateway Protocol (BGP) session to one Internet Service Provider (ISP): `edge1` to
`isp1`, `edge2` to `isp2`. Behind them are two cores, two web servers and a workstation, `ctl`, where the
operations work is done. sam is the network engineer, jo shares the on-call duty, priya owns the shop and
lee is the manager.

Some work comes back again and again. Twice a year `isp2` announces maintenance on its circuit, and
someone has to move the shop's traffic off `edge2` first and back afterwards. sam knows how. The question
this module asks is what happens when sam is on holiday, or when the task has been done fifty times by
hand and still takes an evening.

The answer starts with a **runbook**: the task written down as steps anyone on the team can follow. Later,
for some tasks, the runbook becomes **automation**: a workflow that runs the same steps, with checks that
stop it before it does damage. This reading lesson has nothing to run. It explains the ideas the labs use.

Every lesson in this area starts from the same loop. Documents describe the network; runbooks are written
from them; changes and on-call work use the runbooks; incidents show where they were wrong; postmortems
turn that into fixes, and the fixes go back into the documents and the runbooks.

```show
title: "The IT operations loop"
text: "One trip around the loop at Copperleaf, from the documents to a better runbook."
simplifies: "Six stages, one lane; real teams run many trips at once, and each stage is a module of this area."
scene:
  type: lanes
  lanes: [{trip: "Copperleaf"}]
  slots: [{docs: docs}, {rb: runbooks}, {chg: change}, {oncall: on-call}, {inc: incident}, {pm: postmortem}]
simulate:
  - caption: "The documents say what the network is: edge2 peers with isp2, and the shop's two web servers sit behind the cores."
    pins: {now: docs}
    mark: {trip.docs: {text: "what is there", tone: info}}
  - caption: "sam writes the steps to drain edge2 as a runbook, using the names and addresses in the documents."
    pins: {now: rb}
    mark: {trip.rb: {text: "drain edge2", tone: info}}
  - caption: "isp2 announces maintenance. The change is planned around the runbook: drain, wait for the ISP, restore."
    pins: {now: chg}
    mark: {trip.chg: {text: "uses the runbook", tone: ok}}
  - caption: "Weeks later jo is on call at night when isp2's circuit flaps. jo opens the same runbook."
    pins: {now: oncall}
    mark: {trip.oncall: {text: "jo follows it", tone: info}}
  - caption: "One step's expected output doesn't match what jo sees: the network changed since the runbook was written. jo stops and escalates."
    pins: {now: inc}
    mark: {trip.inc: {text: "a step was stale", tone: bad}}
  - caption: "The postmortem asks why the step was stale, not who followed it. The action: fix the step and say who keeps it current."
    pins: {now: pm}
    mark: {trip.pm: {text: "an action, an owner", tone: warn}}
  - caption: "The fix goes back into the runbook and the documents, with a new last-tested date. The next trip starts from better documents."
    pins: {now: docs}
    mark: {trip.docs: {text: "updated", tone: ok}, trip.rb: {text: "fixed and retested", tone: ok}}
```

This module covers the second stage of the loop. Its lessons and labs, in order:

```mermaid
flowchart TD
  P["rb-primer<br/>(this lesson)"] --> R["rb-reading-safety<br/>keep runbooks true, automation safe"]
  R --> F["rb-run-follow<br/>follow a runbook by hand"]
  F --> X["rb-run-fix<br/>fix a stale step, review"]
  X --> W["rb-run-write<br/>write the edge2 drain runbook"]
  W --> A["rb-run-automate<br/>a manual workflow with guard rails"]
  A --> C["rb-run-compare<br/>by hand against the workflow, measured"]
  C --> B["rb-abort<br/>when automation stops halfway"]
  B --> T["rb-troubleshooting<br/>three tickets"]
```

## Concepts for this lesson

- **Runbook.** The steps for one operations task, written so someone other than the author can do it the
  same way. Many teams say **playbook** for the same thing.
- **Step.** One action in a runbook: a command to run, and the output you should see.
- **Expected output.** What a step's command prints when things are as the runbook assumes. You compare
  it with what you actually see.
- **Decision point.** A place in a runbook where the next action depends on what you saw: "if the session
  is not up, go to step 6".
- **Escalation point.** A line in a runbook that tells you to stop and hand the problem to a named person,
  and when.
- **Verify.** The check at the end that proves the task did what it was for, seen from the user's side.
- **Rollback.** The steps that put things back as they were if the task goes wrong.
- **Drain.** Moving traffic off a router or a circuit before work on it, so that it carries nothing when
  it goes down. The labs drain edge2 in two halves: BGP graceful shutdown for the traffic to and from
  the ISPs, then Open Shortest Path First (OSPF) max-metric for the traffic inside the shop's network.
  To **restore** is to undo both.
- **Workflow.** A file in the Git repository that lists jobs for Gitea Actions to run.
- **Toil.** Manual, repetitive operations work that a machine could do and that leaves nothing better
  behind.
- **Dry run.** A run that shows what would be done, without doing it.
- **Guard rail.** A check built into automation that stops it before it does something unsafe.

## What a runbook is, and what it isn't

**The plain idea.** A runbook is a recipe for one operations task. It is written for a colleague who
knows the network but has never done this task, or has done it once, months ago, at a better hour.

PagerDuty's operations guide calls runbooks documentation "dedicated to listing the steps" for one task,
and says they let a team preserve knowledge "in a sharable format". The Site Reliability Engineering
(SRE) book from Google calls them playbooks. Its introduction gives the reason to write one: a team that
thinks a problem through ahead of time and records it in a playbook gets "roughly a 3x improvement" in
mean time to repair (MTTR), the time it takes to bring a system back, compared with "winging it". In the
book's words, the hero on-call engineer "does work", but the practiced one "armed with a playbook works
much better".

In the four documentation types of `docs-primer`, a runbook is a **how-to guide**. Diátaxis, the framework
those four types come from, describes how-to guides as "directions that guide the reader through a problem
or towards a result", written for "the already-competent user". That tells you what a runbook leaves out:

| A runbook is not | Because | Where that belongs |
|---|---|---|
| a tutorial | it assumes you already know the network and the tools | a lesson, like this one |
| a design note | it says *what to do*, not why the network is built this way | an explanation document, linked from the runbook |
| a record of what happened | it is written before the work, the same for every run | the ticket or the incident record |
| a substitute for thinking | the SRE book says no playbook replaces engineers "able to think on the fly" | the escalation line, which says when to stop following it |

Two words cause confusion. In security, `soc-primer`'s playbook is a procedure for one kind of alert,
which is the same idea. In Ansible (`ans-play`), a playbook is a YAML file a machine runs, which is
automation, not a document for people. This lesson says runbook for the document.

<details class="deeper"><summary>Going deeper: manual, semi-automated and fully automated runbooks</summary>

PagerDuty's page "What is a runbook?" sorts runbooks into three types "based on how much operator
involvement they require": **manual** ("step-by-step instructions followed by the operator"),
**semi-automated** ("a combination of operator-followed steps with automated steps") and **fully
automated** ("all steps are automated and require no operator").

That is the path this module walks. `rb-run-follow`, `rb-run-fix` and `rb-run-write` work with manual
runbooks: a person types each command and reads each output. The scripts sam wrote in November,
`ops/edge-drain.sh` and `ops/edge-verify.sh`, are the first automated steps; a person still decides when
to run them and reads what they print. `rb-run-automate` puts them in a workflow, which is close to fully
automated, except that it still asks a person to approve, on purpose.

The same page warns that "a runbook isn't something you set and forget", and asks you to "test and
update it regularly". A fully automated runbook needs that more, not less: nobody reads its steps at run
time, so a stale step runs without a person to notice it. The second reading of this module,
`rb-reading-safety`, is about how teams keep runbooks true and automation safe.

</details>

```show
title: "Three ways to know how to drain edge2"
text: "The same task, kept in sam's head, in a note on the wiki, or in a runbook."
simplifies: "Three places knowledge can live; a real team usually has a mix."
scene:
  type: lanes
  lanes: [{head: "in sam's head"}, {note: "a wiki note"}, {rb: "a runbook"}]
  slots: [{who: who can do it}, {night: "3 a.m., sam away"}, {changed: "network changed"}]
simulate:
  - caption: "Who can do it? Only sam, if it is in sam's head. Anyone who finds the note, roughly. Anyone on the team, with the runbook."
    pins: {now: who}
    mark: {head.who: {text: only sam, tone: bad}, note.who: {text: "whoever finds it", tone: warn}, rb.who: {text: anyone on the team, tone: ok}}
  - caption: "At 3 a.m. with sam away, the note says 'drain edge2 first' but not how. The runbook gives each command and what it should print."
    pins: {now: night}
    mark: {head.night: {text: wake sam, tone: bad}, note.night: {text: "says what, not how", tone: warn}, rb.night: {text: "commands, outputs", tone: ok}}
  - caption: "After the network changes, nothing tells you the note is out of date. A runbook's expected outputs stop matching, and its last-tested date shows its age."
    pins: {now: changed}
    mark: {head.changed: {text: "sam may remember", tone: warn}, note.changed: {text: silently wrong, tone: bad}, rb.changed: {text: "a mismatch shows it", tone: ok}}
```

```quiz
question: "jo is on call and opens the runbook for draining edge2. It starts with three paragraphs on how BGP chooses a path. What is wrong with that?"
choices:
  - text: "A runbook is a how-to guide for someone who already knows BGP; the explanation belongs in its own document, linked from the runbook"
    correct: true
    why: "Diátaxis keeps teaching and explanation out of how-to guides; at 3 a.m. jo needs the steps, and can follow the link if needed."
  - text: "Nothing: the more a runbook explains, the safer it is"
    why: "Explanation in the middle of steps makes the steps harder to find and follow under pressure."
  - text: "The runbook should be a tutorial instead, so jo learns BGP"
    why: "A tutorial is for learning; on call, jo has a task to finish, not a lesson to take."
```

## The parts of a runbook

**The plain idea.** Every part of a runbook answers a question the person following it would otherwise
have to guess: should I use this, may I start, what do I type, what should I see, what if I don't, how do
I know it worked, how do I undo it, and who do I call.

Here is a short example, written for this lesson: what to do when the health check of `web2`, one of the
shop's two web servers, fails. Nothing in the labs runs it. The labs' runbooks have the same parts.

```text
# web2 fails its health check

## Purpose
Bring web2's shop page back when its health check fails.

## When to use
The check of http://198.51.100.74/healthz fails, and web1 still answers.

## Preconditions
- You can log in to web2 from ctl.
- web1 answers its own check, so customers still have one server.
- No change ticket is open for web2 (a planned change explains the failure).

## Steps
### 1. Confirm the failure from ctl
Command:   curl -s -o /dev/null -w '%{http_code}\n' http://198.51.100.74/healthz
Expected:  anything but 200 (000 means nothing answered)
If it prints 200: stop. web2 is healthy; note it on the ticket and close it.

### 2. Check the web server
Command:   ssh web2 systemctl is-active nginx
Expected:  failed or inactive
If it prints active: nginx runs but the page fails. Go to Escalation.

### 3. Restart the web server
Command:   ssh web2 sudo systemctl restart nginx
Expected:  no output

## Verify
Run step 1 again: it prints 200. Run it for web1 (198.51.100.10): 200.

## Rollback
A restart changes no configuration, so there is nothing to undo.
If the restart fails, go to Escalation.

## Escalation
Stop and call sam if step 2 prints active, step 3 prints an error,
or Verify fails. If sam doesn't answer in 15 minutes, call lee.

## Owner
Owner: sam
Last tested: the date of the last run in which every expected output matched
```

Read it part by part:

| Part | The question it answers | In the example |
|---|---|---|
| Purpose | What is this for? | one sentence, the result |
| When to use | Is this the right runbook for what I see? | the symptom, and what must still work |
| Preconditions | May I start? | access, a safety net, no change in progress |
| Steps | What do I type, and what should I see? | each step: a command and its expected output |
| Decision points | What if I see something else? | the "If it prints…" lines |
| Escalation | When do I stop, and who do I call? | three conditions, two names, a time |
| Verify | Did it work, for the user? | the health check, from outside |
| Rollback | How do I undo it? | here, nothing; for a configuration change, the exact reverse |
| Owner and last tested | Who keeps it true, and when was it last proven? | a person, a date |

Two parts are easy to leave out and cost the most. **Expected output** is what makes a step checkable:
without it, "run `show bgp summary`" leaves the reader to decide alone whether the answer is good. The
**last-tested date** is what makes the runbook trustworthy: a runbook nobody has run since the network
changed is a guess written in the imperative.

Diátaxis says the basic structure of a how-to guide is a sequence, and that real sequences sometimes
"fork and overlap". It suggests writing forks as conditions, "If you want x, do y". A decision point is
exactly that fork.

<details class="deeper"><summary>Going deeper: a lint for runbooks, and what it can't check</summary>

The parts above are easy to forget, so Copperleaf's team checks them with a **lint**, a
program that checks how a file is written, not whether it is true. Their repository
`netops/network` holds `tools/rb-lint.py`, and a workflow runs it on every pull request that changes a
runbook. Its docstring lists what it checks in each file:

- the sections Purpose, When to use, Preconditions, Steps, Verify, Rollback, Escalation and Owner, each
  present once and not empty;
- steps numbered in order from 1, as `### 1. title`, `### 2. title`;
- in every step a `sh` block with the command, then a line "Expected output" and a `text` block with
  what the command prints when all is well;
- at least one decision point: a line in Steps that starts with **If**;
- under Owner, a line `Owner: <name>` and a line `Last tested: YYYY-MM-DD`.

The same docstring says what a lint can't do: "It checks the structure only: whether the commands are
right is what following the runbook shows." A runbook can pass the lint with every section in place and
still describe a network that changed last month. In `rb-run-follow`, priya's runbook has a purpose,
steps with expected outputs, an owner and a last-tested date, and its step 3 is still wrong; `rb-run-fix`
adds the decision point and the Escalation section it lacks, and the lint checks that. Structure is
checked by a program; truth is checked by running the steps.

</details>

```show
title: "A runbook, part by part"
text: "The web2 runbook as a file, one part at a time, with the question each part answers."
simplifies: "The example's eight sections; each step is cut to a short title."
scene:
  type: tree
  nodes:
    - {id: file, label: "web2-healthz.md"}
    - {id: purpose, parent: file, label: Purpose}
    - {id: when, parent: file, label: When to use}
    - {id: pre, parent: file, label: Preconditions}
    - {id: steps, parent: file, label: Steps}
    - {id: s1, parent: steps, label: "1. confirm"}
    - {id: s2, parent: steps, label: "2. check nginx"}
    - {id: s3, parent: steps, label: "3. restart"}
    - {id: verify, parent: file, label: Verify}
    - {id: rollback, parent: file, label: Rollback}
    - {id: esc, parent: file, label: Escalation}
    - {id: owner, parent: file, label: Owner}
simulate:
  - caption: "Purpose and When to use tell the reader whether this is the right runbook for the symptom in front of them."
    mark: {purpose: {text: "what for?", tone: info}, when: {text: "right runbook?", tone: info}}
  - caption: "Preconditions are the checks before anything changes. If one fails, the runbook doesn't start."
    mark: {pre: {text: "may I start?", tone: warn}}
  - caption: "Each step is a command and its expected output. Steps 1 and 2 also hold a decision point: an 'If it prints…' line."
    mark: {s1: {text: "command + expected", tone: ok}, s2: {text: "+ decision point", tone: ok}, s3: {text: "command + expected", tone: ok}}
  - caption: "Verify proves the result from the user's side: the health check, not 'the restart printed nothing'."
    mark: {verify: {text: "did it work?", tone: ok}}
  - caption: "Rollback and Escalation are the exits: undo what you did, or stop and hand over to a named person."
    mark: {rollback: {text: "how to undo", tone: warn}, esc: {text: "when to stop", tone: bad}}
  - caption: "The owner keeps it true, and the last-tested date says when someone last saw every expected output match."
    mark: {owner: {text: "who, and when", tone: info}}
```

```quiz
question: "A runbook step reads: run show bgp summary on edge2. No expected output is given. What is the problem?"
choices:
  - text: "The reader can't tell whether what they see is good, so they decide alone whether to go on"
    correct: true
    why: "The expected output is what makes the step checkable, by anyone, against the same answer."
  - text: "None: an experienced engineer knows what show bgp summary should print"
    why: "A runbook is for whoever is on call; an expected output also catches a network that changed since the runbook was written."
  - text: "The step should be removed, because reading output isn't an action"
    why: "Looking is a step like any other; it is often the step that decides what comes next."
```

## Following a runbook: match, branch, or stop

**The plain idea.** Following a runbook is a loop: run the step, compare what you see with what it
expects, then go on, take the branch it names, or stop. The third choice is the one people skip.

At every step there are three cases:

1. **It matches.** What you see is the expected output. Go to the next step.
2. **It matches a branch.** What you see is something the runbook names in a decision point ("If it prints
   active…"). Follow that branch.
3. **It matches nothing.** What you see is neither. The runbook's picture of the network is wrong
   somewhere, and every step after this one was written for a network you are not looking at. Stop, and
   follow the escalation line.

Why stop, when the next step might work? Because the runbook's later steps change things, and they were
written for a state you no longer have. Improvising at that point turns a runbook into "winging it" with
extra confidence. Stopping costs a phone call. Going on can cost the outage the runbook was meant to
prevent.

A mismatch is also news: the runbook is stale. In `rb-run-follow` you follow a runbook by hand for a
ticket about `isp2`, and one step's expected output doesn't match today's network. You note which step,
and in `rb-run-fix` you fix that step and add the decision point and escalation line it was missing.

```show
title: "Three outcomes at every step"
text: "One run of a runbook, step by step: what each step expected, and what the reader did with what they saw."
simplifies: "Four steps of a made-up run; outputs are left out, only how they compared."
scene:
  type: lanes
  lanes: [{seen: what you see}, {next: what you do}]
  slots: [{s1: step 1}, {s2: step 2}, {s3: step 3}, {s4: step 4}]
simulate:
  - caption: "Step 1: what you see is the expected output. Go on to step 2."
    pins: {now: s1}
    mark: {seen.s1: {text: matches, tone: ok}, next.s1: {text: next step, tone: ok}}
  - caption: "Step 2: you see something else, but the runbook names it in a decision point. Follow that branch: it takes you to step 3."
    pins: {now: s2}
    mark: {seen.s2: {text: "matches a branch", tone: info}, next.s2: {text: take the branch, tone: info}}
  - caption: "Step 3: what you see is neither the expected output nor any branch. The runbook's picture of the network is wrong here."
    pins: {now: s3}
    mark: {seen.s3: {text: matches nothing, tone: bad}}
  - caption: "So you stop and follow the escalation line. Step 4 changes the network and was written for a state you don't have, so it isn't run."
    pins: {now: s4}
    mark: {next.s3: {text: "stop, escalate", tone: bad}, seen.s4: {text: not run, tone: muted}, next.s4: {text: not run, tone: muted}}
```

<details class="deeper"><summary>Going deeper: a step that expects nothing can't fail</summary>

The loop only works if each step expects something you could fail to see. Configuration steps are the
weak spot. FRRouting (FRR), the routing software on the labs' routers, prints nothing when it takes a configuration command, as most router
command lines do, so a runbook author is tempted to write "Expected output: nothing".

Step 4 of priya's runbook in `rb-run-follow` is like that: it adds a rule to the prefix list `TO-ISP2`
(a named list of rules that says which address ranges a router may send to a neighbor), and its expected
output is empty. In the module's trial run it was run against an `edge2` where that
list no longer existed. FRR took the command without a word, created a new list called `TO-ISP2` with
the right rule in it, and nothing used that list: the session to `isp2` filtered through a list with
another name. The step printed exactly what it expected, nothing, and changed nothing that mattered.

Two habits close that gap. First, follow every change with a look: a configuration step ends with a
`show` command whose expected output proves the change landed where it should, which is how `rb-run-fix`
rewrites step 4. Second, compare output, not exit codes. In the same trial `show ip prefix-list TO-ISP2`
answered "Can't find specified prefix-list" and still exited with 0, so a script that trusted exit codes
would have gone straight on. You'll see that output in full later in this lesson, in "Seen in a running
lab".

</details>

```quiz
question: "Step 4 of a drain runbook expects the session to isp2 to show Established. jo sees Idle, and the runbook names no branch for it. Step 5 changes edge2's configuration. What should jo do?"
choices:
  - text: "Stop and follow the escalation line, and note that step 4 didn't match"
    correct: true
    why: "Output the runbook doesn't name means its picture of the network is wrong; step 5 was written for a state jo doesn't have."
  - text: "Run step 5 anyway, since the drain will move traffic off edge2 regardless"
    why: "Steps after a mismatch were written for another network state; running them is improvising with someone else's plan."
  - text: "Clear the BGP session to make it Established, then go on"
    why: "That is a new action the runbook doesn't contain, chosen alone at night; it may be the very outage the runbook avoids."
```

## Toil: the work runbooks are often for

**The plain idea.** Some operations work has to be done again and again, by hand, and leaves the network
no better than before. The SRE book has a name for it, **toil**, and a goal for it: keep it small enough
that engineers have time to remove its causes.

Chapter 5 of the SRE book describes toil as work tied to running a production service that tends to be
"manual, repetitive, automatable", tactical, without enduring value, and growing linearly as the service
grows. Each trait, with the book's meaning:

| Trait | What the book means | Draining edge2 for isp2's maintenance |
|---|---|---|
| Manual | hands-on human time; running a script by hand still counts | sam types the commands |
| Repetitive | done "over and over"; a new problem solved the first time is not toil | every time isp2 announces maintenance |
| Automatable | a machine could do it as well, or the need could be designed away | the steps are the same every time |
| Tactical | "interrupt-driven and reactive" rather than planned by strategy | isp2's notice decides when |
| No enduring value | the service is in the same state after the task | after the restore, the network is as before |
| O(n) with service growth | the work grows with the size of the service, its traffic or its users | a third edge or a second circuit means more drains |

The book also says what toil is not. **Overhead**, such as team meetings and paperwork, is work not tied
to running the service. Unpleasant work with long-term value isn't toil either. Writing the drain runbook
is manual and tedious, but it is done once and leaves something that lasts.

Why a word of its own? The chapter explains that "operational work" could be misread, so the book uses "a
specific word: toil" ([SRE book, ch. 5](https://sre.google/sre-book/eliminating-toil/)). The word picks
out one kind of operations work, the kind with the traits in the table above, rather than all of it.

Why care? The book's Google SRE teams aim to keep toil below 50% of each engineer's time, averaged over
quarters. The book gives the reason for a fixed ceiling: toil "tends to expand if left unchecked and can
quickly fill 100% of everyone's time"
([SRE book, ch. 5](https://sre.google/sre-book/eliminating-toil/)). A limit is what keeps time for the
work that removes toil. The other reasons are human: too much toil "leads to burnout, boredom, and
discontent", and careers stall when there is no time for project work.

**Measure it first.** The SRE Workbook's chapter on toil warns that "experience and intuition are not
repeatable, objective, or transferable", and suggests minutes and hours as the unit, because they are
"objective and universally understood". Measure hands-on time, not elapsed time: the SRE book counts the
time a person spends running a script, not the time the script takes. The Workbook also says to track the
measurement "before, during, and after" a toil-reduction project, so you know whether it worked. That is
what `rb-run-compare` does: the same drain by hand and by the workflow, each measured by the lab.

<details class="deeper"><summary>Going deeper: measuring from records, not from memory</summary>

"Measure it first" needs something to measure from. A stopwatch measures one person on one day, and a
memory of "it took all evening" measures less. The measurements that hold up come from records the
work leaves behind anyway.

The `rb-run` labs keep two such records. On `ctl`, a hook in bash writes one line of JavaScript Object
Notation (JSON) for every command typed, to `/var/log/pyite/commands.jsonl`: the time (`t`), the
command (`cmd`), its exit code (`rc`) and who typed it (`by`). On `git`, the team's scripts in `ops/`
source a small library, `ops/lib.sh`, whose `run` function prints each command, runs it and appends the
same four fields to `/var/log/pyite/workflow-commands.jsonl`, with `"by": "workflow"`.

From those two files `rb-run-compare` counts what the SRE book cares about: how many commands a person
typed, how many failed, and what the workflow ran in their place. It adds what the customers saw, from
the probes on `cust1` and `cust2`, and how long `edge2` really stayed drained, read from its running
configuration every second. It never times the learner. Hands-on work is the commands; elapsed time is
the network's.

A record like this has a second use: a router change with no matching line in either log was made by
someone outside both the runbook and the workflow, which is worth knowing before the next incident.

</details>

```show
title: "Is it toil? Three tasks, six traits"
text: "Draining edge2 for isp2, writing the drain runbook, and the weekly team meeting, tested trait by trait against the SRE book's definition."
simplifies: "Each trait as a yes or no; the book says toil 'tends to' have them, so a task can be partly toil."
scene:
  type: lanes
  lanes: [{drain: "drain edge2"}, {write: "write runbook"}, {meet: "team meeting"}]
  slots: [manual, repetitive, automatable, tactical, {value: "no lasting value"}, {grows: "grows with service"}, {verdict: "toil?"}]
simulate:
  - caption: "First, is the work tied to running the service? The meeting isn't: the book calls it overhead, so the traits don't apply."
    pins: {now: verdict}
    mark: {meet.verdict: {text: overhead, tone: muted}}
  - caption: "Manual: someone types the drain's commands, and someone writes the runbook. Both are hands-on time."
    pins: {now: manual}
    mark: {drain.manual: {text: "yes", tone: warn}, write.manual: {text: "yes", tone: warn}}
  - caption: "Repetitive: the drain comes back with every maintenance notice. The runbook is written once, then kept current."
    pins: {now: repetitive}
    mark: {drain.repetitive: {text: "yes", tone: warn}, write.repetitive: {text: "no: once", tone: ok}}
  - caption: "Automatable: the drain's steps are the same each time. Deciding what a good runbook says takes judgment."
    pins: {now: automatable}
    mark: {drain.automatable: {text: "yes", tone: warn}, write.automatable: {text: "no: judgment", tone: ok}}
  - caption: "Tactical: isp2's notice sets the drain's date. The runbook is written when the team decides to."
    pins: {now: tactical}
    mark: {drain.tactical: {text: "yes: isp2 decides", tone: warn}, write.tactical: {text: "no: planned", tone: ok}}
  - caption: "No lasting value: after the restore the network is as before. The runbook stays and helps every later drain."
    pins: {now: value}
    mark: {drain.value: {text: "yes", tone: warn}, write.value: {text: "no: it lasts", tone: ok}}
  - caption: "Grows with the service: another edge or circuit adds drains. One runbook covers them. Verdict: the drain is toil; writing the runbook isn't."
    pins: {now: grows}
    mark: {drain.grows: {text: "yes", tone: warn}, write.grows: {text: "no", tone: ok}, drain.verdict: {text: toil, tone: bad}, write.verdict: {text: not toil, tone: ok}}
```

```quiz
question: "sam already has a script for the drain and runs it by hand from ctl before each maintenance. Is the drain still toil?"
choices:
  - text: "Yes: the SRE book counts running a script by hand as manual work, and the task is still repetitive, tactical and leaves nothing lasting"
    correct: true
    why: "A script shortens the hands-on time; a person still has to notice the notice, run it, and check it."
  - text: "No: once there is a script, the work is automated"
    why: "Automation that waits for a person to start it at the right time is still a manual task; only the typing got shorter."
  - text: "No: toil means work with no value, and the drain protects customers"
    why: "Enduring value means the service is better afterwards; after the restore, it is exactly as before."
```

```quiz
question: "lee wants to know whether the drain workflow saves the team time. Which measurement answers that in the way the SRE book and Workbook ask?"
choices:
  - text: "Count the commands people typed and the ones that failed, from the command logs, before and after the workflow; and how long edge2 stayed drained"
    correct: true
    why: "Hands-on work is what a person did, read from records; the Workbook asks for objective numbers before and after, not impressions."
  - text: "Ask sam whether the workflow feels faster"
    why: "The Workbook warns that experience and intuition are not repeatable, objective or transferable."
  - text: "Time the whole drain with a stopwatch, from the ISP's email to the restore"
    why: "That is elapsed time, mostly waiting for the ISP; the SRE book counts hands-on time, not the clock."
```

## Automate it, or keep a checklist?

**The plain idea.** Not every runbook should become automation. Some tasks are done so rarely, or need so
much judgment or so many hands, that the honest answer is a good checklist and a careful person.

The SRE Workbook says to "analyze cost versus benefit" before a toil-reduction project, and that
"eliminating toil isn't always the best solution". It also warns that "You rarely want to literally
transcribe a human workflow into a machine workflow": a person following a runbook notices things a
script doesn't, and the automation has to replace that noticing with checks.

The questions this module uses to decide (our own reasoning, built on the Workbook's cost and benefit):

- **How often, and how many?** A task done every month on several devices pays back the work to automate
  it. A task done once a year may not, though forgetting the steps between runs is its own risk.
- **Are the steps the same every time?** Automation repeats one path. If each run needs a different path,
  chosen by looking, a person with a runbook does better.
- **Does it need hands or eyes?** Replacing a fan in `core1`, or checking that a cable is in the right
  port, can't be scripted. A **checklist**, a short list of things to do or confirm in order, is the right
  tool. It makes sure nothing is forgotten, and leaves the judgment to the person.
- **Has the runbook been followed and proven?** Automate a runbook whose expected outputs have matched,
  run after run. Automating a runbook nobody has tested only makes its mistakes faster.
- **What does a mistake cost, and can it be undone?** The higher the cost, the more guard rails the
  automation needs before it may run unattended.

```mermaid
flowchart TD
  Q1{"Needs hands or eyes?"} -->|yes| CL["checklist for a person"]
  Q1 -->|no| Q2{"Same steps each time?"}
  Q2 -->|no| RB["runbook with decision points"]
  Q2 -->|yes| Q3{"Often, or on many devices?"}
  Q3 -->|no| RB
  Q3 -->|yes| Q4{"Runbook proven, run after run?"}
  Q4 -->|no| FIX["follow and fix the runbook first"]
  Q4 -->|yes| AU["automate, with guard rails"]
```

<details class="deeper"><summary>Going deeper: general playbooks or step-by-step ones?</summary>

Google's SRE teams don't agree on how detailed a runbook should be, and the SRE Workbook's on-call
chapter says so openly, under "Maintaining Playbooks". Its starting point is that "details in playbooks go
out of date at the same rate as production environment changes". From there, "some SREs at Google
advocate keeping playbook entries general so they change slowly", while "other SREs advocate for
step-by-step playbooks to reduce human variability and drive down MTTR". The chapter calls it "a
contentious topic".

The same section ends with the point that ties this lesson together: if your playbooks are "a
deterministic list of commands that the on-call engineer runs every time a particular alert fires", the
chapter's advice is to automate them.

Read together, the two camps describe two kinds of task. A task that needs judgment, like the first
session with a new ISP in the card below, is better served by a general runbook that explains what to look at and leaves the
commands to the engineer. A task that is the same every time, like the drain, is better served by exact
steps, and once those steps have proven themselves, by automation. This module writes the drain runbook
step by step on purpose, because the next lab turns it into a workflow.

</details>

```show
title: "Three tasks, three answers"
text: "Draining edge2, replacing a failed fan in core1, and bringing up the first BGP session with a new ISP, decided with the questions above."
simplifies: "Three questions of five; how often a task comes back is a judgment for each team."
scene:
  type: lanes
  lanes: [{drain: "drain edge2"}, {fan: "core1 fan"}, {newisp: "new ISP session"}]
  slots: [{hands: "hands or eyes?"}, {same: "same each time?"}, {often: "often?"}, {answer: answer}]
simulate:
  - caption: "Hands or eyes? A fan is changed by a person at the rack. The drain and the new session are commands."
    pins: {now: hands}
    mark: {fan.hands: {text: "yes", tone: warn}, drain.hands: {text: "no", tone: ok}, newisp.hands: {text: "no", tone: ok}}
  - caption: "Same each time? The drain is identical every time. A first session with a new ISP is done once, with values that ISP gives."
    pins: {now: same}
    mark: {drain.same: {text: "yes", tone: ok}, newisp.same: {text: "no: once", tone: warn}}
  - caption: "Often? The drain comes back with every maintenance notice, for each edge."
    pins: {now: often}
    mark: {drain.often: {text: "yes", tone: ok}}
  - caption: "The answers: automate the drain, with guard rails. A checklist for the fan. A runbook with decision points for the new ISP, written for that change."
    pins: {now: answer}
    mark: {drain.answer: {text: automate, tone: ok}, fan.answer: {text: checklist, tone: info}, newisp.answer: {text: runbook, tone: info}}
```

```quiz
question: "A new runbook for restoring edge2 after maintenance was written yesterday and has never been followed. lee asks for it to be automated this week. What do you advise?"
choices:
  - text: "Follow it by hand first, until its expected outputs match run after run, then automate it with guard rails"
    correct: true
    why: "An untested runbook may hold a wrong step; automation would repeat that step faster, and without the person who would notice."
  - text: "Automate it at once: automation removes human error"
    why: "Automation removes typing errors, not errors in the steps; those it repeats faithfully."
  - text: "Never automate it: restoring a router needs judgment"
    why: "The restore is the same commands every time; once proven, it is a good candidate, with checks for what a person would notice."
```

## From runbook to automation, with guard rails

**The plain idea.** A proven runbook is already half a program: the SRE Workbook says such instructions
are "essentially pseudocode" to someone who writes software. What a person adds while following it, the
pause before the risky step, the glance at the output, has to be built into the automation as checks.

Gitea Actions was built to be compatible with GitHub Actions' workflow format, which is why GitHub's
documentation is quoted below for Gitea workflows (the fold below has the history).

<details class="deeper"><summary>Going deeper: where Gitea Actions came from</summary>

Gitea's blog previewed Gitea Actions on December 19, 2022, as an answer to "one of the most
requested features", a built-in system for continuous integration and delivery (CI/CD), compatible with
GitHub Actions' workflow format and with a runner "based on nektos/act" ([Gitea blog, Feature Preview:
Gitea Actions](https://blog.gitea.com/feature-preview-gitea-actions/)). The release notes of version
1.23, which added workflows started by hand, are dated December 24, 2024 ([Gitea 1.23.0 release
notes](https://blog.gitea.com/release-of-1.23.0)).

</details>

In `rb-run-automate` the drain runbook becomes a manual workflow in Gitea Actions: one that runs only
when someone starts it. Gitea has this since version 1.23, as the `workflow_dispatch` event, so that
workflows can be triggered "manually" and given inputs entered in the web page. The release notes'
example has inputs of several kinds, among them a choice from a list and a true-or-false box. The labs
use both ([Gitea 1.23.0 release notes](https://blog.gitea.com/release-of-1.23.0)).

Each part of the runbook becomes a guard rail:

| In the runbook | In the workflow | What it stops |
|---|---|---|
| When to use, Preconditions | **inputs checked first**: which edge is a choice of `edge1` or `edge2`, drain or restore is a choice, a ticket number is required | a typo reaching a router; a run nobody can trace to a ticket |
| reading each command before typing it | a **dry run first**: the workflow prints the commands it would run, and stops | a surprise; the reviewer sees the plan before anything changes |
| the pause before the risky step | a **human approval**: the real run waits for someone other than the person who started it | one person's mistake going straight to the network |
| the steps | the same commands, run by the workflow, each checked against its expected output | a step that fails silently, and the next one running anyway |
| Verify | **verify as the last step**: the run is marked failed unless the check from the user's side passes | "success" on a run that left the shop drained |
| Escalation | a failed run stops and says which step failed | automation guessing its way on |

Gitea Actions has no built-in approval for a job: `cicd-primer` showed that it ignores the `environment:`
key GitHub uses for one. `rb-run-automate` builds the approval from what Gitea has, a label on the change
ticket, and you'll see how there.

The Workbook adds two more rules that shape these guard rails. Automation "should default to human
operators if it runs into an unsafe condition". And it "shouldn't eliminate human understanding" of what
is going wrong, which is why the dry run prints readable commands and the failed run names its step.
PagerDuty's guide makes the same point about trust: let automation run on its own only "to the extent that
your team will trust" it.

<details class="deeper"><summary>Going deeper: an input is text from a stranger</summary>

A person reading a runbook types a router's name. A workflow receives it, as text, from a web form or
an API call, and the workflow can't see who typed it or what else they typed. Two habits follow.

**Check against an allow-list, not a deny-list.** The drain workflow's first job accepts the edge only if
it is exactly `edge1` or `edge2`, and the ticket only if it is a whole number. Everything else is refused
with a reason. A list of what is wrong is never finished; a list of what is right is two names long.
The web form already offers only those two names, but in `rb-run-automate` you'll see that Gitea's API
passes inputs through as given, so the form isn't a check.

**Never paste an input into a script.** In Gitea Actions, as in GitHub Actions, `${{ inputs.edge }}` inside
a `run:` block is replaced by its value before bash reads the script, so a value with a `;` in it would
become a second command. GitHub's security guide advises to "set the value of the expression to an
intermediate environment variable"; the value is then "stored in memory and used as a variable, and
doesn't interact with the script generation process". The drain workflow does exactly that: it sets
`EDGE`, `ACTION`, `DRY_RUN` and `TICKET` once under `env:`, and its scripts only ever read `"$EDGE"`.

The same guide asks for the workflow's token to have "the minimum required permissions", which is why
the drain workflow says `permissions: contents: read`. What else a runner's credentials can reach is
one of the topics of `rb-reading-safety`.

</details>

```show
title: "One workflow, two runs"
text: "The drain workflow from rb-run-automate, started twice: once with good inputs, once with a typo in the edge's name."
simplifies: "The workflow's five stages; the commands and the measured results are in the lab."
scene:
  type: lanes
  lanes: [{good: "edge2, drain"}, {typo: "edge3, drain"}]
  slots: [inputs, {plan: dry run}, approval, run, verify]
simulate:
  - caption: "The inputs are checked before anything else. edge2 is on the list. edge3 isn't: that run fails here, and no router is touched."
    pins: {now: inputs}
    mark: {good.inputs: {text: accepted, tone: ok}, typo.inputs: {text: refused, tone: bad}, typo.plan: {text: not run, tone: muted}, typo.approval: {text: not run, tone: muted}, typo.run: {text: not run, tone: muted}, typo.verify: {text: not run, tone: muted}}
  - caption: "The first good run is a dry run: it prints the commands it would send to edge2, posts the plan on the ticket, and stops."
    pins: {now: plan}
    mark: {good.plan: {text: plan printed, tone: info}}
  - caption: "A real run waits for an approval from someone other than the person who started it, who has read the plan."
    pins: {now: approval}
    mark: {good.approval: {text: "approved by sam", tone: info}}
  - caption: "The workflow runs the runbook's steps on edge2. Each step's output is checked; a mismatch stops the run."
    pins: {now: run}
    mark: {good.run: {text: steps checked, tone: ok}}
  - caption: "The last step is Verify, seen from the customers' side. Only when it passes is the run marked a success."
    pins: {now: verify}
    mark: {good.verify: {text: "passed: success", tone: ok}}
```

```quiz
question: "The drain workflow's last job prints 'drain complete' and exits 0. It doesn't check anything. Why does that matter?"
choices:
  - text: "The run is marked a success whether or not traffic actually left edge2; verify has to check the result from the user's side"
    correct: true
    why: "A success that checks nothing is a claim, not a result; the runbook's Verify becomes the job's last, real check."
  - text: "It doesn't: if the earlier steps passed, the drain worked"
    why: "Each command can succeed while the network does something else; only an end-to-end check shows the outcome."
  - text: "Exit 0 is wrong: a drain should exit 1 so someone looks at it"
    why: "The exit code should report the truth; the fix is a real check, not a different fixed number."
```

## What automation breaks faster

**The plain idea.** A person who makes a mistake makes it on one router, at typing speed, and often
notices. Automation makes the same mistake on every device it touches, at machine speed, and notices only
what it was told to check.

The SRE book tells a real case in its chapter on automation at Google, under the heading "Enabling
Failure at Scale" ([SRE book, ch. 7](https://sre.google/sre-book/automation-at-google/)).

A team was decommissioning one rack of machines with an automated process. It failed after its
disk-wiping step, Diskerase, had already finished, so it was restarted from the beginning to debug the
failure. On the second run the list of machines still to wipe was, correctly, empty. But the software
treated an empty set as a special value meaning "everything", and sent almost every machine of the
company's content delivery network (CDN) to Diskerase.

"Within minutes" their disks were wiped. Users were still served from Google's own datacenters, so
outside the company little more than higher latency was seen; reinstalling took the better part of two
days. Afterwards the team added "more sanity checks", including rate limiting, and made the workflow
idempotent, so that running it again does no new harm.

Each fix is a guard rail you'll build in `rb-run-automate`:

| What went wrong | The guard rail | In the drain workflow |
|---|---|---|
| an empty input read as "all" | check inputs; refuse anything not on the list | one edge from a fixed choice, never a blank or a pattern |
| every machine at once | a limit on how much one run may touch | one edge per run |
| nobody saw the plan | a dry run first, and a person's approval | the plan on the ticket, approved by someone else |
| a second run did more damage | make it safe to repeat | draining an edge that is already drained changes nothing |

The SRE Workbook's toil chapter warns the same way: automation "can also trigger outages", even read
operations can overload devices if written naively, and safeguards can be "as simple as command
timeouts".

The SRE book's automation chapter names consistency as automation's main value: "very few of us will ever
be as consistent as a machine". Its reason: an action a person does hundreds of times "won't be performed
the same way each time" ([SRE book, ch. 7](https://sre.google/sre-book/automation-at-google/)).
Consistency is good when the steps are right and a disaster when they are wrong, which is why the runbook
is proven first and the guard rails come with it.

<details class="deeper"><summary>Going deeper: idempotent, and what a dry run doesn't promise</summary>

**Idempotent** is the word for the property the decommission team added afterwards. Ansible's glossary
defines it: "An operation is idempotent if the result of performing it once is exactly the same as the
result of performing it repeatedly without any intervening actions." A drain written as "set graceful
shutdown on, set max-metric on" is idempotent: running it on an edge that is already drained sets two
things that are already set. A step written as "add 100 to the metric" is not: every rerun adds another
100. When a run fails halfway, idempotent steps are what let you simply run it again.

The word is older than computers. The American mathematician Benjamin Peirce introduced it in 1870, for
algebra, in his *Linear Associative Algebra*, for a law where some power of x equals x
([Stanford Encyclopedia of Philosophy, Benjamin Peirce](https://plato.stanford.edu/Entries/peirce-benjamin/)). Networking uses it for the same
reason this lesson does. The specification of the Hypertext Transfer Protocol (HTTP) calls a method idempotent when several identical requests
have the same intended effect as one, and gives the reason that matters: such a request "can be repeated
automatically if a communication failure occurs" before the client reads the answer
([RFC 9110 §9.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.2)). A drain that loses its SSH
session halfway is in the same position as that client.

A **dry run** has limits worth knowing too. Ansible calls its dry run check mode, and its glossary says
check mode "does not make any changes on the remote systems, but only outputs the changes that might
occur if the command ran without this flag". The same entry adds that it does not account for
unexpected command failures or for one change causing others. A dry run shows the plan, not the
outcome. That is why the drain workflow still checks each step and ends with verify, even after a person
has read and approved the plan.

</details>

```show
title: "Failure at scale, and the guard rail for each step"
text: "The decommission incident from the SRE book's chapter on automation, step by step, next to the check that would have stopped each step."
simplifies: "The book's account in four steps; its timeline and the recovery are left out."
scene:
  type: lanes
  lanes: [{what: what happened}, {rail: the guard rail}]
  slots: [{rerun: run again}, {empty: "empty list"}, {all: "read as everything"}, {wipe: "wiped within minutes"}]
  from: "The SRE book, ch. 7 \"The Evolution of Automation at Google\", Automation: Enabling Failure at Scale"
simulate:
  - caption: "Decommissioning one rack fails after the disks were wiped, so the process is restarted from the beginning. A workflow that is safe to repeat would do nothing new."
    pins: {now: rerun}
    mark: {what.rerun: {text: restarted, tone: warn}, rail.rerun: {text: safe to repeat, tone: ok}}
  - caption: "The list of machines still to wipe is, correctly, empty. A check on the inputs would refuse an empty list and stop."
    pins: {now: empty}
    mark: {what.empty: {text: "empty set", tone: warn}, rail.empty: {text: "refuse empty input", tone: ok}}
  - caption: "The software reads the empty set as a special value meaning everything, so almost every machine is selected."
    pins: {now: all}
    mark: {what.all: {text: "almost all machines", tone: bad}, rail.all: {text: "a limit per run", tone: ok}}
  - caption: "Diskerase wipes them within minutes. The team adds more sanity checks, rate limiting among them, so one run can't touch everything at once."
    pins: {now: wipe}
    mark: {what.wipe: {text: disks wiped, tone: bad}, rail.wipe: {text: rate limiting, tone: ok}}
```

```quiz
question: "The drain workflow's edge input is free text, and someone runs it with the field left blank. The script treats a blank as 'all edges'. What guard rail is missing?"
choices:
  - text: "Checking the inputs first: the edge must be one of a fixed list, and a blank is refused before any router is touched"
    correct: true
    why: "It is the SRE book's empty-set failure in small; a choice input and a check refuse it at the start."
  - text: "A faster rollback, so the mistake is undone sooner"
    why: "Rollback helps after the damage; the input check prevents it."
  - text: "None: a blank meaning 'all' is a convenient default"
    why: "A default that widens the blast radius is exactly what turned an empty list into every machine."
```

## What goes wrong and how you'd see it

Runbooks rarely fail loudly. Most of the ways they go wrong leave a run that looks fine until someone
compares what they saw with what the runbook expected. These are the ones this module's labs meet, each
with the sign that gives it away.

- **A stale step.** The network changed after the runbook was last tested, so one step's expected output
  describes a router that no longer exists. *How you'd see it:* an output the runbook has no case for.
  The sign before you even start is a `Last tested:` date older than the latest change in the device's
  history. In `rb-run-follow`, priya's runbook says `Last tested: 2026-10-14`, and the published
  documentation records a rename of the prefix lists on 2026-11-18.
- **A step that expects nothing.** A configuration step whose expected output is empty can't tell a
  change that landed from one that missed. *How you'd see it:* you can't, from that step. You see it one
  step later, if the next step looks, or at Verify, if nothing does.
- **An exit code trusted over the output.** FRR's `show ip prefix-list` with a name that doesn't exist
  prints an error line once per daemon and exits with 0. *How you'd see it:* only by reading the output;
  a script that checks `$?` goes on.
- **A runbook that works only for its author.** A step leans on something only the author's shell has: a
  variable set an hour ago, or a folder they had `cd`'d into. *How you'd see
  it:* it works every time for the author and gets stuck for anyone else. `rb-run-write` catches this by
  having sam's bot follow the runbook literally, in a fresh login shell.
- **A run that stops halfway.** A drain has two halves, BGP first and Open Shortest Path First (OSPF)
  second. A run that stops between them leaves `edge2` half drained. *How you'd see it:* the running
  configuration has `bgp graceful-shutdown` and no `max-metric`. `rb-run-write` warns that a follow which
  gets stuck in the middle of the drain leaves `edge2` like that, and asks you to follow your own
  Rollback before changing anything else.

```show
title: "Five ways a runbook goes wrong, and the sign of each"
text: "Each failure this module's labs meet, next to what you would actually see."
simplifies: "One sign per failure; the labs show each in full. The dates and outputs are the rb-run labs' own."
scene:
  type: lanes
  lanes: [{stale: stale step}, {empty: expects nothing}, {rc: "trusts exit code"}, {author: "author's shell"}, {half: stops halfway}]
  slots: [{what: what happened}, {sign: how you'd see it}]
  from: "rb-run-follow and rb-run-write, the module's trial runs (FRR 10.4.1) and netops/docs devices.md"
simulate:
  - caption: "A stale step: priya tested her runbook on 2026-10-14; the prefix lists were renamed on 2026-11-18. Step 3's output has no case in the runbook."
    mark: {stale.what: {text: "network moved on", tone: warn}, stale.sign: {text: "output with no case", tone: bad}}
  - caption: "A configuration step that expects nothing prints nothing whether it worked or missed. Only a later look shows it."
    mark: {empty.what: {text: "expected: nothing", tone: warn}, empty.sign: {text: "a later step, or Verify", tone: info}}
  - caption: "show ip prefix-list for a missing list prints an error per daemon and exits with 0. A script reading $? goes on."
    mark: {rc.what: {text: "error text, rc 0", tone: warn}, rc.sign: {text: "read the output", tone: info}}
  - caption: "A step that leans on the author's shell works for the author only. A literal follow in a fresh shell gets stuck there."
    mark: {author.what: {text: "works for one person", tone: warn}, author.sign: {text: "stuck for anyone else", tone: bad}}
  - caption: "A run that stops between the BGP and OSPF halves leaves edge2 half drained: graceful shutdown on, max-metric off."
    mark: {half.what: {text: "BGP done, OSPF not", tone: warn}, half.sign: {text: "half the drain in config", tone: bad}}
```

```quiz
question: "Before following a runbook at night, jo sees 'Last tested: 2026-10-14' and, in the device's change history, a change to the same prefix lists on 2026-11-18. What should jo take from that?"
choices:
  - text: "The runbook may describe the router as it was before the change: follow it, but expect a mismatch near the changed part and be ready to stop"
    correct: true
    why: "A test date older than a relevant change is the warning sign of a stale step; it doesn't prove one, but it tells jo where to look hardest."
  - text: "Nothing: a runbook that passed its test once stays correct"
    why: "A test proves the steps against the network of that day; the change history says the network moved since."
  - text: "Don't use the runbook at all and improvise from memory"
    why: "Most of the runbook is likely still right, and its expected outputs are what will show the stale step; improvising throws that away."
```

## Seen in a running lab

In `rb-run-follow`, priya's ticket says that `isp2` receives the shop's `198.51.100.0/24` only through
`isp1`. Her runbook `runbooks/isp-prefix-missing.md` has five steps. Steps 1 and 2 print outputs that
differ from the "all is well" ones, but the runbook names both: step 1 says `PfxSnt`, the number of prefixes sent, is 1 *when all is
well*, and step 2 says that when the prefix is missing, step 3 shows why. So far, the runbook is doing
its job: those are branches, not mismatches.

Step 3 asks whether the outbound prefix list permits the shop's prefix. Its expected output is the list
`TO-ISP2`, once per FRR daemon, with one rule. Here is what the module's trial run printed, next to it:

```show
title: "Step 3 of priya's runbook, run against today's edge2"
text: "Left, the runbook's expected output; right, what edge2 really printed in the trial, then what it really uses."
simplifies: "The curl command is shortened (its token header and URL); its output is wrapped. All the commands exited with 0."
scene:
  - type: terminal
    id: book
    host: "runbooks/isp-prefix-missing.md"
    prompt: "expected:"
    from: "netops/network, runbooks/isp-prefix-missing.md (priya, 2026-10-14)"
  - type: terminal
    id: ctl
    host: "root@ctl"
    prompt: "#"
    from: "rb-run-follow at start (the fault in place), Yoga VM trial, FRR 10.4.1"
simulate:
  - caption: "The runbook expects the list TO-ISP2 with one rule permitting the shop's /24, once per daemon."
    run:
      book:
        cmd: "ssh edge2 'show ip prefix-list TO-ISP2'"
        out: |
          ZEBRA: ip prefix-list TO-ISP2: 1 entries
             seq 10 permit 198.51.100.0/24
          OSPF: ip prefix-list TO-ISP2: 1 entries
             seq 10 permit 198.51.100.0/24
          BGP: ip prefix-list TO-ISP2: 1 entries
             seq 10 permit 198.51.100.0/24
        hl: {"BGP: ip prefix-list TO-ISP2: 1 entries": ok}
  - caption: "edge2 has no list by that name. Each daemon says so, and the command still exits with 0. Neither the expected output nor a branch: stop."
    run:
      ctl:
        cmd: "ssh edge2 'show ip prefix-list TO-ISP2'"
        out: |
          % Can't find specified prefix-list
          % Can't find specified prefix-list
          % Can't find specified prefix-list
        hl: {"% Can't find specified prefix-list": bad}
  - caption: "Stopping means not running step 4, not giving up. The running configuration shows the list the session really uses: ISP-OUT."
    run:
      ctl:
        cmd: "ssh edge2 'show running-config' | grep prefix-list"
        out: |
          ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/25
          ip prefix-list ISP-IN seq 10 deny 198.51.100.0/24 le 32
          ip prefix-list ISP-IN seq 20 permit 0.0.0.0/0 le 24
            neighbor 100.64.2.0 prefix-list ISP-IN in
            neighbor 100.64.2.0 prefix-list ISP-OUT out
        hl: {"neighbor 100.64.2.0 prefix-list ISP-OUT out": info}
  - caption: "Why the runbook went stale: the change history in netops/docs records the rename, a month after priya's last test."
    run:
      ctl:
        cmd: "curl ... /repos/netops/docs/raw/devices.md | tail -n 3"
        out: |
          Change history:
          - 2026-11-18 (CHG-0412, jo): edges' outbound prefix lists renamed to one name on both, ISP-OUT
            (were TO-ISP1 on edge1, TO-ISP2 on edge2).
        hl: {"2026-11-18 (CHG-0412, jo)": warn}
```

Read it with this lesson's loop. The output is neither the expected output nor anything the runbook
names, so the reader stops before step 4, which would change the router. It is worth being precise about
why the output is dangerous: it is an error message with a success exit code. A script that trusted `$?`
would have gone on to step 4, and step 4, as the "Going deeper" fold on empty expected outputs showed,
would have printed nothing and changed nothing that matters.

Stopping isn't giving up. The person following the runbook now has news for its owner: which step went
stale, what it printed, and what the router really has. The trial's note in `~/runbook-run.md` says it
in three lines: steps 1 and 2 showed the expected symptoms, step 3 didn't match, and the list was renamed
`ISP-OUT` by CHG-0412 on 2026-11-18.

The cause turned out to be a good change. One name on both edges is
tidier than two. It broke a document nobody thought to update. That is the usual way runbooks rot:
right when written, wrong after the network moved on. `rb-run-fix` repairs exactly that step, makes it
look after it changes, and adds the decision point and escalation line the runbook lacked.

```quiz
question: "In the trial, show ip prefix-list TO-ISP2 printed '% Can't find specified prefix-list' three times and exited with 0. Why do three lines appear, and what does the exit code teach?"
choices:
  - text: "vtysh asks each FRR daemon (zebra, OSPF, BGP) and each answers; the 0 shows that only comparing output with the expected output catches this"
    correct: true
    why: "The expected output also lists the three daemons' copies; the exit code says the command ran, not that the list exists."
  - text: "The command was retried three times because it failed; the 0 means the last retry worked"
    why: "Nothing retries: one command, one answer per daemon, and edge2 has no list by that name since the rename."
  - text: "Three lines mean three lists are missing; the exit code is wrong and should be reported as an FRR bug"
    why: "It is one list, asked of three daemons; what to rely on is the output, whatever the exit code."
```

## Summary

- A runbook is a how-to guide for one operations task, written so that a colleague who knows the network but not the task can do it the same way.
- Each part answers a question the reader would otherwise guess at; the expected output makes a step checkable, and the last-tested date says how far to trust it.
- At every step you match, branch or stop: output that is neither expected nor named by a decision point means the runbook describes another network, so you escalate before changing anything.
- A step that expects no output can't show failure, and an exit code of 0 can hide an error message, so follow each change with a look and compare the output.
- Toil is manual, repetitive, automatable, tactical work with no lasting value that grows with the service; measure it in hands-on time before and after you reduce it.
- Automate a task that is frequent, the same every time and already proven by hand; keep a runbook where judgment is needed and a checklist where hands or eyes are.
- A runbook's parts become guard rails in a workflow: checked inputs, a dry run, another person's approval, and verify as the last step.
- Automation repeats a mistake on every device at machine speed, so limit what one run may touch and make its steps safe to repeat.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Runbook | the steps for one operations task, written so that someone other than the author can do it the same way | What a runbook is, and what it isn't |
| Expected output | what a step's command prints when things are as the runbook assumes | The parts of a runbook |
| Decision point | a place where the next action depends on what you saw | The parts of a runbook |
| Escalation point | the line that says when to stop and whom to call | The parts of a runbook |
| Last-tested date | the date of the last run in which every expected output matched | The parts of a runbook |
| Lint | a program that checks a runbook's structure, not whether its commands are right | The parts of a runbook |
| Stale step | a step whose expected output describes the network as it used to be | What goes wrong and how you'd see it |
| Toil | manual, repetitive operations work that a machine could do and that leaves nothing better behind | Toil: the work runbooks are often for |
| Checklist | a short list of things to do or confirm in order, with the judgment left to the person | Automate it, or keep a checklist? |
| Guard rail | a check built into automation that stops it before it does something unsafe | From runbook to automation, with guard rails |
| Dry run | a run that shows what would be done, without doing it | From runbook to automation, with guard rails |
| Idempotent | giving the same result whether it is done once or many times | What automation breaks faster |

## Check your understanding

1. What makes a runbook step checkable by someone who has never done the task?

   <details class="deeper"><summary>Answer</summary>

   Its expected output. The reader compares what they see with it, and either goes on, takes a branch the
   runbook names, or stops and escalates.

   </details>

2. A step's output matches neither the expected output nor any decision point. Why stop rather than try
   the next step?

   <details class="deeper"><summary>Answer</summary>

   The runbook's picture of the network is wrong from that point on, and later steps were written for a
   state you don't have. Stopping costs a call; going on can cause the outage. The mismatch also tells
   the owner the runbook is stale.

   </details>

3. Which traits make draining `edge2` for every ISP maintenance toil, and why is writing its runbook not?

   <details class="deeper"><summary>Answer</summary>

   The drain is manual, repetitive, automatable, tactical (the ISP's notice sets the date), leaves the
   network as it was, and grows with each edge or circuit. The runbook is written once, takes judgment,
   and leaves something that lasts.

   </details>

4. Why measure toil in hands-on minutes before automating, and keep measuring after?

   <details class="deeper"><summary>Answer</summary>

   Minutes are objective and comparable, unlike a feeling that a task "takes forever". Measuring before,
   during and after shows whether the automation saved what it was meant to.

   </details>

5. Name four guard rails a drain workflow needs, and what each one stops.

   <details class="deeper"><summary>Answer</summary>

   Checked inputs (a typo or a blank reaching a router), a dry run (changes nobody has seen), a human
   approval from someone else (one person's mistake going straight out), and verify as the last step (a
   "success" that left the network drained).

   </details>

## Where you'll see this

- `rb-run-follow`: follow a runbook by hand for a ticket about `isp2`, and find the step whose expected
  output no longer matches.
- `rb-run-fix`: fix that step, add a decision point and an escalation line, and get sam's review.
- `rb-run-write`: write the drain-and-restore runbook for `edge2`; a bot playing sam follows it literally.
- `rb-run-automate`: the same runbook as a manual Gitea Actions workflow with inputs, a dry run, an
  approval and verify.
- `rb-run-compare`: the drain by hand and by the workflow, measured by the lab: steps typed, commands that
  failed, probe loss and time drained.
- [When automation stops halfway](lab:rb-abort): a drain that fails between its halves, the rollback step, a
  safe rerun, and a check that never drains the last edge.
- `rb-reading-safety`: keeping runbooks true and automation safe: testing runbooks, linking alerts to
  them, do-nothing scripts, checklists, the runner's credentials, partial failure, locks and runbook
  engines.
- `rb-troubleshooting`: three tickets in the runbooks and the workflows.
- `cicd-primer`: the pipelines and Gitea Actions this module's workflow builds on.

## Reference

- [Google SRE book, Introduction](https://sre.google/sre-book/introduction/): MTTR as the measure of
  emergency response; a "playbook" written ahead of time gives "roughly a 3x improvement in MTTR" over
  "winging it"; the hero against the engineer "armed with a playbook"; no playbook replaces engineers
  "able to think on the fly"; written by Benjamin Treynor Sloss, "founder of Google SRE" (footnote 6),
  who joined Google in 2003 to run a "Production Team" of seven engineers (Introduction; what a runbook is).
- [Google SRE books](https://sre.google/books/): the editors of *Site Reliability Engineering*, Betsy
  Beyer, Chris Jones, Jennifer Petoff and Niall Richard Murphy (Introduction).
- [Google Research, Site Reliability Engineering](https://research.google/pubs/site-reliability-engineering-how-google-runs-production-systems/):
  the book's publisher, O'Reilly, and year, 2016; the online edition's copyright page reads 2017 (Introduction).
- [Google SRE book, ch. 5, Eliminating Toil](https://sre.google/sre-book/eliminating-toil/): written by
  Vivek Rau; "a specific word: toil", because "operational work" may be misinterpreted; the 50% goal
  because toil "tends to expand if left unchecked"; the definition of toil and its six traits; hands-on time, not elapsed time; overhead and work with
  long-term value are not toil; the goal of under 50% toil per engineer; burnout and stalled careers
  (Introduction; toil).
- [Google SRE Workbook, ch. 6, Eliminating Toil](https://sre.google/workbook/eliminating-toil/): measure
  toil objectively, in minutes and hours, before, during and after; cost against benefit; eliminating
  toil "isn't always the best solution"; runbook instructions as "pseudocode"; don't transcribe a human
  workflow literally; assess risk within automation, safeguards, default to human operators, keep human
  understanding (toil; automate or not; guard rails; what automation breaks).
- [Google SRE book, ch. 7, The Evolution of Automation at Google](https://sre.google/sre-book/automation-at-google/):
  written by Niall Murphy with John Looney and Michael Kacirek; consistency as automation's main value,
  since an action done hundreds of times by people "won't be performed the same way each time"; the
  decommission incident under "Automation: Enabling Failure
  at Scale", the empty set read as everything, the disks wiped within minutes, sanity checks, rate
  limiting and an idempotent workflow afterwards (Introduction; what automation breaks faster).
- [Diátaxis, How-to guides](https://diataxis.fr/how-to-guides/): directions "towards a result" for "the
  already-competent user"; no digression or teaching; a sequence that may "fork and overlap", written as
  "If you want x, do y" (what a runbook is; decision points).
- [PagerDuty Ops Guides, Automating the Response Process](https://docs.pagerduty.com/ops-guides/auto-remediation/automating-response):
  runbooks as documentation "dedicated to listing the steps" for a task, preserving knowledge "in a
  sharable format"; automation trusted to run only as far as the team trusts it (what a runbook is;
  guard rails).
- [Gitea blog, Feature Preview: Gitea Actions (xinyu, December 19, 2022)](https://blog.gitea.com/feature-preview-gitea-actions/):
  CI/CD as "one of the most requested features", compatible with GitHub Actions' workflow format, a
  runner "based on nektos/act" (from runbook to automation and its fold).
- [Gitea 1.23.0 release notes](https://blog.gitea.com/release-of-1.23.0), dated December 24, 2024: Gitea Actions supports the
  `workflow_dispatch` event to trigger workflows manually, with inputs entered in the web page,
  including choice and boolean inputs (from runbook to automation and its fold).
- [PagerDuty, What is a runbook?](https://www.pagerduty.com/resources/automation/learn/what-is-a-runbook/):
  manual, semi-automated and fully automated runbooks, by "how much operator involvement they require";
  "a runbook isn't something you set and forget"; "test and update it regularly" (what a runbook is).
- [Google SRE Workbook, ch. 8, On-Call](https://sre.google/workbook/on-call/), Maintaining Playbooks:
  "details in playbooks go out of date at the same rate as production environment changes"; general
  against step-by-step playbook entries, "a contentious topic"; a "deterministic list of commands" is a
  candidate for automation; "Each alert should have a corresponding playbook entry" (Introduction; automate or not).
- [Prometheus, Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/):
  annotations for longer information "such as alert descriptions or runbook links" (Introduction).
- [Rundeck README](https://github.com/rundeck/rundeck): "Rundeck by PagerDuty is an open source runbook
  automation service" (Introduction).
- [GitHub Docs, Secure use reference](https://docs.github.com/en/actions/reference/security/secure-use):
  "set the value of the expression to an intermediate environment variable"; the token's "minimum
  required permissions" (from runbook to automation).
- [Ansible glossary](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html):
  idempotency; check mode "does not make any changes on the remote systems", and doesn't account for
  unexpected failures or cascading changes (what automation breaks faster).
- [Stanford Encyclopedia of Philosophy, Benjamin Peirce](https://plato.stanford.edu/Entries/peirce-benjamin/):
  in his 1870 *Linear Associative Algebra* Peirce named "idempotent" the law where some power of x equals x
  (what automation breaks faster).
- [RFC 9110 §9.2.2, Idempotent Methods (Fielding, Nottingham, Reschke, June 2022)](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.2):
  the definition, and the request that "can be repeated automatically if a communication failure
  occurs" (what automation breaks faster).
- `rb-run-follow`, `rb-run-write` and `rb-run-compare`: the trial outputs of step 3 and step 4, the change
  history in `netops/docs`, the command logs (`ops/lib.sh`) and `tools/rb-lint.py` in `netops/network`
  (the folds, what goes wrong, seen in a running lab).
- `cicd-primer`: Gitea Actions ignores `jobs.<job_id>.environment`, so an approval has to be built from
  other parts of Gitea (from runbook to automation).

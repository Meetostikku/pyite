# Keeping runbooks true, and automation safe

## Introduction

**Where the module stands.** `rb-primer` told the module's story: what a runbook is, where its ideas
come from (Google's Site Reliability Engineering (SRE) book), and how a proven runbook becomes a
workflow with guard rails. This second reading is about what happens after that.

**The problem it solves.** A runbook is right on the day it is tested. After that the network changes and the runbook doesn't,
until someone follows it at night and a step doesn't match. A workflow has other weaknesses: it runs
with keys to every router, it can stop halfway, and two people can start it at the same moment.

**Where the ideas came from.** Most of the answers in this lesson are older than runbooks and were
borrowed from elsewhere. The SRE book describes practicing an incident out loud in its chapter on
training engineers for on-call, written by Andrew Widdowson ([SRE book, ch.
28](https://sre.google/sre-book/accelerating-sre-on-call/)). The checklist became a rule in aviation after a
crash in 1935, and mutual exclusion, the idea behind a lock, comes from computer science. Each of those stories,
and the histories of the runbook engines, is told in a fold of the section that uses it.

**Where it's used today.** Runbook engines also sit under commercial products: AWX, one of the engines this
lesson compares, is "one of the upstream projects for Red Hat Ansible Automation Platform" ([AWX
README](https://github.com/ansible/awx)).

**Where this lesson fits.** This is the second reading of the runbooks module, after `rb-primer`. The
`rb-run` series that follows (`rb-run-follow` to `rb-run-compare`) and `rb-abort` show in a running lab
what this lesson describes.

## Before you start

- `rb-primer`: what a runbook is, its parts, following one (match, branch or stop), toil, and how a
  proven runbook becomes a workflow with guard rails. This lesson starts where that one ends and doesn't
  teach those again.
- `oncall-primer` (optional): the rotation, pages and escalation. One section here links a page to its
  runbook; the on-call module goes deeper into paging.
- `cicd-primer` and `cicd-reading-workflows`: Gitea Actions workflows, jobs, `needs:`, runners and secrets.
  Several sections here read the drain workflow from `rb-run-automate` for what can still go wrong.

## The big picture

The primer ended with a runbook that works and a workflow that runs it with guard rails. That is a good
day. This lesson is about the days after it.

This lesson has two halves. The first keeps runbooks **true**: testing and practicing them, linking
each alert to its runbook, and two halfway houses between a page of steps and automation, the
do-nothing script and the checklist. The second keeps automation **safe**: the runner's credentials, a
run that stops halfway, two runs that overlap, and the open-source runbook engines.

Every example comes from the `rb-run` labs' own configuration and recorded runs: Copperleaf's two edges,
priya's runbook for an ISP that doesn't see the shop's prefix, and sam's drain workflow.

```show
title: "Two kinds of risk after a runbook works"
text: "What threatens a runbook kept as a document, and what threatens it once it runs as a workflow."
simplifies: "Four threats each, one per column; each is a section of this lesson."
scene:
  type: lanes
  lanes: [{doc: runbook}, {auto: workflow}]
  slots: [{a: "threat 1"}, {b: "threat 2"}, {c: "threat 3"}, {d: "threat 4"}]
  from: "rb-run series: runbooks/isp-prefix-missing.md, ops/edge-drain.sh, .gitea/workflows/edge-drain.yaml"
simulate:
  - caption: "A runbook kept as a document drifts: the network changes and the runbook doesn't. Its readers may also never have practiced it."
    mark: {doc.a: {text: "drifts from network", tone: warn}, doc.b: {text: "never practiced", tone: warn}}
  - caption: "It may be missing at the moment it is needed (no link from the page), and its steps may be followed from memory instead of read."
    mark: {doc.c: {text: "not linked to alert", tone: warn}, doc.d: {text: "skipped steps", tone: warn}}
  - caption: "A workflow doesn't drift by reading, but its runner holds keys to every router, and every workflow on it can use them."
    mark: {auto.a: {text: "broad credentials", tone: bad}}
  - caption: "It can stop between two halves of a change, and two runs can overlap. Who picks up the pieces, and with what?"
    mark: {auto.b: {text: "stops halfway", tone: bad}, auto.c: {text: "two runs at once", tone: bad}, auto.d: {text: "tool choice", tone: info}}
```

## Concepts for this lesson

- **Drain.** Moving the shop's traffic off an edge before work on its circuit, in two halves: Border Gateway
  Protocol (BGP) graceful shutdown, which makes the neighbors prefer other paths, then Open Shortest Path
  First (OSPF) max-metric, which does the same inside the shop's network. To restore is to undo both.
- **Stale runbook.** A runbook whose steps were right when tested and no longer match the network.
- **Literal follower.** A person or program that runs a runbook's steps exactly as written, in a clean
  shell, and compares each output with the expected output.
- **Wheel of Misfortune.** The SRE book's name for disaster role playing: a past or made-up outage played
  out by the team, one person describing the system's behavior and others responding.
- **Runbook link.** An annotation on an alert rule that holds the address of the runbook for that alert,
  so the page carries it.
- **Do-nothing script.** A script that prints a runbook's steps one at a time and waits for the person
  to do each one, so that steps can later be automated one by one.
- **Read-do and do-confirm.** Two kinds of checklist: read each item and then do it, or do the work from
  memory and then stop to confirm each item was done.
- **Least privilege.** Giving each person or program only the access its work needs.
- **Partial failure.** A run that stops after some of its changes and before others.
- **Idempotent.** A step that gives the same result whether it runs once or many times.
- **Concurrency group.** A name that runs share so that only one of them runs at a time: a **lock**.
- **Runbook engine.** A server that stores automated runbooks as jobs, runs them on many machines, and
  controls who may run which.

## Runbooks go stale: test them before they are needed

**The plain idea.** Nobody edits a runbook to make it wrong. It goes wrong because the network around it
changes. The only way to find out is to run its steps, and the best time to do that is before an
incident, not during one.

The SRE Workbook's on-call chapter says it plainly: "details in playbooks go out of date at the same rate
as production environment changes". PagerDuty's page on runbooks says "a runbook isn't something you set
and forget", and asks teams to "test and update it regularly so it keeps working as your systems and
applications change".

`rb-run-follow` shows how quietly it happens. priya tested her runbook for an ISP that doesn't see the
shop's prefix and wrote `Last tested: 2026-10-14` at the bottom. A month later jo renamed the edges'
outbound prefix lists to one name, `ISP-OUT`, under change CHG-0412, and recorded it in the published
documentation. It was a good change, it went through review, and nobody thought of priya's runbook. Step
3 still asked for `TO-ISP2`. Nobody noticed until a ticket came in and someone followed the runbook.

There are three ways to find a stale step earlier, from cheapest to most thorough:

| Test | What it catches | What it costs |
|---|---|---|
| **Read the dates.** Compare a runbook's `Last tested:` with the change history of the devices it touches | a runbook older than a change to the same device | minutes; it says where to look, not what is wrong |
| **A literal follow.** Run the steps exactly as written, in a fresh shell, and compare each output | stale steps, steps that only work in the author's shell | one run; changing steps change the network, so do it in a change window or a lab |
| **A scheduled follow of the read-only steps.** Run the steps that only look (`show` commands) on a timer, and open a ticket when one doesn't match | drift soon after the change that caused it | a workflow to write and keep; it can't safely run the steps that change things |

The second is what sam's bot does in `rb-run-write`: comment `/follow runbooks/edge-drain.md` on a pull
request, and `rb-follow` runs every step as sam in a fresh login shell and stops at the first step whose
output lacks the expected line. The third is an idea built on it, not something the labs run. Gitea
Actions can run a workflow on a timer: its `schedule` trigger with a cron expression has been supported
since Gitea 1.21. Pointed at the read-only steps of each runbook, it would have flagged priya's step 3
within a day of CHG-0412, instead of on the night of the ticket.

Whichever you use, a passing test earns a new `Last tested:` date, the one the team's lint insists on:
the runbook's own statement of how old its proof is.

```show
title: "How priya's runbook went stale"
text: "The runbook's dates and the network's, on one line, from the rb-run-follow lab."
simplifies: "Four moments; the ticket's date isn't recorded in the lab, only its order."
scene:
  type: lanes
  lanes: [{net: edge2's config}, {rb: the runbook}]
  slots: [{tested: "2026-10-14"}, {chg: "2026-11-18"}, {ticket: "priya's ticket"}, {follow: "the follow"}]
  from: "rb-run-follow: runbooks/isp-prefix-missing.md, netops/docs devices.md, rb-follow trial (t8)"
simulate:
  - caption: "On 2026-10-14 priya follows her runbook, every output matches, and she writes Last tested: 2026-10-14."
    pins: {now: tested}
    mark: {net.tested: {text: "list TO-ISP2", tone: ok}, rb.tested: {text: "tested: matches", tone: ok}}
  - caption: "On 2026-11-18, CHG-0412 renames the outbound lists to ISP-OUT on both edges. The runbook still says TO-ISP2."
    pins: {now: chg}
    mark: {net.chg: {text: "renamed ISP-OUT", tone: warn}, rb.chg: {text: "still TO-ISP2", tone: warn}}
  - caption: "A ticket arrives: isp2 gets the shop's prefix only through isp1. The runbook is opened for the first time since October."
    pins: {now: ticket}
    mark: {rb.ticket: {text: "opened at last", tone: info}}
  - caption: "A literal follow: steps 1 and 2 ok, step 3 STUCK on 'Can't find specified prefix-list'. REACHED VERIFY: no."
    pins: {now: follow}
    mark: {rb.follow: {text: "step 3 STUCK", tone: bad}}
```

```quiz
question: "Which test would have caught priya's stale step 3 soonest after CHG-0412, without changing anything on edge2?"
choices:
  - text: "A scheduled run of the runbook's read-only steps, comparing each output with the expected output and opening a ticket on a mismatch"
    correct: true
    why: "Step 3 is a show command; run on a timer, it would have failed the day after the rename, long before the ticket."
  - text: "Running rb-lint on the runbook every night"
    why: "The lint checks structure, not truth; priya's step 3 has a command and an expected output, so the lint can't see that it is stale."
  - text: "A full literal follow every night, including step 4"
    why: "It would find the mismatch, but step 4 changes edge2; a nightly test that changes routers is a change in itself."
```

<details class="deeper"><summary>Going deeper: why a timer can't test everything</summary>

A scheduled test is safe only for steps that look. The drain runbook's interesting steps change the
network: they turn on graceful shutdown and max-metric on `edge2`, and `rb-run-compare` measures what
that does to the customers. Running them every night would drain an edge every night.

Teams handle this in three ways. They test read-only steps on a timer, as above. They test the changing
steps in a copy of the network, which is what a lab like `rb-run` is: the same configuration on
containers, where draining `edge2` hurts nobody. And they test the changing steps for real during
planned work: every time `isp2` announces maintenance, the drain is done from the runbook, and a run in
which every expected output matched is a test, worth a new `Last tested:` date.

The SRE book's chapter on training on-call engineers goes further and recommends breaking real systems
on purpose: hands-on work "breaking and/or fixing real production systems is even better" than reading
or role playing alone, using a staging instance or a part of the service taken out of rotation, because
"realism is paramount". Its example team does it "on a quarterly basis".

</details>

## Practicing before the night: the Wheel of Misfortune

**The plain idea.** A runbook that nobody has followed is a runbook nobody can follow quickly. Teams
practice the way pilots and fire crews do: a pretend incident, played out loud, with someone acting as
the system.

The SRE book, in chapter 28 on training engineers for on-call, calls this
disaster role playing and gives its common names, "Wheel of Misfortune" or "Walk the Plank"
([SRE book, ch. 28](https://sre.google/sre-book/accelerating-sre-on-call/)). The roles are simple:

| Role | Does |
|---|---|
| **Game master** | picks the scenario, often "based upon a previous outage for which the newer team members weren't around"; plays the system, telling the responders what each command would show; plays any other team they escalate to |
| **Primary** | the person on call: says out loud what they would check and do |
| **Secondary** | the backup on call: helps, and takes over if the primary escalates |

The rest of the team watches. The book says that at its best these exercises "become a weekly ritual in
which every member of the group learns something": a tool, a trick, "a different perspective on how to
solve a problem".

A Wheel of Misfortune is also a runbook test that changes nothing. Played from the runbook, every step
the primary reads out is a step the game master has to answer with an output. When that answer, which comes
from the real network, doesn't match the step's expected output, the team has found a stale step at a
table in daylight rather than at 3 a.m.

Here is how one would run at Copperleaf, using priya's ticket from `rb-run-follow`. sam plays the game
master, because sam knows what the network really looks like after CHG-0412. jo is primary and lee
secondary. The outputs sam reads out are the ones the trial run recorded.

```show
title: "A Wheel of Misfortune from priya's ticket"
text: "sam as game master, jo as primary, lee as secondary, following runbooks/isp-prefix-missing.md out loud."
simplifies: "Four moments of the exercise; sam's answers are the outputs the rb-run-follow trial recorded."
scene:
  type: lanes
  lanes: [{gm: "sam: game master"}, {primary: "jo (primary)"}, {second: "lee (secondary)"}]
  slots: [{start: the scenario}, {s12: "steps 1–2"}, {s3: "step 3"}, {after: afterwards}]
  from: "rb-run-follow: priya's ticket, runbooks/isp-prefix-missing.md and the trial outputs (FRR 10.4.1)"
simulate:
  - caption: "sam reads the ticket: isp2's NOC says they get 198.51.100.0/24 only through isp1. jo opens the runbook."
    pins: {now: start}
    mark: {gm.start: {text: "reads the ticket", tone: info}, primary.start: {text: "opens the runbook", tone: info}}
  - caption: "jo reads step 1 aloud. sam answers: session up, PfxSnt 0. Step 2: nothing advertised. Both are named in the runbook: go on."
    pins: {now: s12}
    mark: {gm.s12: {text: "PfxSnt 0, empty", tone: info}, primary.s12: {text: "branches: go on", tone: ok}}
  - caption: "Step 3. sam answers with what edge2 really prints: Can't find specified prefix-list, three times. jo stops."
    pins: {now: s3}
    mark: {gm.s3: {text: "Can't find …", tone: bad}, primary.s3: {text: "no case: stop", tone: warn}, second.s3: {text: "takes the escalation", tone: info}}
  - caption: "The exercise ends with an action, not a score: fix step 3 and give the runbook a new Last tested date."
    pins: {now: after}
    mark: {primary.after: {text: "notes the step", tone: info}, gm.after: {text: "action: fix step 3", tone: ok}}
```

Two cautions make the exercise work. The game master must answer from the real network, not from the runbook,
or the exercise only proves that the runbook agrees with itself. And the point is learning, not a score:
the chapter lists among its anti-patterns "training strictly through operator procedures, checklists,
and playbooks", which is a warning that following steps is not the same as understanding the system.
A good game master asks "why?" as often as "what next?".

```quiz
question: "In a Wheel of Misfortune, sam as game master answers each of jo's steps by reading the runbook's own expected output aloud. What has the exercise lost?"
choices:
  - text: "Its value as a test: every step matches by construction, so a stale step can't show up"
    correct: true
    why: "The game master has to answer from the real network, as it is today; only then can a step fail to match."
  - text: "Nothing: the runbook's expected outputs are what the network should print"
    why: "Should, on the day it was tested; the exercise exists to find out what it prints now."
  - text: "Its realism, but that only matters for production exercises"
    why: "Even on paper, the answers must come from the real configuration, or the team rehearses a network that no longer exists."
```

## From the page to the runbook

**The plain idea.** At 3 a.m. nobody should have to search a wiki for the right runbook. The alert that
woke you up should carry a link to it.

The SRE Workbook's on-call chapter is direct about it: "Each alert should have a corresponding playbook
entry." Describing how Google forms a new team, it adds that "whenever an alert is created, a
corresponding playbook entry is usually created" too.

And under identification delay, the time it takes
to understand a page, it asks teams to "make sure playbooks are up to date with advice on responding to
each type of alert", and says "on-call engineers should update the playbook with fresh information when
the corresponding page fires". That last rule is a runbook test in disguise: every page is a chance to
notice a step that no longer matches, while it is fresh.

Prometheus gives the link a place. An alerting rule has labels, which decide how the alert is routed and
grouped, and **annotations**, which the documentation describes as a place for longer information "such
as alert descriptions or runbook links". Annotations travel with the alert through Alertmanager to
whatever receives it, a pager, a chat room or a ticket. By convention the runbook's address goes in an
annotation called `runbook_url`.

The `obs-slo` module's lab `slo-web-alert-design` does exactly that. Its two network alerts and the
service-level objective's alert each get a `severity`, a `service` label and a `runbook_url`, and
`monitor` serves the three runbooks:

```show
title: "Three alerts, three runbooks"
text: "The alerting rules of slo-web-alert-design: each alert's labels decide where it goes; its runbook_url says what to read first."
simplifies: "Three of the rules' fields; the expressions and summaries are left out, and each runbook_url is shown without http://monitor:8080/."
scene:
  type: table
  from: "slo-web-alert-design: /etc/prometheus/rules/network.yml and /etc/sloth/web1.yml"
tables:
  rules:
    columns: [alert, severity, service, "runbook_url (monitor:8080/)"]
    rows:
      - [LinkDown, page, web1, ""]
      - [BGPPeerDown, page, web1, ""]
      - [web1 SLO alert, "", web1, ""]
simulate:
  - caption: "Each network alert pages, and is labeled with the service it threatens, web1. Labels decide routing and grouping."
    mark: {rules: {LinkDown: {severity: info, service: info}, BGPPeerDown: {severity: info, service: info}}}
  - caption: "The runbook_url annotation adds the address of the runbook for that alert. It doesn't change routing; it rides along with the page."
    tables: {rules: {set: [[LinkDown, page, web1, "link-down.html"], [BGPPeerDown, page, web1, "bgp-peer-down.html"]]}}
    mark: {rules: {LinkDown: {"runbook_url (monitor:8080/)": ok}, BGPPeerDown: {"runbook_url (monitor:8080/)": ok}}}
  - caption: "The SLO's alert gets the same: a service label and its own runbook. Every page now says what to read first."
    tables: {rules: {set: [[web1 SLO alert, "", web1, "web1-availability.html"]]}}
    mark: {rules: {web1 SLO alert: {"runbook_url (monitor:8080/)": ok}}}
```

A link also makes gaps visible. An alert rule with no `runbook_url` is an alert nobody has written the
response for, and that can be checked by a program, the same way `rb-lint` checks a runbook's sections.
The Copperleaf `rb-run` labs have no monitoring at all (the lab leaves the monitoring node out), so their
runbooks are opened from tickets instead; the link in that case is the ticket text, which names the file,
as priya's does: "Please follow runbooks/isp-prefix-missing.md".

```quiz
question: "A new alert, EdgeDrainedTooLong, is added for the case where edge2 stays drained after maintenance. What does the SRE Workbook ask for alongside it?"
choices:
  - text: "A playbook entry for it, linked from the alert (for example in a runbook_url annotation), kept up to date by whoever answers the page"
    correct: true
    why: "Each alert should have a corresponding playbook entry, and on-call engineers update it when the page fires."
  - text: "A higher severity, so nobody can ignore it"
    why: "Severity decides routing and urgency; it says nothing about what to do when it fires."
  - text: "Nothing until it has fired a few times and the response is known"
    why: "The first page is the one with the least context; an alert without a response written down sends the on-call engineer to improvise."
```

## Do-nothing scripts: automation one step at a time

**The plain idea.** Between a page of steps and a full workflow there is a useful halfway house: a
script that automates nothing at all. It only shows one step at a time and waits for you to say it is
done.

Dan Slimmon described it in a 2019 blog post, "Do-nothing scripting: the key to gradual automation". In
his words, "a do-nothing script is a script that encodes the instructions of a slog, encapsulating each
step in a function". It "feeds the user a step at a time and waits for them to complete each step
manually". His example is giving a new user access over SSH: make a key pair, commit the public key,
wait for a build, find the user's email, send them the private key.

A script that does nothing sounds pointless. Slimmon's claim is the opposite, for two reasons:

- **It is already better than the page.** The person can't lose their place or skip a step, because the
  script shows the next one only when the last is done.
- **It "lowers the activation energy for automating tasks".** Each step is already a function. Replacing
  one function's text with code "that performs the action automatically" is a small change that can be
  reviewed alone, and the rest of the script keeps working. Over months, the steps that are safe to
  automate get automated, and the ones that need a person stay as prompts.

He is also honest about what it doesn't do: on its own, a do-nothing script saves no manual effort.

The drain at Copperleaf went exactly this way, in bigger steps. `rb-run-write` is the page of steps.
sam's `ops/edge-drain.sh`, written in November, automates the configuration halves and the wait between
them, but a person still decides when to run it and reads what it prints. `ops/edge-verify.sh` automates
Verify. `rb-run-automate` puts both in a workflow and keeps one step deliberately human: the approval.

```show
title: "The drain, from page to workflow"
text: "The four parts of the edge2 drain, and who does each at every stage of automation."
simplifies: "Four parts of the drain; the stages are the module's own, the do-nothing stage is the idea from Slimmon's post."
scene:
  type: lanes
  lanes: [{bgp: "BGP half"}, {wait: "wait for edge1"}, {ospf: "OSPF half"}, {verify: verify}]
  slots: [{page: "runbook page"}, {nothing: "do-nothing script"}, {scripts: "sam's scripts"}, {flow: workflow}]
  from: "rb-run-write runbooks/edge-drain.md; rb-run ops/edge-drain.sh, ops/edge-verify.sh"
simulate:
  - caption: "The runbook page: a person types each command and reads each output, all four parts."
    pins: {now: page}
    mark: {bgp.page: {text: "person types", tone: warn}, wait.page: {text: "person watches", tone: warn}, ospf.page: {text: "person types", tone: warn}, verify.page: {text: "person checks", tone: warn}}
  - caption: "A do-nothing script: still all by hand, but each step is shown in order and waits for 'done'. Nobody skips the wait."
    pins: {now: nothing}
    mark: {bgp.nothing: {text: "prompt, by hand", tone: info}, wait.nothing: {text: "prompt, by hand", tone: info}, ospf.nothing: {text: "prompt, by hand", tone: info}, verify.nothing: {text: "prompt, by hand", tone: info}}
  - caption: "sam's scripts: edge-drain.sh does both halves and polls edge1's best path; edge-verify.sh checks. A person starts them."
    pins: {now: scripts}
    mark: {bgp.scripts: {text: automated, tone: ok}, wait.scripts: {text: "polled, 2 min max", tone: ok}, ospf.scripts: {text: automated, tone: ok}, verify.scripts: {text: automated, tone: ok}}
  - caption: "The workflow runs the same scripts after a checked input, a dry run and a second person's approval: the one step kept human."
    pins: {now: flow}
    mark: {bgp.flow: {text: "after approval", tone: ok}, verify.flow: {text: "last job", tone: ok}}
```

<details class="deeper"><summary>Going deeper: a do-nothing drain, sketched</summary>

Written for this lesson, and not part of any lab, a do-nothing version of the drain in bash could start
like this:

```bash
#!/bin/bash
# drain-do-nothing.sh EDGE: shows each step of runbooks/edge-drain.md and waits for you
step() { printf '\n== %s\n%s\n' "$1" "$2"; read -r -p "Done? Press Enter. " _; }
edge=${1:?usage: drain-do-nothing.sh edge1|edge2}
step "1. BGP graceful shutdown on $edge" "ssh $edge, then: configure terminal / router bgp 64500 / bgp graceful-shutdown"
step "2. Wait for the other edge" "Check its best path to the ISP's customers until it goes through its own ISP"
step "3. OSPF max-metric on $edge" "router ospf / max-metric router-lsa administrative"
```

| Part | What it does |
|---|---|
| `step TITLE TEXT` | prints the step's title and what to do, then waits for Enter |
| `read -r -p "…" _` | waits for the person; `-r` keeps backslashes as typed, `_` throws the answer away |
| `${1:?usage…}` | stops with the usage line if no edge was given |

The first step to automate would be step 1: replace its `step` call with `ssh "$edge" '…'`, keep the
others as prompts, and ask a colleague to review that one change. sam's `ops/edge-drain.sh` is roughly
where that road ends for the configuration steps. Because this script waits for a person at a keyboard,
it is meant for a terminal, never for a pipeline.

</details>

```quiz
question: "lee asks what a do-nothing script for the drain is worth, since it automates nothing. What is the best answer, in Slimmon's terms?"
choices:
  - text: "It keeps everyone on the same steps in order now, and turns automating them into small, reviewable changes, one function at a time"
    correct: true
    why: "Each step is already a function; replacing its text with code is the lowered activation energy the post describes."
  - text: "It saves the team most of the manual effort straight away"
    why: "The post says the opposite: on its own it saves no manual effort."
  - text: "Nothing: either automate the whole drain or keep the page"
    why: "All-or-nothing is the high activation energy the post is about; most automation projects stall at the first big step."
```

## Read-do and do-confirm

**The plain idea.** A checklist can be used two ways: read an item, then do it; or do the work from
memory, then stop and confirm each item against the list. Pick the way that fits the task.

Atul Gawande's book *The Checklist Manifesto* (2009) describes the two kinds. A review of the book in
*Today's Hospitalist* summarizes them: a **do-confirm** list, "in which team members perform tasks and
then stop to confirm they have done them", and a **read-do** list, "in which team members carry out tasks
while checking them off".

Emergencies in the air can mix the two. A review of checklists in aviation and healthcare by
Clay-Williams and Colligan describes pilots who act from memory first, and then, "as soon as time
permits, the checklist is used to confirm that the steps were executed as required".

Aviation is where the checklist became a rule, after a crash in 1935 that was traced to a locked control.
In one account of it, the Air Corps saw that "the limiting factor here was human memory" ([Boyne, "The
Checklist", Air & Space Forces Magazine, 2013](https://www.airandspaceforces.com/article/0813checklist/);
the fold below has the story). In this lesson the same idea applies: the people on call know the
network, and the checklist is there for what memory drops under pressure.

<details class="deeper"><summary>Going deeper: the crash that made the checklist a rule</summary>

On October 30, 1935, Boeing's Model 299, the prototype of the B-17 bomber, crashed on
takeoff from Wright Field. Its pilots were Maj. Ployer P. Hill and 1st Lt. Donald L. Putt, and the board
traced the crash to the elevator control being locked. Air Corps personnel then wrote checklists for
takeoff, flight, before landing and after landing.

In Walter J. Boyne's account, the limiting factor the Air Corps saw was human memory, not the aircraft's
size or complexity. The idea itself was decades old, but after the crash it became "the future norm for
aircraft operations" ([Boyne, "The Checklist", Air & Space Forces Magazine,
2013](https://www.airandspaceforces.com/article/0813checklist/)).

</details>

For operations work the choice follows from what the primer said about runbooks:

| Kind | Use it when | At Copperleaf |
|---|---|---|
| **Read-do** | the task is rare, or done by someone who hasn't done it before, or a wrong order is costly | following a runbook at 3 a.m.: read step 3, run step 3, compare |
| **Do-confirm** | the people doing it know the work well and need room to do it their way, but a missed item is costly | before starting the drain: is there a change ticket, is `edge1`'s session to `isp1` up, has `isp2` confirmed the time? |

A runbook is a read-do list by nature: its expected outputs only work if you read them before going on.
The checks before a change are usually do-confirm: an experienced engineer has done most of them already
while planning, and the list is there to catch the one that was missed.

The Checklist for Checklists, by Gawande with a surgical team and Dan Boorman, gives rules for either
kind that fit runbooks almost word for word: use "natural breaks in workflow (pause points)"; keep
"fewer than 10 items per pause point"; make each item "actionable, with a specific response required";
mark "the date of creation (or revision)"; trial it "with front line users (either in a real or
simulated situation)"; and remember, as its footer says, that "a checklist is NOT a teaching tool or an
algorithm", the point the primer made with Diátaxis.

```show
title: "The same drain, read-do and do-confirm"
text: "Where each kind of list belongs in one maintenance night at Copperleaf."
simplifies: "Three moments of the night; the checks named are the drain runbook's own preconditions and steps."
scene:
  type: lanes
  lanes: [{rd: read-do}, {dc: do-confirm}]
  slots: [{before: "before the change"}, {during: "the drain itself"}, {after: "after the restore"}]
  from: "rb-run-write: runbooks/edge-drain.md (Preconditions, Steps, Verify); Checklist for Checklists"
simulate:
  - caption: "Before the change, sam has checked most things while planning. A short do-confirm list at the pause point catches what was missed."
    pins: {now: before}
    mark: {dc.before: {text: "ticket? isp1 up?", tone: ok}, rd.before: {text: "not needed", tone: muted}}
  - caption: "During the drain the order matters and a mismatch must stop the work: read a step, do it, compare. Read-do."
    pins: {now: during}
    mark: {rd.during: {text: "read, run, compare", tone: ok}, dc.during: {text: "too late to confirm", tone: bad}}
  - caption: "After the restore, a do-confirm pass over Verify: both sessions sending, probes clean, ticket updated."
    pins: {now: after}
    mark: {dc.after: {text: "confirm Verify", tone: ok}, rd.after: {text: "done", tone: muted}}
```

```quiz
question: "jo has drained edges for two years and finds reading every line of the runbook slow. Which use of a checklist fits jo's pre-change checks, and which doesn't fit the drain steps?"
choices:
  - text: "Do-confirm fits the pre-change checks (do them, then confirm at a pause point); the drain steps stay read-do, because each output must be compared before the next step"
    correct: true
    why: "Experience earns flexibility where a missed item can still be caught; it doesn't make a later step safe when an earlier output didn't match."
  - text: "Do-confirm for everything: jo is experienced"
    why: "Confirming a drain step after the fact can't stop the next step from running on a network that didn't match."
  - text: "Read-do for everything, with as many items as possible"
    why: "The Checklist for Checklists asks for fewer than 10 items per pause point; long lists get skimmed."
```

## The runner's keys: least privilege

**The plain idea.** Whatever the workflow can do, anyone who can make the workflow run can do. So the
runner should be able to do as little as the work needs, and no more.

The National Institute of Standards and Technology (NIST) glossary defines **least privilege** as "a
security principle that a system should restrict the access privileges of users (or processes acting on
behalf of users)" to what they need for their work. A runner is exactly such a process.

The principle is older than most of the tools in this module. In 1975 Jerome Saltzer and Michael Schroeder
listed it among the design principles of "The Protection of Information in Computer Systems": "Every program
and every user of the system should operate using the least set of privileges necessary to complete the job."
Their reasons are the ones that matter for a
runner. "Primarily, this principle limits the damage that can result from an accident or error", and if
a privilege is misused, fewer programs have to be audited
([Saltzer and Schroeder, 1975, design principles](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html)).

The same list names the idea behind the drain workflow's approval, **separation of privilege**: a
mechanism that needs two keys, held by different people, is more robust than one that opens for a single
key, because "no single accident, deception, or breach of trust is sufficient" to get through
([Saltzer and Schroeder, 1975](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html)).
In this lab the person who starts the run holds one key, and the person who adds the approval label holds the other.

Here is what the drain workflow's runner can reach in the `rb-run` labs, read from their configuration:

- On every router (`edge1`, `edge2`, `core1`, `core2`), the account `netops` accepts three SSH keys: yours
  on `ctl`, sam's on `ctl`, and the runner's, `ci@git`. The account's login shell is FRR's `vtysh`, and it
  is in the group allowed to run it, so any of the three keys can change any part of any router's
  configuration.
- The runner's key sits in `/var/lib/gitea-runner/.ssh/` on `git`, and every job that runs on that runner
  can use it, whichever workflow it comes from.
- The Actions secret `CI_TOKEN` is the Gitea token of user `ci`, which may comment on and label every
  ticket in `ops/tracker`.

`rb-run-automate`'s security notes say the same: the review of `main` is what keeps a pull request's
workflow from using that key. That is a real control, but it is one control. Least privilege asks what
else could narrow it.

OpenSSH's `authorized_keys` file can restrict a key, per line, with options the `sshd` manual documents:

| Option | What it does (sshd manual) | For the runner's key |
|---|---|---|
| `from="pattern-list"` | the client's address must match one of the patterns as well | only from `git`'s address, `192.168.0.11`: a copied key is useless elsewhere |
| `restrict` | "enable all restrictions": no port, agent or X11 forwarding, no terminal | the runner needs none of them |
| `command="command"` | runs that command whenever the key is used; what the client asked for is in `SSH_ORIGINAL_COMMAND` | a wrapper that allows only the drain's and verify's commands |

The token can be narrowed too. GitHub's security guide asks for the workflow token's "minimum required
permissions", read-only by default, raised per job only where needed; the drain workflow already says
`permissions: contents: read`. And a separate runner, with its own label, for the workflows that touch
routers keeps the pull-request checks away from the router key entirely.

```show
title: "Who may log in to the routers as netops"
text: "The three keys in every router's authorized_keys, and what least privilege would add to the runner's."
simplifies: "Key types and comments only; the keys are the lab's test keys. The last column is from the sshd manual, not the lab."
scene:
  type: table
  from: "rb-run configs/router-init.sh (authorized_keys, netops with shell vtysh); OpenSSH sshd(8)"
tables:
  keys:
    columns: [key, used by, can do, options]
    rows:
      - ["you@ctl", "you, by hand", "", ""]
      - ["sam@ctl", "rb-follow, as sam", "", ""]
      - ["ci@git", "every job on the runner", "", ""]
simulate:
  - caption: "Each key logs in as netops, whose shell is vtysh: any show command, any configuration change, on all four routers."
    tables: {keys: {set: [["you@ctl", "you, by hand", "all of vtysh", none], ["sam@ctl", "rb-follow, as sam", "all of vtysh", none], ["ci@git", "every job on the runner", "all of vtysh", none]]}}
    mark: {keys: {"ci@git": {can do: bad}}}
  - caption: "The runner's key is used by every job on that runner, from any workflow that reaches it. Its reach is the widest."
    mark: {keys: {"ci@git": {used by: warn}}}
  - caption: "Least privilege for that one line: from= git's address, restrict, and a command= wrapper that allows only the drain and verify commands."
    tables: {keys: {set: [["ci@git", "every job on the runner", "drain, verify only", "from=, restrict, command="]]}}
    mark: {keys: {"ci@git": {options: ok, can do: ok}}}
```

```quiz
question: "Someone opens a pull request in netops/network that adds a workflow running on pull requests, with a step that runs ssh edge1 'configure terminal'. What stops it from changing edge1?"
choices:
  - text: "Today, mainly the review: the runner's key can configure every router; restricting the key and giving router work its own runner would add layers"
    correct: true
    why: "Every job on the runner can use ci's key, and netops's shell is vtysh; least privilege narrows what a job that slips through can do."
  - text: "The approval label: no router change runs without it"
    why: "The approval is a job in the edge-drain workflow; a different workflow doesn't have to include it."
  - text: "permissions: contents: read in the drain workflow"
    why: "That limits the Gitea token of that workflow; SSH to a router doesn't use the Gitea token at all."
```

<details class="deeper"><summary>Going deeper: a command= wrapper for the runner's key</summary>

With `command="…"` on a line of `authorized_keys`, OpenSSH ignores the command the client asked for and
runs the one in the option instead, with the client's request in the environment variable
`SSH_ORIGINAL_COMMAND`. A wrapper script can read that variable, compare it with an allow-list, and run
it only if it is one of the commands the drain and verify are known to send.

In the `rb-run` labs the allow-list would be short. `ops/edge-drain.sh` sends four configuration blocks
(graceful shutdown on and off, max-metric on and off), and `ops/lib.sh` and `ops/edge-verify.sh` send
three kinds of read command (the running configuration, and JSON views of a BGP path and a route).
Anything else, such as a configuration change to `core1` or a `write memory`, would be refused at the
router, whatever workflow sent it.

The price is upkeep: every new command the scripts need is a change to every router's wrapper. That is
also the benefit, because a change to what the automation may do becomes a reviewed change of its own.
Least privilege usually costs exactly this: a list to keep, in return for a smaller worst case.

</details>

## When a run stops halfway

**The plain idea.** A change made of several steps can fail between two of them. Then the network is in
a state neither the "before" nor the "after" describes, and the next person has to know which.

The drain has a natural halfway point. `ops/edge-drain.sh` sends the BGP half first, then waits, up to 2
minutes, until `edge1` reaches `isp2`'s customers through `isp1`, and only then sends the OSPF half. If
`edge1` never switches, the script prints that it "still doesn't use" `isp1`'s address "after 2 minutes"
and exits with 1, before the OSPF half. That is deliberate: sending max-metric while `edge1` still sends
traffic through `edge2` could strand it. But it leaves `edge2` with graceful shutdown on and max-metric
off.

What the workflow does next follows from how jobs and steps chain. In GitHub's syntax, which Gitea's
runner follows, a step or job with no status check runs only after everything before it succeeded: "a
default status check of `success()` is applied". So when the `run` job fails, `verify` never starts, and
the run is red. Red is honest, but it says nothing about the half-drained edge. Two tools change that:

- **A step that runs on failure.** The `failure()` status function "returns `true` when any previous step
  of a job fails", so a step with `if: ${{ failure() }}` can run the runbook's Rollback, or at least post
  the running configuration to the ticket. The lab [When automation stops halfway](lab:rb-abort) adds such a
  step. Gitea's runner is built on `gitea/act`, a fork of `nektos/act`,
  whose expression code implements `failure()` for jobs and steps.
- **Steps that are safe to repeat.** Ansible's glossary defines an idempotent operation as one whose
  "result of performing it once is exactly the same as the result of performing it repeatedly". Every
  command the drain sends sets a state (graceful shutdown on, max-metric on) rather than changing it by
  an amount, so a rerun after the cause is fixed sends the BGP half again, changes nothing there, and
  carries on. The SRE book's decommission team made their workflow idempotent for this reason, after a
  rerun did more damage than the first run.

Rollback and rerun are two answers to the same question, and the runbook should say which applies. If
the cause is understood and fixed (a slow `isp1`, say), rerun. If it isn't, roll back to the known state
and escalate. `rb-run-write` already asks for that when a literal follow gets stuck mid-drain: follow
your own Rollback before changing anything else.

```mermaid
flowchart TD
  F["drain run red<br/>after the BGP half"] --> S{"edge2's state known?<br/>(running config posted)"}
  S -->|no| P["post it to the ticket first"] --> C
  S -->|yes| C{"cause understood<br/>and fixed?"}
  C -->|yes| R["rerun: idempotent steps<br/>carry on from where it stopped"]
  C -->|no| B["roll back, verify 'restored',<br/>escalate"]
```

```show
title: "A drain that stops between its halves"
text: "The jobs of one edge-drain run, and the steps of ops/edge-drain.sh inside its run job, when edge1 never switches to isp1."
simplifies: "The run and verify jobs only; the inputs, plan and approval jobs succeeded before. The failure is the script's own 2-minute limit."
scene:
  type: lanes
  lanes: [{run: "run job"}, {verify: "verify job"}, {edge2: "edge2 state"}]
  slots: [{bgp: "BGP half"}, {wait: "wait ≤ 2 min"}, {ospf: "OSPF half"}, {check: "verify"}]
  from: "rb-run: ops/edge-drain.sh and ops/edge-verify.sh (configs/git.sh), .gitea/workflows/edge-drain.yaml"
simulate:
  - caption: "The run job sends the BGP half: graceful shutdown on edge2. The command succeeds."
    pins: {now: bgp}
    mark: {run.bgp: {text: "rc 0", tone: ok}, edge2.bgp: {text: "graceful-shutdown on", tone: warn}}
  - caption: "It polls edge1's best path to 192.0.2.0/24 every 2 s. After 2 minutes edge1 still doesn't use 100.64.1.0: exit 1."
    pins: {now: wait}
    mark: {run.wait: {text: "exit 1", tone: bad}}
  - caption: "The OSPF half is never sent. edge2 is half drained: graceful shutdown on, max-metric off."
    pins: {now: ospf}
    mark: {run.ospf: {text: not run, tone: muted}, edge2.ospf: {text: "max-metric off", tone: warn}}
  - caption: "verify needs run, so it never starts. The run is red, and nothing in it says what state edge2 was left in."
    pins: {now: check}
    mark: {verify.check: {text: never started, tone: muted}, edge2.check: {text: "half drained", tone: bad}}
```

```quiz
question: "A drain run failed after the BGP half because edge1 was slow to switch. sam has found and fixed the cause on edge1. Why is it safe to simply run the drain again?"
choices:
  - text: "Every step sets a state rather than adding to it, so sending the BGP half again changes nothing there, and the run carries on to the OSPF half"
    correct: true
    why: "That is idempotency: the result of running it twice is the result of running it once."
  - text: "Because the first run's changes were rolled back automatically when it failed"
    why: "Nothing in the rb-run labs' workflow rolls back (rb-abort adds that step); with no step on failure(), edge2 stays half drained until someone acts."
  - text: "It isn't: a rerun always doubles the changes"
    why: "Only for steps written as deltas, like 'add 100 to the metric'; the drain's commands are states."
```

<details class="deeper"><summary>Going deeper: what a rollback step can and can't promise</summary>

A rollback step that runs on `failure()` is itself automation, with every weakness of automation. It
runs in the state the failure left behind, which nobody planned for in detail. If the failure was the
SSH connection to `edge2` itself, the rollback can't reach `edge2` either. If the failure was halfway
through a configuration block, the rollback has to undo half a block.

So good rollback steps share three traits. They are idempotent too: "no bgp graceful-shutdown" on an edge
that never got it changes nothing. They check before they act and say what they found, so the ticket
shows the state, not only the attempt. And they end with the same verify the forward run uses, in the
other direction (`ops/edge-verify.sh edge2 restored`), so a rollback that didn't work is red as well.

When the rollback can't be trusted, the honest step on failure is to stop, post the running
configuration of every router the run touched to the ticket, and page a person. The SRE Workbook's toil
chapter says automation "should default to human operators if it runs into an unsafe condition", and a
state nobody planned for is one.

</details>

## Two runs at once: locks

**The plain idea.** Two people can start the same workflow a minute apart, for good reasons each. If
both runs change the same things, the result is something neither of them asked for.

Picture a busy night at Copperleaf. jo starts a drain of `edge2` for `isp2`'s maintenance. Ten minutes
later `isp1` calls about an emergency, and lee, not knowing about jo's run, starts a drain of `edge1`.
Each run's inputs are checked and each plan, read alone, is correct and approved. Nothing looks at the
other run, so both edges end up drained, and the shop has no preferred way out.

The problem has a name in computer science, **mutual exclusion**: no two runs at once inside a **critical
section**, a stretch of work on a shared resource. In this lab the critical section is a drain, and the
shared resource is the shop's two edges.

Two different tools address this, and the drain needs both:

- **A lock: one run at a time.** GitHub Actions' `concurrency` key ensures "that only a single job or
  workflow using the same concurrency group will run at a time". With `concurrency: {group: edge-drain}`
  at the top of the workflow, lee's run waits until jo's has finished. Gitea 28.5, the
  version the labs run, supports the same syntax. In a trial on it, two 12-second runs in group `edge-drain`
  never overlapped: the second stayed pending until the first ended (01:15:41–53, then 01:15:56–16:08).
- **A precondition: never the last edge.** A lock only orders the runs; lee's drain would still run
  after jo's and leave both edges drained. The real rule is about the network: refuse to drain an edge
  while the other one is drained, by asking the other edge for its running configuration first.

`rb-run-automate`'s workflow has neither; `rb-abort` adds both, the lock in its Task 5. One default
matters: with `cancel-in-progress: true` a new run cancels the running one, which for a drain is the
partial failure of the last section, so it stays `false`.

<details class="deeper"><summary>Going deeper: mutual exclusion, and Gitea's lock</summary>

Edsger W. Dijkstra's lecture notes "Cooperating sequential processes" treat it as a
central topic, walking through failed attempts before a working solution ([Dijkstra Archive, EWD
123](https://www.cs.utexas.edu/~EWD/transcriptions/EWD01xx/EWD123.html)). Gitea Actions got its lock in
the pull request "Support Actions `concurrency` syntax" (#32751, milestone 1.26).

</details>

```show
title: "Two real drains, a lock and a precondition"
text: "rb-abort, Task 5: a drain of edge1 (run 8), then straight after, a drain of edge2 (run 9), in group edge-drain."
simplifies: "Job start times from the jobs API; run 9 was started seconds after run 8, its exact dispatch time isn't recorded."
scene:
  type: lanes
  lanes: [{r8: "run 8: edge1"}, {r9: "run 9: edge2"}]
  slots: [inputs, plan, approval, run, verify]
  from: "rb-abort, a run of the lab (Dec 26, 2026 UTC), Gitea 28.5.0: pr runs 2 and the jobs API"
simulate:
  - caption: "Run 8 drains edge1 for ticket 3: inputs at 01:56:11, plan at 01:56:13. Run 9, for edge2, is in the same group and starts nothing."
    pins: {now: plan}
    mark: {r8.inputs: {text: "01:56:11 success", tone: ok}, r8.plan: {text: "01:56:13 success", tone: ok}, r9.inputs: {text: "waits: edge-drain", tone: muted}}
  - caption: "sam's approval at 01:56:16, the drain at 01:56:18, verify ends at 01:56:22. edge1 is drained, and run 8 is green."
    pins: {now: verify}
    mark: {r8.approval: {text: "01:56:16 success", tone: ok}, r8.run: {text: "01:56:18 success", tone: ok}, r8.verify: {text: "01:56:22 edge1 drained", tone: ok}}
  - caption: "Only now does run 9 start: its inputs job at 01:56:24. The lock kept the two drains from overlapping."
    pins: {now: inputs}
    mark: {r9.inputs: {text: "01:56:24 success", tone: ok}}
  - caption: "At 01:56:27 its plan job refuses: edge1 is drained already, so draining edge2 would leave no edge in service. The rest is skipped."
    pins: {now: plan}
    mark: {r9.plan: {text: "refused: edge1 drained", tone: bad}, r9.approval: {text: skipped, tone: muted}, r9.run: {text: skipped, tone: muted}, r9.verify: {text: skipped, tone: muted}}
```

```quiz
question: "sam adds concurrency: {group: edge-drain} to the drain workflow and says two drains can no longer leave the shop with no edge. Is that right?"
choices:
  - text: "No: the lock runs the drains one after the other, so both edges still end up drained; a precondition that refuses to drain the last in-service edge is needed too"
    correct: true
    why: "A lock orders runs; only a check of the network's state can refuse a run that is wrong given what already happened."
  - text: "Yes: with a lock, the second run is always canceled"
    why: "By default a new run replaces a pending one in the group; it isn't refused, and the one that runs still drains its edge."
  - text: "Yes, if cancel-in-progress is set to true"
    why: "That cancels the running drain halfway, which is a partial failure, not a safety rule."
```

## Runbook engines you can run yourself

**The plain idea.** This module builds its automation from what Copperleaf already has: Git, Gitea
Actions and a few scripts. Larger teams often use a server made for running runbooks. Three open-source
ones are worth knowing by name.

- **Rundeck.** Its README calls it "an open source runbook automation service with a web console,
  command line tools and a WebAPI", which lets teams "standardize tasks … by deploying automation across
  a set of nodes". It is maintained by PagerDuty and licensed under the Apache License 2.0. Its center is
  the job: a stored runbook with inputs, run on chosen machines, and it can "give specific users access
  to your existing tools, services, and scripts" without giving them the credentials behind them.
- **StackStorm.** Its README calls it "IFTTT for Ops" and "event-driven automation for auto-remediation".
  Its parts are sensors that "watch for events from external systems", triggers that represent those
  events, rules that "map triggers to actions (or to workflows)", actions that act on other systems, and
  workflows that "stitch actions together". It is licensed under Apache 2.0. Where Rundeck waits for a
  person to start a job, StackStorm is built to start one when an alert arrives.
- **AWX.** Its README says it "provides a web-based user interface, REST API, and task engine built on top
  of Ansible", and that it is "one of the upstream projects for Red Hat Ansible Automation Platform". Its
  badge says Apache 2.0. Its runbooks are Ansible playbooks, the YAML kind `ans-play` teaches. One status
  note matters before choosing it: "Releases of this project are now paused during a large scale
  refactoring", and the last release was on July 2, 2024.

Ask each of them the questions this lesson asked the drain workflow: where are the credentials, and who
can use them? Can a run be limited to certain people, machines and inputs? What happens when a step
fails halfway? Can two runs overlap? An engine doesn't make automation safe; it gives you places to put
the guard rails.

<details class="deeper"><summary>Going deeper: who stands behind each engine</summary>

Their histories explain who stands behind each one today. PagerDuty completed
its acquisition of Rundeck on October 1, 2020, adding Rundeck's automation to its incident response
product ([PagerDuty newsroom,
2020](https://www.pagerduty.com/newsroom/pagerduty-closes-acquisition-rundeck/)).

Brocade announced on March 29, 2016 that it had acquired StackStorm ([VentureBeat, March 29,
2016](https://venturebeat.com/business/brocade-buys-data-center-automation-startup-stackstorm);
[StackStorm blog](https://stackstorm.com/2016/03/29/stackstorm-joining-brocade/)). On October 7, 2019,
Extreme Networks announced that it was turning StackStorm's governance over to the Linux Foundation
([Extreme Networks press
release](https://www.prnewswire.com/news-releases/extreme-networks-transitions-stackstorm-to-the-linux-foundation-300931607)).
The project's post says its development had "been driven exclusively by Extreme Networks" until then, and
that a Technical Steering Committee would open it up ([StackStorm blog,
2019](https://stackstorm.com/2019/10/07/stackstorm-joins-the-linux-foundation/)).

Red Hat announced AWX on September 7, 2017, as "a new open source community project", and made Ansible
Tower 3.2 "the first version based on" it ([Red Hat press release,
2017](https://www.redhat.com/en/about/press-releases/red-hat-advances-enterprise-and-network-automation-new-ansible-offerings)).

</details>

```show
title: "Four ways to run an automated runbook"
text: "The three engines next to what this module uses, from each project's own README."
simplifies: "One line per project; licenses as each repository states them. Features beyond the READMEs are left out."
scene:
  type: table
  from: "READMEs of rundeck/rundeck, StackStorm/st2, ansible/awx (Dec 25 2026); Gitea 28.5 in the rb-run labs"
tables:
  engines:
    columns: [project, started by, runbooks are, license]
    rows:
      - [Gitea Actions, "", "", ""]
      - [Rundeck, "", "", ""]
      - [StackStorm, "", "", ""]
      - [AWX, "", "", ""]
simulate:
  - caption: "This module: a Gitea Actions workflow, started by a person from the form or the API, running sam's shell scripts."
    tables: {engines: {set: [[Gitea Actions, "a person (dispatch)", "workflow + scripts", MIT]]}}
    mark: {engines: {Gitea Actions: info}}
  - caption: "Rundeck: jobs in a web console, started by a person or a schedule, run across a set of nodes."
    tables: {engines: {set: [[Rundeck, "a person, a schedule", "jobs on nodes", Apache 2.0]]}}
    mark: {engines: {Rundeck: ok}}
  - caption: "StackStorm: event-driven. A sensor sees an event, a rule maps its trigger to an action or a workflow."
    tables: {engines: {set: [[StackStorm, "an event (rule)", "actions, workflows", Apache 2.0]]}}
    mark: {engines: {StackStorm: ok}}
  - caption: "AWX: a web UI and API over Ansible, upstream of Ansible Automation Platform. Its releases are paused for a refactoring."
    tables: {engines: {set: [[AWX, "a person, the API", "Ansible playbooks", Apache 2.0]]}}
    mark: {engines: {AWX: warn}}
```

```quiz
question: "Copperleaf wants the drain to start by itself when isp2's maintenance email arrives, with no person starting it. Which engine is built around that, and what should the team keep from this module?"
choices:
  - text: "StackStorm, whose rules map an event's trigger to an action; keep the input checks, the approval, the precondition and verify, since nobody is watching the start"
    correct: true
    why: "Event-driven start is StackStorm's design; the fewer people in the loop, the more the guard rails matter."
  - text: "AWX, because it is the only one that can run commands on routers"
    why: "All three can run commands on machines; AWX's runbooks are Ansible playbooks, started from its UI or API."
  - text: "Any of them: an engine makes the guard rails unnecessary"
    why: "An engine gives you places to put guard rails; it doesn't decide what is safe for your network."
```

## What goes wrong and how you'd see it

- **A runbook not run since the last change:** a `Last tested:` date older than the device's change
  history; later, a step whose output has no case in the runbook.
- **A practice run that can't fail:** every Wheel of Misfortune ends "all steps matched", because the
  game master read the runbook's outputs, and the next real incident still finds a stale step.
- **A page with no runbook:** an alert rule with no `runbook_url`, and someone searching a wiki at 3 a.m.
- **A runner with keys to everything:** the runner's key on a line with no options in `authorized_keys`,
  for an account whose shell can change anything.
- **A run that stopped halfway:** a red run whose last successful step was a change, and an edge with
  `bgp graceful-shutdown` and no `max-metric`.
- **Two runs that each looked right:** two green drains on one night, for different edges, and both
  edges drained.

```show
title: "Six failures, and where the evidence is"
text: "For each failure this lesson covers, the place you would find the first sign."
simplifies: "One place per failure; each section above has the details."
scene:
  type: lanes
  lanes: [{stale: stale runbook}, {drill: "drill can't fail"}, {link: "page, no runbook"}, {keys: broad keys}, {half: stopped halfway}, {two: two runs}]
  slots: [{where: where to look}, {sign: the sign}]
  from: "rb-run configs (router-init.sh, git.sh, edge-drain.yaml); slo-web-alert-design rules"
simulate:
  - caption: "A stale runbook shows in its dates first: Last tested older than the change history of the devices it touches."
    mark: {stale.where: {text: "Last tested vs history", tone: info}, stale.sign: {text: "older than a change", tone: warn}}
  - caption: "A drill that can't fail shows in its results: every exercise matches, and real incidents still don't."
    mark: {drill.where: {text: "drill notes", tone: info}, drill.sign: {text: "always all matched", tone: warn}}
  - caption: "A page with no runbook shows in the alert rules: no runbook_url annotation."
    mark: {link.where: {text: "alert rules", tone: info}, link.sign: {text: "no runbook_url", tone: warn}}
  - caption: "Broad keys show in authorized_keys: the runner's key with no from=, restrict or command=."
    mark: {keys.where: {text: "authorized_keys", tone: info}, keys.sign: {text: "no options", tone: bad}}
  - caption: "A run that stopped halfway shows in the run and the router: red after a change, half the drain in the config."
    mark: {half.where: {text: "run log, running config", tone: info}, half.sign: {text: "BGP on, OSPF off", tone: bad}}
  - caption: "Two overlapping runs show in the run list: two drains on one night, for different edges, both green."
    mark: {two.where: {text: "run list", tone: info}, two.sign: {text: "both edges drained", tone: bad}}
```

## Seen in a running lab

Two recorded `rb-run` runs show both halves of this lesson.

**A runbook test that found a stale step.** In the module's trial, sam's bot followed priya's runbook
literally with `rb-follow`, exactly the test a scheduled follow would run. It takes the file at a given
commit, runs each step's command as sam in a fresh login shell, compares the output with the step's
expected output, and stops at the first step that fails:

```show
title: "rb-follow on priya's runbook: the test that finds the stale step"
text: "sam's bot following runbooks/isp-prefix-missing.md literally, as the trial recorded it."
simplifies: "The bot's comment without its first sentence; the report as rb-follow printed it."
scene:
  type: terminal
  host: "sam@ctl (rb-follow, through sam's bot)"
  prompt: "$"
  from: "rb-run trial on the Yoga, rb-follow on isp-prefix-missing.md (rb-trial-outputs t8)"
simulate:
  - caption: "The header names the file, the commit and the user: the test is reproducible, and runs as someone other than the author."
    run:
      cmd: "rb-follow --ref ce860192a6 runbooks/isp-prefix-missing.md"
      out: |
        rb-follow: runbooks/isp-prefix-missing.md at ce860192a6, 5 steps, as sam in a fresh login shell
        step 1. Is the BGP session to the ISP up?: ok
        step 2. What do we send to the ISP?: ok
      hl: {"as sam in a fresh login shell": info, ": ok": ok}
  - caption: "Step 3 is stuck: the expected line is missing, and the report shows what the command really printed. Steps 4 and 5 never run."
    run:
      cmd: ""
      out: |
        step 3. Does the outbound prefix list ...: STUCK: the output lacks the expected line: ZEBRA: ...
          it printed:
            % Can't find specified prefix-list
        REACHED VERIFY: no
      hl: {"STUCK": bad, "% Can't find specified prefix-list": bad, "REACHED VERIFY: no": bad}
```

Read it as a test report. Steps 1 and 2 pass, because their expected lines are still true. Step 3 fails
with the evidence attached, so the runbook's owner learns which step and why without having to rerun
anything. And the test stops before step 4, which would change `edge2`. That is the property a
scheduled follow needs: it must stop at the first mismatch, like a careful person, and never improvise
past it.

**Automation that refused before touching anything.** In a run of `rb-run-automate` (Dec 24, 2026), the
drain workflow was started through Gitea's API with `edge3`, a router that doesn't exist. The run list
and the `inputs` job's log:

```show
title: "A run with edge3: refused in the first job"
text: "pr runs 1 and the inputs job's log on ctl, after a dispatch with edge: edge3, as recorded in the lab run."
simplifies: "The job log cut to the inputs and the last line, as in rb-run-automate."
scene:
  type: terminal
  host: "root@ctl"
  prompt: "#"
  from: "rb-run-automate, a run of the lab (Dec 24, 2026), Gitea 28.5"
simulate:
  - caption: "The inputs job failed; plan, approval, run and verify were all skipped. No plan was posted and no router was touched."
    run:
      cmd: "pr runs 1"
      out: |
        run 7: workflow_dispatch main, ec3f2de6ee drain edge3, ticket 2, dry run false: completed failure
            job 16 inputs: completed failure
            job 17 plan: completed skipped
            job 18 approval: completed skipped
            job 19 run: completed skipped
            job 20 verify: completed skipped
      hl: {"job 16 inputs: completed failure": bad, "completed skipped": muted}
  - caption: "The log says why, in words a person can act on: an allow-list of two edges, and edge3 isn't on it."
    run:
      cmd: "pr log 16"
      out: |
        edge: edge3
        ticket: 2
        ::endgroup::
        …
        refused: edge is edge1 or edge2, not 'edge3'
      hl: {"refused: edge is edge1 or edge2, not 'edge3'": ok}
```

This is the safe kind of failure, the opposite of the half-drained edge: the run stopped before its first
change, so there is nothing to roll back. Both recordings teach the same thing: a test and a guard rail
are worth most when they stop early, say why, and leave the network as they found it.

```quiz
question: "rb-follow stopped at step 3 of priya's runbook and never ran steps 4 and 5. Why is that the right behavior for a runbook test that might run on a schedule?"
choices:
  - text: "Later steps were written for a state the network isn't in, and step 4 changes edge2; a test must stop at the first mismatch, report it, and change nothing more"
    correct: true
    why: "That is the primer's 'match, branch or stop' rule, applied by a program; a test that improvised would become an unreviewed change."
  - text: "It saves time; the result of steps 4 and 5 would have been the same"
    why: "Step 4 would have created a list nobody uses on edge2: a change, made by a test, at night."
  - text: "It is a limitation of rb-follow that should be fixed so every step runs"
    why: "Running past a mismatch is exactly what a careful person doesn't do; the follower copies the careful person."
```

## Summary

- A runbook goes stale because the network changes around it; compare its last-tested date with the change history, follow it literally, or run its read-only steps on a timer.
- A Wheel of Misfortune practices an incident out loud, and it tests the runbook only when the game master answers from the real network.
- Every alert should carry a link to its runbook, and whoever answers the page updates the runbook while it is fresh.
- A do-nothing script shows one step at a time and waits; it saves no manual effort by itself, but turns automating each step into a small, reviewable change.
- Use a read-do list when the order matters or the task is rare, and a do-confirm list when experienced people need to catch the one missed item.
- Whatever a workflow's runner can reach, anyone who can start a job on it can reach, so limit its key, its token and which jobs share the runner.
- A run can stop between two changes; steps that set a state make a rerun safe, and a rollback returns to the known state when the cause isn't understood.
- A lock keeps two runs from overlapping, but only a precondition that reads the network refuses to drain the last edge; a runbook engine gives you places to put such guard rails but doesn't supply them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Stale runbook | a runbook whose steps were right when tested and no longer match the network | Runbooks go stale: test them before they are needed |
| Literal follower | a person or program that runs the steps exactly as written in a clean shell and compares each output | Runbooks go stale: test them before they are needed |
| Wheel of Misfortune | a past or made-up outage played out by the team, with one person answering as the system | Practicing before the night: the Wheel of Misfortune |
| Runbook link | an annotation on an alert rule that holds the address of the alert's runbook | From the page to the runbook |
| Do-nothing script | a script that prints a runbook's steps one at a time and waits for a person to do each | Do-nothing scripts: automation one step at a time |
| Read-do list | a checklist where you read each item and then do it | Read-do and do-confirm |
| Do-confirm list | a checklist where you do the work, then stop and confirm each item | Read-do and do-confirm |
| Least privilege | giving each person or program only the access its work needs | The runner's keys: least privilege |
| Partial failure | a run that stops after some of its changes and before others | When a run stops halfway |
| Concurrency group | a name that runs share so that only one of them runs at a time | Two runs at once: locks |
| Precondition | a check of the network's state that refuses a run before it starts | Two runs at once: locks |
| Runbook engine | a server that stores automated runbooks as jobs, runs them on many machines and controls who may run which | Runbook engines you can run yourself |

## Check your understanding

1. Why does a runbook go stale even when nobody edits it, and which date tells you it might be?

   <details class="deeper"><summary>Answer</summary>

   The network changes and the runbook doesn't; the SRE Workbook says playbook details go out of date at
   the rate production changes. A `Last tested:` date older than the latest change to the devices the
   runbook touches is the warning sign.

   </details>

2. In a Wheel of Misfortune, where must the game master's answers come from, and why?

   <details class="deeper"><summary>Answer</summary>

   From the real network as it is today. Answers read from the runbook make every step match, so the
   exercise can no longer find a stale step.

   </details>

3. What does a do-nothing script gain before any of its steps is automated?

   <details class="deeper"><summary>Answer</summary>

   Nobody loses their place or skips a step, and each step is already a function, so automating it later
   is a small, separate change. It saves no manual effort by itself.

   </details>

4. Name two ways to narrow what the drain workflow's runner can do on the routers.

   <details class="deeper"><summary>Answer</summary>

   Options on its line in `authorized_keys` (`from=` the runner's address, `restrict`, a `command=`
   wrapper allowing only the drain's and verify's commands), and a separate runner for router work so
   pull-request jobs never get the key.

   </details>

5. A lock and a precondition both guard against two drains at once. What does each do, and why are both
   needed?

   <details class="deeper"><summary>Answer</summary>

   A concurrency group makes the second run wait for the first; a precondition refuses to drain an edge
   while the other is drained. The lock alone still drains both edges, one after the other.

   </details>

## Where you'll see this

- `rb-run-follow`: priya's runbook, tested 2026-10-14, stale after CHG-0412; the step that doesn't match.
- `rb-run-write`: `rb-follow`, the literal follower, on your own runbook; what a stuck follow leaves.
- `rb-run-automate`: the drain workflow's runner, its key and token, and a run refused in its first job.
- `rb-run-compare`: the command logs that show who changed what, by hand or by workflow.
- `rb-abort`: a drain that fails halfway, rollback, an idempotent rerun, the last-edge precondition and the lock.
- `slo-web-alert-design`: alerts with a `runbook_url` annotation each.
- `oncall-primer` and `oncall-shift`: pages, escalation and the person who opens the runbook.

## Reference

- [Google SRE book, ch. 28, Accelerating SREs to On-Call and Beyond](https://sre.google/sre-book/accelerating-sre-on-call/):
  written by Andrew Widdowson; disaster role playing, "Wheel of Misfortune" or "Walk the Plank"; the game master, primary and
  secondary; scenarios from earlier outages; "a weekly ritual"; breaking real systems "is even better",
  "realism is paramount", a quarterly exercise; the anti-pattern of training "strictly through operator
  procedures, checklists, and playbooks" (Introduction; testing; Wheel of Misfortune).
- [Google SRE Workbook, ch. 8, On-Call](https://sre.google/workbook/on-call/): "Each alert should have a
  corresponding playbook entry"; a playbook entry created with each alert; keep playbooks up to date and
  update them when the page fires; details "go out of date at the same rate as production environment
  changes" (testing; alerts to runbooks).
- [PagerDuty, What is a runbook?](https://www.pagerduty.com/resources/automation/learn/what-is-a-runbook/):
  "a runbook isn't something you set and forget"; "test and update it regularly" (testing).
- [Prometheus, Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/):
  annotations for longer information "such as alert descriptions or runbook links" (alerts to runbooks).
- [Dan Slimmon, Do-nothing scripting: the key to gradual automation (2019)](https://blog.danslimmon.com/2019/07/15/do-nothing-scripting-the-key-to-gradual-automation/):
  the definition, one step at a time, "lowers the activation energy for automating tasks", no saving on
  its own (do-nothing scripts).
- Atul Gawande, *The Checklist Manifesto* (Metropolitan Books, 2009), as summarized in
  [Today's Hospitalist, "Checklists: not just ticking off boxes" (2011)](https://todayshospitalist.com/checklists-not-just-ticking-off-boxes/):
  do-confirm and read-do lists (read-do and do-confirm).
- [A Checklist for Checklists (Gawande, Brigham and Women's Hospital, Dan Boorman of Boeing)](https://www.projectcheck.org/checklist-for-checklists):
  pause points, fewer than 10 items per pause point, actionable items, date of revision, trialed with
  front-line users, plans for review; "a checklist is NOT a teaching tool or an algorithm" (checklists).
- [Clay-Williams and Colligan, Back to basics: checklists in aviation and healthcare, BMJ Quality &
  Safety 24(7), 2015](https://qualitysafety.bmj.com/content/24/7/428): memory items first, then "as soon
  as time permits, the checklist is used to confirm" (read-do and do-confirm).
- [Walter J. Boyne, "The Checklist", Air & Space Forces Magazine, August 1, 2013](https://www.airandspaceforces.com/article/0813checklist/):
  the Model 299 crash at Wright Field on October 30, 1935, Maj. Ployer P. Hill and 1st Lt. Donald L.
  Putt, the locked elevator control, the Air Corps' checklists for takeoff, flight, before and after
  landing, "the limiting factor here was human memory", "the future norm for aircraft operations"
  (read-do and do-confirm and its fold).
- [Saltzer and Schroeder, The Protection of Information in Computer Systems, design principles](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html):
  least privilege and its reasons (damage from an accident or error, fewer programs to audit);
  separation of privilege, two keys, "no single accident, deception, or breach of trust" (least
  privilege).
- [NIST glossary, least privilege](https://csrc.nist.gov/glossary/term/least_privilege): the definition
  from CNSSI 4009 and NIST SP 800-12 (least privilege).
- [OpenSSH sshd(8), AUTHORIZED_KEYS FILE FORMAT](https://man.openbsd.org/sshd.8): `from="pattern-list"`,
  `restrict`, `command="command"` and `SSH_ORIGINAL_COMMAND` (least privilege).
- [GitHub Docs, Secure use reference](https://docs.github.com/en/actions/reference/security/secure-use):
  the workflow token's "minimum required permissions" (least privilege).
- [GitHub Docs, Evaluate expressions](https://docs.github.com/en/actions/reference/workflows-and-actions/expressions):
  `success()` as the default status check; `failure()` "returns `true` when any previous step of a job
  fails" (partial failure).
- [gitea/act](https://gitea.com/gitea/act): "a custom fork of nektos/act, for the purpose of serving
  act_runner"; `pkg/exprparser/interpreter.go` implements `failure()` for jobs and steps (partial failure).
- [Ansible glossary](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html):
  idempotency (partial failure).
- [Google SRE book, ch. 7, The Evolution of Automation at Google](https://sre.google/sre-book/automation-at-google/):
  the decommission workflow made idempotent after the Diskerase incident (partial failure).
- [Google SRE Workbook, ch. 6, Eliminating Toil](https://sre.google/workbook/eliminating-toil/):
  automation "should default to human operators if it runs into an unsafe condition" (partial failure).
- [GitHub Docs, Workflow syntax, concurrency](https://docs.github.com/en/actions/writing-workflows/workflow-syntax-for-github-actions#concurrency):
  one run per concurrency group at a time; a new run replaces a pending one; `cancel-in-progress`
  (locks).
- [E.W. Dijkstra Archive, EWD 123, "Cooperating sequential processes"](https://www.cs.utexas.edu/~EWD/transcriptions/EWD01xx/EWD123.html):
  mutual exclusion of critical sections as a central topic, failed attempts, then a solution (locks, the fold).
- [Gitea pull request #32751, Support Actions concurrency syntax](https://github.com/go-gitea/gitea/pull/32751):
  merged October 2025, milestone 1.26; concurrency code present in
  [models/actions/run.go at v28.5.0](https://github.com/go-gitea/gitea/blob/v28.5.0/models/actions/run.go) (locks and its fold).
- [Gitea pull request #26655, support cron schedule task](https://github.com/go-gitea/gitea/pull/26655):
  the `schedule` trigger, milestone 1.21 (testing).
- [Rundeck README](https://github.com/rundeck/rundeck), [StackStorm README](https://github.com/StackStorm/st2),
  [AWX README](https://github.com/ansible/awx): what each project is, its license, and AWX's paused
  releases; AWX upstream of Red Hat Ansible Automation Platform (Introduction; runbook engines).
- [PagerDuty newsroom, PagerDuty Completes Acquisition of ... Rundeck (October 1, 2020)](https://www.pagerduty.com/newsroom/pagerduty-closes-acquisition-rundeck/):
  the date, Rundeck's automation added to the incident response offering (runbook engines, the fold).
- [VentureBeat, Brocade buys data center automation startup StackStorm (March 29, 2016)](https://venturebeat.com/business/brocade-buys-data-center-automation-startup-stackstorm):
  the dated announcement that Brocade acquired StackStorm (runbook engines, the fold).
- [Extreme Networks press release, October 7, 2019](https://www.prnewswire.com/news-releases/extreme-networks-transitions-stackstorm-to-the-linux-foundation-300931607):
  governance of StackStorm turned over to the Linux Foundation (runbook engines, the fold).
- [StackStorm blog, StackStorm joining Brocade (2016)](https://stackstorm.com/2016/03/29/stackstorm-joining-brocade/)
  and [StackStorm joins the Linux Foundation (2019)](https://stackstorm.com/2019/10/07/stackstorm-joins-the-linux-foundation/):
  development "driven exclusively by Extreme Networks", a Technical Steering Committee (runbook engines, the fold).
- [Red Hat press release, September 7, 2017](https://www.redhat.com/en/about/press-releases/red-hat-advances-enterprise-and-network-automation-new-ansible-offerings):
  AWX "a new open source community project", Tower 3.2 "the first version based on" it (runbook engines, the fold).
- `rb-run` configuration: `configs/router-init.sh` (the `netops` account, `vtysh` shell and the three keys),
  `configs/git.sh` (`ops/lib.sh`, `ops/edge-drain.sh`, `ops/edge-verify.sh`, `rb-lint`, `CI_TOKEN`),
  and the trial outputs in `rb-run-follow`, `rb-run-write` and `rb-run-automate` (cards; seen in a
  running lab); `rb-abort`'s Task 5 run and its concurrency trial on Gitea 28.5.0 (locks).

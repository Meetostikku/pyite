# Change management: changing a live network on purpose

## Introduction

**What it is, and the problem it solves.** Many bad days on a network start with someone doing something on
purpose: a new peer, a moved cable, a software upgrade. The section "Why changes cause most outages" gives the
number. **Change management** is how a team makes those changes on a running network without surprising the
people who use it: each change is written down, looked at by someone else, scheduled, carried out with a way back,
and checked afterward.

**Where it came from: a government project.** ITIL (formerly the Information Technology Infrastructure Library),
a framework of practices for running IT services, began as a government project. IBM says the acronym was first
used in the late 1980s by the British government's Central Computer and Telecommunications Agency, which
documented and distributed IT service management practices. In 2013 ITIL stopped standing for the longer name
and became a stand-alone term ([IBM, What is the IT Infrastructure
Library](https://www.ibm.com/think/topics/it-infrastructure-library)).

**A name that changed.** ITIL 4 first called the practice "change control", and, as Atlassian tells it, many IT
teams rejected the word: to some it evoked "the bureaucracy, bottlenecks, and unnecessary steps" that change
management had become known for. Axelos, ITIL's owner at the time, said the practice "was being misinterpreted or
misunderstood as focused on 'controlling changes' or 'controlling teams', rather than 'controlling the rate of
changes'", and ITIL "ultimately switched to calling the practice 'change enablement'" ([Atlassian, IT change
management](https://www.atlassian.com/itsm/change-management)).

**The NIST guides.** In the United States, the National Institute of Standards and Technology (NIST) writes
public guides for running systems safely, and this lesson leans on two of its Special Publications (SP). SP
800-128 was written at NIST by Kelley Dempsey, Ron Ross and L. Johnson, with Sarbari Gupta and Dennis Bailey of
Electrosoft Services, published in August 2011 and updated in 2019 ([NIST CSRC, SP
800-128](https://csrc.nist.gov/pubs/sp/800/128/upd1/final)). SP 800-30 Rev. 1 is the work of NIST's Joint Task
Force Transformation Initiative, published in September 2012 to replace the first SP 800-30 of 2002 ([NIST CSRC,
SP 800-30 Rev. 1](https://csrc.nist.gov/pubs/sp/800/30/r1/final)).

**The SRE book.** Google's Site Reliability Engineering (SRE) book opens with an introduction, where this lesson's
70 % comes from, by Benjamin Treynor Sloss, who writes that he joined Google in 2003 to run a "Production Team"
of seven engineers, the group that became Google's SRE team ([Google SRE book,
Introduction](https://sre.google/sre-book/introduction/)).

**DORA.** The research on change approval that this lesson uses, from the DevOps Research and Assessment (DORA)
program, has named people behind it. Three of DORA's founders, Nicole Forsgren, Jez Humble and Gene Kim, wrote
the book *Accelerate: The Science of Lean Software and DevOps* on it, and Google acquired DORA, announced on
December 20, 2018 ([DORA, "DORA joins Google Cloud"](https://dora.dev/news/dora-joins-google-cloud/)).

**Where it's used today.** SP 800-53 is NIST's catalog of security and privacy controls "for information systems
and organizations", and configuration change control is one of them, control CM-3 ([NIST SP 800-53 Rev.
5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final)). ITIL's three types of change, standard, normal and
emergency, are the names IT service management uses ([Atlassian, IT change
management](https://www.atlassian.com/itsm/change-management)). Large software companies automate the gate:
Meta gated changes during its winter 2023 code freeze with a model that scores each change's risk (Mockus,
Abreu et al., 2025), and Google's SRE Workbook publishes an example policy that halts changes when a service
has spent its error budget ([Google SRE Workbook, Example Error Budget
Policy](https://sre.google/workbook/error-budget-policy/)).

**Where this lesson fits.** This is the primer of `ops-change`, the IT operations module after `ops-runbooks`
and before `ops-oncall`; the loop in "The big picture" below shows all six. It teaches the ideas: why changes
cause outages, change control as NIST describes it, the change request and its states, the three kinds of
change, risk and who approves, freezes, and how to measure whether changes go well. `chg-reading-window` then
takes one change window apart, and the labs from `chg-window-request` to `chg-troubleshooting` carry changes out
on a live network.

## Before you start

- `rb-primer`: runbooks, and the drain-and-restore workflow from `ops-runbooks`, the module before this one.
  A standard change in this module is that workflow, approved once.
- `gitops-primer` and `gitops-repo`: a change as a reviewed diff on a protected branch. This module wraps that
  diff in a change request and doesn't teach the review again.
- `cicd-primer` and `cicd-pipe-rollback`: the pipeline that deploys a merged change, and a rollback done by
  reverting the commit and letting the pipeline apply it.
- `sot-primer`: NetBox as the source of truth. The change labs read who depends on a router from it.
- `slo-primer`: service level objectives and the error budget. This lesson uses the budget as a gate for
  changes and doesn't teach it.
- Basic routing: that Open Shortest Path First (OSPF) picks paths inside a network, and the Border Gateway
  Protocol (BGP) exchanges routes between networks. The examples use both; the next lesson explains the commands.

## The big picture

This module is the third of six in IT operations, and each module hands the next one something. The loop
below is the area's map; this lesson is the "change" box.

```show
title: "The operations loop: where change management sits"
text: "Six modules on one network, Copperleaf Outfitters' small online shop. Each hands the next one something, and the last feeds back into the first."
simplifies: "Module ids and the one thing each hands on; each module's primer has the same loop."
scene:
  type: lanes
  from: "labs/areas.yaml: the itops area's modules, in order"
  lanes: [{mod: module}, {out: hands on}]
  slots: [{docs: ops-docs}, {rb: ops-runbooks}, {chg: ops-change}, {oncall: ops-oncall}, {inc: ops-incident}, {pm: ops-postmortem}]
simulate:
  - caption: "ops-docs: know what you run. The network is documented from what is really running, in NetBox, with who owns each service and what it depends on."
    pins: {now: docs}
    mark: {mod.docs: {text: know what you run, tone: info}, out.docs: {text: "NetBox, dependencies", tone: ok}}
  - caption: "ops-runbooks: written procedures for routine work, some of them then automated, such as draining a router before maintenance."
    pins: {now: rb}
    mark: {mod.rb: {text: write the procedures, tone: info}, out.rb: {text: "runbooks, workflows", tone: ok}}
  - caption: "ops-change, this module: change the live network safely. It uses NetBox for the blast radius and a runbook for the standard change."
    pins: {now: chg}
    mark: {mod.chg: {text: change it safely, tone: warn}, out.chg: {text: change records, tone: ok}}
  - caption: "ops-oncall: when something breaks anyway, who gets the page, and who if they don't answer."
    pins: {now: oncall}
    mark: {mod.oncall: {text: who gets the page, tone: info}, out.oncall: {text: "a person, paged", tone: ok}}
  - caption: "ops-incident: run the response. The change records are among the first things a responder reads: what changed just before this?"
    pins: {now: inc}
    mark: {mod.inc: {text: run the response, tone: info}, out.inc: {text: an incident record, tone: ok}}
  - caption: "ops-postmortem: learn from it, without blame. Its actions go back to the start: fix a document, update a runbook, add a check to the change process."
    pins: {now: pm}
    mark: {mod.pm: {text: learn from it, tone: info}, out.pm: {text: "to docs, runbooks", tone: ok}}
```

```mermaid
flowchart LR
  D["ops-docs<br/>know what you run"] --> R["ops-runbooks<br/>write the procedures"]
  R --> C["ops-change<br/>change it safely"]
  C --> O["ops-oncall<br/>who gets the page"]
  O --> I["ops-incident<br/>run the response"]
  I --> P["ops-postmortem<br/>learn from it"]
  P -->|"actions: docs fixed, runbooks updated, checks added"| D
```

The labs of this module use one small company. **Copperleaf Outfitters** sells outdoor gear online. Its
network has two Internet edges, `edge1` and `edge2`, each with an external Border Gateway Protocol (eBGP)
session to its own provider, `isp1` or `isp2`, and an internal BGP (iBGP) session between them. Two site cores,
`core1` and `core2`, run Open Shortest Path First (OSPF) in area 0. The shop itself is `web1` and `web2`. Two
customer machines, `cust1` and `cust2`, probe the shop from the Internet side all the time, so every lab can
say what a customer saw.

Change requests are issues in the lab's Gitea, opened from an issue form. NetBox is the source of truth. A
pipeline deploys merged changes, and during a freeze it refuses all but emergency ones. Two colleagues matter
most here: **sam**, a network engineer who reviews, and **priya**, the shop's service owner, who approves. Two
more appear in the labs: lee, the IT operations manager, and jo, who works on the network with sam.

## Concepts for this lesson

- **Change.** Anything done on purpose that alters how the running system behaves: configuration, software,
  hardware, cabling.
- **Change request.** The written record of one change: why, what, the risk, the plan, the way back and who
  approved it. Here, a Gitea issue numbered like `CHG-1001`.
- **Change control.** The agreed process every controlled change goes through, from request to close.
- **Change advisory board (CAB), configuration control board (CCB).** The group, often two or more people,
  that reviews and approves changes. The two names mean the same job.
- **Blast radius.** Everything a change could hurt if it goes wrong: the devices it touches and the services
  that depend on them.
- **Change window.** The agreed time in which a change is carried out, chosen so that a problem hurts the
  fewest people. The next lesson, `chg-reading-window`, takes one apart.
- **Pre-check and post-check.** The same measurements of the network, taken just before the work and again
  after it, so the two can be compared.
- **Drain.** Moving traffic off a router before working on it, while it still forwards. To **restore** is to
  undo the drain.
- **Freeze.** A period when only urgent fixes may be made.
- **Rollback.** Putting the system back the way it was before the change.
- **Rollback trigger.** A measured condition, written before the change, that means "undo it now".
- **Change gate.** The pipeline's first step, a program that refuses a deploy whose change request isn't
  open and approved.
- **Risk matrix.** A table that turns two answers, how likely a change is to go wrong and how much harm it
  would do, into one level of risk.
- **Segregation of duties.** The rule that a change is approved by someone other than the person who wrote it.
- **DORA.** The DevOps Research and Assessment program, which studies how teams deliver software and publishes
  metrics for it. This lesson uses its findings on approval and its metrics for changes that go wrong.

## Why changes cause most outages

Google's Site Reliability Engineering (SRE) book puts it in one line: "roughly 70% of outages are due to
changes in a live system." That isn't because engineers are careless. A running network is the one place
where everything is real at once: real traffic, real neighbors, the exact software version, a cable nobody
documented. A test bench has only what someone thought to put on it. So the moment of change is the moment a
wrong assumption meets reality.

Picture Copperleaf on a Friday afternoon. sam wants to tidy a route filter on `edge1`. It looks harmless, he
has done it before, and he types it straight in. The filter is right for `isp1` but also matches a prefix the
shop uses for its payment provider. Nothing on `edge1` looks wrong. Customers can browse but not pay, and the
first anyone hears of it is an angry email an hour later. Nobody knew a change had been made, so nobody
looked at it first.

The SRE book doesn't answer this with "change less". It names three practices, done with automation:
"Implementing progressive rollouts", "Quickly and accurately detecting problems", and "Rolling back changes
safely when problems arise". Change management adds the human half. Write the change down so others know it
happened. Have someone else read it. Decide before you start what "going wrong" looks like, and how you
would undo it.

Why automation, and not just more careful people? The book gives the reason in the same passage: "By removing
humans from the loop, these practices avoid the normal problems of fatigue, familiarity/contempt, and
inattention to highly repetitive tasks", and so "both release velocity and safety increase" ([Google SRE book,
Introduction](https://sre.google/sre-book/introduction/)). sam's Friday filter fits the list: a task he had
done before, typed by hand, with nobody and nothing checking it.

Read the 70 % for what it is. The book states it as what "SRE has found": one company's experience, and the
introduction cites no study behind it.

```show
title: "Three practices against the 70 %"
text: "The SRE book's three automation practices for changes to a live system, and what each would have done for sam's Friday filter."
simplifies: "The book lists the practices in one sentence; the Copperleaf column is this lesson's example, not a run."
scene:
  type: lanes
  from: "Google SRE book, Introduction, \"Change Management\""
  lanes: [{sre: SRE practice}, {cl: "sam's filter"}]
  slots: [{roll: progressive rollout}, {det: detect quickly}, {back: roll back safely}]
simulate:
  - caption: "A progressive rollout puts a change on a small part of the system first. One edge at a time: had the filter gone to edge1 alone, edge2 still carried payments."
    pins: {now: roll}
    mark: {sre.roll: {text: a small part first, tone: info}, cl.roll: {text: "edge1 alone, edge2 safe", tone: ok}}
  - caption: "Detecting quickly needs a measurement that sees what customers see. A probe that pays, not one that only loads the home page, would have failed within minutes."
    pins: {now: det}
    mark: {sre.det: {text: measure what users see, tone: info}, cl.det: {text: a probe that pays, tone: ok}}
  - caption: "Rolling back safely needs the old state known and a way back ready. The filter was typed in, so nobody had the old one written down."
    pins: {now: back}
    mark: {sre.back: {text: a known way back, tone: info}, cl.back: {text: "typed in: no old copy", tone: bad}}
```

```quiz
question: "A team reads that most outages follow changes and decides to make fewer, bigger changes, once a month. What does the SRE book's advice suggest instead?"
choices:
  - text: "Keep changing, but roll each change out progressively, detect problems quickly, and keep a safe way back"
    correct: true
    why: "The book answers the risk of change with how changes are made, not with fewer of them."
  - text: "Fewer changes is right: each one is a risk, so batching them lowers the risk"
    why: "A big batch puts many changes in one window; when it breaks, it is harder to tell which one did it, and harder to undo just that one."
  - text: "Test every change in a lab so well that the live network never breaks"
    why: "The 70 % are changes to a live system; a test bench never has everything the live network has, so detection and rollback are still needed."
```

## Change control as NIST describes it

The National Institute of Standards and Technology (NIST) writes public guides for running systems safely, and
two of them describe change control in plain terms. Special Publication (SP) 800-53 is a catalog of
controls. Its control CM-3, "Configuration Change Control", asks an organization to decide which kinds of
change are controlled, to "review proposed configuration-controlled changes" and "approve or disapprove
such changes", to document the decisions, implement the approved changes, keep records of them, and
"Monitor and review" the work. CM-4, "Impact Analyses", asks that changes be analyzed "prior to change
implementation".

An enhancement, CM-3(1), goes further: automated mechanisms that "Prohibit changes to the system until
designated approvals are received". A pipeline that won't deploy without the approval is that rule done by a
machine.

The other document is SP 800-128, and the two are meant to be read together. Its abstract says its
configuration management concepts "provide supporting information for NIST SP 800-53" ([NIST CSRC, SP
800-128](https://csrc.nist.gov/pubs/sp/800/128/upd1/final)). SP 800-53 lists the controls; SP 800-128 is the
companion guide that explains the configuration management behind them.

SP 800-128 spells the process out as nine steps (§3.3.2). In its own words, changes "are formally requested,
evaluated for their security impact, tested for effectiveness, and approved before the changes are
implemented". The steps, with what each becomes in the labs:

```show
title: "Nine steps from request to close"
text: "SP 800-128 §3.3.2's configuration change control process, and what each step is at Copperleaf."
simplifies: "Step names shortened. The guide notes that the steps and their rigor vary with an organization's risk tolerance."
scene: {type: table, from: "NIST SP 800-128 (2011, updated 2019), §3.3.2"}
tables:
  "SP 800-128 §3.3.2":
    columns: [step, in plain words, at Copperleaf]
    rows:
      - [i. request, someone asks for a change, a Gitea issue from the form]
      - [ii. record, it enters the process, it gets a number: CHG-1001]
      - ["iii. controlled?", "exempt or pre-approved?", "standard change: no review"]
      - [iv. impact analysis, "what could it affect?", blast radius from NetBox]
      - [v. test, confirm the impacts, "pipeline checks, pre-check"]
      - [vi. approve, usually the board, "sam reviews, priya approves"]
      - [vii. implement, authorized staff make it, in the window via the pipeline]
      - [viii. verify, "implemented correctly?", post-check against pre-check]
      - [ix. close out, only after verify, closed with its outcome]
simulate:
  - caption: "A change starts as a request from anyone: a user, the help desk, a vendor's patch. It enters the process only when it is recorded, here as a numbered issue."
    mark: {"SP 800-128 §3.3.2": {i. request: info, ii. record: info}}
  - caption: "Step iii asks whether the change needs control at all. A pre-approved kind goes straight on, noted on the request. Every other kind gets the full path."
    mark: {"SP 800-128 §3.3.2": {i. request: null, ii. record: null, "iii. controlled?": warn}}
  - caption: "Analyze, then test: what could the change affect, and do the tests confirm it? This is CM-4's impact analysis, done before anyone approves."
    mark: {"SP 800-128 §3.3.2": {"iii. controlled?": null, iv. impact analysis: info, v. test: info}}
  - caption: "Approval is usually the board's. At Copperleaf the board is small: sam's review and priya's label chg:approved."
    mark: {"SP 800-128 §3.3.2": {iv. impact analysis: null, v. test: null, vi. approve: ok}}
  - caption: "Implement and verify. The guide is firm: a change request is not closed until it has been confirmed that the change was deployed without issues."
    mark: {"SP 800-128 §3.3.2": {vi. approve: null, vii. implement: info, viii. verify: warn}}
  - caption: "Only then is it closed out. The record stays: the next incident responder will ask what changed."
    mark: {"SP 800-128 §3.3.2": {vii. implement: null, viii. verify: null, ix. close out: ok}}
```

Two things in this list are easy to skip and expensive to skip. **Impact analysis before approval** means
the reviewer sees the risk, not just the diff: SP 800-128 §3.3.3 includes a change that "may also affect
other systems or system components that depend on the function or component being changed". **Verify before
close** means "it applied without errors" is not the end: the system has to be shown to do what it did
before, plus the change.

The group that approves goes by two names. SP 800-53 says change processes include "Configuration Control
Boards or Change Advisory Boards that review and approve proposed changes". SP 800-128 §2.3.3 describes the
configuration control board as "typically consisting of two or more individuals" with "the collective
responsibility and authority to review and approve changes", and adds that it "may be less formal for
systems which have limited size, scope, and criticality". A five-person shop doesn't need a weekly meeting.
It needs a second pair of eyes and someone who owns the service saying yes.

<details class="deeper"><summary>Going deeper: how small a board may be</summary>

SP 800-128 is flexible about the board's size and firm about one thing. "Low-impact and/or small, uncomplicated
systems" may have a board of "as few as two members (typically the system owner and the SSO)", the system
security officer; high-impact and complex systems may need at least three. Whatever the size, it says, best
practice requires that changes "be vetted by at least one authorized individual who is independent of the
requestor", so that administrators and developers can't make changes on their own authority. That is
separation of duties, and it is the part of the board a small team must keep. At Copperleaf it is built into
Git: `main` takes no direct pushes and needs one approval from someone other than the author.

</details>

```quiz
question: "sam's change applied cleanly: the pipeline job is green and FRR accepted every line. He wants to close CHG-1001. What does SP 800-128 say is still missing?"
choices:
  - text: "Verification that the change was implemented correctly and the system works without issues, such as a post-check compared with the pre-check"
    correct: true
    why: "Step viii comes before closing out: a change request isn't closed until the change is confirmed to have been deployed without issues."
  - text: "Nothing: a clean apply is the verification"
    why: "A clean apply only shows the routers accepted the text. A filter that drops the payment prefix also applies cleanly."
  - text: "A second approval from the board after the change"
    why: "The approval comes before implementation (step vi); after the change the step is verification."
```

## A change request and its states

A **change request** is a form that makes the author answer the questions a reviewer would ask. SP 800-128's
sample change request (its Appendix E) lists the change's description and justification, its urgency, the
components to be changed, the "Other System Components, CIs, or Systems to Be Affected by Change", the
expected impact, the "Expected Impact of Not Doing Change", and a work plan "including change
implementation date, deliverables, and back-out plan". A back-out plan is the rollback, written before the
work starts.

Copperleaf's Gitea issue form for changes asks for the same in network terms. Each field is required, so the
form can't be sent with one left empty. (UTC is Coordinated Universal Time, the clock the routers and logs keep.)

| Field | The question it makes the author answer | Example from CHG-1001 |
|---|---|---|
| Why | What problem does this solve, and what happens if we don't? | `core2`'s uplink moves to a new port before the old one is retired |
| What changes | Which routers or services, and what on each? | the link's addresses and OSPF settings move to the new port on both routers |
| Risk | What could go wrong, how likely, how easily undone? | a cabling mistake isolates `core2` |
| Blast radius | Which services depend on what we touch? | read from NetBox: the services whose dependencies include `core2` |
| Window | When does it run, start and end, in UTC? | one hour outside the shop's busy hours |
| Plan | What exactly is done, in what order? | drain `core2`, move the link, restart, restore |
| Pre-check | What must be true before we start? | both OSPF neighbors up, both ISP sessions up, probes clean |
| Rollback trigger | What measured condition makes us undo it? | written before the change, with a metric and a threshold |
| Rollback plan | How exactly do we undo it? | revert the commit through the pipeline |
| Post-check | How do we show it worked? | the pre-check again, compared with the first one |
| Communication | Who is told, before and after? | priya, as the shop's owner |

Once written, a request moves through **states**. A state says what is true about the change right now, and
who acts next. The labs use these eight:

```show
title: "CHG-1001, from draft to an outcome"
text: "A change request's states, one at a time. Each says what is true now and who moves it on. The last three are the possible endings."
simplifies: "The module's eight states; real trackers name them differently. A request can also go back from review to draft, which is left out here."
scene: {type: table, from: "ops/tracker labels: configs-src/window/tracker/README.md and git.sh"}
tables:
  CHG-1001:
    columns: [state, who moves it on, what is true]
    rows:
      - [draft, the requester, fields being written]
      - [review, "sam, the reviewer", questions answered in comments]
      - [approved, "priya, service owner", label chg:approved set]
      - [scheduled, the requester, a window outside any freeze]
      - [in progress, the implementer, "window open, trigger watched"]
      - [done, the implementer, post-check matches the plan]
      - [rolled back, the implementer, "trigger fired, change undone"]
      - [failed, the implementer, not done and not cleanly undone]
simulate:
  - caption: "Draft: the requester fills in the form. Nothing is decided yet, and nobody else needs to act."
    mark: {CHG-1001: {draft: info}}
  - caption: "Review: sam reads the plan and asks questions in the issue's comments. In the first lab he asks for a rollback trigger that can be measured."
    mark: {CHG-1001: {draft: null, review: info}}
  - caption: "Approved: priya, who owns the shop, accepts the risk and sets the label chg:approved. The change may now be scheduled."
    mark: {CHG-1001: {review: null, approved: ok}}
  - caption: "Scheduled: the change gets its window, a time when a problem hurts fewest customers, and outside any freeze."
    mark: {CHG-1001: {approved: null, scheduled: info}}
  - caption: "In progress: the window is open. The implementer works through the plan while the customer probes and the trigger are watched."
    mark: {CHG-1001: {scheduled: null, in progress: warn}}
  - caption: "One ending, done: the post-check matches the pre-check except for the intended change."
    mark: {CHG-1001: {in progress: null, done: ok}}
  - caption: "Another, rolled back: the trigger fired and the change was undone. That is the process working, not failing: the way back was ready."
    mark: {CHG-1001: {done: null, rolled back: warn}}
  - caption: "The worst, failed: the change neither worked nor came cleanly back out. It needs a follow-up, and often an incident."
    mark: {CHG-1001: {rolled back: null, failed: bad}}
```

Why three endings and not "worked" or "didn't"? Because they ask for different follow-ups. A **rolled back**
change cost a window but no lasting harm. Its request closes with what was learned, and another try is a new
request. A **failed** change left the network in a state nobody planned. Keeping them apart in the record is
also what lets a team measure how its changes go, in the last section.

<details class="deeper"><summary>Going deeper: the states as labels in the lab's tracker</summary>

In `ops/tracker` the states are not a field but labels, and only some states have one. Before approval a request
is an open issue labeled `change` and nothing more: draft and review are what its comments say. priya's
`chg:approved` (or the standard template's `chg:standard`, or `chg:emergency`) is what the pipeline's gate
looks for; `chg:in-progress` marks the open window; and the request closes with exactly one of `chg:done`,
`chg:rolled-back` or `chg:failed`. An emergency change gets one more, `chg:reviewed`, when sam has looked at it
afterward. Labels are cheap to search, which is what the change fail rate needs: count the closed requests
with `chg:rolled-back` or `chg:failed`, divide by all closed ones.

</details>

```quiz
question: "During CHG-1001's window the customer probe crosses the rollback trigger. The implementer reverts through the pipeline, and the post-check matches the pre-check. Which state does the request close in?"
choices:
  - text: "Rolled back"
    correct: true
    why: "The trigger fired and the change was undone cleanly: the network is back at its pre-check state."
  - text: "Failed"
    why: "Failed is for a change that neither worked nor came cleanly out. This one came cleanly out."
  - text: "Done, since the network is healthy again"
    why: "Done means the intended change is in place. Here it isn't: it was undone."
```

## Three kinds of change: standard, normal, emergency

Not every change deserves the same ceremony. Moving a link on a core router and draining a router the way a
tested runbook says are different risks, and a process that treats them alike will be skipped for the small
ones. So changes come in three kinds. Each is described here in plain words; the paragraph after the three
definitions shows where the names come from.

A **standard change** is a routine change done the same way every time from a runbook, approved once as a
kind, not each time. SP 800-128 calls these "preapproved (i.e., changes that are not sent to the CCB for
approval)", and adds that "Preapproved changes are still tested and documented prior to implementation".

At Copperleaf, the drain-and-restore of a router, done by the automated workflow from `ops-runbooks`, becomes one
in `chg-window-standard`. Each use still gets a change request, from a template that links the runbook.

A **normal change** is everything else that is planned: it gets the full path of review, approval and a
window. CHG-1001 is one.

An **emergency change** is made during an incident, when the full process would take longer than the
outage can wait. SP 800-128 calls it an "unscheduled (emergency) change". Even then, "unscheduled changes are
still managed and controlled", and they are "reviewed/resolved by the CCB as soon as is practical after".
The guide also asks for "Requirements for retroactive analysis, testing, and approval" of such changes. In
the labs that means an emergency change request linked to its incident and reviewed afterward.

The same three names are the ones IT service management uses. ITIL, the framework of practices for running IT
services that the Introduction describes, "defines three types of changes":
standard, normal and emergency. Atlassian's guide to it gives a network example of the standard kind:
"Replacing a failing router with an identical working router is a standard change", because its process "has
already gone through change management's risk assessment and approval process once" ([Atlassian, IT change
management](https://www.atlassian.com/itsm/change-management)).

```show
title: "Three kinds of change"
text: "Who approves each kind, when it is reviewed, and what is recorded."
simplifies: "SP 800-128 says preapproved and unscheduled (emergency); normal is this module's name for the rest."
scene:
  type: lanes
  from: "NIST SP 800-128 §3.1.1 (preapproved changes) and §3.3.2 (unscheduled changes)"
  lanes: [{std: standard}, {nrm: normal}, {emg: emergency}]
  slots: [{when: used for}, {who: approved}, {rec: recorded}]
simulate:
  - caption: "Standard: a routine change done from a runbook. The kind is approved once, ahead of time, so each use goes straight to its window."
    pins: {now: when}
    mark: {std.when: {text: "routine, from a runbook", tone: ok}, std.who: {text: "once, as a kind", tone: ok}, std.rec: {text: "tested and recorded", tone: info}}
  - caption: "Normal: anything planned that isn't standard. Reviewed and approved one by one, before the work."
    pins: {now: who}
    mark: {nrm.when: {text: "planned, not routine", tone: info}, nrm.who: {text: "each one, before", tone: info}, nrm.rec: {text: the full request, tone: info}}
  - caption: "Emergency: made during an incident because waiting costs more. Still recorded; reviewed by the board as soon as practical afterward."
    pins: {now: rec}
    mark: {emg.when: {text: during an incident, tone: warn}, emg.who: {text: expedited, tone: warn}, emg.rec: {text: reviewed afterward, tone: warn}}
```

The danger with standard changes is drift: a change that was safe as a kind stops being safe when the
network around it changes. That is why the runbook it uses carries an owner and a last-tested date, as
`rb-primer` explains. The danger with emergency changes is that "it's an emergency" becomes a way around
review. The after-the-fact review is what stops that.

```quiz
question: "Draining edge2 with the tested workflow is a standard change at Copperleaf. sam wants to drain edge2 and, in the same window, change its BGP policy. Which kind of change is that?"
choices:
  - text: "Normal: the policy change isn't the pre-approved kind, so the whole change gets a review and an approval"
    correct: true
    why: "Pre-approval covers one routine kind of change done the documented way; adding other work makes it a different change."
  - text: "Standard, because the drain is standard"
    why: "The policy change wasn't approved as a kind. Riding it along with a standard change skips its review."
  - text: "Emergency, because edge2 is drained during it"
    why: "Emergency means made during an incident because waiting costs more. A planned window isn't one."
```

## Risk and blast radius

A reviewer's main question is: how bad would it be if this went wrong? SP 800-128 §3.3.3 frames it as a
risk assessment that weighs "the likelihood" and "the impact". The change request asks for three things,
because together they decide how careful to be:

- **Impact.** If it goes wrong, who is hurt and how much? A change on `core2` can cut off the shop; a change
  to a login banner can't.
- **Likelihood.** How likely is it to go wrong? Something done often, with a tested runbook, is less likely
  to fail than a first-time change to BGP policy.
- **Reversibility.** If it does go wrong, how quickly and surely can it be undone? A configuration line that
  a revert removes in a minute is reversible. A software upgrade that rewrites a disk may not be. A
  change you can undo quickly makes a high impact tolerable; one you can't undo makes even a small impact
  serious. SP 800-128 lists "Requirements for rollback of changes in the event that problems occur" among
  what change procedures must contain.

The **impact** needs a list of what depends on the thing being changed, which nobody remembers correctly.
That is what `ops-docs` built. Each service in Copperleaf's NetBox carries a custom field, `depends_on`,
listing the devices it needs. The **blast radius** of a change on `core2` is every service whose
`depends_on` includes `core2`, and in the labs the learner reads it from NetBox rather than from memory.

```show
title: "Blast radius: what depends on core2"
text: "From the device being changed outward: what it carries, and who is behind that. In the lab, the list comes from the services whose depends_on includes core2."
simplifies: "NetBox holds two shop services, one on web1 and one on web2, each with depends_on [core1, core2, edge1, edge2]; drawn here as one. The customers are not in NetBox: they are the people the service is for."
scene:
  type: tree
  layout: outline
  from: "configs-src/window/copperleaf-netbox.yml: the shop services, depends_on, contacts"
  nodes:
    - {id: c2, label: "core2: to be changed"}
    - {id: osp, label: OSPF paths via core2, parent: c2}
    - {id: edges, label: "edge1, edge2 to the ISPs", parent: osp}
    - {id: webs, label: "web1, web2: the shop", parent: osp}
    - {id: shop, label: "the shop's service", parent: webs}
    - {id: cust, label: "cust1, cust2: customers", parent: shop}
    - {id: owner, label: "priya, its owner", parent: shop}
simulate:
  - caption: "Start at the device the change touches: core2."
    mark: {c2: {text: changed, tone: warn}}
  - caption: "What does core2 carry? OSPF paths between the edges and the shop's servers."
    mark: {osp: warn, edges: info, webs: info}
  - caption: "Which services depend on those? The shop's service lists core2 in depends_on, so it is inside the blast radius."
    mark: {shop: {text: depends_on core2, tone: bad}}
  - caption: "Behind the service are people: the customers who would see errors, and priya, who owns it and must accept the risk."
    mark: {cust: {text: would see errors, tone: bad}, owner: {text: approves the risk, tone: info}}
```

The point isn't the drawing; it's where the list comes from. If the dependency list is a document someone
wrote last year, the blast radius is a guess. If it lives in the source of truth and the docs are checked
against the running network, as `ops-docs` does, the reviewer can trust it.

```quiz
question: "Two changes: A adds one route filter line on edge1, undone by a revert in a minute. B upgrades core2's software, and going back means reinstalling the old image. Both have the shop in their blast radius. Which needs more care, and why?"
choices:
  - text: "B: the impact is similar, but B is much harder to undo, so a mistake lasts longer"
    correct: true
    why: "Reversibility changes how long a problem lasts; with the same impact, the change that is slow to undo is the riskier one."
  - text: "A: a route filter can drop customer prefixes, an upgrade can't"
    why: "Both can cut the shop off; the question was what differs, and that is how easily each is undone."
  - text: "Neither: the blast radius is the same, so the risk is the same"
    why: "Blast radius is the impact side only. Likelihood and reversibility are the other two."
```

## From risk to the approval it needs

Copperleaf's change form asks for the risk as one word, low, medium or high, and its hint says what the word
must hold: "Impact if it goes wrong, how likely that is, and how easily it is undone, together." Three
questions in one word are hard to answer the same way twice. The word decides how much attention the change
gets, so it helps to write down how the answer is reached.

The usual tool is a **risk matrix**: likelihood down one side, impact along the other, and a level in every
cell. NIST SP 800-30 Rev. 1, the guide for conducting risk assessments, prints one as Table I-2, "Level of risk
(combination of likelihood and impact)", with five steps on each side, from very low to very high. Its appendix
says the scales "can be used as a starting point" and tailored: Copperleaf's form uses three steps, not five.

```show
title: "A risk matrix: likelihood against impact"
text: "Part of NIST SP 800-30 Rev. 1, Table I-2: three of its five likelihood rows, and the level of risk where each meets an impact."
simplifies: "Three likelihood rows of five (very high and very low left out) and four impact columns of five (very low left out). The card's rows are copied from the table, not changed."
scene: {type: table, from: "NIST SP 800-30 Rev. 1 (2012), Appendix I, Table I-2"}
tables:
  "level of risk":
    columns: [likelihood, low impact, moderate impact, high impact, very high impact]
    rows:
      - [high, low, moderate, high, very high]
      - [moderate, low, moderate, moderate, high]
      - [low, low, low, low, moderate]
simulate:
  - caption: "Read across a row: the likelihood stays the same, the impact grows. A moderate-likelihood change goes from low to high risk as the harm it could do grows."
    mark: {"level of risk": {moderate: info}}
  - caption: "A routine change done with a tested runbook: low likelihood. Even with a high impact, the table calls the risk low."
    mark: {"level of risk": {moderate: null, low: {high impact: ok}}}
  - caption: "A first-time change on a router the whole shop depends on: moderate likelihood, high impact. Moderate risk."
    mark: {"level of risk": {low: null, moderate: {high impact: warn}}}
  - caption: "Likely to go wrong and able to hurt badly: the top of the table. This is the change that earns the most care, or a different plan."
    mark: {"level of risk": {moderate: null, high: {very high impact: bad}}}
```

The matrix has two sides, and the form asks three questions. Reversibility has no axis of its own; the simplest
way to count it is as part of the impact, since a mistake that takes an hour to undo hurts more customers than
the same mistake undone in a minute.

What is a level for? It decides how much process a change gets. SP 800-128 says its change control process "may
have different steps and levels of rigor depending on organizational risk tolerance", and DORA lists treating
all changes equally as a pitfall (next section).

<details class="deeper"><summary>Going deeper: from a level to an approval path</summary>

A team writes down what each level asks for, so nobody argues it change by change. One way a small team might
write it, as an example and not any standard: a low change needs one reviewer; a medium one also needs the
service owner's approval and a window outside busy hours; a high one also needs a rehearsal, or a progressive
rollout with one edge first and a wait before the second. The standard kind sits below all three: approved
once, with no review each time. Copperleaf's own rule is simpler. Every normal change gets sam's review and
priya's approval, whatever its level, and the level tells them where to look hardest. Both are fine; what
matters is that the rule is written, so that the level a requester picks has a consequence they can predict.

</details>

A level is a guess made before the work. CHG-1003 in `chg-window-standard` is a description change, and priya
approved it with "Low risk: a description." It took `web2` off the shop. The trigger and the post-check are
there for the changes the matrix calls low, too.

<details class="deeper"><summary>Going deeper: the whole of Table I-2</summary>

SP 800-30's full table, rows for likelihood, columns for the level of impact:

| Likelihood | Very low | Low | Moderate | High | Very high |
|---|---|---|---|---|---|
| Very high | very low | low | moderate | high | very high |
| High | very low | low | moderate | high | very high |
| Moderate | very low | low | moderate | moderate | high |
| Low | very low | low | low | low | moderate |
| Very low | very low | very low | very low | low | low |

Two things stand out. The risk is never higher than the impact: likelihood can only pull it down. And the
table is lopsided on purpose: a very high impact stays at least low even when it is very unlikely. The
publication says, in its discussion of Task 2-6, that the risk level "is typically not higher than the impact
level", and that many moderate risks together can add up to a higher one. A change window that stacks
several moderate changes is that case.

</details>

```quiz
question: "CHG-1003 changes an interface description on core2. The form says low risk, and priya approves it as 'Low risk: a description.' After the merge, web2 stops answering. What does this say about risk levels?"
choices:
  - text: "A level is an estimate made before the work; it sets how much review a change gets, not whether it can fail, so even low changes keep a trigger and a post-check"
    correct: true
    why: "The matrix ranks changes for attention. What catches the one the estimate got wrong is the measurement during and after the window."
  - text: "The matrix is useless, so the team should stop rating risk"
    why: "Without a level, every change gets the same attention, which DORA lists as a pitfall. The rating was wrong once; the fix is to look at why, not to drop it."
  - text: "Description changes should be rated high from now on"
    why: "That would put most of the review effort on changes that almost never break. One surprise is a question for the postmortem: what did the description change touch that nobody expected?"
```

## Who approves: what DORA found about heavyweight boards

The obvious answer to a bad change is more approval: send every change to a board that meets each week. DORA's
guide to the capability it calls **Streamlining change approval** looked at exactly that. It notes that change
processes often include approvals from external reviewers or change approval boards, and its finding is blunt:
"these approaches have a negative impact on software delivery performance". It also reports that "no evidence
was found" that a more formal, external review process went with a lower change fail rate.

The board exists for good reasons, and the guide names them: "decreasing the risk of making changes, and
satisfying regulatory requirements", one of which is segregation of duties, so that "no individual has
end-to-end control over a process". Traditionally both were met by approval from people outside the team, "a
change advisory board (CAB) or a senior manager". The finding that this doesn't pay comes from DORA's "2019
State of DevOps Report" ([DORA, Streamlining change
approval](https://dora.dev/capabilities/streamlining-change-approval/)).

Why would more approval not make changes safer? The guide's reasoning: heavyweight approaches "tend to slow down
the delivery process leading to the release of larger batches less frequently". A change that waits a week waits with
others, and they go out together: harder to review, to test and to undo. The guide says its research supported
that chain.

What it recommends instead keeps the control and moves it:

- **Peer review** for segregation of duties, the rule that a change is approved by someone other than its
  author. At Copperleaf, `main` in `netops/network` is protected: no direct push, and one approval from someone
  other than the author before a merge.
- **Automation** that finds problems soon after a change is committed: tests, the pipeline's checks, and
  monitoring. At Copperleaf, `change-gate.py` refuses a deploy without an approved change request or during a
  freeze, and the probes and `chg-watch` see what customers see.
- **A different job for the board**: not approving each change, but looking at the process itself, which the
  guide calls "strategic".

None of this contradicts NIST: CM-3 asks for review and approval, not for a weekly meeting.

ITIL has moved the same way. Its fourth edition calls the practice "change enablement", a name chosen because
"change control" sounded to many teams like bureaucracy (the Introduction tells the story). Atlassian's
guide notes that a low-risk normal change "can be approved on a quicker timeline by a designated change
authority or via automated checks and peer review", close to what DORA recommends ([Atlassian, IT change
management](https://www.atlassian.com/itsm/change-management)).

```show
title: "The same change, two approval paths"
text: "A change through a weekly board, and the same change through peer review and automated gates, as DORA describes them."
simplifies: "The order of events only, no times from a run. The lower row is Copperleaf's path: the protected main branch and the pipeline's change gate."
scene:
  type: lanes
  from: "dora.dev Streamlining change approval; configs-src/window git.sh, change-gate.py"
  lanes: [{cab: weekly board}, {peer: "peer + gates"}]
  slots: [{write: written}, {wait: waits}, {appr: approved}, {ship: deployed}]
simulate:
  - caption: "Both start the same way: the change is written up, with its risk, plan and rollback."
    pins: {now: write}
    mark: {cab.write: {text: request written, tone: info}, peer.write: {text: request written, tone: info}}
  - caption: "The board's change waits for the next meeting, and other changes pile up behind it. The peer-reviewed one goes to a reviewer at once."
    pins: {now: wait}
    mark: {cab.wait: {text: until the meeting, tone: warn}, peer.wait: {text: a reviewer reads it, tone: ok}}
  - caption: "Approval. The board approves the week's batch. sam approves one pull request, and priya accepts the risk for her service."
    pins: {now: appr}
    mark: {cab.appr: {text: approved as a batch, tone: warn}, peer.appr: {text: "one change, approved", tone: ok}}
  - caption: "Deploy. The batch goes out together, so a failure is hard to pin on one change. The single change passes the change gate and goes alone."
    pins: {now: ship}
    mark: {cab.ship: {text: many at once, tone: bad}, peer.ship: {text: "gate passed, alone", tone: ok}}
```

<details class="deeper"><summary>Going deeper: the pitfalls DORA lists</summary>

Its list of pitfalls reads like a warning label. "Reliance on a centralized Change Approval Board (CAB) to
catch errors" introduces delay. "Treating all changes equally" spends the same effort on a description as on
BGP policy. And "responding to problems by adding more process" makes it worse, because that "drives up lead
times and batch sizes". The guide's advice for the moment after an outage is to "invest in making it quicker
and safer to make changes".

</details>

<details class="deeper"><summary>Going deeper: what "no evidence was found" does and doesn't say</summary>

DORA's sentence is careful. It doesn't say external approval causes failures. It says the hoped-for benefit,
fewer failed changes, didn't show up in the data, while the cost, slower delivery and bigger batches, did. For a
team deciding where to spend its effort, that is enough: a control that slows every change and doesn't make
them safer is a cost without the benefit. It is also why the guide doesn't say "no approval". Segregation of
duties stays; what changes is who does it (a peer), when (at once), and how much of it a machine does (the
gates and the tests).

</details>

```quiz
question: "After an outage caused by a change, a manager proposes that every change, including the standard edge drain, go to a weekly board meeting for approval. What does DORA's research suggest?"
choices:
  - text: "It will slow delivery and grow the batches, with no evidence it lowers the change fail rate; make changes quicker and safer instead, with peer review, automated checks and a standard path for routine work"
    correct: true
    why: "That is the guide's finding and its advice: adding process after a problem drives up lead times and batch sizes."
  - text: "It is the right response: more eyes on every change always means fewer failures"
    why: "The research looked for that effect of formal external review and didn't find it."
  - text: "It is fine for normal changes, so the standard drain should go too, to be consistent"
    why: "Treating all changes equally is one of the pitfalls the guide lists; a pre-approved kind is exactly the routine change that shouldn't wait for a board."
```

## Freezes and the error budget: when not to change

Sometimes the right answer to "is this change safe?" is "not now". A **freeze** is a period in which only
urgent fixes may be made: the busiest sales days, an audit, the week a key person is away. Copperleaf keeps
its freezes in a calendar file in the repository, and the pipeline reads it. During a freeze the pipeline
refuses every change but an emergency one, approved or not.

A machine that refuses is the idea behind SP 800-53's CM-3(1): automated mechanisms that hold changes back
until the approvals are in. A freeze is a refusal set by the calendar. Because the file is in the repository,
adding or ending a freeze is itself a reviewed change, with a history of who set it and when.

The other gate comes from the service's reliability itself. `slo-primer` teaches the **service level
objective (SLO)**, the target for how reliable the shop must be, and the **error budget**, the unreliability
that target allows. The SRE book: "the error budget is one minus the availability target", and the team
"can spend the budget on anything we want, as long as we don't overspend it".

The SRE Workbook's example error budget policy says what overspending means for changes: "If the service has
exceeded its error budget for the preceding four-week window, we will halt all changes and releases" except
the most urgent fixes and security fixes, until the service is back within its SLO.

Why tie changes to a budget at all? The SRE book's chapter "Embracing Risk" starts from a quarrel. Product
developers are judged on velocity, "which creates an incentive to push new code as quickly as possible", and
SREs on reliability, "which implies an incentive to push back against a high rate of change". Teams usually
work out an informal balance, but one can rarely prove it is optimal, "rather than just a function of the
negotiating skills of the engineers involved".

The error budget replaces that with "an objective metric, agreed upon by both sides", measured by "a
neutral third party: our monitoring system" ([Google SRE book, Embracing Risk: Motivation for Error
Budgets](https://sre.google/sre-book/embracing-risk/)). At Copperleaf the same quarrel would be sam wanting to
ship and priya wanting the shop up; the budget lets the shop's own record decide.

```show
title: "An error budget policy as a gate for changes"
text: "The SRE Workbook's example policy, read as rules for a change request."
simplifies: "Policy wording shortened; P0 is that policy's top priority level. Copperleaf's freeze file is a separate, calendar-based gate."
scene: {type: table, from: "Google SRE Workbook, \"Example Error Budget Policy\""}
tables:
  "error budget policy":
    columns: [the service is, changes and releases]
    rows:
      - [within its SLO, go through the usual process]
      - [over budget for 4 weeks, halted]
      - [over budget: exceptions, P0 issues and security fixes]
      - [back within its SLO, resume]
simulate:
  - caption: "While the shop is within its SLO, there is budget to spend, and changes go through the usual review and approval."
    mark: {"error budget policy": {within its SLO: ok}}
  - caption: "If the shop has used more than its budget over the last four weeks, all changes and releases stop."
    mark: {"error budget policy": {within its SLO: null, over budget for 4 weeks: bad}}
  - caption: "Except the urgent ones: the policy lets the top-priority (P0) issues and security fixes through."
    mark: {"error budget policy": {over budget for 4 weeks: null, "over budget: exceptions": warn}}
  - caption: "Once the shop is back within its SLO, changes resume. The policy's own words: it gives teams permission to focus exclusively on reliability."
    mark: {"error budget policy": {"over budget: exceptions": null, back within its SLO: ok}}
```

Both gates say the same thing in different ways: there are times when the safest change is no change. A
freeze is chosen on the calendar, in advance. The error budget is earned or spent by how the service has
really behaved.

```quiz
question: "The shop has spent its error budget for the last four weeks. sam has an approved change that adds a new marketing page. Under the example policy, what happens?"
choices:
  - text: "It waits until the shop is back within its SLO: only the most urgent fixes and security fixes go through"
    correct: true
    why: "The policy halts all changes and releases while the budget is overspent, with those two exceptions."
  - text: "It goes ahead: it is approved"
    why: "Approval says the change is acceptable; the budget gate says whether now is the time for any change."
  - text: "It goes ahead if it is small"
    why: "The policy doesn't exempt small changes, only the most urgent issues and security fixes."
```

## When the freeze ends

A freeze stops changes from going out, not people from needing them. On the morning it ends, every change
that waited is ready at once: requests approved before it, fixes found during it, the upgrades "after the
holidays". That surge is a big batch, the thing DORA ties to heavyweight approval, and three things go wrong
with it.

- **Cause gets lost.** Five changes go out and the probes start losing traffic. The trigger says "undo it",
  and there are five things it could mean.
- **Blast radii overlap.** Two changes on different routers can share a service. At Copperleaf both edges are
  in the shop's `depends_on`, so a policy change on `edge1` and a drain of `edge2` in the same morning can each
  be safe alone and take the shop off together, with both edges out of the path at once.
- **The review gets thinner.** A reviewer facing twenty requests reads each less carefully than one a day.

So plan the end of a freeze like a change of its own. Order the waiting requests by risk and by what they
depend on. Allow one change per blast radius at a time, each with its own pre-check and post-check, so every
trigger points at one change. Start with the routine and the reversible. And since a long freeze is itself a
batch-maker, that is one more reason to keep a freeze short and specific: the busiest sales days, not
"December".

```show
title: "A freeze, and the morning after"
text: "Changes queue while the freeze is on. Released all at once they are one big batch; released one per blast radius, each has its own post-check."
simplifies: "The order of events only; the freeze is the kind change/freeze.yaml declares, and the gate is change-gate.py's freeze check. No run's values."
scene:
  type: lanes
  from: "configs-src/window/network: change/freeze.yaml, tools/change-gate.py"
  lanes: [{all: all at once}, {paced: one at a time}]
  slots: [{frz: freeze on}, {day1: first morning}, {day2: next days}, {out: result}]
simulate:
  - caption: "While the freeze is on, the pipeline refuses every change but an emergency one. Approved requests wait in the tracker."
    pins: {now: frz}
    mark: {all.frz: {text: requests queue, tone: warn}, paced.frz: {text: requests queue, tone: warn}}
  - caption: "The freeze ends. Top row: everything goes out the first morning. Bottom row: one change per blast radius, the routine ones first."
    pins: {now: day1}
    mark: {all.day1: {text: five changes at once, tone: bad}, paced.day1: {text: "one change, checked", tone: ok}}
  - caption: "Bottom row: the next change waits for the last one's post-check. Each trigger points at one change."
    pins: {now: day2}
    mark: {paced.day2: {text: "next one, checked", tone: ok}}
  - caption: "When the probes drop, the top row has five suspects. The bottom row has one, and a rollback that undoes exactly it."
    pins: {now: out}
    mark: {all.out: {text: five suspects, tone: bad}, paced.out: {text: one suspect, tone: ok}}
```

<details class="deeper"><summary>Going deeper: gating by risk instead of freezing everything</summary>

One large software company replaced most of a freeze with a filter. Mockus, Abreu and colleagues describe how
Meta gated changes during its winter 2023 code freeze with a model that scores each change's risk, so that only the
riskiest were held. In their paper "Leveraging Risk Models to Improve Productivity for Effective Code Un-Freeze
at Scale" (2025), "only 16% of changes are gated"; 42 % more changes landed than the year before, and the
number of outages fell by 52 %.

It is one company's software, not a network. The idea carries over, though: a freeze treats all changes
equally, and the risk matrix earlier in this lesson is a small, hand-made version of the same filter.

</details>

```quiz
question: "Copperleaf's holiday freeze ends on Monday. Five approved changes are waiting: two on edge1, one draining edge2, one on core2 and a NetBox description fix. What does this lesson suggest for Monday morning?"
choices:
  - text: "Order them by risk and dependency, and run one change per blast radius at a time, each with its own pre-check and post-check, starting with the routine ones"
    correct: true
    why: "That keeps each trigger pointing at one change and stops two changes from taking out both edges at once."
  - text: "Run all five in one window, since they are all approved and the freeze delayed them enough"
    why: "Approved one by one is not approved together. Five at once is a big batch: if the probes drop, nobody knows which to undo."
  - text: "Extend the freeze until the team has time to reapprove everything"
    why: "The queue only grows; the surge on the day it ends is bigger still."
```

## How well do our changes go? Measuring change success

A team can't improve what it doesn't measure, and "it felt like a bad month" isn't a measure. DORA publishes
five metrics for software delivery, and they fit network changes once "deployment" means a change reaching the
production network. Three are about changes going wrong:

- **Change fail rate:** "The ratio of deployments that require immediate intervention following a
  deployment." At Copperleaf: the share of changes that ended rolled back or failed.
- **Deployment rework rate:** "The ratio of deployments that are unplanned but happen as a result of an
  incident in production." The emergency changes, counted against all changes.
- **Failed deployment recovery time:** "The time it takes to recover from a deployment that fails and
  requires immediate intervention." From the trigger firing to the network back at its pre-check state.

The three come straight out of the change records, provided the outcome is written honestly. That is
why rolled back and failed are kept apart, and why an emergency change is recorded even when it was typed
during an outage.

```show
title: "DORA's five metrics, and the three this module records"
text: "dora.dev groups them as throughput and instability. Change management feeds the three about changes going wrong."
simplifies: "Definitions shortened from dora.dev; the page lists failed deployment recovery time under throughput."
scene: {type: table, from: "dora.dev, \"DORA's software delivery performance metrics\""}
tables:
  "DORA metrics":
    columns: [metric, group, what it counts]
    rows:
      - [change lead time, throughput, commit to production]
      - [deployment frequency, throughput, deployments per period]
      - [failed deployment recovery time, throughput, time to recover a failed one]
      - [change fail rate, instability, share needing immediate fixing]
      - [deployment rework rate, instability, "unplanned, from an incident"]
simulate:
  - caption: "Two metrics say how fast changes flow: lead time and frequency. This module doesn't measure them."
    mark: {"DORA metrics": {change lead time: muted, deployment frequency: muted}}
  - caption: "Change fail rate: of all changes, how many needed immediate intervention? Every rolled-back or failed CHG counts."
    mark: {"DORA metrics": {change fail rate: warn}}
  - caption: "Deployment rework rate: how many changes were unplanned, made because of an incident? Every emergency change counts."
    mark: {"DORA metrics": {deployment rework rate: warn}}
  - caption: "Failed deployment recovery time: when a change fails, how long until it is recovered? It shows whether the way back works."
    mark: {"DORA metrics": {failed deployment recovery time: info}}
```

DORA's page also warns how these numbers go wrong. Turned into targets, they invite gaming: setting
metrics as a goal while "Ignoring Goodhart's law" makes teams likelier to game them. One metric alone
misleads, and comparing metrics between "vastly different applications" misleads too. The page says the
point is a team improving on its own past, not winning against other teams. For a small team, that means
reading the trend after each month's changes. A rising change fail rate is a question for the next
postmortem, not a score.

Goodhart's law, the adage DORA's page names, says that a measure stops being a reliable guide once people are
pushed to hit it. A change fail rate that a manager rewards is under that pressure.

```quiz
question: "To lower its change fail rate, a team starts closing rolled-back changes as done and opening a new request for the fix. What happens to the metric's usefulness?"
choices:
  - text: "The number improves but no longer tells the truth, which is the gaming DORA warns about when a metric becomes a target"
    correct: true
    why: "The metric is only as good as the outcomes recorded; recording them to look good makes it measure the recording, not the changes."
  - text: "Nothing: a fixed change is a successful change"
    why: "The first change needed immediate intervention; that is exactly what change fail rate counts."
  - text: "It becomes more accurate, because the fix is now counted"
    why: "The fix may be counted, but the failure that caused it disappears from the record."
```

## A worked example: CHG-1002, from request to outcome

CHG-1002 is in Copperleaf's tracker when the labs start: sam wrote it, priya approved it, and
`chg-window-rollback` runs its window. Read as a reviewer would, every field does its job:

- **Why** is a business reason: isp1's transit, the service of carrying the shop's traffic to the rest of the
  Internet, is cheaper.
- **What changes** is one route-map on `edge1`, a rule that alters routes as they arrive, with its pull request
  named. It gives isp1's routes a higher local preference, the value a network ranks its ways out by.
- **Risk** says low, and **Blast radius** names the shop and its owner.
- **Plan** has four numbered steps from pre-check to post-check, and **Rollback plan** says how and how long:
  revert the merge through the pipeline, about two minutes.

It has what SP 800-128's sample request asks for. What it can't hold is the thing nobody knew. In the window,
the probes from `cust2` cross the trigger, 6.7 % loss against a threshold of 5 %, because `isp1` reaches
`cust2` only through a congested peering with `isp2`. Nothing in NetBox or in the diff says that; the
measurement does. The change closes as rolled back, and its record holds the trigger's value and time.

That is the process working. The risk level was a fair guess and wrong; the trigger turned "is it the
change?" into a number, and the rollback plan was ready. In the change fail rate it counts as one change that
needed immediate intervention.

```show
title: "CHG-1002 as filed, and how it ended"
text: "The request's fields as they sit in ops/tracker, then the one line from the window that decided its outcome."
simplifies: "Fields shortened to their gist; the last row is chg-watch's first TRIGGER line in chg-window-rollback's run, cut to cust2's value."
scene: {type: table, from: "tracker-seed/chg-1002.md; captured: chg-window-rollback, PYITE run 2026-12-27"}
tables:
  CHG-1002:
    columns: [field, what it says]
    rows:
      - [What changes, "edge1: local-pref 200 from isp1"]
      - [Risk, low]
      - [Blast radius, "shop (web1, web2), owner priya"]
      - [Rollback trigger, "loss over 5 % for 30 s, cust1/2"]
      - [Rollback plan, "revert the merge, about 2 min"]
      - [in the window, "cust2 6.7 %: TRIGGER"]
      - [outcome, rolled back]
simulate:
  - caption: "The change itself: one route-map on edge1. The form makes the author say it in one line, and link the pull request."
    mark: {CHG-1002: {What changes: info}}
  - caption: "Risk low, blast radius the shop. Both fair guesses before the work: a preference change, easily reverted."
    mark: {CHG-1002: {What changes: null, Risk: info, Blast radius: info}}
  - caption: "The trigger and the way back, written before the window and agreed in review."
    mark: {CHG-1002: {Risk: null, Blast radius: null, Rollback trigger: warn, Rollback plan: info}}
  - caption: "In the window, cust2's loss reads 6.7 % against the 5 % threshold. No discussion is needed: the trigger has fired."
    mark: {CHG-1002: {Rollback trigger: null, Rollback plan: null, in the window: bad}}
  - caption: "The revert goes out through the pipeline and the request closes as rolled back. The record holds the value and the time."
    mark: {CHG-1002: {in the window: null, outcome: warn}}
```

## What goes wrong and how you'd see it

Change management fails quietly: nothing errors, and the first sign is often an incident where it should have
helped. Here is where each kind of failure shows.

- **The change nobody recorded.** Someone types a fix straight into a router, and the next responder
  who asks what changed finds nothing in the tracker. You see it as drift: the running configuration no longer
  matches `main` in Git, and no deploy or change request explains it.
- **The rubber stamp.** Approvals arrive a minute after the request, with no comments: review threads
  with nothing in them.
- **The standard change that drifted.** A pre-approved kind was safe once, and the network changed around it.
  The workflow's verify step fails, or its runbook's last-tested date is a year old.
- **The emergency loophole.** "It's urgent" becomes the way around review: a rising share of
  `chg:emergency`, some with no incident linked or never labeled `chg:reviewed`.
- **The gamed metric.** The change fail rate falls while incidents that follow changes don't: outcomes
  recorded to look good.
- **The freeze that wasn't.** The pipeline refused, so someone logged in to the router instead: drift
  from Git, on a router whose last deploy (netapply's `/status`) is from before the freeze.

```show
title: "Where each failure shows"
text: "Six ways a change process stops working, and the record that gives each one away."
simplifies: "One row per failure; the records are the lab's: ops/tracker labels and threads, the routers' last deploy against Git, the standard workflow's verify step."
scene: {type: table, from: "ops/tracker labels (configs-src/window/git.sh); netapply /status (configs-src/window/router-init.sh)"}
tables:
  "failure → evidence":
    columns: [failure, where you'd see it]
    rows:
      - [unrecorded change, "config ≠ Git, no CHG"]
      - [rubber stamp, "approval in a minute, no comment"]
      - [drifted standard change, "verify step fails"]
      - [emergency loophole, "chg:emergency, no chg:reviewed"]
      - [gamed metric, "fail rate down, incidents not"]
      - [bypassed freeze, "drift dated in the freeze"]
simulate:
  - caption: "The two that hide changes: one never recorded, one recorded but never really reviewed. The tracker and the routers disagree."
    mark: {"failure → evidence": {unrecorded change: bad, rubber stamp: warn}}
  - caption: "The two that abuse a shortcut: a standard kind used after it stopped being safe, and emergencies that skip the review afterward."
    mark: {"failure → evidence": {unrecorded change: null, rubber stamp: null, drifted standard change: warn, emergency loophole: bad}}
  - caption: "And the two that fool the measures: an outcome recorded to look good, and a freeze worked around by hand."
    mark: {"failure → evidence": {drifted standard change: null, emergency loophole: null, gamed metric: warn, bypassed freeze: bad}}
```


## Summary

- Google's SRE book puts roughly 70 % of outages down to changes in a live system, and answers with how changes are made: roll out progressively, detect problems quickly, roll back safely.
- SP 800-128 describes change control as nine steps, from request to close-out; the impact is analyzed before approval, and a change isn't closed until it is verified.
- A change request makes the author answer the reviewer's questions before the work, and its state says what is true now and who acts next.
- Done, rolled back and failed are different endings: rolled back means cleanly undone, failed means neither done nor cleanly undone.
- A standard change is approved once as a kind, a normal change one by one before its window, and an emergency change is reviewed after it.
- Risk weighs impact, likelihood and how easily the change is undone; the blast radius comes from the source of truth, not from memory.
- DORA found no evidence that formal external approval lowers the change fail rate; peer review and automated gates keep segregation of duties without the wait.
- A freeze or a spent error budget can stop even a good change, and the end of a freeze needs a plan, because everything that waited is ready at once.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Change request | the written record of one change: why, what, the risk, the plan, the way back and who approved it | A change request and its states |
| Change control | the agreed process every controlled change goes through, from request to close | Change control as NIST describes it |
| Change advisory board (CAB) | the group that reviews and approves changes; NIST also calls it a configuration control board (CCB) | Change control as NIST describes it |
| Standard change | a routine change done the same way every time from a runbook, approved once as a kind | Three kinds of change: standard, normal, emergency |
| Normal change | any other planned change, reviewed and approved on its own before its window | Three kinds of change: standard, normal, emergency |
| Emergency change | a change made during an incident, recorded and reviewed afterward | Three kinds of change: standard, normal, emergency |
| Blast radius | everything a change could hurt: the devices it touches and the services that depend on them | Risk and blast radius |
| Risk matrix | a table that turns likelihood and impact into one level of risk | From risk to the approval it needs |
| Segregation of duties | a change is approved by someone other than its author | Who approves: what DORA found about heavyweight boards |
| Freeze | a period in which only urgent fixes may be made | Freezes and the error budget: when not to change |
| Error budget | the unreliability a service's reliability target allows | Freezes and the error budget: when not to change |
| Change fail rate | the share of changes that needed immediate intervention; here, those that ended rolled back or failed | How well do our changes go? Measuring change success |

## Check your understanding

1. A colleague says a change process "just slows us down" and points out that most changes go fine. What
   does the SRE book's 70 % figure say back, and what part of the process answers his worry about speed?

   <details class="deeper"><summary>Answer</summary>

   Most outages come from changes to a live system, so the moment of change is where care pays most. The
   standard change answers the speed worry: a routine, tested kind of change is approved once and then
   done without a review each time.

   </details>

2. In which of SP 800-128's nine steps does a board normally act, and what must happen between
   implementing a change and closing it?

   <details class="deeper"><summary>Answer</summary>

   Approval (step vi) is usually the board's. Between implementing and closing, the change is verified: it
   was implemented correctly and deployed without issues.

   </details>

3. A change on `edge2` has a high impact but can be undone by a revert in a minute. Another has a small
   impact but means reinstalling software to undo. Which questions does the change request ask that tell
   them apart?

   <details class="deeper"><summary>Answer</summary>

   Impact, likelihood and reversibility. Blast radius (impact) alone makes the first look worse; asking how
   easily each is undone shows that a mistake in the second lasts much longer.

   </details>

4. Where does the blast radius of a change on `core2` come from in the labs, and why not from the author's
   memory?

   <details class="deeper"><summary>Answer</summary>

   From NetBox: the services whose `depends_on` field includes `core2`. Memory misses the dependency nobody
   wrote down; a list kept in the source of truth and checked against the network is one a reviewer can trust.

   </details>

5. Which DORA metric does an emergency change made during an outage add to, and why must it be recorded
   even though there was no time for a review?

   <details class="deeper"><summary>Answer</summary>

   Deployment rework rate: an unplanned change made because of an incident. Recorded, it is reviewed
   afterward and counted; unrecorded, the metric and the next responder both miss it.

   </details>

6. Why does DORA's research find that heavyweight external approval doesn't make changes safer, and what
   keeps the control without the board?

   <details class="deeper"><summary>Answer</summary>

   Waiting for a board makes changes go out in larger, less frequent batches, which are harder to review and
   to undo, and the research found no evidence that formal external review lowers the change fail rate. Peer
   review keeps segregation of duties, and automated checks and monitoring catch problems soon after a change.

   </details>

7. A freeze ends tomorrow with eight approved changes waiting. What is the risk, and how do you release them?

   <details class="deeper"><summary>Answer</summary>

   They form one big batch: a trigger that fires can't say which change to undo, and changes on different
   routers can share a blast radius. Release them in order of risk and dependency, one change per blast radius
   at a time, each with its own pre-check and post-check.

   </details>

## Where you'll see this

- `chg-reading-window`: a change window step by step: pre-check, go or no-go, the rollback trigger, draining
  a router, verify, roll back, close.
- `chg-window-request`: write CHG-1001 in the Gitea issue form, with its blast radius read from NetBox;
  sam reviews and priya approves.
- `chg-window-precheck`: run the pre-check and decide go or no-go.
- `chg-window-run`: the window itself, with the customer probes running throughout.
- `chg-window-rollback`: a second change trips its trigger and is rolled back through the pipeline.
- `chg-window-drain`: the same maintenance with and without a drain, compared.
- `chg-window-standard`: the drain becomes a standard change; then an emergency change, reviewed after; then
  two changes that collide on one router.
- The canary lab, after the window series: two changes rolled out one edge at a time, each stage watched before
  the next.
- `chg-troubleshooting`: three tickets about changes that went wrong.

## Reference

- [Google SRE book, Introduction](https://sre.google/sre-book/introduction/) (Benjamin Treynor Sloss): "roughly 70% of outages are due to changes in a live system"; progressive rollouts, quick detection, safe rollback; removing humans from the loop avoids fatigue, familiarity/contempt and inattention, so velocity and safety increase; the author joining Google in 2003 to run a seven-engineer "Production Team"; the error budget as one minus the availability target (Introduction; why changes cause most outages; freezes and the error budget).
- [Google SRE book, ch. 3 Embracing Risk, "Motivation for Error Budgets"](https://sre.google/sre-book/embracing-risk/) (section by Mark Roth): product velocity against reliability, balances set by negotiating skill, an objective metric agreed by both sides, measured by the monitoring system (freezes and the error budget).
- [NIST CSRC, SP 800-128](https://csrc.nist.gov/pubs/sp/800/128/upd1/final): authors (L. Johnson, Kelley Dempsey, Ron Ross of NIST; Sarbari Gupta, Dennis Bailey of Electrosoft Services), published August 2011 with updates as of October 2019; the abstract, supporting information for SP 800-53 (Introduction; change control as NIST describes it).
- [NIST CSRC, SP 800-30 Rev. 1](https://csrc.nist.gov/pubs/sp/800/30/r1/final): Joint Task Force Transformation Initiative, September 2012, supersedes SP 800-30 of July 2002 (Introduction; risk to approval).
- [Atlassian, IT change management: ITIL framework and best practices](https://www.atlassian.com/itsm/change-management): ITIL's three types of change, the router replacement as a standard change, normal changes approved by a change authority or automated checks and peer review; ITIL 4's "change control", the objection to "control", Axelos's response and the switch to "change enablement" (Introduction; three kinds of change; who approves).
- [IBM, What is the IT Infrastructure Library](https://www.ibm.com/think/topics/it-infrastructure-library): the acronym first used in the late 1980s by the Central Computer and Telecommunications Agency, which documented and distributed IT service management practices; ITIL a stand-alone term since 2013 (Introduction).
- [DORA, "DORA joins Google Cloud"](https://dora.dev/news/dora-joins-google-cloud/) (December 20, 2018): acquired by Google; *Accelerate* by three of DORA's founders, Nicole Forsgren, Jez Humble and Gene Kim (Introduction).
- [Google SRE Workbook, Example Error Budget Policy](https://sre.google/workbook/error-budget-policy/): halt all changes and releases when the budget for the preceding four-week window is exceeded, except P0 issues and security fixes, until back within the SLO (Introduction; freezes and the error budget).
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), control text from [NIST's OSCAL catalog](https://github.com/usnistgov/oscal-content): CM-3 Configuration Change Control (a–g; Configuration Control Boards or Change Advisory Boards), CM-3(1)(d) prohibit changes until approvals are received, CM-4 Impact Analyses; the abstract, a catalog of security and privacy controls for information systems and organizations (Introduction; change control as NIST describes it; freezes).
- [NIST SP 800-128, Guide for Security-Focused Configuration Management of Information Systems](https://csrc.nist.gov/pubs/sp/800/128/upd1/final) ([PDF](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-128.pdf)): §2.3.3 the CCB; §2.3.8 configuration change control; §3.1.1 preapproved changes, rollback and unscheduled-change requirements; §3.3.2 the nine-step process, its steps and rigor varying with risk tolerance, and unscheduled (emergency) changes; the CCB's size, as few as two members, and changes vetted by someone independent of the requestor; §3.3.3 impact analysis, likelihood and impact, dependent components; Appendix E sample change request (all of change control, change requests, kinds of change, risk).
- [DORA, software delivery performance metrics](https://dora.dev/guides/dora-metrics/): the five metrics and their definitions, throughput and instability, Goodhart's law and the pitfalls of comparing teams (measuring change success).
- [DORA, "Streamlining change approval"](https://dora.dev/capabilities/streamlining-change-approval/): heavyweight external approval's "negative impact on software delivery performance"; "no evidence was found" that formal external review lowers the change fail rate; larger batches released less frequently; peer review for segregation of duties, automated checks, the board's strategic role; the pitfalls; the two goals of change approval and the traditional CAB or senior manager; the 2019 State of DevOps Report (who approves; when the freeze ends; risk to approval).
- [NIST SP 800-30 Rev. 1, Guide for Conducting Risk Assessments](https://csrc.nist.gov/pubs/sp/800/30/r1/final) ([PDF](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-30r1.pdf)): Appendix I, Table I-2, level of risk as a combination of likelihood and impact, scales "a starting point" for tailoring; Task 2-6, risk typically not higher than the impact level, moderate risks that aggregate (risk to approval).
- Audris Mockus, Rui Abreu et al., ["Leveraging Risk Models to Improve Productivity for Effective Code Un-Freeze at Scale"](https://trace.tennessee.edu/utk-comppubs/12) (2025): Meta's winter 2023 freeze, 16 % of changes gated, 42 % more changes landed, outages down 52 % (Introduction; when the freeze ends).
- Copperleaf's lab configuration, in this module's `configs-src/window`: the change form (`tracker/.gitea/ISSUE_TEMPLATE/change.yaml`, the Risk field's hint), the tracker labels and branch protection (`git.sh`, `tracker/README.md`), CHG-1002 and CHG-1003 (`tracker-seed/`, `git.sh`), the services' `depends_on` (`copperleaf-netbox.yml`), the freeze calendar and change gate (`network/change/freeze.yaml`, `network/tools/change-gate.py`) (states, blast radius, worked example, freezes). CHG-1002's trigger value is from `chg-window-rollback`'s recorded run, Dec 27.

# Postmortem actions, problems and trends

## Introduction

**What this lesson is about.** A postmortem that changes nothing is a story. The Google Site Reliability Engineering (SRE) workbook
quotes Ben Treynor Sloss, Google's vice president for 24/7 operations: "To our users, a postmortem without
subsequent action is indistinguishable from no postmortem"
([SRE workbook, ch. 10](https://sre.google/workbook/postmortem-culture/)). This lesson is about the
part after the writing: choosing the right actions, getting them done, sharing what was learned, and
seeing what many incidents have in common.

**The story so far.** `pm-primer`'s Introduction tells where the postmortem came from: blameless reviews began in healthcare and aviation, where mistakes can be fatal, and Google has stored thousands of postmortems dating back to 2009 ([SRE book, ch. 15](https://sre.google/sre-book/postmortem-culture/); [SRE workbook, ch. 10](https://sre.google/workbook/postmortem-culture/)). This lesson picks up where the written review ends.

**Where its words came from.** The words for problems and known errors come from the Information Technology Infrastructure Library (ITIL), which began as government guidance: in the 1980s, responding to growing dependence on IT, the United Kingdom (UK)
Government's Central Computer and Telecommunications Agency developed recommendations to standardize IT
management practices across government functions ([Wikipedia, ITIL](https://en.wikipedia.org/wiki/ITIL),
History). They are still in use: Atlassian's public guide to problem management, which this lesson follows, is written in ITIL's terms ([Atlassian, Problem management](https://www.atlassian.com/itsm/problem-management)).

**Where this lesson fits.** It is the second lesson of the postmortem module, after `pm-primer`, and the reading the review series builds on: `pm-review-write` writes the Copperleaf postmortem, `pm-review-actions` tracks its actions, and `pm-review-problem` opens a problem record. Three ideas from earlier lessons are not taught again here. What a post-incident report holds (timeline,
root cause, what worked and what didn't, actions) is taught in `soc-incident-lessons`. That an action has
an owner, a date and an end you can check is taught in `soc-reading-incident-response`. Why the review is
blameless, and contributing factors against a root cause, are taught in `pm-primer`.

```mermaid
flowchart LR
  P[Postmortem] --> A[Actions:<br/>prevent, detect,<br/>mitigate, process]
  A --> T[Tracked as issues:<br/>owner, date, priority]
  T --> C{Evidence<br/>that it's done?}
  C -- yes --> D[Closed]
  C -- no --> T
  P --> R[Tags on the postmortem]
  R --> N{Same kind<br/>of incident again?}
  N -- yes --> PR[Problem record:<br/>known error, workaround, fix]
  D -. feeds back .-> O[Docs, runbooks, checks]
```

## Before you start

- `pm-primer`: blameless reviews, the trigger against the causes, contributing factors.
- `soc-reading-incident-response`, section "Communicate, report, learn": an action with an owner, a date and a checkable end.
- `inc-drill`: the Copperleaf incident this module reviews.

## The Copperleaf incident, in one paragraph

The labs of this module review one incident at Copperleaf Outfitters, the small online shop of this area. The
change was CHG-1014, "edge1: null-route the scanner hitting the shop's login", in the `netops/network`
repository. sam wrote it, and jo reviewed and approved it. It was meant to discard traffic from one scanning
address, 203.0.113.66, with a /32 route (one address).

The committed line was `ip route 203.0.113.0/24 blackhole`: a /24, the whole of **isp1's customer network**.
From then on, `edge1` dropped the shop's replies to anyone behind isp1, one of the shop's two Internet service
providers (ISPs): `cust1` could not load the shop, while `cust2`, behind isp2, saw no problem.

Reverting the commit ended the outage.

The review (in `pm-review-write`) finds four contributing factors, and none of them is "sam":

1. No pre-check or post-check probed the shop from isp1's customers: both used `cust2` only.
2. The rollback trigger watched only that one probe, so it could not see a failure behind isp1.
3. The change ran in the shop's peak shopping hours, so more customers met the outage.
4. The review showed a one-line static route, and nothing flagged the /24 where a /32 was meant, or a route
   to a prefix Copperleaf doesn't own.

Every action in this lesson comes from one of those four.

```show
title: Why cust1 broke and cust2 didn't
text: "Step through where the shop's replies go once CHG-1014 is on edge1."
simplifies: "Only the two customers and the two edges; the cores, the second shop server and the routing protocols are left out."
scene:
  type: lanes
  from: "the CHG-1014 incident of inc-drill (ops-incident): the route it added and the customers' probes"
  lanes: [{c1: "cust1 (isp1)"}, {c2: "cust2 (isp2)"}]
  slots: [{req: request in}, {edge: "edge1's routes"}, {reply: reply out}]
simulate:
  - caption: "Both customers' requests reach the shop: the change didn't touch the way in."
    pins: {now: req}
    mark: {c1.req: {text: arrives, tone: ok}, c2.req: {text: arrives, tone: ok}}
  - caption: "The shop's replies to isp1's customers are sent toward edge1, which now has a discard route for all of 203.0.113.0/24, cust1 included."
    pins: {now: edge}
    mark: {c1.edge: {text: "blackhole /24", tone: bad}, c2.edge: {text: "192.0.2.0/24: normal", tone: ok}}
  - caption: "cust1's replies are thrown away; cust2's go out as before. Every check in the change watched cust2, so every check stayed green."
    pins: {now: reply}
    mark: {c1.reply: {text: dropped, tone: bad}, c2.reply: {text: delivered, tone: ok}}
```

## Four kinds of action

Ask four questions about an incident, and each one gives a different kind of action. The PagerDuty
postmortem guide ([step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step))
asks all four:

| Kind | The question | What the action changes |
|---|---|---|
| **prevent** | What would make this, or something like it, less likely to happen again? | the system, so the cause can't happen |
| **detect** | How could we see this kind of incident sooner? | monitoring, checks and alerts |
| **mitigate** | How could it hurt less, or end sooner? | the size or the length of the damage |
| **process** | What would make our way of working, including the response itself, better? | procedures, rules, reviews |

These are labels, not a standard. The SRE book's [example postmortem](https://sre.google/sre-book/example-postmortem/)
tags its action items `prevent`, `mitigate`, `process` and `other`. The good example in the SRE workbook
adds `detect`, `repair` (put back what the incident broke) and `investigate` (find out before you can
decide). What matters is that you ask every question, not which words your team uses.

<details class="deeper"><summary>Going deeper: Atlassian's six questions, from Google's Lueder and Beyer</summary>

Atlassian's incident handbook builds its action prompts on a talk and article by Sue Lueder and Betsy
Beyer of Google ([Atlassian Incident Management Handbook, PDF, 2019](https://pages.eml.atlassian.com/rs/594-ATC-127/images/Atlassian-incident-management-handbook-.pdf),
"Postmortem actions"; the talk is [Lueder, SREcon17 Americas](https://www.usenix.org/conference/srecon17americas/program/presentation/lueder)).
It splits the four questions above into six, and separates this incident from future ones:

| Category | The question, shortened | Examples the handbook gives |
|---|---|---|
| investigate this incident | what happened, and why? | logs analysis, diagramming the request path |
| mitigate this incident | what did we do to resolve and manage it? | rolling back, pushing configs, telling affected users |
| repair damage from this incident | how did we fix the collateral damage? | restoring data, fixing machines, removing traffic re-routes |
| detect future incidents | how can we see a similar failure sooner? | monitoring, alerting, plausibility checks |
| mitigate future incidents | how can the next one be smaller or shorter? | graceful degradation, playbooks, incident process changes |
| prevent future incidents | how can we stop this sort of failure recurring? | input validation, more thorough tests, provisioning changes |

The first three categories are about the incident that already happened, and are usually done by the time the
postmortem is written. The handbook says the last two, mitigate and prevent future incidents, are the most
likely source of actions that address the root cause, and asks for at least one of them. The same section
takes its wording rules, actionable, specific and bounded, from Lueder and Beyer too.

Lueder's name turns up on Google's side too. She wrote the SRE book's postmortem chapter with John
Lunney ([SRE book, ch. 15](https://sre.google/sre-book/postmortem-culture/)), and she is one of the authors of
the SRE workbook's, so Atlassian's action prompts and Google's postmortem chapters share an author.

</details>

An everyday picture: a kitchen fire. *Prevent* is moving the tea towel away from the stove. *Detect* is
the smoke alarm. *Mitigate* is the fire blanket by the door. *Process* is agreeing who calls whom, and
checking the alarm's battery every month. Each one helps on its own, and they fail in different ways, so
a good house has all four. The picture stops where operations differ: in a network, the same action can
be two kinds at once.

Applied to Copperleaf's four contributing factors, the questions give four actions, one of each kind:

```show
title: "Copperleaf's contributing factors, turned into actions"
text: Step through the four factors. Each one answers one of the four questions, and so gives one kind of action.
simplifies: "Factors are the four the review finds in pm-review-write. The actions are one example each; a real review may write several per factor, and the labs let you write your own. The questions are paraphrased from PagerDuty's step-by-step guide."
scene: {type: table, from: "Copperleaf incident design (inc-drill); PagerDuty postmortem guide, step by step"}
tables:
  "the four questions":
    columns: [kind, asks]
    rows:
      - [prevent, "less likely to happen again?"]
      - [detect, "can we see it sooner?"]
      - [mitigate, "can it hurt less, or shorter?"]
      - [process, "does how we work change?"]
  "Copperleaf: factor → action":
    columns: [factor, action, kind]
    rows:
      - ["no check from isp1's customers", "", ""]
      - ["rollback watched one probe", "", ""]
      - ["change ran in busy hours", "", ""]
      - ["review missed foreign prefix", "", ""]
simulate:
  - caption: "No check probed from isp1's customers: the pre-check and post-check used cust2 only. If the change's own checks also probe from cust1, behind isp1, the change reports its own failure before a customer does. That is detection."
    tables: {"Copperleaf: factor → action": {set: [["no check from isp1's customers", "pre/post-check from cust1 too", detect]]}}
    mark: {"the four questions": {detect: info}, "Copperleaf: factor → action": {"no check from isp1's customers": ok}}
  - caption: "The rollback trigger watched one probe, so it never fired. If it watches the probes behind both providers, the change rolls itself back within its own window: the outage is shorter. That is mitigation."
    tables: {"Copperleaf: factor → action": {set: [["rollback watched one probe", "trigger on both ISPs' probes", mitigate]]}}
    mark: {"the four questions": {mitigate: info}, "Copperleaf: factor → action": {"rollback watched one probe": ok}}
  - caption: "The change ran in the shop's peak shopping hours. A freeze rule that keeps changes out of those hours is a change to how the team works. That is process."
    tables: {"Copperleaf: factor → action": {set: [["change ran in busy hours", "freeze in peak shopping hours", process]]}}
    mark: {"the four questions": {process: info}, "Copperleaf: factor → action": {"change ran in busy hours": ok}}
  - caption: "The review didn't flag the /24 where a /32 was meant. A lint that flags a static route to a prefix Copperleaf doesn't own would have stopped the commit before it merged. That is prevention."
    tables: {"Copperleaf: factor → action": {set: [["review missed foreign prefix", "lint flags routes not ours", prevent]]}}
    mark: {"the four questions": {prevent: info}, "Copperleaf: factor → action": {"review missed foreign prefix": ok}}
  - caption: "In the end each factor has an action, and all four kinds are covered. Only one of them, prevent, stops the fault itself; the other three make the next mistake smaller, shorter or rarer."
    mark: {"the four questions": {prevent: ok, detect: ok, mitigate: ok, process: ok}}
```

Notice that the revert is not on the list. Reverting the commit was the mitigation *during* the incident,
and it is already done. The actions are what changes *after* it, so the next mistake goes differently.

```quiz
question: "Copperleaf's action 'the rollback trigger watches the probes behind both ISPs' is labeled mitigate. Why not prevent?"
choices:
  - text: "It doesn't stop a wrong route from being committed; it makes the outage end sooner when one is"
    correct: true
    why: "Mitigation asks how the damage could be smaller or shorter. The wrong line could still be merged; the trigger just rolls it back faster."
  - text: "Because rollback triggers are always process actions"
    why: "A trigger is a part of the system, not a rule for people. The kind comes from the question the action answers, not from the tool."
  - text: "Because the revert during the incident was a mitigation, so every action about rollback is too"
    why: "The revert was the incident's own work and is already done. The action is a new change that makes the next outage shorter."
```

## What a review tends to leave out

A review room is full of people who have just fixed something. Their first ideas are about the fix: how to
roll back faster, how to recover sooner. The SRE workbook's example of a *bad* postmortem shows where that
leads. Its critique: the action items are mostly mitigative, so the outage is likely to happen again, and
the list should add preventive actions ([SRE workbook, ch. 10](https://sre.google/workbook/postmortem-culture/)).

The same critique finds four more faults, and they are easy to spot once you know them:

| Fault in the bad example | Why it hurts |
|---|---|
| actions start with "Improve" or "Make better" | vague words give no way to tell when the action is done |
| all actions have the same priority | nobody can tell which to do first |
| most actions have no owner | actions without an owner are less likely to be finished |
| only one action has a tracking bug | without tracking, actions are forgotten, and the outage comes back |

The workbook's one "preventive" item in that bad example asks to make humans less error-prone. The
workbook's answer is that changing human behavior is less reliable than changing automated systems and
processes. Richard Cook's [How Complex Systems Fail](https://how.complexsystems.fail/) (point 15) says why:
remedies for "human error" usually block the one thing that seemed to cause the accident, and that
exact accident is already unlikely to happen again.

Two kinds are often missing for other reasons. **Detect** is easy to forget when an alert did fire. At
Copperleaf, the alert for isp1's customers worked; the gap was that the change's own checks couldn't see
isp1. PagerDuty's guide says that if a service or behavior has no monitoring, building it becomes an action
of the postmortem. **Process** is easy to forget because it feels like nobody's code. PagerDuty reminds
reviewers to add actions that make the incident response process better, too.

```show
title: "A first draft of Copperleaf's actions, read like the SRE workbook's critique"
text: Step through a draft action list the way the workbook reads its bad example. Each step finds one fault.
simplifies: "The draft is written for this lesson, in the style of the SRE workbook's bad example (ch. 10); the faults are the workbook's own critique. The lab's blaming draft in pm-review-write is a different text."
scene: {type: table, from: "SRE workbook ch. 10, critique of the bad postmortem; draft written for this lesson"}
tables:
  "draft actions":
    columns: [action, kind, owner, tracked, fault]
    rows:
      - ["Be more careful with prefixes", prevent, "-", "no", ""]
      - ["Improve the change checks", detect, "-", "no", ""]
      - ["Roll back faster next time", mitigate, jo, "no", ""]
      - ["Make rollback better", mitigate, "-", "yes", ""]
simulate:
  - caption: "The only 'prevent' item asks a person to be more careful. It changes nobody's tools, and it points at sam, the author of the change. The workbook: changing people is less reliable than changing systems."
    tables: {"draft actions": {set: [["Be more careful with prefixes", prevent, "-", "no", "about people, not the system"]]}}
    mark: {"draft actions": {"Be more careful with prefixes": bad}}
  - caption: "'Improve the change checks': improve how, and checked by what? Nobody can say when it is done."
    tables: {"draft actions": {set: [["Improve the change checks", detect, "-", "no", "vague: no end you can check"]]}}
    mark: {"draft actions": {"Improve the change checks": bad}}
  - caption: "'Roll back faster next time' has an owner, but it is a hope, not a change, and it has no tracking issue."
    tables: {"draft actions": {set: [["Roll back faster next time", mitigate, jo, "no", "a hope, not a change"]]}}
    mark: {"draft actions": {"Roll back faster next time": warn}}
  - caption: "'Make rollback better' is tracked, but vague and without an owner. Two of four actions are mitigation, and nothing is about process."
    tables: {"draft actions": {set: [["Make rollback better", mitigate, "-", "yes", "vague, no owner"]]}}
    mark: {"draft actions": {"Make rollback better": warn}}
  - caption: "In the end, no action on this list would have stopped the wrong line, and none could be closed with proof. The four actions of the previous card replace it: one of each kind, each with an end you can check."
    mark: {"draft actions": {"Be more careful with prefixes": muted, "Improve the change checks": muted, "Roll back faster next time": muted, "Make rollback better": muted}}
```

A quick test for a draft list, built from the PagerDuty guide's advice: every action is **actionable**
(it starts with a verb), **specific** (its scope is as narrow as it can be) and **bounded** (its words say
how you'll tell it is finished). Then ask the four questions again and see which kind has no row.

<details class="deeper"><summary>Going deeper: the dashboard trap</summary>

Etsy's *Debriefing Facilitation Guide*, by John Allspaw, Morgan Evans and Daniel Schauenberg, warns about one
kind of action in particular ([Etsy, Debriefing Facilitation Guide,
PDF](https://extfiles.etsy.com/DebriefingFacilitationGuide.pdf), "The Goal Is to Learn, Not to Produce
Remediation Items"). Engineers asked to make their work safer reach for software, and the easiest software is
one more graph.

The guide calls this the **dashboard trap**: the review's outcome is another graph on yet another dashboard
that someone must check before they feel confident to act. More inputs make it harder to tell signal from
noise, so the action makes the job harder while looking like progress. Its advice: if you find yourself there,
take it as a sign to dig deeper.

The guide goes further than this lesson does: it says the goal of a debriefing is to learn, not to
produce remediation items at all, and that actions are one outcome among many. The two views fit
together. Learn first, in the meeting; then choose a few actions that change the system, and track
them to done. At Copperleaf, "add a dashboard of isp1's probes" would be the trap: the alert on
cust1's probe already fired. The gap was that the change's own checks didn't look.

</details>

```quiz
question: "A team's action list after an outage reads: 'restart faster', 'add a runbook step for the restart', 'page two people instead of one'. What does the SRE workbook's critique say is missing?"
choices:
  - text: "Prevention: every item makes the next outage shorter or better handled, none makes it less likely"
    correct: true
    why: "The workbook found its bad example mostly mitigative, which makes recurrence likely, and asked for preventive actions too."
  - text: "Nothing: three actions are enough for one outage"
    why: "The count isn't the point. The list should answer all four questions, and this one answers only how to respond."
  - text: "A 'be more careful' item for the person on call"
    why: "That is the weakest kind of action: the workbook says changing people is less reliable than changing systems and processes."
```

## Tracking to done, and closing with evidence

An action written in a document is easy to forget. So teams turn each action into an item in the tracker
that the owning team already works from. The SRE workbook says Google files every postmortem action item
as a bug in its central bug tracker, so it can watch them close. PagerDuty's guide opens each ticket in the
project of the team that owns the affected service, and labels it with the severity and a date, so the
tickets can be found and reported on later ([step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step)).

Each tracked action carries:

| Field | Why |
|---|---|
| **one owner** | the workbook: a single owner, with collaborators if needed; an owner is the one person answerable for it |
| **a priority** | in the workbook's good example, every action item has one; PagerDuty tickets only what should really be done (priority P0, the highest, or P1) |
| **a due date or a deadline rule** | Atlassian's [handbook](https://www.atlassian.com/incident-management/handbook/postmortems) gives "priority actions" an agreed target of either 4 or 8 weeks, depending on the service |
| **a link to the postmortem** | so each action can be traced back to the incident, and the postmortem shows which actions are still open |
| **an end you can check** | taught in `soc-reading-incident-response`; the workbook calls it a verifiable end state |

Two details from the guides help in practice. First, the person who writes the ticket is not the person who
must finish it: in PagerDuty's process, the postmortem owner creates the tickets but doesn't follow each one
to the end. Second, a decision *not* to do an action is written down too, with the reason. PagerDuty says
knowing why the team chose not to act helps avoid learned helplessness.

[Atlassian's handbook](https://www.atlassian.com/incident-management/handbook/postmortems) separates two
kinds of follow-up. A **priority action** fixes a root cause; an **improvement action** is any other
improvement. Atlassian built reports that count, for each severity, how many incidents still have no fix for
their root causes, and its engineering managers review that list regularly. The point is not the tool: it is
that somebody looks at what is still open.

<details class="deeper"><summary>Going deeper: approvals and deadlines at Atlassian and Google</summary>

Atlassian adds a step between writing and doing: **approval**. Its handbook says approvers are generally
service owners or other managers responsible for running the service, and that approving a postmortem means
agreeing with its findings, the root cause included, and agreeing that the linked priority actions are an
acceptable way to address it.

Approvers often ask for more actions, or point at a chain of causes the actions don't reach. Its online
handbook sets the deadline: priority actions have an agreed service level objective (SLO) of either 4 or 8
weeks, depending on the service, with reminders and reports ([Atlassian handbook,
Postmortems](https://www.atlassian.com/incident-management/handbook/postmortems); the 2019 PDF edition says 8
weeks in most cases, a reminder that a company's own numbers change over time).

Google ties actions to priority instead. Treynor Sloss's note in the SRE workbook goes on: every postmortem
after a user-affecting outage must have at least one P0 or P1 bug, and he reviews the exceptions himself.

The workbook's example error budget policy has the same shape: a postmortem triggered by the budget must
contain at least one P0 action item for the root cause, P0 being the highest priority, "drop everything else
until this is fixed" ([SRE workbook, Example Error Budget
Policy](https://sre.google/workbook/error-budget-policy/)). Either way, a rule decides in advance that at
least one action is urgent, so the choice isn't made again, under deadline pressure, for every incident.

</details>

### Closing only with evidence

"Done" is a claim, and a claim needs proof. An action is closed when its checkable end is shown to be true,
and the proof is linked on the issue. For Copperleaf's detection action, "the change's checks probe from
`cust1` as well" is true when:

1. the change to the check script is merged (the issue links the pull request), and
2. the new check **fails on the old change**: run the wrong route again in the lab, and the check catches it.

The second step is the one teams skip. A check that has never failed may not check anything. In
`pm-review-actions` you do exactly this: rerun the old change and watch the new trigger fire.

```show
title: "One Copperleaf action, from the postmortem to closed"
text: Step through the life of the action 'check from cust1 as well', and one shortcut that looks like done but isn't.
simplifies: "One action, no times: the lab records its own. A real tracker also shows comments, labels and the reviewers of the pull request. The order is the one pm-review-actions follows."
scene:
  type: lanes
  from: "pm-review-actions, Tasks 1-3: action issues, the pull request, the CHG-1014 rehearsal"
  lanes: [{issue: "action issue"}, {repo: "netops/network"}, {proof: "the evidence"}]
  slots: [{open: "opened"}, {own: "owner and date"}, {work: "change merged"}, {test: "old change rerun"}, {close: "closed"}]
  items:
    - {id: io, lane: issue, at: open, text: "linked to postmortem", hidden: true}
    - {id: iw, lane: issue, at: own, text: "one owner, a due date", hidden: true}
    - {id: ix, lane: issue, at: work, text: "closed: 'done'", hidden: true}
    - {id: rm, lane: repo, at: work, text: "PR merged: new check", hidden: true}
    - {id: pt, lane: proof, at: test, text: "check fails on old line", hidden: true}
    - {id: ic, lane: issue, at: close, text: "closed, proof linked", hidden: true}
simulate:
  - caption: "The postmortem's action becomes an issue in the tracker, linked to the postmortem so each can find the other."
    pins: {now: open}
    add: [io]
    mark: {io: info}
  - caption: "It gets one owner and a due date. The person who wrote it down need not be the one who does it."
    pins: {now: own}
    add: [iw]
    mark: {iw: info}
  - caption: "The shortcut: someone closes the issue with the word 'done' and nothing merged. The tracker shows no open actions, and the next change can fail the same way."
    pins: {now: work}
    add: [ix]
    mark: {ix: bad}
  - caption: "Reopened. This time the change to the check is merged in netops/network, and the issue links the pull request."
    del: [ix]
    add: [rm]
    mark: {rm: ok}
  - caption: "The old, wrong route is applied again in the lab. The new check probes from cust1, sees the shop fail, and reports it. Now there is proof the check checks something."
    pins: {now: test}
    add: [pt]
    mark: {pt: ok}
  - caption: "In the end the issue is closed with the pull request and the failing run linked. Anyone can see what changed, and that it works."
    pins: {now: close}
    add: [ic]
    mark: {ic: ok}
```

The SRE workbook also warns about rewards: if writing a postmortem is praised but closing its actions is
not, teams end up with many postmortems and few changes. A scoreboard or burn-down of open actions is one
incentive it mentions.

```quiz
question: "An action reads 'the rollback trigger watches the probes behind both ISPs'. The pull request is merged. What should you see before you close it?"
choices:
  - text: "The trigger firing when the old, wrong change is applied again"
    correct: true
    why: "Merged code shows that something changed; a fired trigger on the old fault shows the change does its job. Link both on the issue."
  - text: "Nothing more: a merged pull request is the evidence"
    why: "It proves code was changed, not that the trigger now sees isp1's customers. A trigger that watches the wrong metric would merge just as well."
  - text: "The owner's comment that it works"
    why: "That is a claim. The end of an action should be checkable by someone else, from a record."
```

## Incidents, problems and known errors

Some causes can't be removed in a week, and some incidents keep coming back in different clothes. IT service
management has words for this, and [Atlassian's problem management guide](https://www.atlassian.com/itsm/problem-management)
explains them in public:

- An **incident** is one disruption. Incident management ends when the service works again.
- A **problem** is what lies behind incidents: something that has caused them, or could. One problem can
  sit behind many incidents, and one incident can come from several problems. Problem management goes on after the incident
  is over, until that cause is found and removed.
- A **known error** is a problem whose cause the team has worked out, though the fix isn't in yet. Its cause
  and its workaround are written down, so the next time it causes an incident, the fix is faster.
- A **workaround** is a stopgap: it softens a problem's effect, or stops it turning into an incident, until
  the real fix is possible.

In a tracker, a **problem record** is one issue that links all the incidents it explains, and that link is
what shows a pattern and a problem's full impact. The workaround is a runbook (runbook structure is taught in
`rb-primer`), so the on-call engineer can find it in the middle of an incident. The permanent fix goes
through change management as a change request, and when it is done, the team confirms it worked and updates
the incidents and the known error ([Atlassian, problem management](https://www.atlassian.com/itsm/problem-management)).

An everyday picture: a leaking roof. Each wet floor is an incident: you mop it up. The bad flashing on the
chimney is the problem. Once a roofer has found it, but before the repair, it is a known error, and the
workaround is "put the bucket under the chimney when it rains". The repair is the fix, and the bucket can go.

How does this relate to a postmortem? A postmortem looks at one incident. A problem record looks across
incidents. Atlassian's postmortem template ([handbook](https://www.atlassian.com/incident-management/handbook/postmortems))
asks the link question directly: has this incident, with the same
root cause, happened before, and if so, why did it happen again? A "yes" is the moment to open a problem
record.

```show
title: "Three incidents, one problem record"
text: Step through how a problem record grows, from three linked incidents to a fix.
simplifies: "Incidents are numbered, not named: pm-review-problem seeds three of its own, and what they share is for you to find there. Real problem records also carry a priority and an owner."
scene:
  type: tree
  layout: outline
  from: "Atlassian problem management guide and its process page (public)"
  nodes:
    - {id: prb, label: "problem record"}
    - {id: i1, parent: prb, label: "incident 1", hidden: true}
    - {id: i2, parent: prb, label: "incident 2", hidden: true}
    - {id: i3, parent: prb, label: "incident 3", hidden: true}
    - {id: ke, parent: prb, label: "known error: cause found", hidden: true}
    - {id: wa, parent: ke, label: "workaround runbook", hidden: true}
    - {id: fix, parent: prb, label: "change request: the fix", hidden: true}
simulate:
  - caption: "Three incidents looked different when they happened. Someone notices they share a cause, opens a problem record and links all three to it. Linked, they show the problem's full impact."
    add: [i1, i2, i3]
    mark: {prb: {text: open, tone: warn}}
  - caption: "The cause is analyzed and written down, but it can't be removed yet. The problem is now a known error."
    add: [ke]
    mark: {ke: info}
  - caption: "Its workaround is written as a runbook, so the next on-call engineer finds it during an incident instead of rediscovering it."
    add: [wa]
    mark: {wa: info}
  - caption: "The permanent fix is raised as a change request and goes through change management like any other change."
    add: [fix]
    mark: {fix: warn}
  - caption: "In the end the fix is done and confirmed. The incidents and the known error are updated, the workaround is retired, and the problem record is closed."
    mark: {fix: ok, ke: muted, wa: muted, prb: {text: closed, tone: ok}}
```

Atlassian also warns about a cost: when problem management is a separate team, it can become a bottleneck,
and causes go uninvestigated long after the incident. That is one reason the same team that runs a service
often runs its postmortems and its problem records.

<details class="deeper"><summary>Going deeper: the three phases of problem management in ITIL 4</summary>

The terms in this section come from ITIL, a body of IT service management practice that began as government
guidance (see the Introduction). Its current version, ITIL 4, splits problem management into three phases, which
Atlassian summarizes in public ([Atlassian, Problem
management](https://www.atlassian.com/itsm/problem-management)):

1. **Problem identification**: spotting problems, from trends in incident records, recurring
   incidents and information from suppliers, developers or testers.
2. **Problem control**: analyzing the problem, documenting workarounds, and prioritizing it by the
   risk it poses to services.
3. **Error control**: managing known errors, assessing permanent fixes, and raising change requests
   when a fix is justified.

Mapped onto this lesson: the recurrence question and trend tags are identification; the problem
record's analysis and its workaround runbook are control; the change request for the fix is error
control. The same page separates **reactive** problem management, which starts from incidents that
already happened, from **proactive** problem management, which looks at trends and near misses to
head off outages before users report them.

</details>

<details class="deeper"><summary>Going deeper: when the cause is someone else's service</summary>

Not every problem is yours to fix. Atlassian's handbook has a category, **Dependency**, for a fault
in a third party's service, and a page on what a postmortem does with it
([Atlassian handbook, PDF, 2019](https://pages.eml.atlassian.com/rs/594-ATC-127/images/Atlassian-incident-management-handbook-.pdf),
"Root causes with external dependencies"). Its key idea is the **service level expectation (SLE)**:
what you reasonably expect of the supplier, set and shared by the person who owns that dependency.
The handbook prefers it to the supplier's service level agreement (SLA), which it calls almost always
too low or too toothless to be useful.

The action then depends on how the supplier did against the SLE. If it did worse, get and review their
postmortem, and lower your expectations or change providers if they can't be met.

If it met the SLE and you were hurt anyway, the gap is your own resilience: build it, or accept the risk. If
nobody had an expectation, the first action is to set one. At Copperleaf, the shop depends on two ISPs; a
fault inside isp1 would be such a case, and CHG-1014 is not one, because the faulty route was Copperleaf's
own.

</details>

```quiz
question: "Copperleaf's shop has gone down three times this year, each with a different symptom, and each time the cause was the same kind of hand-typed route. Which record joins them?"
choices:
  - text: "A problem record linking the three incidents, with a known error and its workaround once the cause is analyzed"
    correct: true
    why: "A problem is the cause of one or more incidents. Linking them shows the pattern and the full impact, and the known error makes the next incident shorter."
  - text: "A fourth incident record that lists the other three"
    why: "An incident is one disruption, and it ends when the service is back. The cause outlives each incident, so it needs its own record."
  - text: "Three more postmortem actions, one per incident"
    why: "Separate actions treat each as new. The question 'did this happen before, and why again?' is what calls for a problem record."
```

## Trends across incidents

One postmortem tells you about one bad day. Many postmortems, read together, tell you where your system is
weak. The SRE book says Google keeps a repository of past incidents and builds tools to pull data out of
postmortems for trend analysis ([SRE book, ch. 15](https://sre.google/sre-book/postmortem-culture/)). The SRE
workbook adds that mature postmortem cultures add machine-readable tags and other metadata, so teams can
report on their trends and find their most vulnerable systems.

The scale is large: Google holds "thousands of postmortems stored, dating back to 2009", in a tool called
Requiem that any Googler can search ([SRE workbook, ch. 10](https://sre.google/workbook/postmortem-culture/)).
Its rule for repeats: if failures mirror earlier incidents, it's time to dig deeper.

A tag is only useful if everyone uses the same list. Atlassian's handbook groups root causes into six
categories, each with the actions that usually fit it. Tagging each postmortem with one category is a small
step that makes counting possible later.

```show
title: "Atlassian's root cause categories, with Copperleaf's incident tagged"
text: Step through the six categories and the actions each usually calls for, then tag the Copperleaf incident.
simplifies: "Category definitions and advice are paraphrased and shortened from Atlassian's postmortem handbook ('Root cause categories and their actions'). Copperleaf's tag is this lesson's reading of the incident; your team's list may differ."
scene: {type: table, from: "Atlassian Incident Management Handbook, Postmortems: root cause categories"}
tables:
  "root cause categories":
    columns: [category, covers, usual actions, tagged]
    rows:
      - [Bug, "a change to our own code", "test, canary, small rollouts", ""]
      - [Change, "a change of ours, not code", "better change reviews", ""]
      - [Scale, "blind to resource limits", "watch limits, plan capacity", ""]
      - [Architecture, "design vs real conditions", "review the design", ""]
      - [Dependency, "a third party's fault", "manage the third-party risk", ""]
      - [Unknown, "cause can't be found", "better observability", ""]
simulate:
  - caption: "Bug, Change and Scale: the three about what we did, or didn't plan for. Bug is a code change; Change is any other change we make, such as a router's configuration."
    mark: {"root cause categories": {Bug: info, Change: info, Scale: info}}
  - caption: "Architecture, Dependency and Unknown: the design, someone else's fault, and causes that can't be found. For Unknown, the action is to make the next one findable."
    mark: {"root cause categories": {Architecture: info, Dependency: info, Unknown: info}}
  - caption: "The Copperleaf incident is a Change: a configuration change of ours. Atlassian's advice for Change is to improve how changes are made and reviewed, plus everything listed for Bug. Copperleaf's actions do both: a lint on routes (testing) and a busy-hours freeze (the change process)."
    tables: {"root cause categories": {set: [[Change, "a change of ours, not code", "better change reviews", "CHG-1014"]]}}
    mark: {"root cause categories": {Bug: muted, Scale: muted, Architecture: muted, Dependency: muted, Unknown: muted, Change: warn}}
  - caption: "In the end, one tag per postmortem is what lets a team count. If Change keeps coming back across postmortems, the pattern points at the change process itself: a candidate for a problem record, not one more action."
    mark: {"root cause categories": {Change: bad}}
```

Two cautions go with trend counting. First, a category is a label for a review's findings, not a cause by
itself: `pm-primer` explains why one incident has several contributing factors, so a postmortem may carry
more than one tag. Second, a falling count can mean fewer incidents, or fewer postmortems written. The SRE
workbook's own checks for a postmortem program look at the actions too: are they taking too long to close,
and are the right ones being captured in the first place?

Security incident response says the same in its own words. NIST SP 800-61 Revision 3 (April 2025), the US
National Institute of Standards and Technology's incident response guidance, retired the old four-phase cycle
that ended in "post-incident activity".

It now places improvement in the Improvement category (ID.IM) of the Cybersecurity Framework (CSF) 2.0, fed by
lessons from every activity, and says lessons learned should often be shared as soon as they are identified,
not delayed until recovery ends ([NIST SP 800-61r3](https://csrc.nist.gov/pubs/sp/800/61/r3/final), §2.1). Its
note on ID.IM-03 names exactly this lesson's tools: improvements are often identified when writing follow-up
reports or holding lessons learned meetings, especially after a major incident. The aim is defensive: fix the
program and the safeguards, so the next incident is caught sooner or does less harm.

```quiz
question: "Your team keeps all lessons from an incident until the postmortem meeting, a week after recovery ends. What would NIST SP 800-61r3 change?"
choices:
  - text: "Share a lesson with the people who need it as soon as it is identified, and still hold the review afterward"
    correct: true
    why: "Revision 3 says lessons learned should often be shared as soon as they are identified, not delayed until recovery concludes; the follow-up report and meeting still feed ID.IM."
  - text: "Nothing: post-incident activity is the last phase of the cycle, after recovery"
    why: "That was Revision 2's four-phase cycle. Revision 3 replaced it with the CSF 2.0 Functions and continuous improvement."
  - text: "Skip the postmortem meeting, because lessons have already been shared"
    why: "ID.IM-03's note still names follow-up reports and lessons learned meetings as where improvements are often found."
```

<details class="deeper"><summary>Going deeper: why counts and durations make poor scoreboards</summary>

It is tempting to turn trends into one number: incidents per quarter, or mean time to recovery
(MTTR). Two pieces of research say to be careful.

Štěpán Davidovič, a Google site reliability engineer, simulated what MTTR can show, on the public status
data of three companies and on Google's own incidents
([Incident Metrics in SRE, O'Reilly, 2021](https://sre.google/resources/practices-and-processes/incident-metrics-in-sre/)).
The durations were positively skewed (most incidents short, a few very long) and so varied that, in
his words, neither mean nor median nor a sum is a good aggregate statistic for incident trends. He
also points out that if the number of incidents doubled but their durations stayed alike, the system
would clearly be less reliable while MTTR barely moved.

The Verica Open Incident Database (VOID), a collection of public incident reports, found
the same skew, and its 2022 report found no correlation between how long an incident lasted and how
severe it was ([Courtney Nash on the VOID, InfoQ, 2023](https://www.infoq.com/articles/incident-metrics-void)).
Both point the same way: count to find patterns worth a closer look, such as the same category coming
back, and then read those postmortems. The count is where the question starts, not the answer.
`pm-primer` explains the metrics in more depth.

</details>

```quiz
question: "Your team tags every postmortem with a root cause category. Over a year, 'Change' is the most common tag by far. What is the most useful next step?"
choices:
  - text: "Treat it as a pattern: look at what those incidents share, and open a problem record for the change process if they share a cause"
    correct: true
    why: "The SRE workbook says failures that mirror earlier incidents mean it's time to dig deeper, and a shared cause across incidents is what a problem record is for."
  - text: "Tell the engineers who make changes to be more careful"
    why: "That is an action about people. Changing systems and processes is more reliable, and a repeat says the process itself lets the mistake through."
  - text: "Nothing: each incident already had its own postmortem"
    why: "Each postmortem looked at one day. The trend is information that no single postmortem had."
```

## Publishing the postmortem, and telling customers

A postmortem nobody reads teaches one team at most. The SRE book describes the path a finished draft takes at
Google: first a review by a group of senior engineers, who ask whether the impact is fully assessed and the
analysis deep enough; then wider sharing, typically with the larger engineering team or on an internal mailing
list; and finally a place in a team or organization repository of past incidents, where others can find it
later.

Its stated goal is to share postmortems with the widest possible audience that would benefit. One limit holds
throughout: postmortems never include information that might identify an end user ([SRE book, ch.
15](https://sre.google/sre-book/postmortem-culture/)).

PagerDuty does the same with a distribution list. Completed postmortems are emailed to an "Incident
Reports" list that covers engineering, product and support, and all incident commanders, and every
postmortem meeting sits on a company-wide calendar that anyone may join
([PagerDuty, information sharing](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/information-sharing)).
Sharing failures widely is how a blameless culture shows it means it: nobody hides a document they
aren't ashamed of.

Then there are the people outside. The SRE workbook recommends sharing a postmortem as widely as possible,
perhaps even with your customers, and calls a thoughtful, honest postmortem a key tool in restoring shaken
trust ([SRE workbook, ch. 10](https://sre.google/workbook/postmortem-culture/)).

What customers get is usually not the internal document, though. In PagerDuty's process the owner writes a
separate **external message**, it is reviewed in the postmortem meeting before it goes out, and the support
team posts it to the status page ([PagerDuty, postmortem
process](https://docs.pagerduty.com/ops-guides/incident-response-guide/postmortem-process)). In Atlassian's
incident roles, a communications manager, possibly from support or public relations, writes the internal and
external messages ([Atlassian handbook, PDF,
2019](https://pages.eml.atlassian.com/rs/594-ATC-127/images/Atlassian-incident-management-handbook-.pdf)).

Words matter in that message. PagerDuty's guide says to avoid the word "outage" unless it really was
a full outage, and to say "incident" or "service degradation", because customers see "outage" and
assume the worst. A customer summary speaks in the customer's terms: who was affected, from when to
when, what was done, and what will change. Internal names, the blaming first draft and the debate in
the room stay inside.

```show
title: "One postmortem, two audiences"
text: "Step through what Copperleaf's internal postmortem says, and what its customer summary keeps of each line."
simplifies: "The customer summary is written for this lesson from the review's findings, not a real status page post; the times are pm-review-timeline's reference run."
scene: {type: table, from: "pm-review-timeline reference run, Dec 26 UTC: impact-start and impact-end"}
tables:
  "CHG-1014":
    columns: [internal postmortem, customer summary]
    rows: []
simulate:
  - caption: "Impact. Inside: cust1's probes failed from 00:11:50 to 00:14:02 UTC. Outside: customers on one of our two Internet providers couldn't load the shop for about 2 minutes 12 seconds."
    tables: {"CHG-1014": {set: [["cust1 down 00:11:50-00:14:02 UTC", "some customers, about 2 min 12 s"]]}}
  - caption: "Was it an outage? For isp1's customers the shop was gone; for isp2's it worked. PagerDuty's advice says to call it an incident, not an outage: it wasn't a full one."
    tables: {"CHG-1014": {set: [["down via isp1, up via isp2", "\"an incident\", not \"an outage\""]]}}
    mark: {"CHG-1014": {"down via isp1, up via isp2": {"customer summary": warn}}}
  - caption: "Cause. Inside: the contributing factors, with the change and its checks. Outside: a routing change on our edge router discarded replies to that provider's customers."
    tables: {"CHG-1014": {set: [["four contributing factors", "a routing change, our own"]]}}
  - caption: "People. Inside, the timeline names who did what, because the review needs it. Outside, no names at all: blameless works in both directions."
    tables: {"CHG-1014": {set: [["sam, jo, you: who did what", "no names"]]}}
    mark: {"CHG-1014": {"sam, jo, you: who did what": {"customer summary": muted}}}
  - caption: "Actions. Inside: four tracked issues with owners. Outside: our change checks now test from both providers' customers. In the end, both texts say the same true thing at different depths."
    tables: {"CHG-1014": {set: [["four tracked actions", "checks from both providers"]]}}
    mark: {"CHG-1014": {"four tracked actions": ok}}
```

<details class="deeper"><summary>Going deeper: how Google keeps old postmortems in use</summary>

Writing the postmortem down is the start of its life, not the end. The SRE book lists the ways Google keeps
postmortems in front of people ([SRE book, ch. 15](https://sre.google/sre-book/postmortem-culture/)): a
**postmortem of the month**, shared with the whole organization in a monthly newsletter; **postmortem reading
clubs**, where a team brings an interesting or impactful postmortem to the table, often one months or years
old; and the **Wheel of Misfortune**, where new SREs reenact a previous postmortem, with engineers playing the
roles it lays out.

The SRE workbook adds announcing each draft on the internal channels, sharing a recent one at a company
all-hands, and cross-team reviews where other teams ask questions and learn vicariously ([SRE workbook, ch.
10](https://sre.google/workbook/postmortem-culture/)).

Each method has the same aim: other people learn from an incident they didn't have. The workbook's
own measure is that the value of a postmortem is proportional to the learning it creates. A
repository nobody opens creates none.

</details>

```quiz
question: "Copperleaf's shop was unreachable for customers behind isp1 and fine for those behind isp2. A draft status page post says \"Copperleaf suffered a major outage\". What would PagerDuty's guide change?"
choices:
  - text: "Call it an incident or a service degradation: it wasn't a full outage, and customers read \"outage\" as the worst case"
    correct: true
    why: "The guide says to avoid \"outage\" unless it really was a full outage. Say who was affected and for how long instead."
  - text: "Nothing: any customer who couldn't load the shop had an outage"
    why: "For them it felt like one, and the summary should say so plainly. The headline word still describes the service as a whole."
  - text: "Leave the post out; customers don't need to know"
    why: "The SRE workbook recommends sharing widely, perhaps even with customers: an honest account restores trust."
```

```quiz
question: "Which line belongs in the internal postmortem but not in the customer summary?"
choices:
  - text: "\"jo reviewed and approved CHG-1014\": who did what is for the review, not for customers"
    correct: true
    why: "The timeline needs it to understand the response. Outside, names add blame and nothing a customer can use."
  - text: "\"Customers on one provider couldn't load the shop for about two minutes\""
    why: "That is the impact in the customer's terms: exactly what the summary is for."
  - text: "\"Our change checks now test from both providers' customers\""
    why: "Customers want to know what will be different. A plain account of the action belongs in both."
```

## What goes wrong and how you'd see it

Each of these failures leaves a trace you can find in the tracker or the repository, long before the
same incident comes back.

- **Actions that never close.** The tracker holds open postmortem actions months past their date,
  and nobody looks at the list. Atlassian answers with a deadline per priority action and a report,
  per severity, of incidents whose root causes are still unfixed, which managers review regularly.
- **A list with no prevention in it.** Every action is about rolling back faster or recovering
  sooner. The SRE workbook's verdict on such a list is that the outage is likely to happen again.
- **Actions about people.** "Be more careful", "remind the team", "retrain". They close at once
  and change nothing: the workbook calls changing human behavior less reliable than changing systems.
- **Repeats with no problem record.** The postmortem's recurrence field says "yes, see the last
  three", and the actions are new each time. Nobody owns the cause across incidents.
- **Postmortems nobody can find.** Each lives in one team's folder, shared with the team only, the
  very fault the workbook finds in its bad example. Other teams repeat the incident.
- **A falling count read as success.** Fewer postmortems this quarter can mean fewer incidents, or
  fewer reviews written. Check the triggers were applied before you celebrate.

Most of these show up in one query of the tracker, which is why Atlassian built a report of how many
incidents of each severity still have unfixed root causes, and has engineering managers review it
regularly. The defense is the same for all six: put the open actions, the recurrence answers and the
sharing settings in front of someone with the authority to act, on a schedule, so nobody has to
remember to look.

```show
title: "Signs that the follow-through is failing"
text: "Step through four places to look, and what each one shows when the actions are going nowhere."
simplifies: "Four of the six signs above; the places are the tracker and repository this module's labs use (Gitea issues and the postmortems folder)."
scene: {type: table, from: "SRE workbook ch. 10 critique; Atlassian handbook; the tracker of pm-review-actions"}
tables:
  "where to look":
    columns: [look at, a healthy sign, a warning sign]
    rows:
      - ["open actions by due date", "", ""]
      - ["action kinds per postmortem", "", ""]
      - ["recurrence field", "", ""]
      - ["who can read postmortems", "", ""]
simulate:
  - caption: "The open actions, sorted by due date. Healthy: few are overdue, and each has an owner. Warning: a long tail of overdue actions nobody has touched."
    tables: {"where to look": {set: [["open actions by due date", "few overdue, all owned", "a tail past their dates"]]}}
    mark: {"where to look": {"open actions by due date": warn}}
  - caption: "The kinds on each postmortem's actions. Healthy: prevent appears alongside the others. Warning: mitigate only, the list the workbook says invites a repeat."
    tables: {"where to look": {set: [["action kinds per postmortem", "prevent among them", "mitigate only"]]}}
    mark: {"where to look": {"action kinds per postmortem": warn}}
  - caption: "The recurrence field. Healthy: a yes links a problem record. Warning: yes, with new actions and no problem."
    tables: {"where to look": {set: [["recurrence field", "yes → a problem record", "yes, and nothing joins them"]]}}
    mark: {"where to look": {"recurrence field": warn}}
  - caption: "Who can read the postmortems. Healthy: the whole company, by default. Warning: only the team that wrote them. In the end each warning sign is a record you can check, not a feeling."
    tables: {"where to look": {set: [["who can read postmortems", "everyone, by default", "the owning team only"]]}}
    mark: {"where to look": {"who can read postmortems": warn}}
```

```quiz
question: "Copperleaf's tracker shows 12 postmortems last quarter and 4 this quarter. The manager calls it a big improvement. What do you check first?"
choices:
  - text: "How many incidents this quarter met the agreed triggers, against how many postmortems were written"
    correct: true
    why: "A falling count can mean fewer incidents or fewer reviews. Only the incidents that should have had one tell you which."
  - text: "Whether the 4 postmortems are shorter than last quarter's 12"
    why: "Length says nothing about how many incidents went unreviewed."
  - text: "Nothing: fewer postmortems means fewer incidents"
    why: "Only if every incident that met a trigger got its postmortem. That is the thing to check, not assume."
```

## Summary

- Ask four questions of every incident: how to prevent it, detect it sooner, mitigate it and improve the
  process. Each gives a different kind of action, and one action can be two kinds.
- Reviews lean toward mitigation, because the people in the room have just fixed something. A list with no
  prevention in it leaves the outage likely to happen again.
- A good action is actionable, specific and bounded, and it changes a system or a process. "Be more careful"
  changes neither.
- Each action is tracked with one owner, a priority, a due date, a link to the postmortem and an end you can
  check.
- Close an action only with evidence: the merged change, and the new check failing on the old fault. A check
  that has never failed may not check anything.
- An incident ends when the service is back. The problem behind it stays until its cause is removed. Once
  the cause is known but not yet fixed, it is a known error, with a workaround written down.
- Tags from one shared list let a team count across postmortems. A count is a reason to read further, and a
  falling one can mean fewer reviews, not fewer incidents.
- Share a finished postmortem widely inside the company. Customers get a separate summary with the impact
  and the actions, and without names.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Prevent, detect, mitigate, process | the four kinds of action: make a repeat less likely, see it sooner, make it hurt less or end sooner, improve the way of working | Four kinds of action |
| Actionable, specific, bounded | starts with a verb; as narrow as it can be; says how you'll tell it is finished | What a review tends to leave out |
| Dashboard trap | a review whose outcome is one more graph that someone must check | What a review tends to leave out |
| Verifiable end state | an end to the action that someone else can check from a record | Tracking to done, and closing with evidence |
| Priority action | in Atlassian's handbook, a follow-up that fixes a root cause; any other is an improvement action | Tracking to done, and closing with evidence |
| Incident | one disruption, over when the service works again | Incidents, problems and known errors |
| Problem | what lies behind incidents: something that has caused them, or could | Incidents, problems and known errors |
| Known error | a problem whose cause has been worked out, though the fix isn't in yet | Incidents, problems and known errors |
| Workaround | a stopgap that softens a problem's effect until the real fix is possible | Incidents, problems and known errors |
| Problem record | one issue that links all the incidents a problem explains | Incidents, problems and known errors |
| Root cause category | one tag from a fixed list, put on a postmortem so that incidents can be counted | Trends across incidents |
| External message | the separate, reviewed text that customers get | Publishing the postmortem, and telling customers |

## Check your understanding

1. Take any outage you remember. Write one action for each of the four kinds. Which one was hardest to
   write, and why?
2. A draft action reads "Be more careful when copying configuration". Rewrite it as an action about the
   system, with an owner, a priority and an end you can check.
3. An action's pull request is merged, but nobody has run the old fault against the new check. What could
   go wrong if you close it now?
4. When does a repeat incident deserve a problem record instead of one more postmortem action? What goes in
   the known error?
5. Your team's postmortems carry no tags. What is the smallest change that would let you see a trend next
   year?
6. Write the three sentences a customer summary of an incident you remember would need, and say what you
   left out of it on purpose.

## Where you'll see this

- `pm-review-write`: the Copperleaf postmortem and its four contributing factors.
- `pm-review-actions`: actions as linked issues with owners and due dates; the missing probe added and proved against the old change.
- `pm-review-problem`: three earlier incidents linked to one problem record, its known error and a workaround runbook.

## Reference

- [Google SRE workbook, ch. 10, Postmortem Culture: Learning from Failure](https://sre.google/workbook/postmortem-culture/): the bad and good postmortem; mostly mitigative actions; vague wording, equal priority, no owners, no tracking; changing people against changing systems; owners, priorities, tracking bugs, verifiable end states; incentives to close actions; tags and trend reports; failures that mirror earlier incidents
- [Google SRE book, ch. 15, Postmortem Culture](https://sre.google/sre-book/postmortem-culture/): a repository of past incidents; tools to aggregate postmortems and trend analysis; review by senior engineers, then wider sharing; no end-user information; postmortem of the month, reading clubs, Wheel of Misfortune
- [Google SRE book, Example Postmortem](https://sre.google/sre-book/example-postmortem/): action items tagged prevent, mitigate, process and other, with owners and bugs
- [PagerDuty postmortem guide, How to write a postmortem (step by step)](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step): the four questions (prevention, detection, mitigation, the response process); tickets in the owning team's project, labeled with severity and date; actionable, specific, bounded; the ticket's creator isn't its owner; documenting a decision not to act; monitoring as an action item
- [Atlassian Incident Management Handbook, Postmortems](https://www.atlassian.com/incident-management/handbook/postmortems): priority and improvement actions; 4- or 8-week targets; reports of unfixed root causes; the recurrence question; root cause categories and their actions
- [Atlassian Incident Management Handbook, PDF edition (2019)](https://pages.eml.atlassian.com/rs/594-ATC-127/images/Atlassian-incident-management-handbook-.pdf): the six action questions after Lueder and Beyer; approvals; 8-week SLO in most cases; root causes with external dependencies and service level expectations; the communications manager role
- [Sue Lueder, talk on postmortem action items, SREcon17 Americas](https://www.usenix.org/conference/srecon17americas/program/presentation/lueder): the source of the action categories and wording rules Atlassian uses
- [Atlassian, Problem management](https://www.atlassian.com/itsm/problem-management): incidents, problems, known errors and workarounds; linking incidents to one problem; reactive and proactive problem management; the separate-team bottleneck
- [Atlassian, The problem management process](https://www.atlassian.com/itsm/problem-management/process): known error records, workarounds, resolution
- [Google SRE workbook, Appendix B, Example Error Budget Policy](https://sre.google/workbook/error-budget-policy/): at least one P0 action item in a budget-triggered postmortem; the meaning of P0
- [PagerDuty Incident Response guide, Postmortem Process](https://docs.pagerduty.com/ops-guides/incident-response-guide/postmortem-process): the external message, reviewed in the meeting and posted to the status page by support; "outage" only for a full outage
- [PagerDuty postmortem guide, Information sharing](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/information-sharing): the Incident Reports list; postmortem meetings on a shared calendar
- [John Allspaw, Morgan Evans, Daniel Schauenberg, Debriefing Facilitation Guide (Etsy)](https://extfiles.etsy.com/DebriefingFacilitationGuide.pdf): learning before remediation items; the dashboard trap
- [NIST SP 800-61 Rev. 3, Incident Response Recommendations and Considerations for Cybersecurity Risk Management (April 2025)](https://csrc.nist.gov/pubs/sp/800/61/r3/final): the CSF 2.0 life cycle model, the Improvement category ID.IM, lessons shared as soon as they are identified, ID.IM-03's note on follow-up reports and lessons learned meetings
- [Štěpán Davidovič, Incident Metrics in SRE (O'Reilly, 2021)](https://sre.google/resources/practices-and-processes/incident-metrics-in-sre/): why MTTx and incident counts mislead
- [Courtney Nash and Matt Campbell, Moving Past Simple Incident Metrics: Courtney Nash on the VOID (InfoQ, 2023)](https://www.infoq.com/articles/incident-metrics-void): skewed durations, no correlation between duration and severity
- [Atlassian, Problem management](https://www.atlassian.com/itsm/problem-management): also ITIL 4's three phases, identification, problem control and error control
- [Richard I. Cook, How Complex Systems Fail](https://how.complexsystems.fail/): point 15, why remedies for "human error" do little against future events
- The SRE book's ch. 15 and the SRE workbook's ch. 10, above, also: their authors, Sue Lueder among them (the six questions fold); thousands of postmortems since 2009 in Requiem (trends)
- [Wikipedia, ITIL](https://en.wikipedia.org/wiki/ITIL), History: the Central Computer and Telecommunications Agency's recommendations of the 1980s, citing Clifford and van Bon, 2008 (Introduction)

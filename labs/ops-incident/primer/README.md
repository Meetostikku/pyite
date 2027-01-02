# Running an availability incident

## Introduction

**What it is, and the problem it solves.** The page arrives at an awkward hour: customers can't load the Copperleaf Outfitters shop. Some can,
some can't. Five people could help, and every one of them has an idea. If they all act on their own
idea at once, the outage can get worse, and nobody can say afterward who changed what. Running an
incident is the craft of turning that crowd into a team: one person leads, the others each own a job,
and the first goal is that customers are served again.

**Where it came from: wildfires.** The shape of that team comes from emergency services. In September and October 1970, wildfires in
Southern California burned for days across many jurisdictions: more than half a million acres, 700 structures and
16 lives, in the count Wikipedia cites from the state forestry division's report on the fires of
September 22 to October 4 ([Wikipedia: FIRESCOPE](https://en.wikipedia.org/wiki/FIRESCOPE)).
California's emergency management guidelines, as Wikipedia cites them, put the response's
problems down to communication and management deficiencies, not to a lack of resources or a failure of
tactics ([Wikipedia: Incident Command System](https://en.wikipedia.org/wiki/Incident_Command_System)).

**FIRESCOPE and the Incident Command System.** Afterward the State of California, its emergency services office and local fire departments formed
FIRESCOPE (FIrefighting RESources of California Organized for Potential Emergencies). California's Office
of Emergency Services calls the **Incident Command System (ICS)** "a FIRESCOPE product", and says the program became the model for
the National Incident Management System (NIMS) ([California Office of Emergency Services, The history of FIRESCOPE](https://www.news.caloes.ca.gov/the-history-of-firescope-in-california)).
The sources do not agree on when ICS began: Google's *Site Reliability Workbook* says ICS was set up in 1968 by firefighters managing wildfires, before these fires,
while California's office describes it as a product of FIRESCOPE, which was formed after them.
The module borrows ICS for the reason the guidelines gave: an outage worked by five people with five ideas has the same problem.

**From fire crews to computers.** Google's engineers wrote their practice down in the book *Site Reliability
Engineering* (SRE) and its companion, the SRE Workbook. The Workbook says Google's own incident process is based on ICS. Its incident chapter is by Jennifer Mace, Jelena Oertel, Stephen
Thorne and Arup Chakrabarti, the last of PagerDuty, with Jian Ma and Jessie Yang
([SRE Workbook ch. 9](https://sre.google/workbook/incident-response/)). In the SRE book,
Andrew Stribblehill wrote the chapter on managing incidents
([ch. 14](https://sre.google/sre-book/managing-incidents/)).
Service desks have a second tradition, ITIL. It started as a government project: in the 1980s the United Kingdom government's Central Computer and
Telecommunications Agency, responding to a growing dependence on IT, wrote recommendations to
standardize how IT is managed, and the framework grew from them ([Wikipedia: ITIL](https://en.wikipedia.org/wiki/ITIL)).

**Where it's used today.** The same roles run incidents at software companies now. PagerDuty publishes its incident response guide openly, under the Apache-2.0
license ([incident-response-docs](https://github.com/PagerDuty/incident-response-docs)), built around an incident commander role; to show the commander's job, its training uses clips of Apollo 13, with Gene Kranz
labeled "Flight Director / Incident Commander"
([PagerDuty: Incident Commander](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander)).
Atlassian's Incident Management Handbook calls the same person the incident manager, and the United States Federal Emergency Management Agency (FEMA) still teaches ICS itself in an online course,
IS-100.C. The section on the roles below compares their names.

**Where this lesson fits.** This lesson is the map for module `ops-incident`, which comes after `ops-oncall` in the IT
operations area. It doesn't teach how to find a fault on a network:
that is `tshoot-primer`'s job. It teaches the work around the diagnosis, which decides whether the
diagnosis gets a calm room to happen in. `inc-reading-comms` then takes the communications lead's job,
the four labs of the drill (`inc-drill-declare` to `inc-drill-handover`) run one incident from the page to the close,
`inc-escalate` makes an incident bigger, and `inc-troubleshooting` finds what went wrong in the process itself.

```mermaid
flowchart LR
  P[Page or report] --> Q{Declare?}
  Q -- no --> T[Ticket: normal work]
  Q -- yes --> D[Declared: a commander, a record]
  D --> R[Roles handed out]
  R --> M[Mitigated: users served again]
  M --> S[Resolved: impact over, exit criteria met]
  S --> V[Reviewed: postmortem]
  V -. actions .-> P
```

The map follows one incident from the page to the review. Each box has its own section below, where its
words are defined.

## Before you start

- `soc-primer` (cyber-detect-respond) taught events, alerts and incidents. This lesson uses those words
  and doesn't teach them again.
- `oncall-primer` (ops-oncall) is how the page reached you: what a page is, and what acknowledging it means.
- `chg-primer` (ops-change) is how a planned change is made safely: the review, the deploy pipeline and the
  rollback path, which you may need during an incident.

You don't need to configure a router. It helps to know in outline that the Border Gateway Protocol (BGP)
carries routes between a company and its Internet providers, and that Open Shortest Path First (OSPF)
carries them inside the company.

**The running example.** Many examples come from the drill, this module's series of four labs. Copperleaf
Outfitters is a small online shop with two edge routers, edge1 and edge2, each connected to its own
Internet provider, isp1 and isp2. Two probes, cust1 and cust2, play a customer behind each provider. You are
on call. sam is the network engineer, jo your on-call partner and priya the shop's owner.

## Where incidents sit in IT operations

The IT operations area is one loop of six modules. Each module hands something to the next, and the
last one feeds back into the first. Documentation says what you run. Runbooks say how to do the common
jobs. Change management makes planned work safe. On-call decides who is woken. Incident response,
this module, runs the unplanned bad day. The postmortem, the written review afterward, turns the bad day
into fixes: a page that should have fired, a runbook step that was missing, a document that was wrong.

That loop is why an incident is not over when the shop loads again. The incident record you keep in
this module is the raw material for module `ops-postmortem`, and the actions that come out of the
review change the documents, runbooks, changes and alerts of the earlier modules.

```show
title: The operations loop, one module at a time
text: Step through the six modules of IT operations and what each hands to the next.
simplifies: "One line per module. Real teams do all six at once, every week; the loop shows what feeds what, not a calendar."
scene:
  type: lanes
  from: "PYITE IT operations area plan: the six modules and their order"
  lanes: [{does: "the module"}, {hands: "hands on"}]
  slots: [{docs: "ops-docs"}, {rb: "ops-runbooks"}, {chg: "ops-change"}, {oc: "ops-oncall"}, {inc: "ops-incident"}, {pm: "ops-postmortem"}]
  items:
    - {id: d1, lane: does, at: docs, text: "know what you run"}
    - {id: d2, lane: hands, at: docs, text: "facts for the rest", hidden: true}
    - {id: r1, lane: does, at: rb, text: "write the procedures"}
    - {id: r2, lane: hands, at: rb, text: "steps to follow", hidden: true}
    - {id: c1, lane: does, at: chg, text: "change it safely"}
    - {id: c2, lane: hands, at: chg, text: "a rollback path", hidden: true}
    - {id: o1, lane: does, at: oc, text: "page the right person"}
    - {id: o2, lane: hands, at: oc, text: "a person, awake", hidden: true}
    - {id: i1, lane: does, at: inc, text: "run the response"}
    - {id: i2, lane: hands, at: inc, text: "the incident record", hidden: true}
    - {id: p1, lane: does, at: pm, text: "learn from it"}
    - {id: p2, lane: hands, at: pm, text: "actions to docs etc.", hidden: true}
simulate:
  - caption: "ops-docs: you know what the shop runs on and who owns it. Every later module reads these facts."
    pins: {now: docs}
    add: [d2]
    mark: {d1: info}
  - caption: "ops-runbooks: the common jobs are written down as steps, first by hand, then automated."
    pins: {now: rb}
    add: [r2]
    mark: {r1: info}
  - caption: "ops-change: planned work gets a review, a check before and after, and a way back."
    pins: {now: chg}
    add: [c2]
    mark: {c1: info}
  - caption: "ops-oncall: when something breaks, the alert reaches one named person, who acknowledges it."
    pins: {now: oc}
    add: [o2]
    mark: {o1: info}
  - caption: "ops-incident, this module: that person declares, leads and keeps a record until users are served again."
    pins: {now: inc}
    add: [i2]
    mark: {i1: warn}
  - caption: "ops-postmortem: the record becomes a review, and its actions go back to the docs, runbooks, changes and alerts. The loop closes."
    pins: {now: pm}
    add: [p2]
    mark: {p1: ok, d1: ok}
```

## The incident and the problem record

`soc-primer` defined an incident: something that actually harms a system or its users, not just an
alert that might. This module adds one more record you will meet in operations teams: the **problem**.

The plain idea: the incident is about *today's users*, the problem is about *the cause*. An incident
asks "how do we get customers served again?" and ends when they are. A **problem record** asks "what
underlying cause made this happen, and could it happen again?" It can stay open for weeks, and one
problem can sit behind several incidents that looked unrelated. Atlassian's guide to problem
management describes the work as identifying, analyzing and removing the underlying causes of
incidents, and recommends keeping it close to incident work rather than in a separate backlog.

An everyday picture: a burst pipe is an incident. Turning off the water and mopping the floor ends it.
Finding out why that pipe burst, and whether the other pipes of the same age will too, is the problem.

| | Incident | Problem record |
|---|---|---|
| Question | how do users get service back? | what is the cause, and will it come back? |
| Ends when | the impact is over | the cause is removed, or accepted with a workaround |
| Speed | now, under pressure | carefully, after the incident |
| In this area | the incident issue in `ops-incident` | a problem issue in `pm-review-problem` |

```show
title: One incident closes; the problem stays open
text: Step through what happens to each record over time.
simplifies: "Two records only. Real teams link many incidents to one problem; module ops-postmortem does that with three."
scene: {type: table, from: "Atlassian, problem management guide: problems as the underlying causes of incidents"}
tables:
  records:
    columns: [record, question, state]
    rows:
      - [incident, "users served again?", "open"]
      - [problem, "why, and again?", "not opened"]
simulate:
  - caption: "The page arrives. The incident is open: customers can't load the shop."
    mark: {records: {incident: bad}}
  - caption: "The team mitigates: customers are served again. Nobody knows the cause yet, and that is fine for the incident."
    tables: {records: {set: [[incident, "users served again?", "mitigated"]]}}
    mark: {records: {incident: warn}}
  - caption: "The impact has ended, so the incident is resolved. The cause still deserves its own record: a problem is opened and linked."
    tables: {records: {set: [[incident, "users served again?", "resolved"], [problem, "why, and again?", "open, linked"]]}}
    mark: {records: {incident: ok, problem: warn}}
  - caption: "In the end the incident is closed within the day; the problem stays open until its cause is removed, possibly weeks later."
    tables: {records: {set: [[problem, "why, and again?", "open: cause being removed"]]}}
    mark: {records: {problem: info}}
```

```quiz
question: "The shop is back, but nobody knows why it broke. Which record should still be open?"
choices:
  - text: "A problem record for the unknown cause, linked to the incident"
    correct: true
    why: "The incident is about users being served, and they are. The cause is a separate question that can take longer, so it gets its own record."
  - text: "The incident, until the cause is found"
    why: "Holding the incident open keeps everyone in emergency mode after the users are fine. The cause is the problem record's job."
  - text: "Neither: once service is back there is nothing left to track"
    why: "An unknown cause can strike again. Without a record, nobody owns finding it."
```

## An outage is not an intruder

`soc-reading-incident-response` ran a security incident: an attacker inside a server. Much of that
work carries over to an outage. Someone decides it is an incident, a record keeps the facts with their
times, people are told, and a review follows. What changes is the enemy. An intruder thinks and reacts;
a broken link or a bad configuration does not.

That changes the first move. In a security incident, containment must not destroy the evidence: you
don't power off a server whose memory holds the attacker's program. In an availability incident the
first move is to get users served, by whatever safe means you have. The SRE book, free online,
still asks you to keep evidence such as
logs for the root cause later. But nothing here is collected for a court, and there is no chain of
custody.

The two kinds of incident also come from different rulebooks. The United States National Institute of
Standards and Technology (NIST) writes the security one, its Special Publication (SP) 800-61, which ties
incident response to NIST's Cybersecurity Framework (CSF) 2.0
([NIST SP 800-61 Rev. 3](https://csrc.nist.gov/pubs/sp/800/61/r3/final)).

<details class="deeper"><summary>Going deeper: who wrote SP 800-61, and when</summary>

The third revision, by Alexander Nelson, Sanjay Rekhi, Murugiah Souppaya and Karen
Scarfone, appeared in April 2025 and replaced the revision of August 2012
([NIST SP 800-61 Rev. 3](https://csrc.nist.gov/pubs/sp/800/61/r3/final)).

</details>

NIST's definition of an incident is written for security: an occurrence that jeopardizes the integrity,
confidentiality or availability of information or a system "without lawful authority", or that violates the law or a
security policy ([NIST glossary: incident](https://csrc.nist.gov/glossary/term/incident)). That
wording is aimed at attacks and policy breaches. This module's drills are outages from an ordinary
change, so it runs them with the operations process; that choice is the module's, not NIST's.

The kind of incident also changes who is in the room. A security incident brings in legal and public affairs. An
availability incident brings in the network and server engineers, the service owner, and whoever
writes to the customers.

```show
title: Same frame, different enemy
text: Step through what a security incident and an availability incident share, and where they part.
simplifies: "Four rows. Real incidents can be both: an attack that causes an outage is run as a security incident."
scene: {type: table, from: "soc-reading-incident-response; SRE book ch. 12 (triage) and ch. 14 (managing incidents)"}
tables:
  compare:
    columns: [step, intruder, outage]
    rows:
      - [declare, "", ""]
      - [first move, "", ""]
      - [evidence, "", ""]
      - [who joins, "", ""]
simulate:
  - caption: "Both start the same way: someone decides it is an incident and opens a record."
    tables: {compare: {set: [[declare, "yes, with a record", "yes, with a record"]]}}
    mark: {compare: {declare: ok}}
  - caption: "The first move differs. For an intruder: contain without destroying evidence. For an outage: serve users again."
    tables: {compare: {set: [[first move, "contain, keep memory", "mitigate: serve users"]]}}
    mark: {compare: {first move: warn}}
  - caption: "Evidence differs too. A security incident keeps custody logs; an outage keeps logs and the record, for the review."
    tables: {compare: {set: [[evidence, "hashes, custody log", "logs, the record"]]}}
  - caption: "In the end the people differ most: legal and security for an intruder; engineers, the service owner and a writer for an outage."
    tables: {compare: {set: [[who joins, "security, legal, PR", "engineers, owner, comms"]]}}
    mark: {compare: {who joins: info}}
```

## Declare early

To **declare** an incident is to say out loud "this is an incident, and the incident process starts
now". From that moment there is a commander, a record and a channel where everyone meets.

People put it off. Declaring feels like admitting defeat, or like a fuss over something that may fix
itself. The *Site Reliability Engineering Workbook*, the SRE book's companion, answers that plainly: one
of its basic principles is "declare incidents early and often", and it notes that managed incidents
are resolved faster. A declared incident that turns out small costs a few messages. An undeclared one
that turns out big costs the time everyone spent working alone, without a leader or a record.

The Workbook's reasons for declaring early come from a case study it reviews: declaring early would have prevented miscommunication between the client and server
developers, found the root cause and the resolution sooner, and looped the relevant teams in earlier, "making
external communications faster and smoother" ([SRE Workbook ch. 9](https://sre.google/workbook/incident-response/)).

The SRE book gives three questions. If any answer is yes, declare:

1. Do you need a second team to fix it?
2. Can customers see the outage?
3. Is it still unsolved after an hour of concentrated work?

```show
title: "The three questions, asked about the shop"
text: Step through the SRE book's three questions for the page you got.
simplifies: "The answers are the ones inc-drill-declare's Part 1 gives. One yes is enough; the third question is answered no here because the page has just arrived."
scene: {type: table, from: "SRE book ch. 14, When to Declare an Incident; inc-drill-declare Part 1 (the three questions)"}
tables:
  questions:
    columns: [question, the shop]
    rows:
      - ["a second team?", ""]
      - ["customers see it?", ""]
      - ["unsolved after an hour?", ""]
      - ["declare?", ""]
simulate:
  - caption: "A second team? Not known yet: it may be the network, it may be the web servers. An unknown is not a no."
    tables: {questions: {set: [["a second team?", "not known yet"]]}}
    mark: {questions: {"a second team?": info}}
  - caption: "Can customers see it? Customers behind isp1 can't load the shop. Yes."
    tables: {questions: {set: [["customers see it?", "yes: isp1's customers"]]}}
    mark: {questions: {"customers see it?": bad}}
  - caption: "Unsolved after an hour? The page arrived minutes ago, so no. It doesn't matter: one yes is enough."
    tables: {questions: {set: [["unsolved after an hour?", "not yet"]]}}
    mark: {questions: {"unsolved after an hour?": muted}}
  - caption: "In the end: declare now. Waiting for the third answer would spend the hour the process exists to save."
    tables: {questions: {set: [["declare?", "yes, now"]]}}
    mark: {questions: {"declare?": ok}}
```

## Severity: how bad, for whom

**Severity** says how bad an incident is, and so how big and how fast the response must be. A good
severity scale is written in terms of users: what can they do, and what can't they? It should also be
measurable. Atlassian's incident handbook asks teams to document and agree a severity matrix, so the
response is consistent and "based on customer impact"; its communication guide asks for a clear line, ideally around a measurable metric.

That metric is often the service's objective. A **service level objective (SLO)** is, in the SRE book's
words, "a target value or range of values" for a measured service level. The book's own example is a
search service whose average request latency should stay under 100 milliseconds.

If the shop is far below its objective for many users, that is a high
severity. If one server of two is down but users notice nothing, the objective holds and the severity
is low, although someone should still fix it.

PagerDuty, a company that sells on-call software, publishes its own incident-response guide openly. Its
scale has five levels. A few of its descriptions, paraphrased:

| Level | PagerDuty's description (paraphrased) | Their example |
|---|---|---|
| SEV-1 | critical; public notice and executives involved | the system is in a critical state and affecting a large number of customers |
| SEV-2 | critical; many customers can't use the product | the web app is unavailable |
| SEV-3 | stability issues or minor customer impact; needs the service owners' attention now | partial loss of function, or no redundancy left |
| SEV-4 | needs action, customers can still use the product | one host failed |
| SEV-5 | cosmetic, no effect on use | a small bug |

Two rules from that guide are worth keeping whatever scale you use. If you are unsure between two
levels, treat it as the higher one. And an incident is not the time to argue about severity: you can
review the choice in the postmortem. In `inc-drill-declare` you set severity from Copperleaf's own
impact table, which works the same way.

You will also hear another name for the top of the scale. Many service desks use the vocabulary of
**ITIL**, the most widely used framework for IT service management. ITIL calls an incident that seriously
interrupts business activities, and must be solved with greater urgency, a **major incident**. It gets a
special procedure and usually a temporary major incident team, led by the incident manager. That is the IT
Process Wiki's summary; ITIL 4 calls incident management a *practice*, and the wiki's process still serves
as a template for it.

Atlassian draws the line on its own scale: its SEV 1 (a
customer-facing service down for all customers) and SEV 2 (down for some of them) are both major
incidents, and SEV 3 is not. So "is this a major incident?" from a service desk is the question this
lesson asks as "do we declare, and how high?".

```show
title: Reading a severity scale from the user's side
text: "Step through PagerDuty's own examples and place each on its scale."
simplifies: "Three of PagerDuty's examples and three of its five levels. Copperleaf's impact table in the drill has its own wording."
scene: {type: table, from: "PagerDuty incident response guide, Severity Levels"}
tables:
  scale:
    columns: [what users see, level, why]
    rows: []
simulate:
  - caption: "The web app is unavailable for many customers: they can't use the product. SEV-2."
    tables: {scale: {set: [[web app unavailable, SEV-2, "many can't use it"]]}}
    mark: {scale: {web app unavailable: bad}}
  - caption: "Part of the product doesn't work, or a spare is gone: some impact, or the next failure would hurt. SEV-3."
    tables: {scale: {set: [[part of it broken, SEV-3, "minor impact, owners now"]]}}
    mark: {scale: {part of it broken: warn}}
  - caption: "One host failed but users can still do everything. Action needed, users unaffected. SEV-4."
    tables: {scale: {set: [[one host failed, SEV-4, "users can still use it"]]}}
    mark: {scale: {one host failed: info}}
  - caption: "In the end, the user decides the level, not the size of the fault. If two levels both fit, take the higher one and review it later."
    tables: {scale: {set: [["unsure: 2 or 3?", SEV-2, "the higher one"]]}}
    mark: {scale: {"unsure: 2 or 3?": ok}}
```

```quiz
question: "Half the shop's customers can't load it, and you can't decide between your scale's two highest customer-impact levels. What do you do?"
choices:
  - text: "Take the higher level now, and review the choice in the postmortem"
    correct: true
    why: "Under-reacting costs more than over-reacting. The guide says to pick the higher one and not to argue about severity during the incident."
  - text: "Wait until you know how many customers exactly, then choose"
    why: "The count may take a long time to get, and the response it decides is needed now."
  - text: "Pick the lower one: it can be raised later"
    why: "Raising it later means the bigger response starts late, after the most harm is done."
```

<details class="deeper"><summary>Going deeper: severity inflation and deflation</summary>

"Take the higher one when unsure" is a rule for the first minutes. Over months, a scale can drift in both
directions, and Fred Hebert's essay on Honeycomb's blog, *Against incident severities*, names both
pressures:

- **Inflation.** Someone with no customer impact yet declares a higher severity "to get the hands they
  believe they need". If that works, every incident becomes a SEV-1, and the level stops telling anyone
  anything: the pages at the top level stop meaning "drop everything".
- **Deflation.** A responder may "underplay the severity" to avoid roping in other departments, such as
  executives or public communications. The response then stays too small.
- **Targets.** When the count of high-severity incidents is part of a team's metrics and targets, the
  judgment is skewed toward whatever makes the numbers look better.
- **Debates.** The more factors one scale tries to cover, the harder it is to apply, and the longer the
  arguments, which is the time PagerDuty's guide says not to spend.

The defense is the one Copperleaf's table uses in `inc-drill-declare`: each level is written as something
you can check (one customer probe fails, both fail), and it reads only what customers see, never the cause
or who is available. A level you can check leaves little room to argue it up or down. The postmortem
then asks whether the level was right, calmly, with the record in hand.

</details>

## Who does what: the incident command roles

Incident response for computers borrowed its shape from the Incident Command System (ICS), whose
story the Introduction tells. FEMA teaches ICS in
an online independent-study course, IS-100.C, which introduces its structure: an Incident Commander, the Command
Staff and the General Staff around them.

The SRE Workbook sums up the goals as the "three Cs": **coordinate** the response, **communicate**
between responders, the organization and the outside world, and keep **control** of the response. The
SRE book and PagerDuty's guide turn that into roles. The names differ between companies; the jobs are
the same:

| Role | Job | Also called |
|---|---|---|
| **incident commander** | leads: holds the big picture, hands out roles, decides; holds every role not handed out | incident manager (Atlassian) |
| **operations lead** | the only one who changes the system; leads the hands-on work | tech lead (Atlassian), subject matter expert (PagerDuty) |
| **communications lead** | the public face: periodic updates to the team, stakeholders and customers | communications manager (Atlassian); customer and internal liaison (PagerDuty) |
| **scribe, or planning** | keeps the timeline and decisions; longer-term work such as handoffs and bugs to file | scribe (PagerDuty), planning (SRE book) |

Two rules make the roles work. The commander doesn't fix things: PagerDuty's guide says the commander
is not a resolver and delegates all repair work. And the operations team is the only group changing the
system during the incident (SRE book). The SRE book's story of an unmanaged incident shows why: an
engineer "freelancing" fixes on his own, without telling anyone, made a bad situation far worse.

Why split the work this way rather than let everyone help where they can? The SRE book's chapter gives a reason that sounds backward at first: "a clear separation of
responsibilities allows individuals more autonomy than they might otherwise have", because each person
knows their role and doesn't stray onto someone else's ([SRE book ch. 14](https://sre.google/sre-book/managing-incidents/)).
PagerDuty's commander training adds why one person decides: the commander keeps the incident moving
toward resolution, and "Making the 'wrong' decision is better than making no decision"
([PagerDuty: Incident Commander](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander)).

A bigger incident adds two roles from PagerDuty's guide. The **deputy** is the commander's backup, a
"hot standby" who must be as qualified as the commander. The deputy raises issues the commander might
miss, runs the incident call (and removes people from it when the commander asks), pages other
responders and keeps track of how long tasks take.

The **customer liaison** posts the public messages
once the commander approves them, and tells the commander how many customers report being affected.
PagerDuty wants this person to come from the Customer Support team, or to have had customer-support
training: they already know how to talk to customers who are upset. A small team folds both jobs into
the four roles above.

In the drill, you are the commander, sam is the operations lead, and you hold the roles you don't hand
out, as the SRE book says a commander does.

<details class="deeper"><summary>Going deeper: span of control and unified command, from ICS</summary>

Two more ideas from the Incident Command System are worth borrowing. The United States' National Incident
Management System (NIMS), the FEMA document ICS is part of, defines them (third edition, 2017).

**Span of control** is how many people one supervisor can direct well. NIMS gives the optimal span as
"one supervisor to five subordinates", and calls the 1:5 ratio a guideline: the kind of incident, the
task, the hazards, the experience of the people and how easily they can talk to each other all change
it.

The same arithmetic applies to an outage. A commander with two engineers can talk to each of them
directly. A commander with twelve can't. One way to keep the commander's span near five is to group the
engineers under leads (a network lead, a server lead) who each report to the commander; the operations
lead already does that for all the hands-on work.

**Unity of command** means "each individual only reports to one person", so nobody gets two conflicting
orders. That is the rule a clean handover protects.

**Unified command** is for incidents that no single organization can run alone. In NIMS's words, when
no one jurisdiction, agency or organization has primary authority and the resources to manage it, the
organizations may set up a unified command, with no single commander: they manage the incident by jointly
approved objectives, and each keeps its own authority over its own people.

The nearest picture in IT is
an outage that two companies have to fix together, such as yours and an Internet provider's: neither
commands the other's engineers, so the two leads agree what they are trying to achieve, and each runs
its own team toward it.

</details>

```show
title: The roles over one incident, with a handover
text: Step through who does what as the shop's incident runs; watch command move from you to jo.
simplifies: "One person per role. In the drill you hold the communications and scribe roles yourself; a bigger team would give them away. The steps are the drill's outline, not its timing."
scene:
  type: lanes
  from: "SRE book ch. 14 and SRE Workbook ch. 9 (roles); the inc-drill story (people)"
  lanes: [{ic: "commander"}, {ops: "operations lead"}, {cl: "comms lead"}, {sc: "scribe"}]
  slots: [{dec: "declare"}, {del: "delegate"}, {mit: "mitigate"}, {upd: "update"}, {ho: "handover"}, {res: "resolve"}]
  items:
    - {id: ic1, lane: ic, at: dec, text: "you: declare", hidden: true}
    - {id: sc1, lane: sc, at: dec, text: "you: first entries", hidden: true}
    - {id: ic2, lane: ic, at: del, text: "you: ops lead to sam", hidden: true}
    - {id: op2, lane: ops, at: del, text: "sam: joins", hidden: true}
    - {id: ic3, lane: ic, at: mit, text: "you: choose a fix", hidden: true}
    - {id: op3, lane: ops, at: mit, text: "sam: applies it", hidden: true}
    - {id: sc3, lane: sc, at: mit, text: "you: time of change", hidden: true}
    - {id: cl4, lane: cl, at: upd, text: "you: to priya, page", hidden: true}
    - {id: ic5, lane: ic, at: ho, text: "you → jo", span: 2, hidden: true}
    - {id: cl6, lane: cl, at: res, text: "final update", hidden: true}
    - {id: sc6, lane: sc, at: res, text: "resolved time", hidden: true}
simulate:
  - caption: "You declare the incident. Until you hand roles out, you hold all of them, so you also start the record."
    pins: {now: dec}
    add: [ic1, sc1]
    mark: {ic1: warn}
  - caption: "You make sam the operations lead. From now on only sam's team changes the network."
    pins: {now: del}
    add: [ic2, op2]
    mark: {op2: info}
  - caption: "sam offers ways to stop the impact; you choose one, sam applies it, and the record gets the time."
    pins: {now: mit}
    add: [ic3, op3, sc3]
    mark: {op3: ok}
  - caption: "As communications lead you tell priya, the shop's owner, and the status page what is affected and when the next update comes."
    pins: {now: upd}
    add: [cl4]
    mark: {cl4: info}
  - caption: "The incident runs long. You hand command to jo, live, with a written handover. From here jo decides."
    pins: {now: ho}
    add: [ic5]
    mark: {ic5: warn}
  - caption: "In the end jo resolves the incident: a final update goes out and the record gets its resolved time."
    pins: {now: res}
    add: [cl6, sc6]
    mark: {cl6: ok, sc6: ok}
```

```quiz
question: "During the outage, a web developer who isn't in the incident restarts the shop's servers to \"help\". What has gone wrong?"
choices:
  - text: "Someone changed the system outside the operations lead's team, so nobody can tell what fixed or broke what"
    correct: true
    why: "Only the operations team should change the system during an incident. Freelanced changes confuse the picture and can make the outage worse."
  - text: "Nothing: any fix that works is welcome"
    why: "Even a restart that helps leaves the team unsure what changed. Offer it to the operations lead, who decides and records it."
  - text: "The incident commander should have restarted them instead"
    why: "The commander delegates repair work and keeps the big picture. Doing hands-on work means nobody is leading."
```

## Mitigate first, find the root cause later

**Mitigation** stops or reduces the harm to users without necessarily fixing the cause: send traffic
another way, roll back a change, turn a feature off. The **root cause** is why it broke. The plain
idea: stop the flood first, then find the pipe.

Engineers want to find the cause; it is the interesting part. The SRE book's chapter on troubleshooting,
by Chris Jones, says to resist that instinct: make the system work as well as it can under the circumstances first. It
borrows a rule taught to new pilots: in an emergency, the first job is to fly the airplane. Finding the
fault comes second. The SRE Workbook says the same of Google's process: it aims first to stop the
impact, because customers mostly want the errors to stop.

The troubleshooting chapter puts the reason in one line: "you aren't helping your users
if the system dies while you're root-causing." It goes further than routing around a fault: freezing a
system that may be corrupting data can be better than letting it carry on
([SRE book ch. 12](https://sre.google/sre-book/effective-troubleshooting/)). A
mitigation can leave something behind, which is the next section's subject.

Mitigating first doesn't mean throwing the evidence away. The SRE book asks you to stop the bleeding,
restore service, and preserve the evidence for root-causing: keep the logs, note what you changed and
when, so the review can find the cause later. Diagnosis itself is `tshoot-primer`'s subject; in this
module the operations lead does it.

```show
title: Two tracks with different clocks
text: Step through an incident and watch the impact stop long before the cause is known.
simplifies: "The two tracks of one incident. The order is the point; how long each takes depends on the incident."
scene:
  type: lanes
  from: "SRE book ch. 12 (Triage) and ch. 14 (best practices: Prioritize)"
  lanes: [{imp: "users"}, {fix: "mitigation"}, {rc: "root cause"}]
  slots: [{s1: "page"}, {s2: "declared"}, {s3: "mitigated"}, {s4: "resolved"}, {s5: "postmortem"}]
  items:
    - {id: u1, lane: imp, at: s1, text: "can't load the shop"}
    - {id: u2, lane: imp, at: s2, text: "still can't", hidden: true}
    - {id: u3, lane: imp, at: s3, text: "served again", hidden: true}
    - {id: m2, lane: fix, at: s2, text: "options from sam", hidden: true}
    - {id: m3, lane: fix, at: s3, text: "one applied, timed", hidden: true}
    - {id: r2, lane: rc, at: s2, text: "unknown", hidden: true}
    - {id: r4, lane: rc, at: s4, text: "logs kept", hidden: true}
    - {id: r5, lane: rc, at: s5, text: "found in the review", hidden: true}
start: {mark: {u1: bad}}
simulate:
  - caption: "The page: customers can't load the shop. Nobody knows why."
    pins: {now: s1}
  - caption: "Declared. sam offers ways to stop the impact. The cause is still unknown, and the team doesn't wait for it."
    pins: {now: s2}
    add: [u2, m2, r2]
    mark: {u2: bad, r2: muted}
  - caption: "A mitigation goes in, with its time in the record. Customers are served again, though the cause is still unknown."
    pins: {now: s3}
    add: [u3, m3]
    mark: {u3: ok, m3: ok}
  - caption: "Resolved. The logs and the record are kept, because the cause still has to be found."
    pins: {now: s4}
    add: [r4]
    mark: {r4: info}
  - caption: "In the end the root cause is found in the postmortem, calmly, from the evidence kept. Users waited only for the mitigation, never for the cause."
    pins: {now: s5}
    add: [r5]
    mark: {r5: ok}
```

```quiz
question: "sam says: \"I can send the shop's customers another way now, or first find out why it broke.\" What does the commander choose first?"
choices:
  - text: "Move the traffic now, note the time, and keep the logs for the cause"
    correct: true
    why: "Stopping the impact comes first; the logs and the record let the team find the cause afterward without customers waiting."
  - text: "Find the cause first, so the fix is the right one"
    why: "Customers stay broken for as long as the search takes, which nobody can predict. The cause can be found after they are served again."
  - text: "Do both at once without telling anyone, to save time"
    why: "Uncoordinated changes are freelancing. Two changes at once also make it impossible to know which one worked."
```

<details class="deeper"><summary>Going deeper: generic mitigations, ready before the outage</summary>

How do you mitigate when you don't know the cause? Jennifer Mace, a Google SRE, answers with **generic
mitigations** (O'Reilly, 2020): actions "useful in mitigating a wide variety of outages", prepared and
practiced in advance so that responders can use them before anyone understands the fault. Her list:

| Mitigation | What it does |
|---|---|
| rollback | returns the service, usually its binary, to a known-good state |
| data rollback | returns only the data, for services whose content changed |
| degrade | the service does less work and stays up, instead of falling over |
| upsize | more replicas, to absorb more traffic |
| block list | blocks one query that crashes servers, or one abusive user |
| drain | moves traffic to another location; for multi-homed services |
| quarantine | isolates one hot database row, user or stream of bad traffic |

Each has limits. A drain "is nonsense" for a product whose users are pinned to one location, and Mace
warns that a degraded mode built while the system burns "will always bite you". The lesson for a team is
to pick its generic mitigations in calm times and test them. Copperleaf has two, both scripted and
tested in `ops-runbooks` and `ops-change`: the edge drain and the rollback through the pipeline. That is
why sam can offer them in the drill within seconds.

</details>

## After the mitigation: the risk left behind

A mitigation buys time; it rarely buys safety. The plain idea: when one of two water pipes leaks and you
send everything through the other, the house has water again, but no spare pipe. Whatever the
mitigation took away, a spare path, some capacity, a feature, is a **residual risk**: harm that hasn't
happened, but would if one more thing failed.

The drill's drain is exactly that trade. Copperleaf is **multi-homed**: two edge routers, each with its
own Internet provider. Draining edge1 in `inc-drill-command` (BGP graceful shutdown, then the maximum
OSPF metric) moves every customer's traffic through edge2 and isp2. cust1 is served again, but the shop
now hangs on one router and one provider. If edge2 or its link to isp2 failed now, customers of both
providers would lose the shop: a bigger outage than the one you started with. And the suspect change is
still on edge1: after the drain, edge1 still holds CHG-1014's blackhole route (a route that drops
whatever matches it).

So the commander says the residual risk out loud and writes it into the record: what is single now, what
happens if it fails, and how long you mean to stay like this. Three habits follow. Plan the way out as
soon as customers are served (here, the rollback). Watch what you now depend on (edge2's sessions and
cust2's probe). And treat a second failure as a change of scope: raise the severity and call more
people, rather than carrying on quietly.

**An emergency change is still a change.** sam's drain is typed into edge1 outside the pipeline: an
emergency change. `chg-primer` showed what NIST SP 800-128 asks of one: still managed and controlled,
recorded, and reviewed by the change board as soon as practical afterward. `chg-window-standard` turns
the edge drain into a standard change, then has you make an emergency change during an incident and
review it after. Here the incident ticket carries the record: when sam drained edge1, on whose decision,
and the rollback that later took out the blackhole route and the drain lines with it
(`inc-drill-handover`).

```show
title: "What the drain left behind"
text: "Step through the shop's paths before the fault, after the drain, and after the rollback."
simplifies: "Paths only, one row per question. The drain and rollback are the drill's; the 'if one more thing fails' row is reasoning from the topology, not a recorded run."
scene: {type: table, from: "inc-drill series.yaml; inc-drill-command Part 2 (the drain); inc-drill-handover Part 2"}
tables:
  risk:
    columns: [question, now]
    rows:
      - ["paths to the shop", ""]
      - ["suspect change", ""]
      - ["if one more fails", ""]
      - ["the way out", ""]
simulate:
  - caption: "Before the fault: two edges, two providers. Either can fail and customers still reach the shop."
    tables: {risk: {set: [["paths to the shop", "edge1+isp1, edge2+isp2"], ["if one more fails", "the other path serves"]]}}
    mark: {risk: {"paths to the shop": ok}}
  - caption: "After the drain: customers are served, all through edge2 and isp2. The blackhole route is still on edge1."
    tables: {risk: {set: [["paths to the shop", "edge2+isp2 only"], ["suspect change", "CHG-1014 still on edge1"]]}}
    mark: {risk: {"paths to the shop": warn, "suspect change": warn}}
  - caption: "The residual risk: one more failure on edge2 or isp2, and both providers' customers lose the shop. It goes into the record."
    tables: {risk: {set: [["if one more fails", "everyone loses the shop"]]}}
    mark: {risk: {"if one more fails": bad}}
  - caption: "In the end, the way out: the reviewed rollback removes CHG-1014 and the drain together, and both paths serve again."
    tables: {risk: {set: [["the way out", "rollback via pipeline"], ["paths to the shop", "both again"], ["suspect change", "reverted"], ["if one more fails", "the other path serves"]]}}
    mark: {risk: {"the way out": ok, "paths to the shop": ok, "suspect change": ok, "if one more fails": ok}}
```

```quiz
question: "sam has drained edge1 and both customer probes answer again. What does the commander write into the record next, besides the mitigation's time?"
choices:
  - text: "The residual risk: the shop now depends on edge2 and isp2 alone, and the plan to end that state"
    correct: true
    why: "The drain removed a spare path. Saying so, and planning the way out, keeps the team from forgetting that one more failure would take everyone down."
  - text: "Nothing: customers are served, so the incident can be resolved"
    why: "The suspect change is still on edge1 and the shop is single-homed. Resolving now would leave both in place with nobody watching."
  - text: "A new incident for the drain itself"
    why: "The drain is part of this incident's response. It belongs in this record, as an emergency change to review afterward."
```

<details class="deeper"><summary>Going deeper: rollback first, or drain first?</summary>

Jennifer Mace, a Google SRE, calls rollback "probably the most common generic mitigation".
The SRE book's chapter on emergency response tells of a configuration push that broke systems across
Google, undone by a second push: "Had this swift rollback not occurred, the outage could have lasted
considerably longer" ([SRE book ch. 13](https://sre.google/sre-book/emergency-response/)). The chapter is by
Corey Adam Baye, and the push it tells of went out globally on a Friday. A rollback removes the suspect and leaves no single point behind. In the drill,
though, it helps only if CHG-1014 is the cause, and it needs a pull request, a review and a deploy. A
drain helps whatever the cause, within seconds, and costs a spare path.

The drill drains first, because
the cause is not proven, then rolls back once jo has reviewed the revert. A team whose change is
clearly the cause, and whose rollback is fast and trusted, may do it the other way round. Mace's
warning applies to that trust: "Far too many think they have safe rollbacks, only to learn otherwise
during an outage."

</details>

## The incident record

The SRE book calls the commander's most important job keeping a **living incident document**: one
record, editable by several people at once, with the most important facts at the top. It is kept
after the incident for the postmortem. Atlassian runs its incidents from one ticket as the source of
truth, plus a shared incident state document.

The book's example document (its Appendix C) has these parts, and they are a good checklist:

| Part | Holds |
|---|---|
| summary and status | what is wrong, for whom, and where the response stands now |
| command post | where the team talks |
| command hierarchy | the current commander, operations, planning and communications leads, and the next commander |
| detailed status | what is known, what is being tried |
| exit criteria | what must be true to call it over, often the service's objectives met again |
| to-do list and bugs filed | work for later |
| timeline | each event and decision with its time |

In the drill labs the record is the incident issue in Gitea, the Git service the lab runs, and its
comments are the timeline.

<details class="deeper"><summary>Going deeper: the book's example document</summary>

The example incident document is titled "Shakespeare Sonnet++ Overload" and dated 2015-10-21
([Appendix C](https://sre.google/sre-book/incident-document/)).

</details>

```show
title: The record fills in as the incident runs
text: Step through the incident issue's parts as you would fill them.
simplifies: "Five of Appendix C's parts. The values are the drill's outline; the drill's issue form names its own fields."
scene: {type: table, from: "SRE book Appendix C, Example Incident State Document; the inc-drill story"}
tables:
  incident issue:
    columns: [part, now]
    rows:
      - [summary, ""]
      - [command, ""]
      - [exit criteria, ""]
      - [timeline, ""]
      - [status, ""]
simulate:
  - caption: "You open the issue: the summary says what users see, not a guess at the cause."
    tables: {"incident issue": {set: [[summary, "isp1's customers: no shop"], [status, declared]]}}
    mark: {"incident issue": {summary: info}}
  - caption: "Command: who leads and who holds each role, so anyone joining knows whom to ask."
    tables: {"incident issue": {set: [[command, "IC you, ops sam"]]}}
  - caption: "Exit criteria: what must be true to call it over. Writing them early stops the incident drifting on or ending too soon."
    tables: {"incident issue": {set: [[exit criteria, "both ISPs load the shop"]]}}
    mark: {"incident issue": {exit criteria: warn}}
  - caption: "Every decision and change goes into the timeline with its time."
    tables: {"incident issue": {set: [[timeline, "declared, ops lead, mitigation"], [status, mitigated]]}}
  - caption: "At the handover, the command line changes and says so; at the end, the record holds everything the postmortem needs."
    tables: {"incident issue": {set: [[command, "IC jo (from you), ops sam"], [status, resolved]]}}
    mark: {"incident issue": {command: ok, status: ok}}
```

## Handing over command

Incidents outlast people. The commander gets tired, a shift ends, or the incident changes shape and
needs someone else. Handing over is normal: PagerDuty's guide says handovers are encouraged and are no
sign of failure. Atlassian's handbook asks the incident manager to watch the team for fatigue and plan
the handovers.

The danger is a gap or an overlap: a moment where nobody thinks they lead, or two people do. The SRE
book's answer is a **clear, live handoff**. The outgoing commander briefs the new one in a call, says
something like "you're now the incident commander, okay?", and doesn't leave until the new commander
firmly acknowledges it. Then everyone is told. PagerDuty adds that the arrival of a more qualified
person does not necessarily change who commands.

The book states the purpose in one phrase: the handoff is clear and live "so that it's clear who is leading the
incident management efforts at all times" ([SRE book ch. 14](https://sre.google/sre-book/managing-incidents/)).
PagerDuty's commander training lists when a transfer happens: the commander is fatigued and can't go on,
the incident's complexity changes, a change of command is needed for effectiveness or efficiency, or a
personal emergency arises ([PagerDuty: Incident Commander](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander)).
Only the first is about tiredness.

A written handover makes the briefing complete: the current state, what has been tried, the open
questions, who holds each role, and when the next update is due. The United States' National Incident
Management System (NIMS), the document ICS is part of, asks the same of fire and rescue crews: a transfer of command includes a briefing with the essential information for carrying on, and
notifying everyone involved. In `inc-drill-handover` you write one for jo.

**A voice bridge or a written handover?** Many teams run a big incident on a call, the **voice bridge**.
PagerDuty's commander training has the handover happen there: the outgoing commander first tells the
new one out of band, then announces on the call "Everyone on the call, be advised, at this time I am
handing over command to [X]", and the new commander introduces themselves. A call is fast, and nobody
listening can miss the moment. But speech leaves nothing for whoever joins later, unless someone writes
it down; that is why PagerDuty's scribe makes sure the incident call is recorded.

A written handover is
slower and it stays: anyone reading the ticket a week later sees who commanded when. The two fit
together: brief on the call, and put the written handover and its time in the record. The drill has no
voice bridge, so the ticket is both channel and record, and jo's written acknowledgment carries the
moment command changed.

```show
title: A live handover from you to jo
text: Step through the handover messages; command changes only at the acknowledgment.
simplifies: "The channel is drawn as one party. In the drill these are comments on the incident issue."
scene:
  type: ladder
  from: "SRE book ch. 14 (clear, live handoff); PagerDuty incident commander training (transfer of command)"
  parties: [{you: "you (commander)"}, {jo: "jo"}, {all: "incident channel"}]
simulate:
  - caption: "You tell jo, outside the main channel, that you want to hand over."
    send: [{from: you, to: jo, label: "can you take command?"}]
  - caption: "You brief jo: the state, what was tried, open questions, roles, the next update's time."
    send: [{from: you, to: jo, label: "written handover: state, roles, next"}]
  - caption: "You say it plainly and wait. Until jo answers, you still command."
    send: [{from: you, to: jo, label: "you're now the commander, okay?"}]
    mark: {you: "still IC"}
  - caption: "jo acknowledges firmly. This is the moment command changes."
    send: [{from: jo, to: you, label: "yes, I have command"}]
    mark: {you: null, jo: "IC"}
  - caption: "In the end everyone is told who leads, so no one asks the wrong person."
    send: [{from: you, to: all, label: "command handed to jo"}, {from: jo, to: all, label: "jo here, I have command"}]
    mark: {all: "IC: jo"}
```

```quiz
question: "You told jo \"you've got it\" in a message and logged off. jo was in a meeting and saw it only much later. What did the handover miss?"
choices:
  - text: "jo's acknowledgment: until jo read it, nobody was commanding"
    correct: true
    why: "Command changes when the new commander confirms. Without it there is a gap where decisions wait and nobody knows it."
  - text: "Nothing, as long as the message was in the record"
    why: "A message that nobody has read hands nothing over. The live acknowledgment is what removes the doubt."
  - text: "Your manager's approval of the handover"
    why: "Handovers are normal and need no approval. They need a briefing and a clear yes from the person taking over."
```

<details class="deeper"><summary>Going deeper: follow-the-sun teams and handovers across sites</summary>

Some teams avoid night work by sharing on-call between offices in different time zones, each covering
its own daytime. The SRE book's chapter on being on call calls this a multi-site "follow the sun"
rotation, which "allows teams to avoid night shifts altogether". Its reason is health: "Night shifts
have detrimental effects on people's health." It also names the price: multi-site teams "incur
communication and coordination overhead", and it suggests at least six people per site for a dual-site
team.

For incidents, follow-the-sun means that a long incident is handed over not to a colleague who sat
beside you but to a site that slept through it. Everything this section asks of a handover matters
more: the next commander wasn't on the call and doesn't know the history, so the written state, the
open questions and the residual risk are all they have. An incident that outlasts a day passes through
every site in turn, and each handover is a moment where something can be dropped.

</details>

## Resolved, closed, reviewed

When is it over? Atlassian's handbook says an incident is **resolved** when the current or imminent
business impact has ended; then the emergency response stops, and cleanup and the postmortem begin.
The SRE book's example record has **exit criteria** for the same decision: in its example, the
service's availability and latency objectives met again for a set time. Writing those criteria early
means the decision is a check, not a mood.

The book's example is precise about it. Its incident has two exit criteria: a new sonnet added to the search corpus, and the service within its
availability (99.99%) and latency (99th percentile under 100 ms) objectives for 30 minutes or more
([SRE book, Appendix C](https://sre.google/sre-book/incident-document/)). The second is a **soak**, a clean
period that must pass before you believe the fix: not "it works now", but "it has worked for a while". The drill's exit criteria have the same shape, with a
shorter soak because the drill compresses time.

At resolution, the last communications go out: PagerDuty's guide asks for confirmation of full
recovery and a clear statement about any lasting effects. The record gets its resolved time. Then the
incident can be **closed**, with links to the work still to do: the problem record if the cause is
open, and the postmortem. The SRE Workbook warns against the opposite mistake too: call off the
response once the issue is mitigated, rather than keeping everyone in emergency mode.

The **review** comes last. It is module `ops-postmortem`'s subject, starting with `pm-primer`.

```show
title: The incident's states, one at a time
text: "Step through the shop's incident from the first failed page load to the review."
simplifies: "Five states, as this module uses them. Tools name their states differently; Atlassian's ticket starts as 'new' until someone takes it."
scene: {type: table, from: "SRE book ch. 14 and Appendix C; Atlassian incident handbook (Resolve); the inc-drill outline"}
tables:
  states:
    columns: [state, means, recorded]
    rows:
      - [detected, a page or report, ""]
      - [declared, process started, ""]
      - [mitigated, users served again, ""]
      - [resolved, impact over, ""]
      - [reviewed, postmortem done, ""]
simulate:
  - caption: "Detected: the page says customers behind isp1 can't load the shop. Nobody leads yet."
    tables: {states: {set: [[detected, a page or report, "page time"]]}}
    mark: {states: {detected: bad}}
  - caption: "Declared: there is a commander, a record and a severity."
    tables: {states: {set: [[declared, process started, "IC, severity"]]}}
    mark: {states: {declared: warn}}
  - caption: "Mitigated: a change by the operations lead has customers served again; the cause may still be unknown."
    tables: {states: {set: [[mitigated, users served again, "change and time"]]}}
    mark: {states: {mitigated: info}}
  - caption: "Resolved: the exit criteria are met and the impact is over. Final updates go out; the incident is closed with links to the follow-up."
    tables: {states: {set: [[resolved, impact over, "resolved time, links"]]}}
    mark: {states: {resolved: ok}}
  - caption: "In the end, reviewed: the postmortem uses the record to find the cause and the actions that feed back into the loop."
    tables: {states: {set: [[reviewed, postmortem done, "actions"]]}}
    mark: {states: {reviewed: ok}}
```

## When the fault is someone else's

Not every outage starts inside your network. An Internet provider loses a link, a cloud region fails, a
payment service stops answering. Your customers still see your shop broken, and the incident is still
yours to run. Atlassian's Statuspage tips put it plainly under "own the problem": an incident may
technically be caused by another provider, but in your customers' eyes it is a problem with your
service.

What changes is where the fix lives. You can't repair the provider's network, so the response has two
tracks. **Toward the provider:** someone contacts them and stays in touch. Mandi Walls's PagerDuty
article on vendor incidents (2024) suggests a person from the team that owns the vendor relationship
stays in touch with the vendor or watches its status, and passes the job on after a few hours if the
incident lasts. **Toward your users:** you still mitigate what you can on your side, and you still
communicate, working with your support team on what customers are told.

The provider's own **status page** is the first thing to read. It may already say "investigating",
which saves you hours of proving the fault is theirs. Walls notes that many chat tools can bring vendor
status pages into the team's channel, and Statuspage can show a provider's state on your page as a
**third-party component**: if Mailgun, the email service Statuspage itself uses, reports degraded
delivery, the matching component on your page degrades with it, automatically.

At Copperleaf, a provider fault would look different from the drill's. In `inc-drill-command`, sam's
status shows both BGP sessions Established, with prefixes received, so the drill's isp1 is not down: the
fault is on Copperleaf's side. Had the session to isp1 been down, the incident would be the same one,
with the same commander and record, plus a call to isp1. The generic mitigation would be the same too:
drain toward the provider that works.

```show
title: "Ours or theirs: the same incident, two directions"
text: "Step through a provider outage at Copperleaf, and what the commander sends each way."
simplifies: "A hypothetical: isp1's side fails, not the drill's fault. The steps follow the PagerDuty vendor article and Statuspage's tips; Copperleaf's contract with isp1 is not modeled."
scene:
  type: ladder
  from: "PagerDuty blog, Managing vendor incidents; Statuspage tips; inc-drill-command Part 1"
  parties: [{ic: "commander"}, {ops: "sam (ops)"}, {isp: "isp1"}, {cust: "status page"}]
simulate:
  - caption: "sam's status shows edge1's session to isp1 down. The fault looks like theirs; the incident is still yours."
    send: [{from: ops, to: ic, label: "isp1 session down"}]
    mark: {ic: "IC: still ours"}
  - caption: "Toward the provider: one named person contacts isp1 and reads its status page, and reports back."
    send: [{from: ic, to: isp, label: "case opened, contact named"}, {from: isp, to: ic, label: "their status: investigating"}]
  - caption: "Toward the users: you mitigate on your side. sam drains edge1, so traffic uses isp2."
    send: [{from: ic, to: ops, label: "drain edge1"}]
  - caption: "In the end the status page says what customers see, and owns it, without blaming isp1."
    send: [{from: ic, to: cust, label: "some can't load the shop; working on it"}]
    mark: {cust: "owned, no blame"}
```

```quiz
question: "The shop is down for isp1's customers, and isp1's status page says it is investigating a fault in its network. What does the commander do?"
choices:
  - text: "Keep the incident open and in command, name someone to stay in touch with isp1, and drain toward isp2"
    correct: true
    why: "Customers see your service broken, so the incident is yours. One person tracks the provider; the team mitigates on its own side meanwhile."
  - text: "Close the incident: it's isp1's fault, and isp1 is on it"
    why: "Your customers are still affected. Closing the incident leaves nobody leading your response or telling them anything."
  - text: "Post on the status page that isp1 has failed"
    why: "Statuspage's tips say to own the problem: in customers' eyes it is your service. Blaming a supplier in public doesn't help them."
```

## Practice before the real one

Nobody runs an incident well the first time under pressure. The plain idea: firefighters drill on a
burning practice house before they meet a real fire, and incident teams practice the same way. Three
kinds of practice are common, from cheapest to most real.

**Disaster role playing.** The SRE book's chapter 28, on bringing new SREs to on-call, describes a
weekly exercise Google teams call the "Wheel of Misfortune". A game master prepares a scenario, often a
past outage, and picks two people to play the primary and secondary on call. A page is announced, and
the pair say what they would do to mitigate and investigate, for 30 to 60 minutes.

The game master
answers as the system would ("the dashboard shows…"), plays any other team they escalate to, and steers
them away from red herrings. The chapter's point is that everyone in the room learns something: a tool,
an approach, or, for new people, that they could have solved it.

The chapter says why Google teams keep this "time-honored tradition": it brings together engineers of
wildly different experience, teaching newcomers the team's way of solving problems while keeping veterans
current on changes to the systems ([SRE book ch. 28](https://sre.google/sre-book/accelerating-sre-on-call/)).
Andrew Widdowson wrote that chapter. The exercise also goes by "Walk the
Plank", and the playful names are meant to make it less intimidating for new hires.
The emergency response chapter makes the same case from the other side: "A proper response takes
preparation and periodic, pertinent, hands-on training" ([SRE book ch. 13](https://sre.google/sre-book/emergency-response/)).

**Tabletop exercises.** A tabletop is the same idea for a whole organization, done as a discussion. The
United States Cybersecurity and Infrastructure Security Agency (CISA) publishes free tabletop exercise
packages, each with template objectives, a scenario and discussion questions, so a team can talk
through how it would handle a threat. Nothing is broken; the plans and the people are what is tested.

**Game days.** A game day goes further: in the words of Amazon Web Services' Well-Architected glossary,
it "simulates a failure or event to test systems, processes, and team responses". Something really
fails, on purpose, in a safe place. The SRE book's chapter 28 has a version too: break a test copy of a
real system ("Break real things, fix real things") before someone goes on call.

The drill labs of this module sit between role play and a game day. The fault is real (a deploy puts a
blackhole route on edge1), and the colleagues are rules that answer in the ticket. `inc-troubleshooting`
then gives you incidents whose process went wrong, to find what failed.

```show
title: "Three ways to practice"
text: "Step through what is real in each kind of practice."
simplifies: "One line per kind; teams mix them. The drill's row is this module's labs."
scene:
  type: lanes
  from: "SRE book ch. 28; CISA tabletop packages; AWS Well-Architected, game day; inc-drill"
  lanes: [{fault: "the fault"}, {people: "the people"}, {tests: "what it tests"}]
  slots: [{role: "role play"}, {table: "tabletop"}, {game: "game day"}, {drill: "the drill"}]
  items:
    - {id: f1, lane: fault, at: role, text: "described", hidden: true}
    - {id: p1, lane: people, at: role, text: "two on call, a GM", hidden: true}
    - {id: t1, lane: tests, at: role, text: "what they would do", hidden: true}
    - {id: f2, lane: fault, at: table, text: "a scenario", hidden: true}
    - {id: p2, lane: people, at: table, text: "the organization", hidden: true}
    - {id: t2, lane: tests, at: table, text: "the plans", hidden: true}
    - {id: f3, lane: fault, at: game, text: "really injected", hidden: true}
    - {id: p3, lane: people, at: game, text: "the real team", hidden: true}
    - {id: t3, lane: tests, at: game, text: "systems and people", hidden: true}
    - {id: f4, lane: fault, at: drill, text: "a real deploy", hidden: true}
    - {id: p4, lane: people, at: drill, text: "you; bots as colleagues", hidden: true}
    - {id: t4, lane: tests, at: drill, text: "your record", hidden: true}
simulate:
  - caption: "Disaster role play: the game master describes the system; two people say what they would do. Weekly, cheap, nothing breaks."
    pins: {now: role}
    add: [f1, p1, t1]
    mark: {f1: muted}
  - caption: "Tabletop: a whole organization talks a scenario through, from template questions. The plans are tested, not the systems."
    pins: {now: table}
    add: [f2, p2, t2]
    mark: {t2: info}
  - caption: "Game day: something really fails, on purpose, somewhere safe. Systems, processes and people are all tested."
    pins: {now: game}
    add: [f3, p3, t3]
    mark: {f3: warn, t3: ok}
  - caption: "In the end, the drill: the fault is a real deploy, the colleagues are rules, and the checks read your record."
    pins: {now: drill}
    add: [f4, p4, t4]
    mark: {f4: warn, t4: ok}
```

```quiz
question: "Your team wants to find out whether its handover rules work, without breaking anything. Which practice fits best?"
choices:
  - text: "A disaster role play: a game master runs a past outage and the team says what it would do, handover included"
    correct: true
    why: "Role play tests the people and the process at no risk. A handover is something people do and say, which role play exercises well."
  - text: "A game day that breaks a production router"
    why: "A game day really fails something. That is more than you need to test a handover, and production is not a safe place for it."
  - text: "Nothing: the next real incident will show it"
    why: "Finding a gap in the handover during a real outage costs customers. Practice is where gaps should be found."
```

## What goes wrong and how you'd see it

Most failed incident responses fail in the process, not in the diagnosis. Each of these has a sign you
can see in the record or the network:

- **Nobody declared.** Several people work the problem in private messages; there is no ticket, no
  commander and no timeline. You see it when someone asks "who is on this?" and three people answer.
- **Two commanders, or none.** A handover message without an acknowledgment, or two people giving sam
  orders. You see it in the record: two "I'm commander" comments, or a gap with none.
- **Freelancing.** A change that is not in the timeline. You see it when a router's own log disagrees
  with the record: in the drill, edge1's `/var/log/frr-apply.log` lists every line a deploy changed, and
  each should match an entry.
- **Stuck in mitigated.** The drain stays for days after customers were served, and the residual risk is
  forgotten. You see it when the drill's **Is edge1 drained?** test still prints `bgp graceful-shutdown`
  long after the incident closed.
- **Resolved too soon.** Nobody wrote exit criteria, so the incident is called over the moment the probes
  turn green, and reopened when they fail again. You see two "resolved" entries in one timeline.
- **The wrong start time.** The timeline starts at the page, not the first failed probe, and the review
  underestimates how long customers waited.

```show
title: "Signs of a response going wrong"
text: "Step through each failure and the sign that gives it away."
simplifies: "Six failures, one sign each. The signs are where this module's labs let you look; real teams have more."
scene: {type: table, from: "SRE book ch. 14 and Appendix C; inc-drill series.yaml tests; inc-drill-handover"}
tables:
  signs:
    columns: [failure, the sign]
    rows:
      - [nobody declared, ""]
      - [two commanders, ""]
      - [freelancing, ""]
      - [stuck in mitigated, ""]
      - [resolved too soon, ""]
      - [wrong start, ""]
simulate:
  - caption: "Nobody declared: work happens in private, and nobody knows who leads."
    tables: {signs: {set: [[nobody declared, "no ticket; 'who is on this?'"]]}}
    mark: {signs: {nobody declared: bad}}
  - caption: "Two commanders, or none: the handover was never acknowledged."
    tables: {signs: {set: [[two commanders, "no ack, or two 'I'm IC'"]]}}
    mark: {signs: {two commanders: bad}}
  - caption: "Freelancing: a router's change log has a line the timeline doesn't."
    tables: {signs: {set: [[freelancing, "frr-apply.log vs timeline"]]}}
    mark: {signs: {freelancing: bad}}
  - caption: "Stuck in mitigated: the drain outlives the incident, and nobody is watching the single path."
    tables: {signs: {set: [[stuck in mitigated, "still drained after close"]]}}
    mark: {signs: {stuck in mitigated: warn}}
  - caption: "Resolved too soon: no exit criteria, and the incident reopens."
    tables: {signs: {set: [[resolved too soon, "two 'resolved' entries"]]}}
    mark: {signs: {resolved too soon: warn}}
  - caption: "In the end, the wrong start: the page time, not the first failed probe, so the impact looks shorter than it was."
    tables: {signs: {set: [[wrong start, "timeline starts at the page"]]}}
    mark: {signs: {wrong start: warn}}
```

```quiz
question: "A week after an incident, edge1's change log shows a line added at 02:10 that no timeline entry mentions. What does that point to?"
choices:
  - text: "Someone changed the router during the incident without it being recorded: freelancing, or a scribe who missed it"
    correct: true
    why: "Every change during an incident should be in the timeline. A change the record doesn't know about is what the review has to explain."
  - text: "Nothing: router logs and incident records are kept for different reasons"
    why: "They describe the same events. When they disagree, one of them is incomplete, and the review needs both."
  - text: "The log's clock is wrong"
    why: "Possible, and worth checking, but the first question is whether the change was made and recorded. A wrong clock would shift every line, not add one."
```

## Seen in the drill: the record of INC #2

The drill's own record shows the whole shape of this lesson. These times are from one capture run of the
four `inc-drill` labs, as their READMEs print them (`inc show`, the pager's list, edge1's
`frr-apply.log`):

| Time (UTC) | Event | Where it is recorded |
|---|---|---|
| 21:49:19 | the deploy window's run starts, commit `e2dcea5` (CHG-1014) | `pr runs`, in sam's answer |
| 21:49:21 | edge1 applies the blackhole route | edge1's `frr-apply.log` |
| 21:49:28 | cust1's first failed probe: **the incident starts** | the probes, via Prometheus |
| 21:49:36 | sam joins the open ticket as operations lead | a comment on #2 |
| 21:49:54 | page `P0001` to you | the pager |
| 21:57:56 | page acknowledged; declared SEV-2, you commander | your timeline entry |
| 22:03:51 | sam lists what changed: one merge, one deploy | a comment |
| 22:04:00 | sam's drain of edge1 is done: **mitigated** | sam's `Done:`; your entry, written at 22:08:50 |
| 22:13:51 | jo has command | jo's comment |
| 22:18:21 | the revert's deploy takes the blackhole route and the drain off edge1 | edge1's `frr-apply.log` |
| 22:19:53 | resolved: both probes clean for 60 s after the rollback | your timeline entry |

Read it the way a review would. The blackhole route went onto edge1 7 seconds before the first failed
probe, which is why CHG-1014 is the prime suspect, but only a suspect until the rollback proves it. The
page came 26 seconds after the start: the alert's 20-second window, Alertmanager's grouping, and the
pager. The incident's own clock starts at 21:49:28, not at the page.

In this run the ticket was open before the page arrived: sam answered it at 21:49:36, 18 seconds
before `P0001`. Declaring doesn't have to wait for a page; the customer probes already showed cust1
failing. The timeline entry for the declaration, though, says 21:57:56, because it was written together
with the acknowledgment. A review would ask which time is the declaration, and the ticket's own history
answers it. The mitigation's entry, written at 22:08:50, rightly carries the time it happened, 22:04:00.

From start to mitigation, isp1's customers couldn't load the shop for **14 minutes 32 seconds**; the
command lab notes that most of that is the reference solution's pace, since time is compressed in the
drill.

```show
title: "INC #2, from the first failed probe to resolved"
text: "Step through the drill's record and the durations a review takes from it."
simplifies: "Nine events from one run; the comments are shortened."
scene: {type: table, from: "inc-drill capture run 2026-12-25 21:49-22:20Z (the four READMEs' output)"}
tables:
  record:
    columns: [time (UTC), event, since start]
    rows: []
simulate:
  - caption: "The deploy window's run starts at 21:49:19 and edge1 applies the blackhole route at 21:49:21. At 21:49:28 cust1's probe fails for the first time: the incident's start."
    tables: {record: {set: [["21:49:19", "deploy run starts", "−9 s"], ["21:49:28", "first failed probe", "0"]]}}
    mark: {record: {"21:49:28": bad}}
  - caption: "The ticket is already open when sam answers at 21:49:36; the page arrives at 21:49:54, 26 seconds after the start."
    tables: {record: {set: [["21:49:36", "sam joins the ticket", "8 s"], ["21:49:54", "page P0001", "26 s"]]}}
    mark: {record: {"21:49:54": warn}}
  - caption: "The timeline entry for the acknowledgment and the declaration says 21:57:56."
    tables: {record: {set: [["21:57:56", "acked; declared SEV-2", "8 min 28 s"]]}}
    mark: {record: {"21:57:56": info}}
  - caption: "sam's drain is done at 22:04:00: mitigated, 14 minutes 32 seconds after the start. That is the impact the review starts from."
    tables: {record: {set: [["22:04:00", "drain done: mitigated", "14 min 32 s"]]}}
    mark: {record: {"22:04:00": ok}}
  - caption: "In the end jo commands from 22:13:51, the revert reaches edge1 at 22:18:21, and the incident is resolved at 22:19:53, once both probes are clean for 60 s."
    tables: {record: {set: [["22:13:51", "jo has command", "24 min 23 s"], ["22:18:21", "revert deployed", "28 min 53 s"], ["22:19:53", "resolved", "30 min 25 s"]]}}
    mark: {record: {"22:19:53": ok}}
```

<details class="deeper"><summary>Going deeper: why "mean time to X" misleads</summary>

The 14 minutes 32 seconds above are a fact about one incident, and a review should use it. Averaging such numbers
across many incidents gives the familiar metrics: mean time to recovery (MTTR), mean time to mitigation
(MTTM), and others, often called MTTx together. Teams like them because one number fits on a dashboard.

Štěpán Davidovič of Google's SRE team tested them in the report *Incident Metrics in SRE* (O'Reilly,
2021). Incident durations, he shows from three public data sets and Google's own, follow a positively
skewed distribution: most incidents resolve quickly, a few last very long, and the variance is huge.

He then ran a Monte Carlo simulation: draw two sets of real incident durations at random, as two
periods would bring them, and compare their MTTR. Even when the simulation shortened every incident by
10%, 38% of the runs for one company showed no improvement in MTTR. When the simulation changed nothing, one company still
had a 19% chance of seeing MTTR improve by half an hour or more.

His conclusion: MTTx "cannot be used
for many practical purposes where it has been advertised to be useful", such as judging reliability
trends or the result of a new policy, because incidents are few and their durations vary so much. The
median has the same problem.

What survives is the timeline itself. For one incident, "start to mitigated" tells the review where
the minutes went: here, 26 seconds to the page, eight and a half minutes to the declaration entry, and
six more to the drain. Module `ops-postmortem` reviews this incident from its record.

</details>

```quiz
question: "From INC #2's record, how long were isp1's customers unable to load the shop?"
choices:
  - text: "14 minutes 32 seconds: from the first failed probe at 21:49:28 to the drain done at 22:04:00"
    correct: true
    why: "The impact starts when customers were first affected, from the probes' record, and ends at the mitigation."
  - text: "14 minutes 6 seconds: from the page at 21:49:54 to the drain"
    why: "The page came after the start. Starting from it hides the 26 seconds customers had already waited before the pager said anything."
  - text: "6 minutes 4 seconds: from the declaration entry at 21:57:56"
    why: "The declaration is when the response took shape, not when customers started waiting."
```

## Summary

- An incident is about today's users and ends when the impact on them is over. The cause gets its own problem record, which can stay open for weeks.
- Declare early: if a second team is needed, if customers can see the outage, or if it is unsolved after an hour, one yes is enough.
- Set severity by what users can and can't do, not by the size of the fault. When two levels both seem to fit, take the higher one and review it in the postmortem.
- One commander leads and decides, and only the operations lead's team changes the system. The commander holds every role not handed out.
- Mitigate first: stop the impact by whatever safe means you have, keep the evidence, and find the root cause later.
- A mitigation leaves a residual risk. Say it in the record, watch what you now depend on, and plan the way out.
- Command changes only when the new commander acknowledges it. Until then the old commander still leads.
- Resolve when the exit criteria, written early, are met; then close with links to the work still to do, and review the incident from its record.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Problem record | the record that asks what underlying cause made an incident happen, and whether it could happen again | The incident and the problem record |
| Declare | to say that this is an incident and the incident process starts now | Declare early |
| Severity | how bad an incident is, and so how big and how fast the response must be | Severity: how bad, for whom |
| Service level objective (SLO) | a target value, or range of values, for a measured service level | Severity: how bad, for whom |
| Incident commander | the person who leads: holds the big picture, hands out roles and decides | Who does what: the incident command roles |
| Operations lead | the one whose team alone changes the system during the incident | Who does what: the incident command roles |
| Mitigation | an action that stops or reduces the harm to users without necessarily fixing the cause | Mitigate first, find the root cause later |
| Root cause | why it broke | Mitigate first, find the root cause later |
| Residual risk | harm that hasn't happened, but would if one more thing failed | After the mitigation: the risk left behind |
| Emergency change | a change made during an incident outside the normal path, still recorded, and reviewed soon afterward | After the mitigation: the risk left behind |
| Exit criteria | what must be true to call the incident over | The incident record |
| Resolved | the current or imminent impact has ended, so the emergency response stops | Resolved, closed, reviewed |

## Check your understanding

1. The shop loads again but nobody knows why it broke. Which records are open now, and who owns each?

   <details class="deeper"><summary>Answer</summary>

   The incident stays open until the exit criteria hold, owned by the commander. A problem record for the
   unknown cause is opened and linked, owned by whoever will find and remove the cause; it can stay open
   for weeks after the incident closes.

   </details>

2. A colleague says "let's not declare yet, it might fix itself". Which of the three questions would you
   ask, and what does it cost to declare and be wrong?

   <details class="deeper"><summary>Answer</summary>

   "Can customers see it?" is usually the quickest yes. Declaring and being wrong costs a few messages
   and a closed ticket; not declaring and being wrong costs the time everyone spent working alone.

   </details>

3. Your severity scale has two levels that both seem to fit. What do you choose, and when do you
   revisit it?

   <details class="deeper"><summary>Answer</summary>

   The higher one, now, and you revisit it in the postmortem rather than arguing during the incident.
   A scale written as checkable facts (which probes fail) makes the doubt rarer.

   </details>

4. Why does the commander hand out the hands-on work instead of doing it, even when they know the fix?

   <details class="deeper"><summary>Answer</summary>

   Someone has to hold the big picture: the residual risk, the updates, the next decision. A commander
   with their hands on a router is not leading, and only the operations lead's team should change the
   system.

   </details>

5. What must a handover contain, and at what moment does command actually change?

   <details class="deeper"><summary>Answer</summary>

   The state, what was tried, the open questions, who holds each role and when the next update is due.
   Command changes when the new commander acknowledges it, and everyone is then told.

   </details>

6. sam has drained edge1. What is single now, and what ends that state?

   <details class="deeper"><summary>Answer</summary>

   The shop depends on edge2 and isp2 alone. The rollback of CHG-1014 through the pipeline removes both
   the blackhole route and the drain, and both paths serve again.

   </details>

7. isp1's status page reports a fault in its network, and your customers behind isp1 can't shop. Whose
   incident is it, and who talks to isp1?

   <details class="deeper"><summary>Answer</summary>

   Yours: your customers see your service broken. One named person stays in touch with isp1 and watches
   its status page, while the team mitigates on its own side (a drain toward isp2).

   </details>

## Where you'll see this

- `inc-reading-comms`: the communications lead's job, the update and the status page.
- `inc-drill-declare`: open the incident issue, set severity from the impact table, take command.
- `inc-drill-command`: ask, decide and delegate; mitigate before the cause is known.
- `inc-drill-comms`: updates to priya and the status page on a cadence.
- `inc-drill-handover`: hand command to jo with a written handover, then resolve and close.
- `chg-window-standard` (ops-change): the edge drain as a standard change, and an emergency change reviewed after.
- The lab "When the incident gets bigger" (this module): the drain's residual risk comes true, and you raise
  the severity, page someone by name and set exit criteria.
- `inc-troubleshooting`: incidents whose process went wrong.
- `pm-primer` (ops-postmortem): the review the record feeds.

## Reference

- [SRE book, ch. 14, Managing Incidents](https://sre.google/sre-book/managing-incidents/): the roles
  (incident command, operational work, communication, planning); the commander holds roles not
  delegated; only the operations team modifies the system; "freelancing" in the unmanaged example; the
  living incident document; clear, live handoff with firm acknowledgment; the three questions for
  declaring; best practices ("stop the bleeding, restore service, and preserve the evidence")
- [SRE book, Appendix C, Example Incident State Document](https://sre.google/sre-book/incident-document/):
  the record's parts, including command hierarchy, next incident commander, exit criteria and timeline;
  exit criteria stated as objectives met again
- [SRE book, ch. 12, Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/):
  triage: make the system work as well as it can first; the pilot's "fly the airplane"; stopping the
  bleeding; preserving evidence such as logs
- [SRE book, ch. 4, Service Level Objectives](https://sre.google/sre-book/service-level-objectives/):
  definition of an SLO
- [SRE Workbook, ch. 9, Incident Response](https://sre.google/workbook/incident-response/): based on the
  Incident Command System, set up in 1968 by firefighters for wildfires; the three Cs; incident
  commander, communications lead, operations lead; "declare incidents early and often"; managed incidents
  resolve faster; first stop the impact; call off the response once mitigated
- [FEMA IS-100.C, Introduction to the Incident Command System](https://training.fema.gov/is/courseoverview.aspx?code=IS-100.c):
  an online independent-study course on ICS; its objectives cover the Incident Commander, Command Staff and General Staff
- [PagerDuty incident response guide: Different Roles](https://docs.pagerduty.com/ops-guides/incident-response-guide/different-roles):
  incident commander, deputy, scribe, subject matter expert, customer and internal liaison; the
  commander delegates all repair actions; the deputy as "hot standby" who manages the incident call; the
  customer liaison posts approved public messages and reports how many customers are affected; the
  scribe makes sure the incident call is recorded (source: [incident-response-docs](https://github.com/PagerDuty/incident-response-docs), Apache-2.0)
- [PagerDuty: Severity Levels](https://docs.pagerduty.com/ops-guides/incident-response-guide/severity-levels):
  SEV-1 to SEV-5 and their examples (SEV-1: a critical state actively affecting a large number of customers); if unsure, the higher one; don't litigate severity during the incident
- [PagerDuty: Incident Commander training](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander):
  transfer of command, its reasons, handovers are encouraged, a more qualified arrival does not
  necessarily change command; the out-of-band notice and the announcement on the call ("Everyone on the
  call, be advised…"); deputies as qualified as the commander, paging responders and tracking task times
- [PagerDuty: External Communication Guidelines](https://docs.pagerduty.com/ops-guides/incident-response-guide/external-comms):
  the resolution message confirms full recovery and states lasting effects
- [Atlassian Incident Management Handbook: incident response](https://www.atlassian.com/incident-management/handbook/incident-response):
  the incident manager, tech lead and communications manager; one ticket as source of truth and an
  incident state document; a severity matrix based on customer impact; planning handovers for fatigue;
  resolved when business impact has ended; a new incident ticket waits in a "new" state until an incident manager takes it
- [Atlassian: Incident communication best practices](https://www.atlassian.com/incident-management/incident-communication):
  a severity line ideally around a measurable metric
- [Atlassian: Problem management](https://www.atlassian.com/itsm/problem-management): problem management
  as removing the underlying causes of incidents; keeping it close to incident management
- [PagerDuty: Customer Liaison training](https://docs.pagerduty.com/ops-guides/incident-response-guide/customer-liaison):
  the liaison should be from the Customer Support team or have had customer-support training
- [Atlassian: Major incident management](https://www.atlassian.com/incident-management/itsm/major-incident-management):
  SEV 1 (down for all customers) and SEV 2 (down for a subset) are major incidents at Atlassian; SEV 3 is not
- [IT Process Wiki: Incident Management](https://wiki.en.it-processmaps.com/index.php/Incident_Management):
  ITIL's major incidents, "serious interruptions of business activities" solved with greater urgency, a
  special procedure and a temporary major incident team led by the incident manager; the page follows ITIL
  V3 and notes that ITIL 4 treats incident management as a practice
- [FEMA, National Incident Management System, third edition (2017)](https://www.fema.gov/sites/default/files/2020-07/fema_nims_doctrine-2017.pdf):
  manageable span of control (optimal one supervisor to five subordinates, a guideline) and its factors;
  establishment and transfer of command with a briefing and notifying all personnel; Unified Command
  with jointly approved objectives; unity of command
- [Jennifer Mace, Generic mitigations (O'Reilly Radar, 2020)](https://www.oreilly.com/content/generic-mitigations/):
  the definition and list (rollback, data rollback, degrade, upsize, block list, drain, quarantine);
  rollback "probably the most common"; drains for multi-homed services; untested rollbacks
- [SRE book, ch. 13, Emergency Response](https://sre.google/sre-book/emergency-response/): the
  change-induced emergency and its swift rollback
- [SRE book, ch. 11, Being On-Call](https://sre.google/sre-book/being-on-call/): multi-site "follow the
  sun" rotations, night shifts and health, coordination overhead, six per site in a dual-site team
- [SRE book, ch. 28, Accelerating SREs to On-Call and Beyond](https://sre.google/sre-book/accelerating-sre-on-call/):
  Disaster Role Playing (the Wheel of Misfortune: a game master, two on-callers, 30–60 minutes, weekly);
  Break Real Things, Fix Real Things
- [CISA Tabletop Exercise Packages](https://www.cisa.gov/resources-tools/services/cisa-tabletop-exercise-packages):
  template exercise objectives, scenarios and discussion questions
- [AWS Well-Architected glossary: game day](https://wa.aws.amazon.com/wellarchitected/2020-07-02T19-33-23/wat.concept.gameday.en.html):
  "A game day simulates a failure or event to test systems, processes, and team responses."
- [Mandi Walls, Managing vendor incidents (PagerDuty blog, 2024)](https://www.pagerduty.com/blog/incident-management-response/managing-vendor-incidents/):
  a point of contact who stays in touch with the vendor or watches its status, handed off after a few
  hours; vendor status pages in the team's chat; working with support on customer notifications
- [Atlassian Statuspage: Incident communication tips](https://support.atlassian.com/statuspage/docs/incident-communication-tips/):
  own the problem, even when another provider caused it
- [Atlassian Statuspage: Add a third-party component](https://support.atlassian.com/statuspage/docs/add-a-third-party-component/):
  third-party components follow an external service's status automatically (the Mailgun example)
- [Fred Hebert, Against incident severities, favor incident types (Honeycomb blog)](https://www.honeycomb.io/blog/against-incident-severities-favor-incident-types):
  severity raised to get hands, underplayed to avoid roping in other departments, skewed by metrics and
  targets; longer debates as a scale covers more
- [Štěpán Davidovič, Incident Metrics in SRE (Google, O'Reilly 2021)](https://sre.google/resources/practices-and-processes/incident-metrics-in-sre/)
  ([PDF](https://sre.google/pdf/IncidentMeticsInSre.pdf)): positively skewed incident durations; the
  Monte Carlo simulation (38% of runs with no MTTR improvement despite 10% shorter incidents; a 19% chance
  of a half-hour "improvement" with no change); MTTx unfit for trends or evaluating changes; the median
  likewise
- [NIST SP 800-61 Rev. 3, Incident Response Recommendations and Considerations for Cybersecurity Risk Management: A CSF 2.0 Community Profile](https://csrc.nist.gov/pubs/sp/800/61/r3/final)
  (Nelson, Rekhi, Souppaya, Scarfone; NIST, April 2025): authors, date, supersedes Rev. 2 of 08/06/2012, tied
  to CSF 2.0
- [NIST CSRC glossary: incident](https://csrc.nist.gov/glossary/term/incident): the definition from 44 U.S.C.
  § 3552 ("without lawful authority"; violations of law or security policies)
- [SRE Workbook, ch. 9, Incident Response](https://sre.google/workbook/incident-response/) (more): the
  chapter's authors (Mace, Oertel, Thorne, Chakrabarti of PagerDuty, with Ma and Yang); the case study's
  reasons for declaring early
- [Wikipedia: ITIL](https://en.wikipedia.org/wiki/ITIL), History: the recommendations of the UK government's Central Computer and Telecommunications Agency in the 1980s,
  responding to growing dependence on IT (its footnote 4, Clifford and van Bon, 2008)
- [Wikipedia: FIRESCOPE](https://en.wikipedia.org/wiki/FIRESCOPE): the 1970 fires, more than half a million
  acres, 700 structures, 16 lives (its footnote 3, Phillips, *California aflame! September 22 – October 4,
  1970*, 1971)
- [Wikipedia: Incident Command System](https://en.wikipedia.org/wiki/Incident_Command_System), History:
  the 1970 response's problems in communication and management (its footnotes 7 and 8, California's
  Standardized Emergency Management System guidelines)
- [California Office of Emergency Services, The history of FIRESCOPE in California (July 1, 2019)](https://www.news.caloes.ca.gov/the-history-of-firescope-in-california):
  FIRESCOPE formed after the 1970 wildfires by the state, its emergency services office and local fire departments; the acronym;
  ICS "a FIRESCOPE product"; the model for NIMS
- [SRE book, ch. 14, Managing Incidents](https://sre.google/sre-book/managing-incidents/) (more): written
  by Andrew Stribblehill; separation of responsibilities and autonomy; the purpose of a clear, live handoff
- [PagerDuty: Incident Commander training](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander)
  (more): keep the incident moving; a wrong decision better than none; the Apollo 13 clips and Gene Kranz;
  the four reasons for a transfer of command
- [SRE book, ch. 12, Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/)
  (more): written by Chris Jones; "you aren't helping your users if the system dies while you're
  root-causing"; freezing a system that may be corrupting data
- [SRE book, ch. 13, Emergency Response](https://sre.google/sre-book/emergency-response/) (more): written
  by Corey Adam Baye; the change pushed globally on a Friday; "periodic, pertinent, hands-on training"
- [SRE book, Appendix C](https://sre.google/sre-book/incident-document/) (more): "Shakespeare Sonnet++
  Overload: 2015-10-21"; its two exit criteria (99.99% availability, 99th percentile under 100 ms, 30+ minutes)
- [SRE book, ch. 28](https://sre.google/sre-book/accelerating-sre-on-call/) (more): written by Andrew
  Widdowson; why teams role-play ("time-honored tradition", mixed experience levels, "Walk the Plank")
- `inc-drill-declare`, `inc-drill-command`, `inc-drill-handover` (README outputs of one capture run,
  2026-12-25 21:49–22:20Z): INC #2's page, timeline, sam's answers, the drain, edge1's `frr-apply.log`, the
  revert's deploy and the resolved entry (Seen in the drill)

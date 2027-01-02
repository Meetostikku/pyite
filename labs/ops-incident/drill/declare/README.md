# Declare: the page, the form and the severity

## Introduction

**What declaring is, and the problem it solves.** A page tells you that something customers depend on looks
wrong. It doesn't yet say who is in charge, how bad it is, or where the facts will be written down. Until
someone answers those three questions, everyone who joins works on their own idea. Declaring an incident
answers them in one step: an incident record is opened, a severity is set from what customers see, and one
person takes command.

**Where it came from.** `inc-primer` tells the story: incident command came from California's wildfire crews,
by way of the Incident Command System (ICS), into the practice of Google and PagerDuty. This lab is its first
step. Google's *Site Reliability Workbook*, the companion to the Site Reliability Engineering (SRE) book, puts
the rule for it plainly: "declare incidents early and often"
([SRE Workbook ch. 9](https://sre.google/workbook/incident-response/)).

**Where it's used today.** Companies declare through a form much like this lab's. Atlassian runs its
incidents from one ticket as the source of truth, with a severity matrix based on customer impact
([Atlassian Incident Management Handbook](https://www.atlassian.com/incident-management/handbook/incident-response)),
and PagerDuty's public guide defines five severities, SEV-1 to SEV-5
([PagerDuty: Severity Levels](https://docs.pagerduty.com/ops-guides/incident-response-guide/severity-levels)).

**Where this lab fits.** This is the first of the four labs of the drill series `inc-drill` in module
`ops-incident`, after the readings `inc-primer` and `inc-reading-comms`. You declare the incident here;
`inc-drill-command` takes command and gets customers back, `inc-drill-comms` keeps the service owner and the
status page informed, and `inc-drill-handover` hands over, resolves and closes. `inc-escalate` then makes an
incident bigger.

## Before you start

- `inc-primer`: declaring early, severity by customer impact, the roles and the record.
- `inc-reading-comms`: who needs to know what (you use it from `inc-drill-comms` on).
- `oncall-primer` (ops-oncall): what a page is, and what acknowledging it means.
- Working in a Linux shell: running a command with options and quoted text, and reading its output.
- The four labs of this series share one network and one incident: work them in order, without restarting.

## Scenario

You are on call tonight for Copperleaf Outfitters, a small online shop. Its web servers `web1` and `web2` sit
behind two routers, `edge1` and `edge2`, each connected to its own Internet provider (`isp1`, `isp2`) over the Border Gateway Protocol (BGP). Two
probes play customers: `cust1` buys through isp1, `cust2` through isp2, and each asks the shop for its page
every second, as a shopper's browser would.

The team works in Gitea, a Git service with tickets and pull requests: `netops/network` holds the routers' configurations and the deploy pipeline,
`netops/docs` the published network documentation, and `ops/tracker` the tickets: requests, changes (CHG-…),
incidents and postmortems. Your colleagues answer there too: sam (network engineer), priya (the shop's service
owner), jo (your on-call partner) and lee (the manager). In this lab they are bots that follow fixed rules; what
they say comes from the live network.

Some time after the lab starts, your pager goes off.

| Node | Role | Address on the ops network |
|---|---|---|
| `ctl` | your workstation: `inc`, `pr`, `ssh` to the routers | `192.168.0.10` |
| `git` | Gitea with its runner (the deploy pipeline) and the colleagues (pyite-bots) | `192.168.0.11` |
| `mon` | Prometheus, Alertmanager, the pager (pyite-pager), ntfy and the status page (Gatus) | `192.168.0.12` |
| `edge1`, `edge2` | the edge routers (FRR), BGP to isp1 and isp2, autonomous system (AS) 64500 | `192.168.0.1`, `.2` |
| `core1`, `core2` | the core routers (FRR), Open Shortest Path First (OSPF), one shop local area network (LAN) each | `192.168.0.3`, `.4` |
| `isp1`, `isp2` | the Internet providers, AS 64511 and AS 64512 | — |
| `web1`, `web2` | the shop's web servers, `198.51.100.10` and `198.51.100.74` | `192.168.0.31`, `.32` |
| `cust1`, `cust2` | a customer behind each provider, running ops-probe | `192.168.0.41`, `.42` |

### What's real here, and what isn't

- **Every node is a container** on the lab's virtual machine (VM). FRR, Gitea and its runner, Prometheus,
  Alertmanager, ntfy and Gatus are the real programs.
- **The colleagues are rules.** pyite-bots reads each new comment in the incident ticket and answers as sam,
  priya, jo or lee when a rule matches (`cat /etc/pyite-bots/rules.yaml` on `git` shows them all). sam's
  answers run real commands on `ctl` and report what they print.
- **The pager is small.** pyite-pager receives Alertmanager's alerts and sends each page as a push message
  through ntfy, as a paging service does through its app; its own web page on `mon` lists the pages.
- **Time is compressed.** The deploy window, which opens at night at a real company, opens a minute or two
  after the lab starts. Nothing in the drill measures how fast you are.

## Concepts for this lab

### What a page asks of you

A **page** is a message that says "a person must look at this now". The pager sends it to whoever is on call
and keeps sending, to the next person in the escalation, until somebody **acknowledges** it. Acknowledging says
"I have it": it stops the escalation, and it makes you responsible for what comes next. It does not say the
problem is understood, only that someone is on it (`oncall-primer`).

The page is a symptom, not an incident yet. Your first minutes go to one question: is this an incident? The Site Reliability Engineering (SRE)
book gives three tests (`inc-primer`): do you need a second team, can customers see it, is it unsolved after an
hour? One yes is enough.

### The incident form and the severity table

Copperleaf declares an incident by opening an issue in `ops/tracker` with the **Incident** form. The form asks
for the facts the response needs from the start:

| Field | What goes in it |
|---|---|
| Severity | SEV-1 to SEV-4: the first row of the table in `ops/tracker`'s README that is true for what customers see now |
| Customer impact | who can't do what, and how you know (which probe, since when) |
| Started | when customers were first affected, not when you noticed; in Coordinated Universal Time (UTC) |
| Exit criteria | what must be true to call the incident over, and for how long: the README's default is both customer probes clean for 60 seconds after the last change |
| Incident commander | you, until you hand over |
| Operations lead | the one person who changes the network |
| Communications lead, Scribe | who writes the updates, who keeps the timeline (you, if nobody else) |

The exit criteria are written now, at the start, on purpose. Written while nobody is yet tired or relieved, they
turn "is it over?" into a check against the record instead of a mood.

The SRE book's example incident document (its Appendix C) has the same part, **Exit Criteria**, and one of its
two criteria is the service's availability and latency objectives met for 30 minutes or more. It states them as
numbers: 99.99% availability and a 99th-percentile latency under 100 ms
([SRE book, Appendix C](https://sre.google/sre-book/incident-document/)).

At Copperleaf the
check is a **soak**: after the incident's last change (the fix's deploy, or the end of a drain), both customer
probes must answer without a single failure for 60 seconds. The drill compresses time, as it does for the deploy
window; the README's section **Exit criteria** says so.

The form also gives the issue the label `incident`. The status page and the colleagues' bots follow issues with
that label, so an incident without it has no colleagues.

The severity table reads only what customers see, never the cause, because the cause is rarely known when you
declare. It also sets the cadence: how often the service owner and the status page hear from you.

| Severity | When (what customers see now) | Updates |
|---|---|---|
| SEV-1 | the shop doesn't load for any customer (both customer probes fail), or orders are lost | every 15 minutes |
| SEV-2 | the shop doesn't load for some customers (one customer probe fails), or checkout fails for everyone | every 30 minutes |
| SEV-3 | the shop loads but is degraded for some customers; no customer probe fails | every hour, to the service owner |
| SEV-4 | no customer impact yet (a risk to watch) | none required |

### The timeline starts before you do

The record's timeline is one comment per event, each starting with the time in UTC. Its first entry is the
moment customers were first affected, which is earlier than the page: the alert waits until the probe has
failed for a while, Alertmanager groups it, the pager sends it, and you read it. The probes' own record holds the
true start.

```show
title: "From the first failed probe to a declared incident"
text: "Step through what happens between the fault and your incident ticket, and which record keeps each time."
simplifies: "The delays are this lab's settings (a 20-second alert window, a 10-second group wait); real teams set their own."
stage:
  nodes:
    cust1: {at: [50, 70], icon: "🛒", label: "cust1 probe"}
    prom: {at: [230, 70], icon: "📈", label: "Prometheus"}
    am: {at: [410, 70], icon: "🔔", label: "Alertmanager"}
    pager: {at: [590, 70], icon: "📟", label: "pyite-pager"}
    you: {at: [590, 230], icon: "🧑", label: "you"}
    tracker: {at: [320, 230], icon: "🗂", label: "ops/tracker"}
  links:
    - cust1-prom
    - prom-am
    - am-pager
    - pager-you
    - you-tracker
simulate:
  - caption: "The fault: cust1's probe gets no answer from the shop. The probe logs it at once, with the time in UTC. This is when the incident started."
    send: [{from: cust1, to: prom, label: "fail", color: "#e03131"}]
  - caption: "Prometheus scrapes the probe's result. The alert rule fires once the probe has failed for a whole 20-second window, so a single lost probe pages nobody."
    send: [{from: prom, to: am, label: "firing", color: "#e8590c"}]
  - caption: "Alertmanager waits 10 seconds to group related alerts into one notification, then sends it to the pager."
    send: [{from: am, to: pager, label: "alert", color: "#e8590c"}]
  - caption: "The pager pages whoever is on call: you. It escalates to jo if nobody acknowledges. You acknowledge: you have it."
    send: [{from: pager, to: you, label: "page", color: "#1c7ed6"}]
  - caption: "You declare: an incident ticket from the form, with the severity from the table and Started taken from the probe's first failure, not from the page."
    send: [{from: you, to: tracker, label: "INC", color: "#2f9e44"}]
```

### Your tools

| Command (on `ctl` unless named) | What it does |
|---|---|
| `inc declare --sev SEV --impact SENTENCE --started TIME --exit SENTENCE --commander WHO --ops-lead WHO --comms-lead WHO --scribe WHO TITLE` | opens the incident with the form's fields and the label `incident`, as you; `--impact` and `--exit` each take a sentence in quotes (the customer impact, the exit criteria); `--started` is UTC, written `2026-12-24T18:02:10Z` |
| `inc show` | the open incident: its fields, then every comment with its author |
| `inc tl [--at TIME] '…'` | a timeline entry: the time in UTC (now, or `--at TIME`), then '…' |
| `inc say '…'` | any other comment on the incident |
| `inc list` | every incident, open and closed |

The same work can be done in Gitea's web page (**New issue → Incident**, then comments); `inc` saves typing.
The **Tests** panel shows each customer's last probes, the pages and the alerts.

## Part 1 — The page, and is it an incident?

### See it

Wait for the page. It arrives as a push message in the **Pager (ntfy)** page on `mon`'s **Web pages** row (topic
`page-you`), and the pager's own list shows it as well. From `ctl`:

```console
curl -s http://mon:9095/api/pages | jq -c '.[] | {id, alert, primary, created_at, acked_by}'
```

| Part | Meaning |
|---|---|
| `curl -s` | fetch the address quietly (no progress bar) |
| `http://mon:9095/api/pages` | the pager's list of pages, as JavaScript Object Notation (JSON) |
| `jq -c '.[] \| {id, alert, primary, created_at, acked_by}'` | one line per page, with five of its fields: its id, the alert, who was paged, when, and who acknowledged it; `jq .` shows every field |

In a run of this lab:

```text
{"id":"P0001","alert":"ShopDownFromCustomer","primary":"you","created_at":"2026-12-25T21:49:54.677Z","acked_by":null}
```

One page, `P0001`, for you, not yet acknowledged (`null`).

Before you decide anything, look at what customers see. The **Tests** panel's **Customer probes** shows each
customer's last probes. Or ask Prometheus on `mon` for each customer's latest probe result:

```console
curl -s --get --data-urlencode 'query=ops_probe_success{target="shop"}' http://mon:9090/api/v1/query | jq -c '.data.result[] | [.metric.customer, .value[1]]'
```

| Part | Meaning |
|---|---|
| `--get --data-urlencode 'query=…'` | send the query in the address, encoded so its braces and quotes survive |
| `ops_probe_success{target="shop"}` | the probes' last result for the shop: 1 when web1 or web2 answered, 0 when neither did |
| `jq -c '.data.result[] \| [.metric.customer, .value[1]]'` | one line per customer: its name and its value |

In the same run:

```text
["cust2","1"]
["cust1","0"]
```

cust2 (behind isp2) gets answers; cust1 (behind isp1) gets none.

```show
title: "Three questions, asked about this page"
text: "Step through the SRE book's three questions for the shop's page."
simplifies: "The answers are this incident's; one yes is enough to declare."
scene: {type: table, from: "SRE book ch. 14, Managing Incidents (when to declare)"}
tables:
  declare:
    columns: [question, answer]
    rows:
      - ["second team needed?", ""]
      - ["customers see it?", ""]
      - ["unsolved after an hour?", ""]
simulate:
  - caption: "A second team? Not known yet: it may be the network, it may be the web servers."
    tables: {declare: {set: [["second team needed?", "not known yet"]]}}
    mark: {declare: {"second team needed?": info}}
  - caption: "Can customers see it? Yes: cust1's probe gets no answer. That alone is enough."
    tables: {declare: {set: [["customers see it?", "yes: cust1 fails"]]}}
    mark: {declare: {"customers see it?": bad}}
  - caption: "Unsolved after an hour? Nobody waits an hour to find out: with one yes, you declare now."
    tables: {declare: {set: [["unsolved after an hour?", "don't wait"]]}}
    mark: {declare: {"unsolved after an hour?": warn}}
```

### Do it

**Predict.** cust1 fails and cust2 doesn't. Which row of the severity table is the first that is true?

**Task 1.** Declare the incident in `ops/tracker` with the Incident form (or `inc declare` on `ctl`), with the
severity the table gives for what the customer probes show, the customer impact in a sentence (who, what, how
you know), and the exit criteria: what the customer probes must show, and for how long.

When it's done, an open issue labeled `incident` holds the severity that matches the probes and exit criteria that
name the probes and a duration. The **Checks** panel tests it.

### What happened

`inc declare` opened the ticket from the form's fields; `inc list; inc show` in a run of this lab (comments
shortened to their first line):

```text
#2 [open] INC: the shop doesn't load for isp1's customers
#2 [open] INC: the shop doesn't load for isp1's customers  labels: incident
### Severity

SEV-2

### Customer impact

Customers behind isp1 can't load the shop: cust1's probe gets no answer from web1 or web2 since 2026-12-25T21:49:28Z. Customers behind isp2 are fine (cust2's probe answers).

### Started (UTC)

2026-12-25T21:49:28Z

### Exit criteria

Both customer probes (cust1 and cust2) answer the shop without a failure for 60 seconds after the last change (the fix deployed, edge1 back in service).
...
--- sam, 2026-12-25T21:49:36Z:
sam here: I'm operations lead on this one. I change the network only when the commander says so, and I
...
--- priya, 2026-12-25T21:49:56Z:
/status investigating: The shop is down. We are looking into it.

--- statuspage, 2026-12-25T21:49:58Z:
Status page updated (2026-12-25T21:49:56Z, shown as "outage"): Investigating: The shop is down. We are looking into it.
```

SEV-2: one customer's probes fail while the other's answer, the first row of the table that is true. The label
`incident` came from the form, and it is what the colleagues' bots look for: sam joined as operations lead, and
priya, who hears from customers first, put a first note on the status page herself. What the status page says is
the communications lead's job from now on; that is Part 2 of the comms step.

```quiz
question: "Why does the severity table read only what customers see, and never the cause?"
choices:
  - text: "The cause is rarely known when you declare, and the response can't wait for it"
    correct: true
    why: "The table is used in the first minutes. What customers see is measured now (the probes); the cause may take hours to find."
  - text: "The cause is for the postmortem, which sets the final severity afterward"
    why: "The severity is set when you declare and changed during the incident as the impact changes; the postmortem doesn't set it."
  - text: "A network cause is always SEV-1, so the table doesn't need to say it"
    why: "No row names a cause. A network fault that hurts some customers (one probe failing) is SEV-2, as tonight."
```

```quiz
question: "Why does the form ask for exit criteria when you declare, long before the incident is over?"
choices:
  - text: "So Gitea can close the ticket by itself when the probes are clean"
    why: "Nothing closes the ticket by itself: the commander decides, and checks the criteria against the record."
  - text: "So the decision that it is over becomes a check, written before anyone is tired or relieved"
    correct: true
    why: "Written at the start, they say what must be true and for how long (here 60 s of clean probes after the last change), so the end isn't a mood."
  - text: "So the pager knows when to stop paging"
    why: "The pager stops escalating when someone acknowledges the page; the exit criteria are for the people running the incident."
```

## Part 2 — Roles

### The idea

Declaring names a commander, and the commander names the others. One person may hold several roles; the
commander holds every role nobody else has. Copperleaf's README gives each role what it does and what it doesn't:

| Role | Does | Doesn't |
|---|---|---|
| Incident commander | runs the response: decides, delegates, keeps the roles filled, hands over | change the network |
| Operations lead | the only one who changes the network, on the commander's word; reports back | talk to customers |
| Communications lead | updates the service owner and the status page on the cadence | change the network |
| Scribe | keeps the timeline: what happened and when, in UTC | decide |

```show
title: "Who holds which role tonight"
text: "Step through the roles as they are filled."
simplifies: "Four roles, as in Copperleaf's README; bigger teams add more."
scene: {type: table, from: "ops/tracker README (Copperleaf); SRE book ch. 14; SRE Workbook ch. 9"}
tables:
  roles:
    columns: [role, who]
    rows:
      - [commander, ""]
      - [operations lead, ""]
      - [communications lead, ""]
      - [scribe, ""]
simulate:
  - caption: "You declare, so you are commander, and for now you hold every role."
    tables: {roles: {set: [[commander, you], [operations lead, you], [communications lead, you], [scribe, you]]}}
    mark: {roles: {commander: info}}
  - caption: "The fault looks like the network: sam, the network engineer, becomes operations lead. From now on only sam changes the routers."
    tables: {roles: {set: [[operations lead, sam]]}}
    mark: {roles: {operations lead: ok}}
  - caption: "Nobody else is awake yet: communications and the timeline stay with you, and the form says so."
    mark: {roles: {communications lead: warn, scribe: warn}}
```

### Do it

**Task 2.** Name the roles in the incident's fields: you as commander, sam as operations lead, and whoever holds
communications and the timeline. sam joins the ticket when the issue names him.

When it's done, the ticket names you commander and sam operations lead, and sam has said in the ticket that he is
on it. The **Checks** panel tests it.

```quiz
question: "sam writes in the ticket: \"I could just fix it on edge1 now, it's one line.\" You are commander. What happens?"
choices:
  - text: "You type the line yourself, because it is faster than waiting for sam"
    why: "The commander doesn't change the network. A commander at a router stops watching the whole response, and nobody records it."
  - text: "Nobody changes anything until the cause is proven in the postmortem"
    why: "Waiting for the postmortem leaves customers down. The commander decides now; proof of the cause can come later."
  - text: "sam may change edge1, but only once you, the commander, decide and tell him"
    correct: true
    why: "The operations lead is the only one who changes the network, on the commander's word; the decision and the change are both on the record."
```

```quiz
question: "Nobody else is awake. Who keeps the timeline?"
choices:
  - text: "You: the commander holds every role nobody else has"
    correct: true
    why: "Copperleaf's README says so, and the form says it too: communications lead and scribe are you until someone takes them."
  - text: "sam, because he is already in the ticket"
    why: "sam is operations lead. Giving him the record as well would pull him off the network, where the commander needs him."
  - text: "Nobody: the timeline can be written from the comments afterward"
    why: "The comments hold what was said, not when things happened. The first entry, when customers were first affected, comes from the probes, and someone must write it."
```

## Part 3 — Acknowledge, and start the timeline

### The idea

Two loose ends remain. The page is still unacknowledged, so the pager will escalate to jo after five minutes. And
the record has no timeline yet. Its first entry is the incident's start, the first failed probe, not the page.
That is the first probe that failed after cust1 had loaded the shop: probes that failed while the lab itself was
still starting, before cust1 ever got an answer, are not part of this outage.

The pager's interface acknowledges a page by its id, for a person:

```console
curl -s -X POST -H 'Content-Type: application/json' -d '{"by": "you", "note": "on it"}' http://mon:9095/api/pages/P0001/ack
```

| Part | Meaning |
|---|---|
| `-X POST` | send, not fetch |
| `-H 'Content-Type: application/json'` | the body is JSON |
| `-d '{"by": "you", "note": "on it"}'` | who acknowledges, and a note the pager keeps |
| `/api/pages/P0001/ack` | the page to acknowledge (the id from the list) |

```show
title: "The timeline's first two entries"
text: "Step through the first entries of the record, and where each time comes from."
simplifies: "Times shortened to minutes; the real entries have seconds and a Z."
scene: {type: table, from: "inc-primer (the record and its timeline); ops/tracker README (timeline format)"}
tables:
  timeline:
    columns: [time (UTC), entry, from]
    rows:
      - [first, "", ""]
      - [second, "", ""]
simulate:
  - caption: "First: the incident's start, the first failed probe, from the probes' record. It is earlier than the page."
    tables: {timeline: {set: [[first, "cust1 fails (first probe)", "Prometheus"]]}}
    mark: {timeline: {first: bad}}
  - caption: "Second: the page acknowledged and the incident declared, with its severity and roles, at the time you did it."
    tables: {timeline: {set: [[second, "acked; declared SEV-2", "you, now"]]}}
    mark: {timeline: {second: ok}}
```

### Do it

**Task 3.** Acknowledge the page as you, make sure the ticket's Started field is when cust1 first failed, and add
the first two timeline entries: the start, and the acknowledgment with the declaration.

When it's done, the page shows acknowledged by you, Started matches cust1's first failed probe, and the timeline
has two entries. The **Checks** panel tests all three.

### What happened

The pager now shows the page as acknowledged (`"acked_by": "you"`, with the note), and the ticket's timeline has
its first two entries (the end of `inc show` in a run of this lab):

```text
--- you, 2026-12-25T21:57:56Z:
2026-12-25T21:49:28Z cust1's probe gets no answer from the shop (first failed probe, Prometheus)

--- you, 2026-12-25T21:57:57Z:
2026-12-25T21:57:56Z page acknowledged; incident declared SEV-2, you commander, sam operations lead
```

Each entry starts with the time it is about, in UTC. The first is earlier than the page (21:49:54) and earlier
than the comment that records it (21:57:56): the timeline is about when things happened, not when someone wrote
them down. Customers were affected from 21:49:28.

```quiz
question: "Three times are in the record: cust1's first failed probe, the page, and your declaration. Which one is the incident's Started?"
choices:
  - text: "The page, because that is when the team first knew"
    why: "The page comes after the alert window, the group wait and the pager: customers were affected before it."
  - text: "The first failed probe, because that is when customers were first affected"
    correct: true
    why: "Started is about the customers. The probes' record holds that time, and it is the earliest of the three."
  - text: "The declaration, because the incident exists only once it is declared"
    why: "The ticket exists from the declaration, but the outage started earlier; a later Started would hide part of the impact."
```

```quiz
question: "You acknowledged the page. What did that change?"
choices:
  - text: "The alert is resolved, and the probes stop failing"
    why: "Nothing on the network changed: cust1's probe still fails, and the alert keeps firing until the shop answers it."
  - text: "Alertmanager silences the alert until the incident is closed"
    why: "The pager doesn't touch Alertmanager. The alert stays visible to everyone who looks."
  - text: "The pager stops escalating to jo, and you are the one responsible"
    correct: true
    why: "An acknowledgment says \"I have it\": it stops the escalation. It says nothing about the problem being understood."
```

## Summary

- A page says that a person must look now. Acknowledging it stops the escalation and makes you responsible; it doesn't say the problem is understood.
- Three questions decide whether to declare, and one yes is enough.
- The incident form asks at the start for what the response needs: severity, customer impact, start, exit criteria and roles.
- Severity is the first row of the table that is true for what customers see now. It never depends on the cause, and it sets the update cadence.
- Exit criteria written at the declaration turn "is it over?" into a check. A soak makes the service prove itself for a set time.
- The timeline is about when things happened, in UTC. Its first entry is when customers were first affected, which is earlier than the page.
- The commander names the other roles, holds the ones nobody else has, and leaves changes to the network to the operations lead.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Page | a message that says a person must look at this now | What a page asks of you |
| Acknowledge | to say "I have it": it stops the escalation and makes you responsible for what comes next | What a page asks of you |
| Severity table | the team's list of levels, each written as what customers see | The incident form and the severity table |
| Exit criteria | what must be true to call the incident over, and for how long | The incident form and the severity table |
| Soak | a period after the last change in which the customer probes must answer without a failure | The incident form and the severity table |
| Cadence | how often the service owner and the status page hear from you | The incident form and the severity table |
| Started | when customers were first affected, not when anyone noticed | The incident form and the severity table |
| Timeline | the record's list of events, one comment each, starting with the time in UTC | The timeline starts before you do |
| Scribe | the role that keeps the timeline: what happened and when | Part 2 — Roles |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check inc-drill-declare
```

## Security lens

- An outage can be an attack. If the evidence points at an intruder (an unknown change, a login nobody made), the
  response becomes a security incident with its own rules: evidence kept, containment chosen with care
  (`soc-reading-incident-response`). Declaring as an availability incident first is fine; say so in the record
  when it changes.
- The ticket is an internal record, but it is still read by many people. No passwords or keys in comments, even
  in a hurry: a command that needs one reads it from a file.

## Further consideration

1. Severity was set from one probe. What would make you raise it to SEV-1 later, and who must hear when you do?
2. sam joined because the form named him. How would your team page a second person who isn't in the rotation?

## Reference

- [SRE book, ch. 14, Managing Incidents](https://sre.google/sre-book/managing-incidents/): when to declare, the roles (Concepts, Parts 1 and 2)
- [SRE Workbook, ch. 9, Incident Response](https://sre.google/workbook/incident-response/): incident commander, communications lead, operations lead (Part 2); "declare incidents early and often" (Introduction)
- [Atlassian Incident Management Handbook: incident response](https://www.atlassian.com/incident-management/handbook/incident-response): one ticket as source of truth; a severity matrix based on customer impact (Introduction)
- [PagerDuty: Severity Levels](https://docs.pagerduty.com/ops-guides/incident-response-guide/severity-levels): SEV-1 to SEV-5 (Introduction)
- [SRE book, Appendix C, Example Incident State Document](https://sre.google/sre-book/incident-document/): Exit Criteria, objectives met for 30+ minutes; 99.99% availability and 99th percentile under 100 ms (Concepts)
- [Gitea, issue and pull request templates](https://docs.gitea.com/usage/issue-pull-request-templates): YAML issue forms and their `labels` (Concepts)
- [Prometheus HTTP API](https://prometheus.io/docs/prometheus/latest/querying/api/): instant queries (Part 1)
- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): `group_wait` (Concepts)
- [ntfy](https://docs.ntfy.sh/): topics and push messages (Part 1)

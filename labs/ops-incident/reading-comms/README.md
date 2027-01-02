# Incident communication and the status page

## Introduction

**The problem: the silence.** During an outage, two kinds of work go on at once. One is fixing: the operations lead and the
engineers get users served again. The other is telling: the people who depend on the service learn
that the team knows, what is affected, and when they will hear more. If the telling stops, people fill
the silence themselves. Customers assume the worst, colleagues interrupt the engineers to ask, and the
service owner hears about the outage from a customer.

**Where the role came from.** `inc-primer` told how incident command came from fire crews to computers, and gave the telling a role of
its own, the **communications lead**. This lesson is that role's job, and it leans on two public sources.

**Where the practice came from.** PagerDuty calls its public incident response guide "a cut-down version of
our internal documentation used at PagerDuty for any major incidents"
([PagerDuty incident response guide](https://docs.pagerduty.com/ops-guides/incident-response-guide)).
The status page began as a company of its own. Frederic Lardinois's TechCrunch report of July 14, 2016, on
Atlassian's acquisition of Statuspage, describes it as a Y Combinator-incubated service that
lets online businesses keep their users updated, launched three years earlier, with thousands of customers
such as New Relic, Intuit, Venmo and Citrix. It names Scott Klein
as a co-founder ([TechCrunch, Atlassian acquires Statuspage](https://techcrunch.com/2016/07/14/atlassian-acquires-statuspage)).

**Where this lesson fits.** This is the second lesson of module `ops-incident`, after `inc-primer` and before the drill labs,
where `inc-drill-comms` makes you the communications lead. It covers who needs to know what, what an update contains, how often it goes out, how a status page
moves through its states, and what never goes on it.

```mermaid
flowchart LR
  IC[Commander: the facts] --> CL[Communications lead]
  CL --> O[Service owner: priya]
  CL --> I[Managers and colleagues]
  CL --> SP[Status page]
  SP --> C[Customers]
  C -. reports .-> CL
```

## Before you start

- `inc-primer` (this module): the incident command roles, severity, mitigation before the root cause, and the
  incident record.
- `soc-reading-incident-response` (cyber-detect-respond) named communication as part of incident
  response; this lesson shows how it is done during an outage.

The examples use the drill's shop, Copperleaf Outfitters. You command the incident, sam is the network engineer
and operations lead, jo is your on-call partner, priya owns the shop and lee is the manager.

## Who needs to know, and what

The plain idea: every audience needs a different slice of the same truth. The engineers need detail.
The service owner needs to know what the business is losing and when it might stop. Customers need to
know whether it's broken for them, and when to look again.

Atlassian's guide to incident communication describes five audiences. Start with the team that
responds and work outward:

| Audience | What they need | At Copperleaf |
|---|---|---|
| the core on-call team | everything, as it happens | you, sam, later jo, in the incident issue |
| front-line support | what to tell customers who ask | (a small shop: the communications lead) |
| managers and executives | what is going on, the impact, how long it may last | lee |
| the other employees | that it is known, so they don't each report it | the rest of Copperleaf |
| external customers | what is broken for them, and when the next update comes | the shop's customers, through the status page |

The **service owner** sits between the team and the business. At Copperleaf that is priya, who owns
the shop. She doesn't change the network, but she decides what matters most to the business and
answers to customers for it.

PagerDuty's public guide splits the telling in two. An **internal liaison** talks to internal stakeholders,
and a **customer liaison** talks to customers; a small team gives both jobs to one communications lead.

Two habits make this work. Every message the communications lead sends starts from facts the commander
confirms: PagerDuty's customer liaison gets the commander's approval before posting, because the
incident may have changed while the message was written. And there is one primary place to look:
Atlassian recommends picking one main channel, such as a status page, and sending people there from
the others.

```show
title: Who tells whom
text: Step through one round of updates, from the commander's facts to the customers.
simplifies: "One round, one message per audience. Managers and other employees are left out; they get the same update as priya, shorter."
scene:
  type: ladder
  from: "PagerDuty guide (liaison roles, message approval); Atlassian incident communication guide"
  parties: [{ic: "commander"}, {cl: "comms lead"}, {priya: "priya (owner)"}, {page: "status page"}, {cust: "customers"}]
simulate:
  - caption: "The commander gives the communications lead the confirmed facts: what is affected, what the team is doing."
    send: [{from: ic, to: cl, label: "facts: impact, actions"}]
  - caption: "The communications lead drafts the messages and asks the commander to approve them."
    send: [{from: cl, to: ic, label: "draft for approval"}, {from: ic, to: cl, label: "approved"}]
  - caption: "priya hears first, with the business detail: who is affected, what is being done, when the next update comes."
    send: [{from: cl, to: priya, label: "update: impact, action, next"}]
    mark: {priya: "informed"}
  - caption: "The public update goes on the status page: short, plain, in the customers' terms."
    send: [{from: cl, to: page, label: "investigating: some can't load shop"}]
    mark: {page: {text: investigating, tone: bad}}
  - caption: "Customers who look, or who subscribed, see it. In the end every audience has heard the same truth, sized for them, from one source."
    send: [{from: page, to: cust, label: "the update, and the next one's time"}]
    mark: {cust: "know it's known"}
```

```quiz
question: "A customer phones Copperleaf's support desk during the outage and asks what is going on. What should the person who answers be able to say?"
choices:
  - text: "What the latest update says, in the same words as the status page, and where to look for the next one"
    correct: true
    why: "Front-line support needs what to tell customers who ask. Pointing to the one primary channel keeps every answer the same."
  - text: "Whatever the engineers are guessing right now, so the customer gets the newest news"
    why: "A guess told to one customer becomes a rumor. Support says what the communications lead has confirmed."
  - text: "Nothing: only the communications lead may talk about an incident"
    why: "Customers will ask support anyway. Atlassian lists front-line support as an audience precisely so it has an answer."
```

<details class="deeper"><summary>Going deeper: the customer liaison and front-line support</summary>

PagerDuty's training for its **customer liaison** shows how the customer-facing half of the job works
in a company big enough to staff it. The liaison:

- regularly tells the commander how many customers report that they are affected, so the commander
  sees the impact from the customers' side as well as from the dashboards;
- posts the public messages (on social media, on the status page) once the commander approves them;
- removes a temporary "we're investigating" message once the commander approves it;
- shares the postmortem's external message with customers when the review is complete.

PagerDuty wants this person to be a member of the Customer Support team, or to have had customer-support
training. The reasoning follows from the list: support people already answer upset customers every day,
and they know what customers ask. The **internal liaison** does the same for internal stakeholders, so
that their questions don't distract the people on the incident call.

At Copperleaf there is no support team to borrow from: the communications lead holds both liaison jobs,
and Atlassian's "front-line support" row is the same person.

</details>

## The three parts of an update

Every update, to anyone, answers three questions:

1. **What is affected?** In the reader's terms: "some customers can't load the shop", not a router's
   name.
2. **What are we doing?** "We are working to restore access for them", or simply "we are
   investigating", if that is the truth.
3. **When is the next update?** A time, or a condition: "by 14:30 UTC, or sooner if anything changes".

The third part is the one people forget, and the one that stops the questions. Atlassian's guide says
to always indicate when the next update will come, and PagerDuty's says each update should give an
expectation of the next one. A reader who knows when the next update comes doesn't need to ask.

Atlassian's handbook adds a checklist for internal updates: what the actual impact on customers is,
how many are affected, the root cause if it is known, the time to restoration if there is one, and when
and where the next update will be. It asks for unknowns to be said out loud: "the root cause is
currently unknown" is better than saying nothing about it.

```show
title: Building one update for priya
text: Step through the parts of an internal update about the shop, one at a time.
simplifies: "The wording is an example for this lesson, not the drill's. Times are left out on purpose: the next-update time is whatever the team's policy sets."
scene: {type: table, from: "Atlassian incident handbook (follow-up checklist); PagerDuty external comms (updates)"}
tables:
  update:
    columns: [part, text]
    rows:
      - [affected, ""]
      - [how many, ""]
      - [doing, ""]
      - [root cause, ""]
      - [next update, ""]
simulate:
  - caption: "What is affected, in the shop's terms: customers can't load pages."
    tables: {update: {set: [[affected, "shop pages don't load"]]}}
    mark: {update: {affected: bad}}
  - caption: "How many: say what you know. Here, customers of some internet providers; others are fine."
    tables: {update: {set: [[how many, "some providers' customers"]]}}
  - caption: "What we are doing: the operations lead is working on a way to serve them again."
    tables: {update: {set: [[doing, "restoring service for them"]]}}
    mark: {update: {doing: info}}
  - caption: "The root cause: unknown, and the update says so instead of leaving it out."
    tables: {update: {set: [[root cause, "unknown so far"]]}}
    mark: {update: {root cause: warn}}
  - caption: "In the end, the part that stops the questions: when priya will hear next."
    tables: {update: {set: [[next update, "at the time policy sets"]]}}
    mark: {update: {next update: ok}}
```

```quiz
question: "An update says: \"We're aware of problems with the shop and are working on it.\" Which part is missing that would stop priya asking again in five minutes?"
choices:
  - text: "When the next update will come"
    correct: true
    why: "A promised next update tells the reader when to look again. Without it, every reader has to keep asking."
  - text: "The name of the router involved"
    why: "priya doesn't run routers. A router's name is detail for the team, not for the service owner."
  - text: "An estimate of when the shop will be fixed"
    why: "Only if the team really has one. A made-up estimate that slips costs more trust than saying it isn't known yet."
```

<details class="deeper"><summary>Going deeper: the first message and the scoping message</summary>

PagerDuty's external communication guidelines split the start of an incident into two messages, because
the team knows almost nothing at first.

- **The first message** is decided and posted within 5 minutes of starting the incident call. It is
  written from a template and says that more detail on the scope will follow. Its job is only to say
  "we know".
- **The scoping message** follows within 5 minutes of the first, once some of the impact is known. It
  says which customers are affected, which parts of the product (components), and which regions.

After that, each update notes how the impact or scope has changed, whether recovery or mitigation has
begun, and when the next update comes. In the drill, priya's first note was a first message with the
scope wrong ("the shop is down"); the correction you post in `inc-drill-comms` is, in effect, the
scoping message that should have followed it.

</details>

## How often: the cadence

The **cadence** is how often updates go out. It is a team's policy, usually tied to severity: the
worse the incident, the more often people hear. The numbers differ between companies, which is the
point: the team writes its own and follows it. Some published ones, as examples:

- PagerDuty's guide: the first public message within 5 minutes of starting the incident call, a
  scoping message within 5 minutes after that, then updates at least every 20 minutes for the first two
  hours. After two hours an incident counts as long, and updates may come less often, as long as each
  still says when the next one comes. Any meaningful change in impact gets an update straight away.
- PagerDuty's internal liaison, in its most severe incidents: a short summary for executives roughly
  every 30 minutes.
- Atlassian's communication guide: while customers are still affected, never more than one hour
  without an update.
- Atlassian's Statuspage tips: every 30 minutes, or whatever cadence suits the situation.

An update with nothing new is still an update. Atlassian's guide says that even "we're still working
on the problem, nothing new to report" is better than silence, because people left in the dark expect
the worst. In the drill, the check reads what your updates say, each one promising the next, and not
the clock.

```show
title: Published cadences, side by side
text: Step through three published policies, from the first message to the last.
simplifies: "Each row is one organization's own policy, shortened. They are examples of policies, not targets; your team writes its own."
scene:
  type: lanes
  from: "PagerDuty external comms, internal liaison; Atlassian comms guide; Statuspage tips"
  lanes: [{pd: "PagerDuty public"}, {pdx: "PagerDuty execs"}, {at: "Atlassian"}, {sp: "Statuspage tips"}]
  slots: [{first: "first message"}, {scope: "scoping"}, {early: "while it runs"}, {long: "a long incident"}, {end: "resolved"}]
  items:
    - {id: pd1, lane: pd, at: first, text: "5 min after the call", hidden: true}
    - {id: pd2, lane: pd, at: scope, text: "5 min after that", hidden: true}
    - {id: pd3, lane: pd, at: early, text: "at least every 20 min", hidden: true}
    - {id: pd4, lane: pd, at: long, text: "after 2 h: less often", hidden: true}
    - {id: pd5, lane: pd, at: end, text: "full recovery stated", hidden: true}
    - {id: px3, lane: pdx, at: early, text: "about every 30 min", hidden: true}
    - {id: at3, lane: at, at: early, text: "never over 1 hour", hidden: true}
    - {id: at5, lane: at, at: end, text: "restored; postmortem", hidden: true}
    - {id: sp3, lane: sp, at: early, text: "30 min, or as fits", hidden: true}
simulate:
  - caption: "The first message: PagerDuty posts within 5 minutes of starting the incident call, even before the scope is known."
    pins: {now: first}
    add: [pd1]
    mark: {pd1: info}
  - caption: "Scoping: once some of the impact is known, PagerDuty says which parts and regions are affected."
    pins: {now: scope}
    add: [pd2]
  - caption: "While it runs, each policy sets its own rhythm, and each says when the next update comes."
    pins: {now: early}
    add: [pd3, px3, at3, sp3]
    mark: {pd3: warn, px3: warn, at3: warn, sp3: warn}
  - caption: "A long incident: after two hours PagerDuty may slow down, so that updates stay meaningful, but still names the next one."
    pins: {now: long}
    add: [pd4]
  - caption: "In the end, the last update: PagerDuty confirms full recovery and any lasting effects; Atlassian's says service is restored and a postmortem follows."
    pins: {now: end}
    add: [pd5, at5]
    mark: {pd5: ok, at5: ok}
```

```quiz
question: "The incident has run for three hours and nothing has changed for the last hour. Your policy follows PagerDuty's. What do you do about updates?"
choices:
  - text: "Update less often, if it helps, but every update still says when the next one comes"
    correct: true
    why: "PagerDuty treats incidents over two hours as long: the cadence may slow, as long as each update names the next one."
  - text: "Stop updating until something changes"
    why: "Silence is what makes people assume the worst. Even 'nothing new to report' is better, with the time of the next update."
  - text: "Keep posting every 20 minutes, with the same text each time"
    why: "That is allowed but not required, and identical updates teach readers to ignore them. A long incident may slow down, as long as each update names the next."
```

<details class="deeper"><summary>Going deeper: the last update</summary>

The final update closes the story for every audience, and it has its own rules. PagerDuty's guidelines
post it only after the commander has confirmed full recovery, and they ask it to say whether any data
was lost or is still corrupted, or to say explicitly that none was. Customers who were affected will
otherwise wonder whether something of theirs is gone.

Atlassian's version says that service is restored and that a postmortem follows. PagerDuty's customer
liaison later shares the postmortem's external summary with customers, so the last update can promise
that.

The drill's last update, in `inc-drill-handover`, has the same shape: "The issue is resolved: every
customer can load the shop. We are sorry for the trouble, and we will review what happened."

</details>

## A status page and its four states

A **status page** is a public web page that says whether a service is working, and carries the
incident updates for customers. It is the one place they can check without calling anyone. Atlassian
recommends a dedicated status page as the primary channel for incident communication.

Atlassian's Statuspage product gives every incident one of four states, and each state makes a
claim. Its documentation defines them:

| State | The claim (Statuspage's definition, paraphrased) |
|---|---|
| **investigating** | we see the symptoms, but don't know the root cause |
| **identified** | we have found the root cause and are working on a fix |
| **monitoring** | we believe the fix worked and are watching the symptoms fade |
| **resolved** | the cause is gone and the systems are back to full performance |

Read the claims carefully, because a state can be wrong. "Identified" says the cause is found. In an
incident that mitigated first, as `inc-primer` recommends, customers can be served again before
anyone knows the cause; the message then says what is true ("we have restored service and are still
investigating the cause") rather than picking a state that claims more.

A status page must also show the truth when it is bad. An Atlassian blog post on writing status
updates calls the always-green status page a lie: a page that shows everything working during an
outage tells customers that nobody is looking.

```show
title: The shop's incident on a status page
text: Step through the four states, with the claim each one makes.
simplifies: "The messages are examples written for this lesson; the states and what they claim are Statuspage's."
scene: {type: table, from: "Atlassian Statuspage documentation, Create an incident (incident status)"}
tables:
  status page:
    columns: [state, message, claims]
    rows: []
simulate:
  - caption: "Investigating: customers can't load the shop, and the team says so before it knows why."
    tables: {"status page": {set: [[investigating, "Some can't load the shop", "symptoms seen"]]}}
    mark: {"status page": {investigating: bad}}
  - caption: "Identified: only once the cause is really known, with the fix under way."
    tables: {"status page": {set: [[identified, "Cause found; fixing it", "the cause is known"]]}}
    mark: {"status page": {identified: warn}}
  - caption: "Monitoring: the fix is in, and the team watches to be sure customers stay served."
    tables: {"status page": {set: [[monitoring, "Fixed; watching results", "the fix worked"]]}}
    mark: {"status page": {monitoring: info}}
  - caption: "In the end, resolved: the shop works for everyone again, and the incident leaves the top of the page."
    tables: {"status page": {set: [[resolved, "All customers served again", "back to full"]]}}
    mark: {"status page": {resolved: ok}}
```

```quiz
question: "The operations lead has a mitigation in place and customers can shop again, but nobody knows yet what broke. Which status page message is honest?"
choices:
  - text: "\"We have restored access and are still investigating the cause.\""
    correct: true
    why: "It says what is true: service is back, the cause is unknown. Statuspage's 'identified' would claim the cause is found."
  - text: "\"Identified: we have found the problem.\""
    why: "'Identified' means the root cause is found. Claiming it before then is a guess, and it may need correcting."
  - text: "\"Resolved.\""
    why: "Statuspage's 'resolved' claims the root cause has been eliminated. While the cause is unknown, the team is still watching whether it comes back."
```

<details class="deeper"><summary>Going deeper: component status and incident status</summary>

Statuspage keeps two kinds of state, and they answer different questions.

- **Incident status** (investigating, identified, monitoring, resolved) says *how far along* the team is.
  It belongs to one incident and moves forward.
- **Component status** says *how bad it is for one part* of the service. Statuspage's components have
  five: operational, under maintenance, degraded performance, partial outage, major outage. A page
  lists its components, such as "web shop", "checkout" and "email", each with its status.

The two usually move together: Statuspage sets component statuses when you create or update an
incident. You can also change a component's status by itself, without an incident, for example to show
a planned maintenance.

For the shop's incident, the four incident states would come in order, while the component "web shop"
might show partial outage (some providers' customers affected) until the drain, then operational under
an incident still in monitoring. Reading both, a customer learns that the shop works now and that the
team isn't finished.

Gatus, the drill's status page, has no components in this sense. Its rows are health checks, and its
announcement types (outage, warning, information, operational, none) say how bad, which is closer to a
component status than to an incident status. That is why the drill writes the incident state into the
announcement's message.

</details>

## Correcting an earlier update

Sooner or later an update turns out to be wrong. The first one said "all customers", and it was only
some; or it said a fix was in, and the fix didn't hold. The plain rule: say what changed, openly, in a
new update. Don't edit the old one quietly.

The sources agree on the reasons. PagerDuty's customer liaison rules start with "never lie, and never
guess", and its update guidelines ask each update to say how the impact or scope has changed.
Atlassian's handbook asks for unknowns to be stated. A quiet edit leaves readers who saw the first
version believing it, and those who notice the change wondering what else changed.

A correction has the same three parts as any update, plus one: what was wrong before. For example:
"Correction to our last update: not all customers are affected. Customers of some internet providers
can't load the shop; others can. We are working to restore it for them. Next update at the usual time."

```show
title: One update corrects another
text: Step through an update history where the second update gets the scope wrong and the third corrects it.
simplifies: "Three updates, shortened. The wrong one stays in the history, grayed here, so readers can see what changed."
scene: {type: table, from: "PagerDuty customer liaison, external comms; Atlassian incident handbook"}
tables:
  history:
    columns: [update, said]
    rows:
      - ["1: investigating", "some can't load the shop"]
simulate:
  - caption: "The first update: some customers can't load the shop. True, and careful."
    mark: {history: {"1: investigating": info}}
  - caption: "A second update, written in a hurry, says all customers are affected. It is wrong."
    tables: {history: {set: [["2: update", "all customers affected"]]}}
    mark: {history: {"2: update": bad}}
  - caption: "The correction does not overwrite it. A new update says what was wrong and what is true."
    tables: {history: {set: [["3: correction", "not all: some providers only"]]}}
    mark: {history: {"2: update": muted, "3: correction": warn}}
  - caption: "In the end, anyone who read the second update finds the correction in the history, with the next update's time."
    tables: {history: {set: [["3: correction", "some providers; next: per policy"]]}}
    mark: {history: {"3: correction": ok}}
```

```quiz
question: "Your update from 20 minutes ago said a fix was in place. The probes show it didn't hold. What do you post?"
choices:
  - text: "A new update that says the earlier fix didn't hold, what customers see now, what you are doing and when the next update comes"
    correct: true
    why: "A correction is an update with one extra part: what was wrong before. Readers of the first update learn it changed."
  - text: "Edit the earlier update so it no longer mentions the fix"
    why: "Readers who saw it keep believing the fix worked, and those who notice the edit wonder what else changed."
  - text: "Nothing until there is a fix that holds"
    why: "The page would keep claiming a fix that failed. Silence on top of a wrong claim costs the most trust."
```

## What never goes on a status page

A status page is public, and it stays: people quote it and take screenshots. Three things don't
belong on it.

**Blame.** Not on a person ("an engineer pushed a bad change"), and not on a supplier ("our provider
failed"). Atlassian's Statuspage tips say that even when another provider caused it, in your
customers' eyes it is your service's problem: own it. The Atlassian blog on status updates says an
apology should never point fingers at another party. Blaming a colleague also teaches the team to hide
things, which module `ops-postmortem` comes back to.

**Guesses.** "It's probably the database" may be wrong in ten minutes, and then you need a correction.
PagerDuty's customer liaison rules say never guess, and not to estimate resolution times: something
else can go wrong, and customers get angry at a promise you can't keep. Say what you know, and that
the rest is still being found out.

**Internal names.** PagerDuty's example: customers don't care that one particular application server
is having issues; they care that their notifications aren't arriving. Router names, server names, team
names and ticket numbers mean nothing outside. Say what the customer experiences.

```show
title: Three drafts, rewritten for the status page
text: Step through three bad drafts and what replaces each.
simplifies: "Example drafts written for this lesson."
scene: {type: table, from: "Statuspage tips; Atlassian blog, good status update; PagerDuty customer liaison"}
tables:
  drafts:
    columns: [draft, problem, rewrite]
    rows:
      - ["an engineer broke it", "", ""]
      - ["probably the database", "", ""]
      - ["app-server-7 errors", "", ""]
simulate:
  - caption: "Blame on a person. The company owns the problem in public; who did what is for a blameless review."
    tables: {drafts: {set: [["an engineer broke it", "blame", "we are restoring access"]]}}
    mark: {drafts: {"an engineer broke it": bad}}
  - caption: "A guess at the cause. If it turns out wrong, you have to correct it in public."
    tables: {drafts: {set: [["probably the database", "a guess", "cause still unknown"]]}}
    mark: {drafts: {"probably the database": bad}}
  - caption: "Internal names. Customers don't know your servers; they know the page doesn't load."
    tables: {drafts: {set: [["app-server-7 errors", "internal names", "some can't load the shop"]]}}
    mark: {drafts: {"app-server-7 errors": bad}}
  - caption: "In the end each rewrite says what the customer experiences and what the team does, and nothing it can't stand behind."
    mark: {drafts: {"an engineer broke it": ok, "probably the database": ok, "app-server-7 errors": ok}}
```

```quiz
question: "Your draft status update reads: \"app-server-7 is throwing errors, ticket OPS-112; fix in ten minutes.\" What should change?"
choices:
  - text: "Drop the device name, the ticket and the time promise; say what customers experience and when the next update comes"
    correct: true
    why: "Internal names mean nothing to customers, and a promised fix time is a guess that may break. The next-update time is a promise you can keep."
  - text: "Nothing: being precise builds trust"
    why: "Precision about the customer's experience builds trust. Internal detail is noise to them, and the time is a guess."
  - text: "Add the name of the engineer, so customers know someone is responsible"
    why: "That is blame. The company owns the problem in public; who did what is for a blameless review, later."
```

<details class="deeper"><summary>Going deeper: when a provider is the cause</summary>

The "no blame on a supplier" rule doesn't mean pretending the supplier isn't involved. Statuspage's tips
put it as owning the problem: the incident may technically be caused by another provider, but in your
customers' eyes it is a problem with your service. So the public message says what customers
experience and what you are doing, in your name.

Behind the page, the provider is an audience of its own. Mandi Walls's PagerDuty article on vendor
incidents (2024) suggests:

- someone from the team that owns the vendor relationship stays in touch with the vendor, or watches
  its status, and hands that job on after a few hours if the incident lasts;
- the team brings the vendor's status page into its chat, to confirm quickly that the vendor sees the
  incident too;
- when customers are affected, the team works with its support people on what customers are told.

Statuspage can also show a provider's state on your own page as a **third-party component**: Statuspage
itself uses Mailgun for email, and when Mailgun reports degraded outbound delivery, the matching
component on Statuspage's page degrades automatically, and recovers when Mailgun does. Customers then
see that a part of your service depends on someone else, without you having to write it.

</details>

## In the drill labs: Gitea issues and a Gatus status page

The drill labs keep everything on the lab network, with no chat server. The incident's **channel and
record** are one place: the incident issue in Gitea, the Git service the lab runs. Each update,
decision and handover is a comment on that issue, so the timeline builds itself as you work. The
colleagues (sam, priya, jo, lee) answer there.

The **status page** is Gatus, an open-source health dashboard under the Apache-2.0 license. Its README
describes these features, among others:

- **Health checks** of endpoints over HTTP, ping (Internet Control Message Protocol, ICMP), TCP and DNS, each judged by conditions such as
  the status code or the response time. The status page shows their results.
- **External endpoints**: results that Gatus doesn't check itself but that something else pushes to
  it, for checks that run where Gatus can't reach.
- **Announcements**: messages shown at the top of the status page, which the README says is what
  some status pages call incident communications. Each has a timestamp in Coordinated Universal Time
  (UTC), a type and a message. An archived announcement moves to a Past Announcements section at the
  bottom.

Gatus's announcement types are not Statuspage's four states. They are `outage`, `warning`,
`information`, `operational` and `none`, and each sets the announcement's color. They say how bad,
not how far along. To carry the four states of the previous section on Gatus, a team writes the state
into the message, as in the example below.

```show
title: The shop's announcements in Gatus
text: "Step through Gatus's announcement fields as a status page's history builds up."
simplifies: "Field names and types are from Gatus's README. The messages, and which type goes with which state, are examples for this lesson, not the drill's; timestamps are left out."
scene: {type: table, from: "Gatus README (github.com/TwiN/gatus), Announcements"}
tables:
  announcements:
    columns: [type, message, archived]
    rows: []
simulate:
  - caption: "The first announcement is an outage, red, at the top of the page. Its message names the state: investigating."
    tables: {announcements: {set: [[outage, "Investigating: shop not loading", "false"]]}}
    mark: {announcements: {outage: bad}}
  - caption: "A warning, yellow: customers are served again, and the team is still watching."
    tables: {announcements: {set: [[warning, "Monitoring: service restored", "false"]]}}
    mark: {announcements: {warning: warn}}
  - caption: "Operational, green: the incident is resolved."
    tables: {announcements: {set: [[operational, "Resolved: all customers served", "false"]]}}
    mark: {announcements: {operational: ok}}
  - caption: "In the end the older announcements are archived and move to Past Announcements, so the history stays visible."
    tables: {announcements: {set: [[outage, "Investigating: shop not loading", "true"], [warning, "Monitoring: service restored", "true"]]}}
    mark: {announcements: {outage: muted, warning: muted}}
```

```quiz
question: "In the drill, which part of the Gatus page shows what customers get right now, whatever the announcement says?"
choices:
  - text: "The rows \"customers on isp1\" and \"customers on isp2\", fed from the customer probes"
    correct: true
    why: "Those rows are the probes' results, pushed to Gatus every 10 seconds. The announcement is what the team wrote."
  - text: "The announcement at the top, because the team writes it"
    why: "The announcement says what the team claims. It is only as true as its last update."
  - text: "Past Announcements"
    why: "That is the history of what was said, useful for readers, but not the current state."
```

<details class="deeper"><summary>Going deeper: rows fed by the customers' probes</summary>

A status page that only shows what the team types can drift from the truth: someone forgets to update
it, or it stays green because nobody looked. Gatus offers two ways to tie the page to measurements. Its
health checks test endpoints itself, over HTTP, ICMP, TCP or DNS. Its **external endpoints** take
results that something else pushes to it, for checks Gatus can't run from where it sits.

The drill uses the second. Its two shop rows, "customers on isp1" and "customers on isp2", are fed every
10 seconds from the customer probes (`inc-drill-comms`, What's real here). So during the outage, the
isp1 row turns red on its own, whatever the announcement says. That makes an always-green page
impossible, and it makes a wrong announcement easy to spot: the rows and the message disagree.

The rows don't replace the announcement. They say *that* something is wrong for one set of customers;
only the team can say what it is doing and when the next update comes.

</details>

## What goes wrong and how you'd see it

Communication fails in a few recurring ways, and each leaves a trace you can see from outside the team:

- **Silence.** No update for longer than the cadence promised, or updates with no next-update time.
  You see it when priya, or the support desk, asks in the ticket "any news?": the question an update
  should have answered.
- **The always-green page.** The status page says all is well during the outage. In the drill you'd see
  the "customers on isp1" row red under an announcement that says otherwise, or no announcement at all.
- **A state that claims too much.** "Identified" before the cause is confirmed, or "resolved" while the
  team still watches. You see it when the next update has to walk the claim back.
- **The quiet edit.** An update is changed in place. You see it when customers quote words the page no
  longer shows, and the history has no correction.
- **Two truths.** priya's update and the status page give different scopes, because they were written
  from different facts. You see it when the shop team and customers tell support different stories.
- **Leaks.** Router names, ticket numbers or a guess at the cause on the public page. You see them by
  reading the page as a customer would.

```show
title: "Signs that the telling has gone wrong"
text: "Step through each failure and where you'd notice it."
simplifies: "Six failures, one sign each, as this module's labs let you see them."
scene: {type: table, from: "Atlassian comms guide and blog; Statuspage docs; PagerDuty external comms; inc-drill-comms"}
tables:
  signs:
    columns: [failure, where you'd see it]
    rows:
      - [silence, ""]
      - [always green, ""]
      - [claims too much, ""]
      - [quiet edit, ""]
      - [two truths, ""]
      - [leaks, ""]
simulate:
  - caption: "Silence: the cadence slipped, so readers ask instead of waiting."
    tables: {signs: {set: [[silence, "'any news?' in the ticket"]]}}
    mark: {signs: {silence: bad}}
  - caption: "Always green: the page's message disagrees with the probe-fed rows."
    tables: {signs: {set: [[always green, "red row, green message"]]}}
    mark: {signs: {always green: bad}}
  - caption: "Claims too much: the next update has to take a state back."
    tables: {signs: {set: [[claims too much, "a state walked back"]]}}
    mark: {signs: {claims too much: warn}}
  - caption: "The quiet edit: readers quote words that are gone, and no correction explains why."
    tables: {signs: {set: [[quiet edit, "no correction in history"]]}}
    mark: {signs: {quiet edit: warn}}
  - caption: "Two truths: the owner and the page disagree, so support hears two stories."
    tables: {signs: {set: [[two truths, "support hears both"]]}}
    mark: {signs: {two truths: warn}}
  - caption: "In the end, leaks: internal names or guesses on a public page. Read it as a customer would."
    tables: {signs: {set: [[leaks, "the page, read as a customer"]]}}
    mark: {signs: {leaks: bad}}
```

```quiz
question: "During the drill's outage, the Gatus page shows the \"customers on isp1\" row red, and the announcement at the top reads \"Resolved: all customers served\". What does that tell you?"
choices:
  - text: "The announcement claims more than is true: the probes say isp1's customers are still affected"
    correct: true
    why: "The rows come from the customer probes; the announcement is what someone wrote. When they disagree, the message is wrong and needs a correction."
  - text: "The probes are lagging; the announcement is newer, so trust it"
    why: "The rows are fed every 10 seconds. A red row is current evidence; a resolved message must be backed by it."
  - text: "Nothing: rows and announcements measure different things"
    why: "They describe the same service. A resolved message over a failing row is the always-green page in another form."
```

## Seen in the drill: the updates of INC #2

The drill's record shows each idea of this lesson in one run. These are the messages of INC #2, from
`inc-drill-declare` and `inc-drill-comms` (`inc show` and `/etc/gatus/announcements.yaml` on mon, as
their READMEs print them). The incident started at 21:49:28 UTC, cust1's first failed probe, and sam's
drain had customers served again at 22:04:00.

| Time (UTC) | Who | Where | What it said |
|---|---|---|---|
| 21:49:56 | priya | status page | "Investigating: The shop is down. We are looking into it." |
| 22:10:41 | you | priya | impact (isp1's customers, from 21:49:28; isp2 not affected), doing (traffic moved, cause still sought), next update in 30 minutes |
| 22:11:17 | you | priya | impact (none right now), doing (checking last night's change to edge1), next update in 30 minutes or when the cause is confirmed |
| 22:11:18 | you | status page | "Investigating: Correction: the shop is not down for everyone. Some customers, depending on their Internet provider, cannot load it; others can. …" |
| 22:11:24 | you | status page | "Monitoring: The shop loads again for every customer. We are watching it closely while we finish the fix. Next update in 30 minutes." |

Read it as a reviewer. priya's note came fast, 28 seconds after the start and two seconds after the page
went out, and before anyone knew the scope: it said "down" for everyone, and it promised no next update. It
was a first message without its scoping message.

The correction kept the state that was true at the time it described
(investigating: the cause was unknown) and said plainly what had been wrong. The monitoring update came
six seconds after it, claiming no more than was known: served again, cause not confirmed, so not
"identified".

Gatus shows monitoring as a warning, not an outage, and keeps the two earlier
announcements as archived, so a reader can follow the whole story. Both updates to priya carry the
SEV-2 cadence of the severity table, every 30 minutes, and each names the next one. The probes agree
with the last message: all four Gatus rows show three successes in a row.

```show
title: "INC #2's status page, as it was written"
text: "Step through the drill's announcements and what each one claims."
simplifies: "Messages shortened; the times and states are the run's. priya's updates are summarized in the table above."
scene: {type: table, from: "inc-drill capture run 2026-12-25 21:49-22:20Z (declare and comms README output)"}
tables:
  page:
    columns: [time (UTC), state, claims, archived]
    rows: []
simulate:
  - caption: "21:49:56, priya's note: investigating, the shop is down. Fast, but the scope is wrong and there is no next-update time."
    tables: {page: {set: [["21:49:56", investigating, "down for everyone", "false"]]}}
    mark: {page: {"21:49:56": bad}}
  - caption: "22:11:18, your correction: still investigating, and it says what was wrong: only some providers' customers."
    tables: {page: {set: [["21:49:56", investigating, "down for everyone", "true"], ["22:11:18", investigating, "corrected: some", "true"]]}}
    mark: {page: {"22:11:18": warn}}
  - caption: "In the end, 22:11:24, monitoring: served again, cause not confirmed, next update in 30 minutes. It is the only current announcement; the others stay in the history."
    tables: {page: {set: [["22:11:24", monitoring, "served; watching", "false"]]}}
    mark: {page: {"22:11:24": ok, "21:49:56": muted}}
```

```quiz
question: "priya's first note on INC #2 said \"The shop is down. We are looking into it.\" Besides the wrong scope, which part of an update did it miss?"
choices:
  - text: "When the next update comes"
    correct: true
    why: "Every update promises the next one. Without it, readers have no reason to wait rather than call."
  - text: "The name of the router at fault"
    why: "Router names don't belong on a status page; customers care what they experience."
  - text: "An estimate of when the shop will be fixed"
    why: "PagerDuty's customer liaison rules say not to estimate resolution times: the promise may break."
```

## Summary

- Every audience needs a different slice of the same truth: the team needs detail, the service owner needs the business impact, and customers need to know whether it is broken for them.
- Messages start from facts the commander confirms, and one primary channel, such as the status page, is where everyone is sent to look.
- Every update answers three questions: what is affected, what we are doing, and when the next update comes. The third is the one that stops people asking.
- The cadence is the team's own policy, usually tied to severity. An update with nothing new is still better than silence.
- Each status page state makes a claim, so choose the one that claims no more than you know. Identified says the cause is found, not that customers are served again.
- Correct a wrong update openly with a new one that says what was wrong. A quiet edit leaves the first readers believing it.
- Blame, guesses and internal names never go on a status page. Own the problem, even when a provider caused it.
- Rows fed by customer probes show what customers get now, whatever the announcement says. When the two disagree, the announcement needs a correction.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Communications lead | the role that tells everyone outside the response what is affected, what is being done and when they hear next | Who needs to know, and what |
| Service owner | the person between the team and the business, who answers for the service to its customers | Who needs to know, and what |
| Customer liaison | in PagerDuty's guide, the role that posts the public messages once the commander approves them | Who needs to know, and what |
| Internal liaison | in PagerDuty's guide, the role that talks to internal stakeholders | Who needs to know, and what |
| Scoping message | the message that follows the first one and says which customers, parts and regions are affected | The three parts of an update |
| Cadence | how often updates go out | How often: the cadence |
| Status page | a public web page that says whether a service is working and carries the incident updates | A status page and its four states |
| Incident status | how far along the team is: investigating, identified, monitoring or resolved | A status page and its four states |
| Component status | how bad it is for one part of the service, such as degraded performance or major outage | A status page and its four states |
| Correction | a new update that also says what was wrong before | Correcting an earlier update |
| Announcement | in Gatus, a message at the top of the status page, with a time, a type and a text | In the drill labs: Gitea issues and a Gatus status page |
| External endpoint | in Gatus, a result that something else pushes to it instead of a check it runs itself | In the drill labs: Gitea issues and a Gatus status page |

## Check your understanding

1. priya, lee and the shop's customers all need an update now. What do the three updates share, and
   what is different in each?

   <details class="deeper"><summary>Answer</summary>

   All three carry the same facts and the same three parts: what is affected, what is being done, and
   when the next update comes. priya's has the business detail and may use internal names; lee's is
   shorter, about impact and duration; the customers' has no internal names, guesses or blame.

   </details>

2. Your team has no written cadence. What do you put in every update so that readers don't need one?

   <details class="deeper"><summary>Answer</summary>

   The time, or the condition, of the next update ("by 14:30 UTC, or sooner if anything changes"). A
   reader who knows when to look again doesn't need to ask.

   </details>

3. The operations lead has a mitigation in place but no cause. Which status page state do you avoid,
   and what do you write instead?

   <details class="deeper"><summary>Answer</summary>

   "Identified", which claims the cause is found. Write what is true, under monitoring or investigating:
   "we have restored service and are still investigating the cause".

   </details>

4. An update you sent an hour ago was wrong. How do you correct it, and why not just edit it?

   <details class="deeper"><summary>Answer</summary>

   Post a new update that says what was wrong and what is true now, with the usual three parts. A quiet
   edit leaves the people who read the first version believing it.

   </details>

5. A draft names a server, blames a colleague and promises a fix in ten minutes. Which parts do you
   keep?

   <details class="deeper"><summary>Answer</summary>

   None of those three. Keep what customers experience, what the team is doing, and when the next update
   comes.

   </details>

6. Your email provider has an outage and your customers' order confirmations don't arrive. What goes on
   your status page, and what happens behind it?

   <details class="deeper"><summary>Answer</summary>

   On the page: that order confirmations are delayed, that you are working on it, and when the next
   update comes, owned in your name. Behind it: one person stays in touch with the provider and watches
   its status page; a third-party component can show the provider's state for you.

   </details>

## Where you'll see this

- `inc-primer` (this module): the worked example of INC #2's timeline, and incidents caused by a provider.
- `inc-drill-comms`: you are the communications lead: updates to priya and the Gatus status page on a
  cadence, through the states, and one update that corrects another.
- `inc-drill-handover`: the handover and the final update, then the close.
- The lab "When the incident gets bigger" (this module): the page goes back from monitoring when the outage
  returns for everyone, and the cadence rises with the severity.
- `inc-troubleshooting`: a status page that said all was well during the outage, and a status page
  that still showed an incident's earlier update after it was closed.
- `pm-primer` (ops-postmortem): the record of updates as one source for the review.

## Reference

- [Atlassian: Incident communication best practices](https://www.atlassian.com/incident-management/incident-communication):
  the five audiences; a dedicated status page as the primary channel and subscriptions; one primary
  channel; for customer-affecting issues never more than one hour without an update; always say when
  the next update comes; "nothing new to report" is better than silence
- [Atlassian Incident Management Handbook: incident response](https://www.atlassian.com/incident-management/handbook/incident-response):
  the follow-up communications checklist (impact, how many, root cause if known, time to restore, next
  update); stating unknowns; short external updates
- [Atlassian Statuspage: Create an incident](https://support.atlassian.com/statuspage/docs/create-an-incident/):
  the four incident statuses and what each means
- [Atlassian Statuspage: Incident communication tips](https://support.atlassian.com/statuspage/docs/incident-communication-tips/):
  updates every 30 minutes or whatever fits; own the problem even when another provider caused it
- [Atlassian blog: How to write a good status update](https://www.atlassian.com/blog/statuspage/how-to-write-a-good-status-update):
  the always-green status page is a lie; an apology should never point fingers at another party
- [PagerDuty incident response guide: External Communication Guidelines](https://docs.pagerduty.com/ops-guides/incident-response-guide/external-comms):
  first message within 5 minutes of the incident call, scoping 5 minutes later, updates at least every
  20 minutes for the first two hours, long incidents, each update says when the next comes, the
  resolution message
- [PagerDuty: Customer Liaison training](https://docs.pagerduty.com/ops-guides/incident-response-guide/customer-liaison):
  never lie and never guess; don't estimate resolution times; don't give too much detail (the
  application server example); the commander approves public messages
- [PagerDuty: Internal Liaison training](https://docs.pagerduty.com/ops-guides/incident-response-guide/internal-liaison):
  executive summaries roughly every 30 minutes in the most severe incidents
- [PagerDuty: Different Roles](https://docs.pagerduty.com/ops-guides/incident-response-guide/different-roles):
  customer liaison and internal liaison (source: [incident-response-docs](https://github.com/PagerDuty/incident-response-docs), Apache-2.0)
- [Gatus](https://github.com/TwiN/gatus) (Apache-2.0), README: health checks over HTTP, ICMP, TCP and
  DNS with conditions; external endpoints pushed to Gatus; announcements, their fields
  (timestamp in UTC, type, message, archived), the five types and Past Announcements
- [PagerDuty: Customer Liaison training](https://docs.pagerduty.com/ops-guides/incident-response-guide/customer-liaison)
  (more): the liaison reports how many customers are affected, posts approved public messages, removes the
  temporary investigation message, shares the postmortem's external message; a member of the Customer
  Support team or trained in customer support
- [PagerDuty: External Communication Guidelines](https://docs.pagerduty.com/ops-guides/incident-response-guide/external-comms)
  (more): the templated first message; the scoping message (customer impact, components, regions); the
  resolution message after the commander confirms full recovery, noting any data loss or saying there was none
- [Atlassian Statuspage: What is a component?](https://support.atlassian.com/statuspage/docs/what-is-a-component/):
  the five component statuses; set when creating or updating incidents, or changed on their own
- [Atlassian Statuspage: Add a third-party component](https://support.atlassian.com/statuspage/docs/add-a-third-party-component/):
  a component that follows an external service's status automatically; the Mailgun example
- [Mandi Walls, Managing vendor incidents (PagerDuty blog, 2024)](https://www.pagerduty.com/blog/incident-management-response/managing-vendor-incidents/):
  a point of contact for the vendor, handed off after a few hours; vendor status pages in chat; working
  with support on customer notifications
- [Frederic Lardinois, Atlassian acquires Statuspage (TechCrunch, July 14, 2016)](https://techcrunch.com/2016/07/14/atlassian-acquires-statuspage):
  Y Combinator-incubated, launched three years earlier, lets online businesses keep their users updated; thousands of customers (New Relic, Intuit, Venmo, Citrix); co-founder Scott Klein
- [PagerDuty incident response guide](https://docs.pagerduty.com/ops-guides/incident-response-guide):
  "a cut-down version of our internal documentation used at PagerDuty for any major incidents"
- `inc-drill-declare`, `inc-drill-comms` (README outputs of the capture run, 2026-12-25 21:49–22:20Z): priya's note, your
  updates, `/etc/gatus/announcements.yaml` and the Gatus rows (Seen in the drill); `inc-drill-comms`,
  What's real here: the shop rows fed every 10 seconds from the probes; `inc-drill-handover`: the final update

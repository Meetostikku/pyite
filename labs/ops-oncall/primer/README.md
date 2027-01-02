# On-call: who gets the page, and how a rotation stays sustainable

## Introduction

**What on-call is for.** Every system breaks sometimes, and some of those breaks hurt customers right away.
Someone has to notice, and someone has to act, at whatever hour it happens. Being on call is the promise to be
that someone: reachable, able to log in and act, within a time the team has agreed with the people who depend on
the service.

**Where it came from.** The rules this lesson teaches are younger than the idea behind them, one named person
reachable at any hour.

**The pager.** Being on call is older than information technology (IT) operations, and doctors were among the
first people reached this way. Al Gross had "another breakthrough invention, the telephone pager" in 1949, and
took it to a medical conference to show doctors, but it "never caught on for Gross" ([Virginia Tech, Al Gross
Papers](https://aspace.lib.vt.edu/repositories/2/resources/2145)). The Lemelson-MIT Program says he "invented
and patented" it in 1949 ([Lemelson-MIT, Al Gross](https://lemelson.mit.edu/resources/al-gross)), though its
page gives no patent number.

By early 1951, *Popular Science* was describing a "new radio paging service" for physicians in New York City,
who carried a pocket receiver that sounded their code number when a message was waiting ([Popular Science,
January 1951](https://archive.org/details/bub_gb_ZyEDAAAAMBAJ/page/n105)). The idea was the one this module
uses: one named person, reachable wherever they are, for the problems that can't wait.

Most of the rules in this lesson come from three sources: Google's book on site reliability engineering (SRE),
its companion workbook, and PagerDuty's open guide to going on call. The paragraphs below say who wrote them.

**On call in IT.** On-call work was historically the job of dedicated operations teams, the SRE book says, whose
task was keeping their services healthy ([SRE book ch. 11](https://sre.google/sre-book/being-on-call/)).
Google's site reliability engineering grew out of a different idea. Benjamin Treynor Sloss, named in the book as
the founder of Google SRE, joined Google in 2003 to lead a "Production Team" of seven engineers, and defines the
result as "what happens when you ask a software engineer to design an operations team" ([SRE book ch.
1](https://sre.google/sre-book/introduction/)). In that model the same engineers carry the pager: "SREs are
on-call for the services they support", in the words of chapter 11.

**The two Google books.** *Site Reliability Engineering* (O'Reilly, 2016; the online edition's copyright page
reads 2017) was edited by Betsy Beyer, Chris Jones, Jennifer Petoff and Niall Richard Murphy ([SRE book,
preface](https://sre.google/sre-book/preface/); [Google
Research](https://research.google/pubs/site-reliability-engineering-how-google-runs-production-systems/)). Its
chapter "Being On-Call" was written by Andrea Spadaccini.

Its companion, *The Site Reliability Workbook* (O'Reilly, 2018), answers the question readers kept asking, how
to "turn them into practice" in their own team ([SRE Workbook, preface](https://sre.google/workbook/preface/)).
The Workbook's on-call chapter is by Ollie Cook, Sara Smollett, Andrea Spadaccini, Cara Donnelly, Jian Ma and
Garrett Plasky of Evernote, with Stephen Thorne and Jessie Yang. It tells the story of a new team in Mountain
View and of Evernote's move to the cloud ([SRE Workbook ch. 8](https://sre.google/workbook/on-call/)).

**PagerDuty.** The paging company was founded in 2009 in Toronto by Alex Solomon, Andrew Miklas and Baskar
Puvanathasan, three engineers who had worked at Amazon
([BetaKit](https://betakit.com/toronto-founded-pagerduty-goes-public-sees-stocks-jump-in-market-debut/)). Its
Going On-Call guide, quoted throughout this module, is published under the Apache License 2.0, with its source
on GitHub ([PagerDuty, Going On-Call](https://docs.pagerduty.com/ops-guides/going-on-call)).

**Where it's used today.** Rotations like this are now ordinary wherever a service has to answer at any hour,
and not only at Google. The Workbook's on-call chapter describes real setups "at Google and Evernote"; Evernote,
which until December 2016 ran only in its own data centers, reworked its on-call as it moved to the cloud ([SRE
Workbook ch. 8](https://sre.google/workbook/on-call/)). Paging has become an industry of its own: when PagerDuty
began trading on the New York Stock Exchange in April 2019, it had served at least 11,000 organizations, among
them one-third of the Fortune 500 companies
([BetaKit](https://betakit.com/toronto-founded-pagerduty-goes-public-sees-stocks-jump-in-market-debut/)).

**Where this lesson fits.** This is the first lesson of the module "On-call: who gets the page", in the IT
operations area, and the one that tells where on-call came from. The big picture right below introduces
Copperleaf, the shop the whole module follows. `oncall-reading-fatigue` comes next and measures what a rotation
costs the person on it; the `oncall-shift` series (`oncall-shift-route`, `oncall-shift-escalate`,
`oncall-shift-fatigue`) builds the rotation for real, `oncall-watchdog` checks that paging itself still works,
and `oncall-troubleshooting` closes the module with three tickets.

## Before you start

- `auto-observability-alerts`: alert rules, `for:`, and how Alertmanager groups alerts, times its messages and
  sends them to a receiver. This module starts where that lab stops, at the person the message reaches, and
  doesn't teach alert rules again.
- `soc-primer`: events, alerts and incidents told apart, and alert fatigue as an idea. Here the same words
  are used for outages instead of intruders.
- `soc-reading-incident-response`: escalation and roles once an incident is declared. This lesson covers the
  minutes before that: who is woken up, and who comes next if they don't answer.

## The big picture

Copperleaf Outfitters sells outdoor gear online from two web servers, `web1` and `web2`, watched by
Prometheus on a node called `mon`. Until this week, a night alert went to an email nobody read until morning.
Last month the shop was down for most of a Sunday night, and priya, who owns the shop, heard from a customer.

lee, the operations manager, has decided that Copperleaf will have an **on-call rotation**: at every hour of
the day one named person carries the pager, and the alert reaches that person's phone. You and jo are the
first two names on it. sam, the network engineer, will help when the problem is in the network. This
lesson is the conversation the four of you have before the first shift: what being on call means, how much of
it a person can sustain, and what reaches a person at all.

The labs that follow build the rotation for real, in a compressed day. **A "day" in the lab is 20 minutes**,
split into four shifts of 5 minutes. You hold minutes 0–5 and 10–15 of each day, jo holds minutes 5–10 and
15–20, and minutes 10–20 are the lab's **night** (its quiet hours).

A page nobody acknowledges for 60 seconds goes on to
the next person, and lee is the last name on the list. These are the lab's own values, picked so a whole day
fits in one sitting, not a recommendation; `oncall-reading-fatigue` says exactly what the compression keeps
and what it loses.

```show
title: "Who holds the pager, one lab day"
text: "The rotation the oncall-shift labs set up: a 20-minute day, four 5-minute shifts, and quiet hours in its second half."
simplifies: "One lab day; the lab writes the same pattern for 24 hours ahead, in UTC."
scene:
  type: lanes
  lanes: [{you: you}, {jo: jo}, {lee: lee}]
  slots: [{d1: "min 0–5: day"}, {d2: "min 5–10: day"}, {n: "min 10–15: night"}, {n2: "min 15–20: night"}]
  from: "labs/ops-oncall/shift/configs/mon.sh oncall-clock (DAY 1200, SHIFT 300, QUIET 600–1200)"
simulate:
  - caption: "Minute 0: the day starts and the pager is yours. If you don't acknowledge a page in 60 seconds, it goes to jo, then to lee."
    pins: {now: d1}
    mark: {you.d1: {text: on call, tone: ok}, jo.d1: {text: next if no ack, tone: info}, lee.d1: {text: last on the list, tone: muted}}
  - caption: "Minute 5: the shift changes. You hand over to jo with a note, and jo holds the pager until minute 10."
    pins: {now: d2}
    mark: {jo.d2: {text: on call, tone: ok}}
  - caption: "Minute 10: the pager comes back to you, and the lab's night begins. Only alerts that can't wait until morning should reach you now."
    pins: {now: n}
    mark: {you.n: {text: "on call, at night", tone: warn}, jo.n: {text: next if no ack, tone: info}, lee.n: {text: last on the list, tone: muted}}
  - caption: "Minute 15: jo takes the second half of the night. If jo doesn't acknowledge, the page goes to lee after 120 seconds: the 60-second step names jo, who already has it, so the pager skips it."
    pins: {now: n2}
    mark: {jo.n2: {text: "on call, at night", tone: warn}, you.n2: {text: not paged, tone: muted}, lee.n2: {text: next if no ack, tone: info}}
  - caption: "Minute 20: a new day starts, and the same pattern repeats. Each of you held the pager for 10 of the 20 minutes, half of it at night."
    pins: {now: null}
    mark: {you.d1: {text: "10 of 20 min", tone: info}, jo.d2: {text: "10 of 20 min", tone: info}}
```

```mermaid
flowchart TD
  P["oncall-primer<br/>(this lesson)"] --> F["oncall-reading-fatigue<br/>alert fatigue, measured"]
  F --> R["oncall-shift-route<br/>alerts to people: page, ticket, log"]
  R --> E["oncall-shift-escalate<br/>acknowledge, escalate, hand over"]
  E --> S["oncall-shift-fatigue<br/>a whole shift, before and after tuning"]
  S --> W["oncall-watchdog<br/>when paging itself breaks"]
  W --> T["oncall-troubleshooting<br/>three tickets"]
```

## Concepts for this lesson

- **On call.** Being the named person who answers alerts for a service during a stretch of time, reachable
  and able to act within an agreed time.
- **Page.** A notification meant to interrupt a person now: a phone alert, a push message, a call. In this
  module, Alertmanager hands the alert to a small pager program, `pyite-pager`, which notifies a person.
- **Rotation.** The schedule of who is on call when, repeated. Each stretch is a **shift**.
- **Primary and secondary.** The first person a page goes to, and the person behind them.
- **Acknowledge.** To tell the pager "I have this one". It stops the page from going on to the next person.
  It doesn't mean the problem is fixed.
- **Escalation.** A page moving on to the next person, because nobody acknowledged it in time, or because the
  person who did needs help.
- **Escalation policy.** The ordered list of who a page goes to, and how long each person has to answer.
- **Handover.** The moment one shift ends and the next begins, and the note that passes what is still open.
- **Ticket.** A record in a queue that someone works on during working hours. In these labs, an issue in
  Gitea's `netops/ops` tracker.
- **Quiet hours.** The part of the day when only alerts that can't wait should reach a person.
- **Follow-the-sun.** A rotation shared by teams in different time zones, each on call during its own
  daytime.

## What on-call is for

Google's *Site Reliability Engineering* book, written by the company's SRE teams, describes being on call in its chapter
"Being On-Call". An engineer on call is available to work on production systems "within minutes", according to
response times agreed by the team and the business owners of the system. The book gives typical values: "5
minutes for user-facing or otherwise highly time-critical services, and 30 minutes for less time-sensitive
systems". Once a page arrives and is acknowledged, the engineer triages it (works out how serious it is and what
it touches) and works toward a fix, involving others and escalating as needed ([SRE book ch.
11](https://sre.google/sre-book/being-on-call/)).

The response time isn't a number pulled from the air. It comes from how much downtime the service can afford.
A customer-facing shop that is down loses orders every minute, so the shop's alerts deserve the short time;
a report that runs overnight can wait half an hour. At Copperleaf, priya agrees with lee that the shop being
down is worth a 5-minute response; a backup job that failed is not.

Being on call isn't the same as fixing everything alone. The SRE Workbook, the book's practical companion,
says it plainly in its on-call chapter: "The on-call engineer is never alone". The job is to be the first one
there, to stop the harm if possible, and to pull in the right people.

```show
title: "One page, from alert to acknowledgment"
text: "The path an alert takes in the oncall-shift labs when the shop goes down during your shift."
simplifies: "One alert and one page; Prometheus's scrape and rule timing are in auto-observability-alerts."
scene:
  type: ladder
  parties: [{prom: Prometheus}, {am: Alertmanager}, {pager: pyite-pager}, {you: you}]
  from: "labs/ops-oncall/shift/configs/mon.sh rules.yml; route/solution/task1 (pager-you)"
simulate:
  - caption: "The shop stops answering customers. Prometheus's rule ShopDownFromCustomer fires and sends the alert to Alertmanager."
    send: [{from: prom, to: am, label: "ShopDownFromCustomer, severity=critical"}]
  - caption: "Alertmanager's routing sends critical alerts to the pager receiver of whoever is on shift now: you."
    send: [{from: am, to: pager, label: "webhook: pager-you"}]
  - caption: "pyite-pager notifies you and starts a clock. If nobody answers, it will move on."
    send: [{from: pager, to: you, label: "PAGE: ShopDownFromCustomer"}]
    mark: {pager: {text: "waiting for an ack", tone: warn}}
  - caption: "You acknowledge. The pager stops the clock and writes the acknowledgment in its log. Now you start working on the problem."
    send: [{from: you, to: pager, label: "ack"}]
    mark: {pager: {text: "acknowledged by you", tone: ok}, you: {text: working on it, tone: info}}
```

```quiz
question: "A team agrees a 5-minute response time for its shop. What does that promise?"
choices:
  - text: "That the person on call is reachable and starts working on a page within about 5 minutes"
    correct: true
    why: "A response time is how fast someone is available and acting, as the SRE book describes it. It is not a promise about how long the fix takes."
  - text: "That every outage is fixed within 5 minutes"
    why: "Nobody can promise that: some problems take hours. The response time is about starting, not finishing."
  - text: "That the alert is sent within 5 minutes of the fault"
    why: "That is the alerting's speed (scrapes, for:, group_wait), set in the alert design. The response time is the person's part."
```

<details class="deeper"><summary>Going deeper: what a 5-minute response does to an evening</summary>

A response time sounds like a property of the service, but it is lived by a person. The SRE Workbook's
on-call chapter spells out what the strict end of the scale means: for a 5-minute response, the engineer
"needs to be within arm's reach of a charged and authenticated laptop with network access at all times".

Charged, because a flat battery at the wrong moment turns 5 minutes into 30. Authenticated, because a
password reset or an expired token on a phone at 2 a.m. eats the whole budget before any work starts.
With network access, because a laptop in a car park with no signal is just a heavy object.

The same chapter adds a detail most people forget until their first shift: "Teams with a strict pager response
SLO need to take commute coverage into account." (An SLO is a service level objective, a target the team has
agreed.) The drive to work, the train with no signal in the tunnel, the gym, the cinema: each is a gap in
coverage, and someone has to hold the pager through it, or the team has to agree it in advance.

The looser end of the scale changes everything. The Workbook says that "you can deal with less severe issues
(for example, failing backups) within a few hours". A few hours means the engineer can go out to dinner,
drive home and log in afterward.

That is why the response time is set per service, and why it is worth
arguing about: halving it is not a free improvement, it is a restriction on someone's life every day they are
on call. Copperleaf's split, 5 minutes for the shop and working hours for the backup job, is the same trade
in small.

</details>

## Primary and secondary

One person is a single point of failure: a flat battery, a tunnel, a deep sleep. So many teams put two
people on call at once. The SRE book: "Many teams have both a
primary and a secondary on-call rotation." The **primary** gets the page first. The **secondary** is behind
them.

How the two share the work differs from team to team, and the book gives two patterns. In one, the
secondary is a **fall-through**: they get the pages the primary misses. In the other, the primary handles
only pages while the secondary handles everything else that isn't urgent, such as tickets and requests.
Teams that don't need a full second rotation sometimes act as each other's secondary, the book adds.

PagerDuty's open-source on-call guide suggests one more choice: make the second step of the escalation
policy "the person from the prior week", because they still remember last week's incidents.

At Copperleaf, the lab uses the fall-through pattern. When you are on shift, jo is the next name, and lee
comes after jo. lee isn't expected to fix anything; lee's job, if a page ever reaches lee, is to find
someone who can, and to find out afterward why two people missed it.

```show
title: "Two ways to split primary and secondary"
text: "The two patterns the SRE book names, side by side."
simplifies: "Two of many possible splits; the book points to other ways to organize rotations."
scene:
  type: table
  from: "SRE book ch. 11; Copperleaf: labs/ops-oncall/shift/escalate/solution/task1 pager.yaml"
tables:
  duties:
    columns: [duty, primary, secondary]
    rows:
      - [pages, "", ""]
      - [missed pages, "", ""]
      - [tickets and requests, "", ""]
simulate:
  - caption: "Pattern one, the fall-through: the primary takes every page. The secondary takes a page only when the primary misses it."
    tables: {duties: {set: [[pages, first, "-"], [missed pages, "-", takes them], [tickets and requests, "", ""]]}}
    mark: {duties: {missed pages: {secondary: ok}}}
  - caption: "Pattern two, split by kind: the primary handles only pages, and the secondary handles the non-urgent work."
    tables: {duties: {set: [[pages, takes them, "-"], [missed pages, "-", "-"], [tickets and requests, "-", takes them]]}}
    mark: {duties: {tickets and requests: {secondary: ok}}}
  - caption: "Copperleaf's lab uses the fall-through: you first, jo after 60 seconds without an acknowledgment, then lee."
    tables: {duties: {set: [[pages, you, "-"], [missed pages, "-", "jo, then lee"], [tickets and requests, "Gitea queue", "Gitea queue"]]}}
    mark: {duties: {missed pages: {secondary: info}}}
```

```quiz
question: "In a fall-through rotation, the primary acknowledges a page and then finds the problem is in the database, which they don't know well. What should happen?"
choices:
  - text: "They escalate on purpose: call the secondary or the database team, while they keep owning the page"
    correct: true
    why: "Escalation isn't only the pager moving on after silence; asking for help is part of the job, and the SRE Workbook stresses that the person on call is never alone."
  - text: "Nothing: the secondary only takes pages the primary misses"
    why: "That describes automatic fall-through, not a limit on asking for help. A person on call may always pull someone in."
  - text: "They un-acknowledge it so the page falls through to the secondary"
    why: "That hands the problem over silently. Calling the right person directly is faster and tells them what you already know."
```

## One site, or follow-the-sun

Someone has to hold the pager at 3 a.m. For a team in one city, that someone is a team member at home in
bed. The SRE book doesn't hide the cost: "Night shifts have detrimental effects on people's health".

A team spread over two sites, many hours apart, can do better. Each site covers the hours of its own
daytime and hands over to the other at the end of its day. This is called **follow-the-sun**, and the SRE
book's point is that a multi-site rotation of this kind "allows teams to avoid night shifts altogether".

Follow-the-sun has its own costs, which the book also names: communication and coordination across sites
cost time and effort. The handover note (below) matters even more, because the next person is in another
country and can't lean over a desk to ask.

A single site can still avoid one person being on call around the clock. The SRE Workbook suggests 12-hour
shifts, for example one engineer during the day and another overnight, and says that "24 hours of on-call
duty without reprieve isn't a sustainable setup". Copperleaf has one office, so follow-the-sun isn't an
option yet; lee will have to make the night fair in other ways.

```show
title: "The same 24 hours, one site against two"
text: "Where the night lands in a single-site rotation, and where it goes in follow-the-sun."
simplifies: "Four parts of a day and two sites; real sites hand over at times their teams agree."
scene:
  type: lanes
  lanes: [{one: one site}, {a: site A}, {b: site B}]
  slots: [morning, afternoon, evening, night]
  from: "SRE book ch. 11 (multi-site, follow the sun); SRE Workbook ch. 8 (12-hour shifts)"
simulate:
  - caption: "One site, daytime: the person on call is at work, awake and at a desk."
    pins: {now: morning}
    mark: {one.morning: {text: at work, tone: ok}, one.afternoon: {text: at work, tone: ok}}
  - caption: "One site, after hours: the same team covers the evening and the night from home, and a night page wakes someone up."
    pins: {now: night}
    mark: {one.evening: {text: from home, tone: warn}, one.night: {text: woken up, tone: bad}}
  - caption: "Two sites far apart: site A is on call during its own day, then hands over to site B, where it is morning."
    pins: {now: afternoon}
    mark: {a.morning: {text: A's daytime, tone: ok}, a.afternoon: {text: A's daytime, tone: ok}, a.evening: {text: handed to B, tone: muted}}
  - caption: "Site B covers what is night for site A. Nobody is on call in their own night, at the price of a handover between countries."
    pins: {now: night}
    mark: {b.evening: {text: B's daytime, tone: ok}, b.night: {text: B's daytime, tone: ok}, a.night: {text: asleep, tone: muted}}
```

```quiz
question: "lee asks why Copperleaf can't simply copy a follow-the-sun rotation it read about. What is the honest answer?"
choices:
  - text: "Follow-the-sun needs people at another site, awake while Copperleaf's office sleeps; with one office, someone here still covers the night"
    correct: true
    why: "The whole idea is that each site covers its own daytime. With one site, the night has to be covered by someone in that site's night."
  - text: "Follow-the-sun only works for teams of more than a hundred"
    why: "No such size limit is given; the SRE book's concern is minimum team sizes per site and the cost of coordination, not a hundred people."
  - text: "Follow-the-sun means nobody is on call at night, so night alerts are dropped"
    why: "Someone is always on call; it is just daytime where they are."
```

## How much on-call is sustainable

A rotation that burns its people out fails, slowly. The SRE book is unusually specific about the limits
Google's SRE teams work to, and the reasons travel better than the numbers.

**Time.** The book's teams aim to spend at least 50% of their time on engineering. Of the remainder, "no more
than 25% can be spent on-call". From that rule and two people always on call, the book derives team sizes:
at least eight engineers on a single site, and "a reasonable minimum size" of six per site on two
([SRE book ch. 11](https://sre.google/sre-book/being-on-call/)).

The SRE Workbook's bare minimum is five per
site for a multi-site 24/7 rotation, and eight on a single site, and it advises one extra engineer per site as
protection against staff reduction, so six and nine
([SRE Workbook ch. 8](https://sre.google/workbook/on-call/)).

**Incidents per shift.** The book first defines an incident as a sequence of events and alerts with the same
root cause, the kind discussed in one postmortem, the written review after an incident. It then reports that
dealing with one, from finding the cause to fixing it and writing the postmortem, takes 6 hours on average.
Hence: "the maximum number of incidents per day is 2 per 12-hour on-call shift."

The SRE Workbook keeps the same target: "a maximum of two
incidents per on-call shift". In one of its examples a team has "an established pager budget of two paging
incidents per shift": the **pager budget** is that agreed limit. Separately, the Workbook tells teams to talk
regularly about trends in pager load, and says "We've found a 21-day trailing average to be useful".

**Spread.** Pages should be spread flat over time, the book says, with "a likely median value of 0" per day.
If one component pages every day, it is likely that something else will break too, and the shift goes over
its budget.

**Not too little, either.** The book also warns against **operational underload**: engineers who are almost
never on call lose touch with production. It suggests everyone is on call "at least once or twice a quarter".

**Why cap it at all.** The book's introduction gives the reason for the 50% cap on operational work: it
"ensures that the SRE team has enough time in their schedule to make the service stable and operable". The
work above the cap goes back to the developers, for example by sending tickets to their managers or putting
developers back on the pager ([SRE book ch. 1](https://sre.google/sre-book/introduction/)).

The same chapter
sets "a maximum of two events per 8–12-hour on-call shift" and explains it from the person's side: it leaves time to handle each event "accurately and quickly"
and to write the postmortem, and with more events "problems can't be investigated thoroughly".

**When a team is over the limit.** Chapter 11's section on operational overload names a usual culprit,
"Misconfigured monitoring is a common cause of operational overload", and two remedies. One is temporarily
lending an experienced SRE to the overloaded team. The other, for extreme cases, is to "give back the pager":
the developers carry it alone until the service meets the SRE team's standards. The book adds that this is
rare ([SRE book ch. 11](https://sre.google/sre-book/being-on-call/)).

These are one company's numbers for its own teams. What carries over is the reasoning: count incidents, not
alerts; know how long one takes; size the team and the pager budget from that.

```show
title: "The SRE book's budget, and Copperleaf's two names"
text: "The limits from the SRE book and Workbook, with what each one is derived from."
simplifies: "Google's own targets as the books state them; a team sets its own."
scene:
  type: table
  from: "SRE book ch. 11, Balanced On-Call"
tables:
  budget:
    columns: [limit, value, from]
    rows:
      - [time on call, "", ""]
      - [incidents per shift, "", ""]
      - [single-site team, "", ""]
      - [dual-site team, "", ""]
      - [on call at least, "", ""]
simulate:
  - caption: "Time: at most 25% of an engineer's time on call, inside a 50% cap on operational work."
    tables: {budget: {set: [[time on call, "at most 25%", "SRE book ch. 11"]]}}
    mark: {budget: {time on call: ok}}
  - caption: "Incidents: one takes about 6 hours to handle end to end, so at most 2 fit in a 12-hour shift."
    tables: {budget: {set: [[incidents per shift, "at most 2 per 12 h", "6 h per incident"]]}}
    mark: {budget: {incidents per shift: ok}}
  - caption: "Team size from the 25% rule with two people always on call: eight on one site, six per site on two."
    tables: {budget: {set: [[single-site team, "at least 8", "25% rule, week shifts"], [dual-site team, "at least 6 per site", "SRE book ch. 11"]]}}
    mark: {budget: {single-site team: ok, dual-site team: ok}}
  - caption: "Underload: everyone on call at least once or twice a quarter, so nobody loses touch with production."
    tables: {budget: {set: [[on call at least, "once or twice a quarter", "SRE book ch. 11"]]}}
    mark: {budget: {on call at least: ok}}
  - caption: "Copperleaf's first rotation has two names, you and jo. That is far below eight: fine for a lab, and a staffing question for lee in real life."
    mark: {budget: {single-site team: {value: bad}}}
```

```quiz
question: "The SRE book's limit is 2 incidents per 12-hour shift. One night, a broken disk raises 30 alerts in an hour. How many incidents is that?"
choices:
  - text: "One: an incident is the set of events and alerts with the same root cause"
    correct: true
    why: "The book defines an incident by its root cause, so 30 alerts about one disk are one incident. That they arrived as 30 pages is a problem with the alerting, not 30 incidents."
  - text: "Thirty, so the shift is fifteen times over its budget"
    why: "The budget counts incidents, not alerts. But 30 pages for one problem is a sign the alerts need grouping, which the next lesson measures."
  - text: "None, because the disk was not customer-facing"
    why: "Whether something is customer-facing decides whether it should page, not whether it counts as an incident once it has."
```

<details class="deeper"><summary>Going deeper: the arithmetic behind eight engineers</summary>

The SRE book derives its single-site minimum from two assumptions, and it is worth doing the sum yourself,
because the same sum works for any team.

First, "there are always two people on-call (primary and secondary, with different duties)". Second, nobody
spends more than 25% of their time on call. With week-long shifts, a four-week month has four primary weeks
and four secondary weeks: eight person-weeks of on-call to cover.

If each person may cover at most a quarter
of the month, one week in four, then each person covers one of those eight person-weeks, and you need eight
people. That is the book's result: "the minimum number of engineers needed for on-call duty from a
single-site team is eight", and each one "is on-call (primary or secondary) for one week every month".

Change an assumption and the number moves. With no secondary, four people would satisfy the 25% rule on
paper, but nobody would catch a missed page. A team that wants on-call to be at most a fifth of anyone's
time needs ten.

The book's number for two sites isn't just the same sum split in half: it asks for six per
site, "both to honor the 25% rule and to ensure a substantial and critical mass of engineers for the team".
A site of two or three people is too small to cover holidays, illness and the knowledge the team needs,
even when the percentages work.

The book also names the two axes a manager watches: "The quantity of on-call can be calculated by the
percent of time spent by engineers on on-call duties", and "The quality of on-call can be calculated by the
number of incidents that occur during an on-call shift". The team size handles the first; the pager budget,
the second.

</details>

## Getting ready, and covering for each other

Nobody should meet the pager for the first time at 3 a.m. The SRE Workbook's on-call chapter follows a new
Google team taking over a service, and its order is worth copying: a checklist of things to practice, rehearsed
outages, then **shadowing**, sitting in on real shifts before holding the pager.

The team's later hires did
the same: "the Nooglers shadowed the more experienced, local SREs and joined the rotation." Each step adds
responsibility only after the person has seen it done. PagerDuty's guide adds the dull but essential part:
"Everyone should have their access needs verified before they are assigned to an on-call rotation."

Once a rotation runs, life gets in the way of it. The Workbook: "Requests for short-term changes in the
on-call schedule happen frequently." Team members can swap part of a day, "for example, half of Sunday", and
the tool that generates the rotation "must never change an already generated schedule", so people can plan
around it.

PagerDuty's guide names the usual mechanism: "use the override function on schedules when you
have something planned or unplanned occur". An **override** puts another name on the pager for a stretch of
time, on top of a rotation that stays as it was; a **swap** is two overrides that pay each other back.

At Copperleaf, lee will want both: a checklist and shadowing for whoever joins next, and swaps recorded as
overrides, not as a quiet agreement the pager doesn't know about. The labs keep the rotation fixed, so that two
runs can be compared.

```show
title: "Half of Sunday, swapped"
text: "A rotation, one override on top of it, and the override that pays it back."
simplifies: "Two people and four slots; real tools show overrides as a layer over the generated schedule."
scene:
  type: lanes
  lanes: [{you: you}, {jo: jo}]
  slots: [{sat: Saturday}, {suna: Sunday morning}, {sunb: Sunday afternoon}, {mon: Monday}]
  from: "SRE Workbook ch. 8 (swaps, generated schedule); PagerDuty Going On-Call guide (overrides)"
simulate:
  - caption: "The generated rotation: you hold the weekend, jo holds Monday. Everyone has planned around it."
    mark: {you.sat: {text: on call, tone: ok}, you.suna: {text: on call, tone: ok}, you.sunb: {text: on call, tone: ok}, jo.mon: {text: on call, tone: ok}}
  - caption: "You have a race on Sunday afternoon. jo takes it as an override: for those hours jo's name is on the pager, and the rotation underneath is unchanged."
    pins: {now: sunb}
    mark: {you.sunb: {text: "override: away", tone: muted}, jo.sunb: {text: "override: on call", tone: warn}}
  - caption: "You pay it back with the opposite override on Monday. The two overrides cancel out; nobody's plans for next month moved."
    pins: {now: mon}
    mark: {jo.mon: {text: "override: away", tone: muted}, you.mon: {text: "override: on call", tone: warn}}
  - caption: "What doesn't work: you just don't answer on Sunday. Every page waits 60 s for you before it reaches jo, who never agreed to cover."
    pins: {now: sunb}
    mark: {you.sunb: {text: "not answering", tone: bad}, jo.sunb: {text: "paged after 60 s", tone: bad}}
```

```quiz
question: "jo needs next Sunday afternoon off. The paging tool can regenerate the whole rotation in one click. What should the team do?"
choices:
  - text: "Put an override on Sunday afternoon for whoever covers, and leave the generated schedule as it is"
    correct: true
    why: "An override changes only those hours. The SRE Workbook's rule is that the tool must never change an already generated schedule, because people plan around it."
  - text: "Regenerate the rotation without jo on Sunday"
    why: "Regenerating moves everyone else's shifts too, which is exactly what the Workbook says a scheduling tool must never do."
  - text: "Nothing: jo can leave the phone at home, and the pager will escalate anyway"
    why: "Escalation is for a missed page, not a plan. Every page would wait for jo first, and the person it falls to never agreed to cover."
```

<details class="deeper"><summary>Going deeper: shadow, then reverse shadow</summary>

The Workbook's new team went in a clear order. As the new hires finished orientation, the leads built "a
checklist of two dozen focus areas for people to practice before going on-call". The team practiced being on
call through "Wheel of Misfortune" exercises, a role-play in which one person describes an outage step by
step and another works through it as if it were real. Then the first members "shadowed the on-call shifts of
the outgoing Kirkland SRE team", and at three months they became the primary, with the outgoing team as
backup.

The SRE book's chapter "Accelerating SREs to On-Call and Beyond" describes shadowing in two directions. In the
first, the newcomer only watches; the book suggests copying incoming pages to them, "at first only during
business hours". In the second, the roles flip: "the
experienced on-caller will lurk in the shadows, independently diagnosing the situation without modifying any
state". The newcomer now owns the page and its escalations, and the experienced engineer "will be available
to provide active support, help, validation, and hints as necessary".

Reverse shadowing is the step most teams skip, and it is the one that tests readiness. Watching someone
else fix a problem feels like understanding it; being the one who has to decide, with a safety net, shows
whether you do. Because the experienced engineer is diagnosing independently, the two can compare notes
afterward: did you look in the same place, and did you escalate when they would have?

Before either step, the book's teams use an **on-call learning checklist**: "an organized reading and
comprehension list of the technologies and concepts relevant to the system(s) they maintain". It also tells a
mentor where the student is struggling. The book is careful not to prescribe one gate for being ready: some
teams give a final exam, while "other new SREs will submit their completion of the on-call learning
checklist as evidence that they are ready". Either way, the book's advice is to avoid trial by fire, where a
new engineer learns only by reacting to whatever pages arrive.

These labs are a kind of Wheel of Misfortune: the scripted shift replays the same faults on every run, so
you can rehearse the response without a customer on the other end.

Covering for each other belongs to the same habit. The Workbook recommends giving team members the ability
to update the on-call rotation themselves, and says nonurgent swaps are typically best-effort. PagerDuty's
guide asks teams to have a process for someone else to pick up part of a shift, or all of it, "so they can
sleep, eat, etc." after a long incident. A newcomer who has shadowed the rotation is also the person who can
take that override.

</details>

## Page, ticket or log only

Not every alert deserves to wake somebody. Interrupting a person is expensive, and the SRE book's chapter
"Monitoring Distributed Systems" lists the kinds of alerts it means: tickets, email alerts and pages. Its
rule for the last kind is short: "Every page should be actionable." A page that needs only a robotic
response, it adds, shouldn't be a page
([SRE book ch. 6](https://sre.google/sre-book/monitoring-distributed-systems/)).

The SRE Workbook's on-call chapter describes one team that sorts every monitoring event into three
classes. **P1** means deal with it immediately: it pages the person on call and should be immediately
actionable. **P2** means deal with it the next business day: an email to the team. **P3** is informational
only, gathered in dashboards.

Copperleaf's lab uses the same three destinations, chosen by the alert's `severity` label:

| Severity | Goes to | When someone looks | Example from the lab's shift |
|---|---|---|---|
| `critical` | a page to the person on shift | now, at any hour | `ShopDownFromCustomer`: the shop isn't answering customers |
| `warning` | a ticket: a Gitea issue in `netops/ops`, labeled `alert` | during working hours | `DiskFilling`: `web1`'s log disk is 92% full |
| `info` | the pager's log only | when someone reviews the shift | a note worth keeping, needing no one |

The questions the SRE book asks before an alert may page help with the sorting. Is it urgent, actionable and
visible to users now or soon? Could the action wait until morning? Could it be automated safely? Is someone
else already being paged for the same thing? A "no" to the first or a "yes" to the second makes a ticket,
not a page.

A ticket is not a lesser alert. The disk that fills slowly needs fixing as much as the outage does; it just
doesn't need fixing at 3 a.m. Sending it to a queue makes sure it is still there in the morning, with an
owner, instead of a page that was read half-asleep and forgotten.

```show
title: "Three destinations, one routing tree"
text: "How the oncall-shift labs route an alert by its severity label."
simplifies: "The three severities only; oncall-shift-route builds the real tree, with a route per person on shift."
scene:
  type: tree
  nodes:
    - {id: alert, label: an alert arrives}
    - {id: crit, label: "severity=critical", parent: alert}
    - {id: page, label: "page: person on shift", parent: crit}
    - {id: warn, label: "severity=warning", parent: alert}
    - {id: ticket, label: "ticket: netops/ops", parent: warn}
    - {id: info, label: "severity=info", parent: alert}
    - {id: log, label: "pager log only", parent: info}
  from: "labs/ops-oncall/shift/route/solution/task1 (receivers)"
simulate:
  - caption: "Every alert enters at the top of the tree, and its severity label decides the branch."
    mark: {alert: info}
  - caption: "ShopDownFromCustomer is critical: customers can't buy. It becomes a page to whoever is on shift, at any hour."
    mark: {crit: bad, page: {text: shop down, tone: bad}}
  - caption: "DiskFilling on web1 is a warning: real, but it can wait for working hours. It opens a Gitea issue with an owner."
    mark: {warn: warn, ticket: {text: DiskFilling, tone: warn}}
  - caption: "An info alert goes only to the pager's log. Nobody is interrupted; it is there when someone reviews the shift."
    mark: {info: muted, log: {text: kept for review, tone: muted}}
```

```quiz
question: "An alert fires whenever the nightly backup takes longer than usual, and the fix is always to let it finish. Where should it go?"
choices:
  - text: "A ticket, or the log: nobody needs to act now, and a slow backup can be looked at in working hours"
    correct: true
    why: "It fails the SRE book's test: no urgent action, and the action can wait until morning. If it is never acted on at all, the log is enough."
  - text: "A page, because backups matter"
    why: "Important isn't the same as urgent. A page that always ends with 'let it finish' is a robotic response, which the SRE book says shouldn't page."
  - text: "Nowhere: delete the alert"
    why: "A backup that keeps getting slower is worth knowing about before it fails. Demoting the alert keeps the information without the interruption."
```

<details class="deeper"><summary>Going deeper: tickets are interrupts too</summary>

Moving an alert from a page to a ticket takes it out of the night, but it doesn't make it free. The SRE
book's chapter "Dealing with Interrupts" sorts a team's operational load into "three general categories:
pages, tickets, and ongoing operational activities". Pages have an agreed response time, sometimes in
minutes. Tickets are requests that need someone to act, on a slower clock. The third kind, the routine
chores, has no deadline at all and still breaks into the day.

The chapter's point is that every interrupt has a price beyond its own minutes. "A 20-minute interruption
while working on a project entails two context switches", it says, and "realistically, this interruption
results in a loss of a couple hours of truly productive work."

So the book's advice is to give interrupts
owners instead of sprinkling them over the team: "Tickets should be a full-time role, for an amount of time
that's manageable for a person", and, more bluntly, "If you currently assign tickets randomly to victims on
your team, stop." The person on call for pages should focus on on-call work, and "A person should never be
expected to be on-call and also make progress on projects."

For Copperleaf, this is the other half of sending `DiskFilling` to `netops/ops`. The queue needs an owner,
during working hours, or the tickets pile up until one of them turns into a page. The SRE book's two patterns
for primary and secondary, earlier in this lesson, are one way to give it one: the secondary takes the
tickets.

</details>

## Acknowledgment and escalation

When a page reaches you, the pager doesn't know whether you saw it. Maybe you are already typing; maybe your
phone is face down in another room. **Acknowledging** tells it. PagerDuty's guide describes the responder
acknowledging the incident "to stop any further escalation". After that, the page is yours: you triage it,
and you decide whether to fix it, ask for help, or declare an incident.

Without an acknowledgment, the pager follows the **escalation policy**: after a set time, it pages the next
person, and then the next. Alertmanager doesn't do this. Its route settings are all about when to send and
when to resend (`group_wait`, `group_interval`, `repeat_interval`); nothing waits for a person to answer.
Answering is the pager's business, which is why the labs put `pyite-pager` between Alertmanager and the
people.

Escalation also has a second meaning: a person on call choosing to pull someone else in. The SRE book lists
"Clear escalation paths" first among the resources that make on-call less daunting, and PagerDuty's guide
has a saying for it: "Never hesitate to escalate!" Its reasoning is that a delay only gives the problem
more time to do damage.

The SRE book lists those resources in a section called "Feeling Safe", and its argument there is about how
people think under pressure. Citing Kahneman's *Thinking, Fast and Slow* (2011), it names two ways of
thinking: "Intuitive, automatic, and rapid action", and rational, focused, deliberate thought. For outages of
complex systems, it says, the deliberate kind "is more likely to produce better results", while stress
hormones can "impair cognitive functions and cause suboptimal decision making".

Clear escalation paths,
well-defined incident-management procedures and a blameless postmortem culture are the three resources it
says make on-call "less daunting" ([SRE book ch. 11](https://sre.google/sre-book/being-on-call/)).

Two habits make acknowledgment useful. Acknowledge only what you will actually work on, because an
acknowledged page stops looking for someone else. And add a short note when you do ("looking at `web1`,
nginx down"), so whoever is pulled in next starts from what you know.

In `oncall-shift-escalate` you set this up: a page not acknowledged in 60 seconds goes to jo, then to lee.
You also add notes and mark each page afterward as acted on or not, which the fatigue lesson counts.

```show
title: "A page nobody answered, then someone did"
text: "The escalation the oncall-shift-escalate lab sets up: 60 seconds without an acknowledgment, then the next name."
simplifies: "One page and one escalation step; the pager's notes and marks are left out."
scene:
  type: ladder
  parties: [{am: Alertmanager}, {pager: pyite-pager}, {you: you}, {jo: jo}, {lee: lee}]
  from: "labs/ops-oncall/shift/escalate/solution/task1 pager.yaml (jo 60 s, lee 120 s)"
simulate:
  - caption: "A critical alert arrives during your shift, and the pager pages you."
    send: [{from: am, to: pager, label: "ShopDownFromCustomer, critical"}, {from: pager, to: you, label: "PAGE", at: 0.5, time: "+0 s"}]
    mark: {pager: {text: "waiting: you", tone: warn}}
  - caption: "Your phone is in the other room. Sixty seconds pass with no acknowledgment."
    mark: {you: {text: no answer, tone: bad}, pager: {text: "60 s, no ack", tone: bad}}
  - caption: "The pager escalates: it pages jo, the next name on the policy. lee is still behind jo, at 120 s."
    send: [{from: pager, to: jo, label: "PAGE (escalated)", time: "+60 s"}]
    mark: {pager: {text: "waiting: jo", tone: warn}, lee: {text: next if no ack, tone: muted}}
  - caption: "jo acknowledges. The escalation stops there, and lee is never paged."
    send: [{from: jo, to: pager, label: "ack"}]
    mark: {pager: {text: "acknowledged by jo", tone: ok}, jo: {text: working on it, tone: info}, lee: null}
  - caption: "Later, the pager's log shows exactly what happened: paged you, no answer, escalated, jo acknowledged. That record is what a review of the shift reads."
    mark: {you: {text: "missed: why?", tone: warn}}
```

```quiz
question: "You acknowledge a page at 02:00 and then fall back asleep without fixing anything. What did the acknowledgment do?"
choices:
  - text: "It stopped the escalation, so nobody else was paged while the problem stayed unfixed"
    correct: true
    why: "Acknowledging stops further escalation. That is why you acknowledge only what you will actually work on."
  - text: "It closed the alert"
    why: "An acknowledgment belongs to the pager. The alert keeps firing in Prometheus and Alertmanager until the condition clears."
  - text: "Nothing, because Alertmanager pages jo after its repeat_interval anyway"
    why: "Alertmanager's repeat goes to the same receiver, not to jo; escalation to the next person is the pager's job, and the acknowledgment stopped it."
```

## Seen in a running lab: a page nobody answered

Here is that policy in a real run. On Dec 24 the project's test dispatcher ran the whole `oncall-shift`
series with its solutions and recorded what `mon` printed. In `oncall-shift-escalate` the solution puts
`escalation: [{after: 60, to: jo}, {after: 120, to: lee}]` into the pager's file, then sends a drill page
nobody is meant to answer. A few minutes later the capture read the pager's log, `/var/log/pyite-pager.jsonl`,
keeping only its `escalate`, `send` and `ack` lines. Read it for the drill page, `P0004`:

- At 18:04:22.064 the step-1 wait ran out: `"step": 1, "to": "jo", "after": 60.0`. Nobody had acknowledged
  the page in 60 seconds.
- 29 milliseconds later the pager sent it to jo's topic, `page-jo` (a named channel on ntfy, the push-message
  server the labs use), and the delivery worked: `"ok": true`.
- At 18:05:22.515, 120 seconds after the page was made, step 2 sent it to lee. There was nobody left to try.

`P0003` shows the other ending: its alert stopped firing, and the pager sent a `resolved` message to everyone
the page had reached, you and jo. The lab's checks read the same log: the policy, the drill page's step to
jo, and a second test page you acknowledged with a note, which is why that one never climbed.

```show
title: "P0004 climbs the chain, in the pager's log"
text: "The drill page nobody answered, step by step, with the times its escalate and send lines carry."
simplifies: "The capture printed 12 escalate, send and ack lines; these are P0004's and P0003's. You got P0004 first, at step 0."
scene:
  type: ladder
  parties: [{pager: pyite-pager}, {you: you}, {jo: jo}, {lee: lee}]
  from: "oncall-shift-escalate, whole-series dispatcher capture, Dec 24 2026"
simulate:
  - caption: "The drill page P0004 went to you at step 0, and nobody acknowledged it."
    mark: {pager: {text: "P0004 open, no ack", tone: warn}, you: {text: "step 0", tone: muted}}
  - caption: "18:04:22.064: escalate, step 1, to jo, after 60.0 s. 29 ms later the send line: topic page-jo, ok true, kind page."
    send: [{from: pager, to: jo, label: "P0004, step 1", time: "18:04:22.093"}]
    mark: {jo: {text: "paged, ok: true", tone: warn}}
  - caption: "18:04:56: a different page, P0003, ends. Its alert stopped firing, so the pager sends resolved messages to everyone it reached: you and jo."
    send: [{from: pager, to: you, label: "P0003 resolved", time: "18:04:56.241"}, {from: pager, to: jo, label: "P0003 resolved", time: "18:04:56.252"}]
    mark: {you: {text: "P0003 resolved", tone: ok}}
  - caption: "18:05:22.515: escalate, step 2, to lee, after 120.0 s. lee is the last step; P0004 stays open with three names on it."
    send: [{from: pager, to: lee, label: "P0004, step 2", time: "18:05:22.530"}]
    mark: {lee: {text: "paged, last step", tone: bad}, pager: {text: "P0004: you, jo, lee", tone: bad}}
```

<details class="deeper"><summary>Going deeper: the five events in the pager's log</summary>

The pager writes five kinds of event, and each answers a question a review of the shift will ask.

| `event` | Written when | The question it answers |
|---|---|---|
| `page` | a notification from Alertmanager made a page: its alerts, the `primary`, and `dup_of` if the same alerts already have an open page | what paged, and was it new? |
| `send` | a message went to a person: `to`, `step` (0 is the primary, 1 and up are escalation steps), `kind` page or resolved, and `ok` | who was told, and did it get through? |
| `escalate` | a step's wait ran out: `step`, `to`, `after`, and `skipped` if that person already had the page | who was next, and why? |
| `ack` | someone acknowledged: `by`, `note`, and `via` (the command line, the pager's web API or the button in the ntfy message) | who took it, and what did they say? |
| `resolve` | Alertmanager said every alert of the page has ended | when did it stop? |

Two fields are easy to overlook. `ok` on a `send` line is the difference between "the pager tried" and "the
message was delivered"; a page that escalated because the first person's phone never got it is a different
problem from one they slept through. And the gap between a `page` line and its `ack` line is the page's time
to acknowledge, the number the next section is about. The pager also rebuilds its open pages from this log
when it restarts, which is why an escalation policy put in use mid-shift applies to pages that were already
open.

</details>

## Reaching the person: notification rules, time to acknowledge, a runbook link

An escalation policy is the fallback between people. Before it starts, there is a fallback inside one person:
the ways their pager reaches them. A paging service lets each person set **notification rules**, which
PagerDuty's documentation describes as rules "to determine how and when you receive notifications", by "push
notifications, phone calls, SMS, email, or Slack".

Each rule waits a number of minutes after the page; "The
default is 0 minutes, which sends the notification immediately." PagerDuty "strongly recommends adding
multiple channels", a short delay between them, and push first, because push is its most reliable method and
still arrives when an SMS or voice carrier has an outage
([PagerDuty, Notification rules](https://docs.pagerduty.com/account-admin/user-profile/notification-rules)). A push at once and a phone call a few minutes later
is a common shape. Email alone fails at night: nobody wakes up for an email.

**Time to acknowledge** is the time from a page to its acknowledgment; averaged over many pages it is the
**MTTA**, mean time to acknowledge. PagerDuty's guide names it as a habit a rotation builds: "Driving down
MTTA through quick acknowledgement of alerts is one of the behaviors on-call schedules reinforce."

Set it
next to the escalation wait. If people need about as long to acknowledge as the policy waits, pages escalate
that didn't have to, and the secondary is woken for pages the primary was already reaching for. It is a
number for the team and its tools, not a stopwatch on one person.

The last thing a page should carry is a way to start: a link to the runbook, the written steps for that alert.
The link goes in an annotation, a piece of text an alert rule attaches to its alerts, usually named
`runbook_url`. Copperleaf's rules carry only a `summary`, so the page says what broke but not where to begin.

In the labs, `pyite-pager` has one contact method per person, a topic on the local ntfy server (`page-you`,
`page-jo`, `page-lee`), with a priority set by severity. So the only fallback is the escalation policy.

```show
title: "Three layers between an alert and a person"
text: "What a paging service offers at each layer, and what the oncall-shift labs have."
simplifies: "The labs' column is the pager's file as the escalate lab leaves it; a real service has more options at each layer."
scene:
  type: table
  from: "PagerDuty and Prometheus docs; labs/ops-oncall/shift/configs/mon.sh pager.yaml"
tables:
  layers:
    columns: [layer, a paging service, the labs]
    rows:
      - [what the page says, "", ""]
      - [how one person is reached, "", ""]
      - [who comes next, "", ""]
simulate:
  - caption: "What the page says: a summary, and ideally a runbook link in an annotation. Copperleaf's rules have the summary only."
    tables: {layers: {set: [[what the page says, "summary + runbook_url", "summary only"]]}}
    mark: {layers: {what the page says: warn}}
  - caption: "How one person is reached: several contact methods, push first, the rest a few minutes apart. The labs have one ntfy topic each, priority 5 for critical, 3 for warning, 2 for info."
    tables: {layers: {set: [[how one person is reached, "push, then phone, staggered", "one ntfy topic, priority 5/3/2"]]}}
    mark: {layers: {how one person is reached: info}}
  - caption: "Who comes next: the escalation policy, once every way of reaching the first person has had its chance. In the labs: jo after 60 s, lee after 120 s."
    tables: {layers: {set: [[who comes next, "escalation policy", "jo 60 s, lee 120 s"]]}}
    mark: {layers: {who comes next: ok}}
```

```quiz
question: "lee's only notification rule is an email, and the escalation policy sends lee every page nobody answered in 120 s. A page reaches lee at 03:00. What is likely to happen?"
choices:
  - text: "Nobody hears it: lee is the last step, and an email doesn't wake anyone, so the page sits open until morning"
    correct: true
    why: "The last name on the policy needs the most reliable rules, not the weakest. PagerDuty recommends several channels, push first, then others a few minutes apart."
  - text: "Alertmanager pages lee by phone instead, because email failed"
    why: "Alertmanager hands the alert to the pager once; how a person is reached is the pager's notification rules, and here there is only email."
  - text: "The page goes back to you, because lee didn't acknowledge it"
    why: "Escalation moves forward through the policy. lee is the last step, so there is nobody further to try."
```

<details class="deeper"><summary>Going deeper: a runbook link on every page</summary>

The SRE Workbook's on-call chapter is direct about what a page should bring with it: "Each alert should have a
corresponding playbook entry", and teams should "Ensure pages link to relevant monitoring consoles". A
playbook, or runbook, holds the high-level steps for responding to one kind of alert; the Workbook describes
playbooks as "high-level instructions on how to respond to automated alerts". Prometheus's own alerting
practices make the same point about dashboards: "Alerts should link to relevant consoles and make it easy to
figure out which component is at fault."

In Prometheus the place for the link is an annotation. The alerting-rules documentation describes annotations
as labels "that can be used to store longer additional information such as alert descriptions or runbook
links". Alertmanager passes them on with the alert to the receiver, and from there to the page. By convention the
runbook goes in an annotation named `runbook_url`. `slo-web-alert-design` adds one to each of its three alerts,
pointing at runbooks the lab's monitoring node serves, and `rb-primer` starts a module about writing what such
a link points to.

The Workbook also warns about a runbook that has become too good: "If your playbooks are a deterministic list
of commands that the on-call engineer runs every time a particular alert fires", that is a job for automation,
not a person at 3 a.m. That is the SRE book's "robotic response" again, seen from the runbook's side.

Copperleaf's rules carry a `summary` annotation and nothing else. Adding `runbook_url` is a change in the
Observability team's rules file, and a good first ticket for the rotation's first review.

</details>

## The handover note

At the end of a shift, the pager moves to someone who wasn't there for the last few hours. Everything you
know that they don't is lost unless you write it down. The SRE Workbook's chapter describes one team's
rules: "At the start of each shift, the on-call engineer reads the handoff from the previous shift", and at
the end sends a handoff email to the next person.

PagerDuty's guide calls it a good practice to have some kind of formal handoff, as a short meeting, an email
or a shared document. Its purpose is that the incoming person has the context for the current state of the
systems. It suggests including recent deployments on key systems, queued remediation work and follow-ups
that would make the next shift better.

A useful note answers three questions for the next person:

- **What is still open?** Every alert or ticket that hasn't been resolved, with what you already tried.
- **What should I watch?** Things that aren't broken yet: a disk that is filling, a link that flapped.
- **What changed?** Deployments, configuration changes and silences (alerts muted on purpose for a while), which
  explain alerts that show up later.

At Copperleaf, the first handover in the lab comes at minute 5, from you to jo. By then the lab's
scripted faults have already given you two things to hand over, and a third is coming in jo's shift.

```show
title: "Your handover note at minute 5"
text: "What the lab's scripted shift has done by the time you hand the pager to jo."
simplifies: "The note's three parts; oncall-shift-escalate has you write it on the pager."
scene:
  type: table
  from: "labs/ops-oncall/shift/configs/mon.sh oncall-shift FULL"
tables:
  note:
    columns: [part, item, state]
    rows:
      - [open, "", ""]
      - [watch, "", ""]
      - [changed, "", ""]
simulate:
  - caption: "Open: web1's /var/log/shop has been filling since 150 s. The DiskFilling warning opened a ticket, and the disk isn't cleaned yet."
    tables: {note: {set: [[open, "web1 log disk filling", "ticket open, not cleaned"]]}}
    mark: {note: {open: warn}}
  - caption: "Watch: the core1–core2 link went down four times between 30 s and 180 s. It is up now, but a link that flaps once tends to flap again."
    tables: {note: {set: [[watch, "core1–core2 link flapped", "up since 180 s"]]}}
    mark: {note: {watch: info}}
  - caption: "Changed: what you did, so jo doesn't repeat it or undo it. A blank line here is a statement too: nothing was changed."
    tables: {note: {set: [[changed, "what you did, if anything", "with the time"]]}}
    mark: {note: {changed: muted}}
  - caption: "jo reads the note before the first page of the shift. When the disk alert comes back, jo already knows it has a ticket."
    mark: {note: {open: ok}}
```

```quiz
question: "Your shift was quiet: no pages at all. Should you still write a handover note?"
choices:
  - text: "Yes: say it was quiet, and list anything to watch or that changed, such as a ticket still open or a deployment"
    correct: true
    why: "The note gives the next person the current state, and 'quiet, nothing open' is a state. Tickets, changes and silences matter even when nothing paged."
  - text: "No, the note is only for incidents"
    why: "The SRE Workbook's team writes a handoff at the end of every shift, and PagerDuty's guide lists deployments and follow-ups that matter without an incident."
  - text: "No, the next person can read the pager's log"
    why: "The log says what paged, not what you know: why something is fine, what you changed, what you're worried about."
```

## Quiet hours, and what may still page

The night is where on-call hurts. A page at 3 a.m. costs sleep, and the SRE Workbook is blunt about what
follows: "when people are tired, they make mistakes". So teams set **quiet hours**: a part of the day during
which only alerts that can't wait reach a person.

What can wait is decided by the same question the SRE book asks of every page: could the action wait until
morning? PagerDuty's guide gives the practical form: if an issue is not time sensitive, create a ticket and
work on it during business hours. The P2 class in the SRE Workbook, "next business day", is the same idea.

What must still page at night is anything customers are feeling now, or will feel before morning. Quiet hours
don't mute the outage. They are a filter on the alerts that would have been fine as a ticket anyway, and a
team that finds its night pages are mostly warnings has learned something about its alerts.

In the lab, quiet hours are minutes 10–20 of each 20-minute day (600–1200 s into it). The scripted shift
plays the first 15 minutes and ends at 900 s, so its night is five minutes long.

Alertmanager knows them as a named **time interval**,
and a route can be muted in it (`mute_time_intervals`) or active only in it (`active_time_intervals`). The
fatigue lesson shows the real configuration; here it is enough that the lab's real outage, the shop going
down, is scheduled inside the night on purpose. A configuration that keeps the night quiet by muting the
outage fails the lab's check.

```show
title: "Day and night, by severity"
text: "What reaches a person in the lab's day and in its quiet hours."
simplifies: "Three severities and two parts of the lab day; the real routes are built in oncall-shift-route."
scene:
  type: lanes
  lanes: [{crit: critical}, {warn: warning}, {info: info}]
  slots: [{day: "min 0–10: day"}, {night: "min 10–20: night"}]
  from: "labs/ops-oncall/shift/configs/mon.sh oncall-shift FULL and oncall-clock QUIET"
simulate:
  - caption: "In the day, a critical alert pages the person on shift. Warnings open tickets, and info alerts are only logged."
    pins: {now: day}
    mark: {crit.day: {text: page, tone: bad}, warn.day: {text: ticket, tone: warn}, info.day: {text: log, tone: muted}}
  - caption: "At minute 10 the night begins. Warnings still open tickets, and nobody is woken for them."
    pins: {now: night}
    mark: {warn.night: {text: "ticket, no page", tone: warn}, info.night: {text: log, tone: muted}}
  - caption: "At 630 s the shop goes down: nginx stopped on web1 and web2. ShopDownFromCustomer is critical, so it pages you, night or not."
    mark: {crit.night: {text: "page: shop down", tone: bad}}
  - caption: "Quiet hours filtered what could wait. They never decide whether a real outage is worth waking someone for."
    mark: {crit.night: {text: "still pages", tone: ok}}
```

```quiz
question: "A team mutes its whole pager route from 22:00 to 07:00 to protect people's sleep. What is wrong with that?"
choices:
  - text: "A real outage at 02:00 would page nobody; only the alerts that can wait should be kept out of the night"
    correct: true
    why: "Quiet hours are a filter on non-urgent alerts. Muting everything trades sleep for an outage nobody hears about, which is how Copperleaf found out from a customer."
  - text: "Nothing: nobody should be woken at night"
    why: "Then nobody is on call at night. That may be a business decision, but it should be made openly, not by a mute."
  - text: "Muting is fine, as long as Alertmanager repeats the page at 07:00"
    why: "A muted route sends nothing while the mute lasts, so the first anyone hears of a 02:00 outage is at 07:00, five hours late."
```

## Compensation and fairness

Being on call costs something even on a quiet night: for a 5-minute response, the engineer stays within arm's
reach of a laptop and can't travel. This lesson gives no pay figure, because none applies everywhere.

The SRE book: "Adequate compensation needs to be considered for out-of-hours support." Google, it says,
offers time off in lieu or cash, capped at some proportion of salary. The cap matters for a reason beyond
money: it limits how much on-call one person takes on, so nobody fills their calendar with shifts for the
pay.

Fairness is the other half. The SRE Workbook warns that "Fairness" doesn't mean every person gets exactly the
same shifts: people have different needs and preferences, and the team should share them and plan around
them. It adds that someone working reduced hours should get a proportionately smaller amount of on-call
work. Many countries also have laws about working hours and breaks, the Workbook notes, which a rotation has
to respect.

In the lab, you and jo each hold the pager for 10 of the 20 minutes, one day shift and one night shift each.
That is even only on paper: who gets paged more depends on when things break, and the shift you play puts the
outage in your night. Whether the split is fair is something lee checks against the pages each person really
got, in a conversation, not in a rule in Alertmanager.

```show
title: "The lab's rotation, counted"
text: "Who carries how much of the lab day, and how much of its night."
simplifies: "One lab day, counted in minutes on call; the pages each shift got are not in it."
scene:
  type: lanes
  lanes: [{you: you}, {jo: jo}]
  slots: [{day: day shifts}, {night: night shifts}, {total: minutes on call}]
  from: "labs/ops-oncall/shift/configs/mon.sh oncall-clock (DAY 1200, SHIFT 300)"
simulate:
  - caption: "Day shifts: one each. You take minutes 0–5, jo takes minutes 5–10."
    pins: {now: day}
    mark: {you.day: {text: "1 (min 0–5)", tone: ok}, jo.day: {text: "1 (min 5–10)", tone: ok}}
  - caption: "Night shifts: one each. You take minutes 10–15, jo takes minutes 15–20."
    pins: {now: night}
    mark: {you.night: {text: "1 (min 10–15)", tone: warn}, jo.night: {text: "1 (min 15–20)", tone: warn}}
  - caption: "In total each of you is on call 10 of 20 minutes. Even on paper; whether it is even in pages is something to count, shift by shift."
    pins: {now: total}
    mark: {you.total: {text: "10 of 20", tone: info}, jo.total: {text: "10 of 20", tone: info}}
```

## What goes wrong and how you'd see it

Most on-call failures are a setting nobody chose on purpose, and they show in the pager's log long before a
customer notices. Copperleaf's files "as found" contain several, so you will meet them for real.

- **Everything pages.** The found Alertmanager file pages every alert, groups by every label
  (`group_by: ['...']`) and repeats every 2 minutes. In the Dec 24 run of the whole series, the 70-second test
  shift made 12 pages with it, six for one outage.
- **A page stays with one person.** The found pager file has `escalation: []`: "a page nobody acknowledges
  stays with you; nobody else is ever told". `pyite-pager pages` shows old open pages with one name in `TO`.
- **Acknowledged and forgotten.** A page marked `acked`, no note, and an alert that keeps firing.
- **Quiet because nobody can hear.** Critical routes muted at night: the fatigue lab's tile says the outage
  paged nobody.
- **No handover.** No issue labeled `handover` in `netops/ops`, and the next person starts cold.
- **One way to reach a person.** Pages that escalate night after night although the first `send` line says
  `"ok": true`: delivered, and nobody woke up.

```show
title: "Five failures, and where each one shows"
text: "What goes wrong in a rotation, and the first place it shows up in the oncall-shift labs."
simplifies: "Five of the failures above; each lab in the series fixes one or more of them."
scene:
  type: table
  from: "labs/ops-oncall/shift/configs/mon.sh as found; oncall-shift dispatcher capture, Dec 24 2026"
tables:
  failures:
    columns: [what goes wrong, how you'd see it]
    rows:
      - [everything pages, ""]
      - [page stays with one person, ""]
      - [acknowledged and forgotten, ""]
      - [quiet because nobody hears, ""]
      - [no handover, ""]
simulate:
  - caption: "Everything pages: the found file's '...' grouping and 2-minute repeat. The Dec 24 run's 70-second test shift made 12 pages, six of them for one outage."
    tables: {failures: {set: [[everything pages, "12 pages in 70 s"]]}}
    mark: {failures: {everything pages: bad}}
  - caption: "A page stays with one person: escalation: [] in the found pager file. Old open pages have a single name in the TO column."
    tables: {failures: {set: [[page stays with one person, "open pages, TO: you only"]]}}
    mark: {failures: {page stays with one person: bad}}
  - caption: "Acknowledged and forgotten: an acked page with no note, while the alert keeps firing."
    tables: {failures: {set: [[acknowledged and forgotten, "acked, alert still firing"]]}}
    mark: {failures: {acknowledged and forgotten: warn}}
  - caption: "Quiet because nobody hears: critical routes muted at night. The fatigue lab's tile says the outage paged nobody."
    tables: {failures: {set: [[quiet because nobody hears, "Outage paged someone: no"]]}}
    mark: {failures: {quiet because nobody hears: bad}}
  - caption: "No handover: no issue labeled handover for the shift, and the next person starts from nothing."
    tables: {failures: {set: [[no handover, "no handover issue in netops/ops"]]}}
    mark: {failures: {no handover: warn}}
```

## Summary

- Being on call is a promise to be reachable and acting within an agreed time. The time comes from how much
  downtime the service can afford, and it covers starting, not finishing.
- The primary gets a page first. The secondary either catches the pages the primary misses or handles the work
  that isn't urgent.
- Follow-the-sun removes night shifts at the price of coordination between sites. With one site, somebody there
  still covers the night.
- The SRE book caps on-call at 25% of an engineer's time and at 2 incidents per 12-hour shift, because one
  incident takes about 6 hours to handle. The reasoning carries over to other teams; the numbers are Google's.
- A new engineer practices and shadows before holding the pager, and a change of plans is an override on top of
  the schedule, never a new schedule.
- A page must be urgent and actionable. What can wait is a ticket, and what needs nobody is logged. Quiet hours
  hold back what can wait, never a real outage.
- An acknowledgment stops the escalation and nothing else. Without one, the pager, not Alertmanager, moves the
  page to the next name on the policy.
- A handover note says what is still open, what to watch and what changed, even after a quiet shift.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Response time | how soon the person on call is available and acting after a page, agreed with the service's owners | What on-call is for |
| Primary and secondary | the first person a page goes to, and the person behind them | Primary and secondary |
| Fall-through | the pattern in which the secondary gets the pages the primary misses | Primary and secondary |
| Follow-the-sun | a rotation shared by sites in different time zones, each on call during its own daytime | One site, or follow-the-sun |
| Pager budget | the most paging incidents a team agrees one shift may have | How much on-call is sustainable |
| Shadowing | sitting in on real shifts before holding the pager; in reverse shadowing the newcomer holds it and the experienced engineer watches | Getting ready, and covering for each other |
| Override | another name put on the pager for a stretch of time, on top of a rotation that stays as it was | Getting ready, and covering for each other |
| Ticket | a record in a queue that someone works on during working hours | Page, ticket or log only |
| Acknowledgment | telling the pager you have this page, which stops it from going on to the next person | Acknowledgment and escalation |
| Escalation policy | the ordered list of who a page goes to, and how long each person has to answer | Acknowledgment and escalation |
| Time to acknowledge | the time from a page to its acknowledgment; its mean over many pages is the MTTA | Reaching the person: notification rules, time to acknowledge, a runbook link |
| Quiet hours | the part of the day when only alerts that can't wait should reach a person | Quiet hours, and what may still page |

## Check your understanding

1. What does a person on call promise, and where does the response time come from?

   <details class="deeper"><summary>Answer</summary>

   To be reachable and acting on a page within an agreed time. The time is agreed between the team and the
   service's owners, from how much downtime the service can afford: the SRE book's typical values are 5
   minutes for user-facing services and 30 for less time-sensitive ones.

   </details>

2. The SRE book allows at most 2 incidents per 12-hour shift. Where does that number come from?

   <details class="deeper"><summary>Answer</summary>

   From the average time one incident takes to handle end to end, root cause, fix, postmortem and follow-up:
   about 6 hours. Two of those fill a 12-hour shift. It counts incidents (one root cause), not alerts.

   </details>

3. An alert fires every night for a slow backup and nobody ever acts on it. What should change?

   <details class="deeper"><summary>Answer</summary>

   It should stop paging. If someone should look at it eventually, it becomes a ticket; if nobody ever needs
   to, it goes to the log only. A page should be actionable, and this one never is.

   </details>

4. What does acknowledging a page stop, and what doesn't it stop?

   <details class="deeper"><summary>Answer</summary>

   It stops the escalation: the pager won't page the next person. It doesn't stop the alert, which keeps
   firing until the problem is fixed, and it doesn't fix anything.

   </details>

5. What three things does a handover note tell the next person?

   <details class="deeper"><summary>Answer</summary>

   What is still open, what to watch, and what changed during the shift.

   </details>

6. A new engineer joins the team. What comes before their first shift as primary?

   <details class="deeper"><summary>Answer</summary>

   Access checked, a learning checklist, rehearsals such as a Wheel of Misfortune, then shadowing: watching
   real pages first, then holding them with an experienced engineer behind them (reverse shadowing).

   </details>

7. Your phone is on silent and a page arrives. What reaches you, and what happens if nothing does?

   <details class="deeper"><summary>Answer</summary>

   Whatever your notification rules add after the first message, such as a phone call a few minutes later.
   If none of them works before the escalation wait runs out, the page goes to the next person on the policy.

   </details>

## Where you'll see this

- `oncall-reading-fatigue`: alert fatigue measured over a shift, and the Alertmanager settings behind it.
- `oncall-shift-route`: critical to the pager, warnings to a Gitea ticket, info to the log, by rotation.
- `oncall-shift-escalate`: acknowledge, add a note, escalate to jo and lee, and write a handover.
- `oncall-shift-fatigue`: play a whole compressed shift of faults, count the pages, tune, and play it again.
- [When paging itself breaks](lab:oncall-watchdog): an alert that always fires, and silences for planned
  changes.
- `oncall-troubleshooting`: three tickets about pages that went wrong.
- `auto-observability-alerts`: the alert rules and Alertmanager timing this module builds on.
- `slo-web-alert-design`: a `runbook_url` annotation on every alert; `rb-primer`: what a runbook says.

## Reference

- [Google SRE book, ch. 11 "Being On-Call"](https://sre.google/sre-book/being-on-call/): response times
  "within minutes", 5 and 30 minutes; triage and escalate after acknowledging; primary and secondary, the
  fall-through and pages-only patterns; 50% engineering, "no more than 25%" on call; eight engineers on a
  single site, six per site on two; night shifts' health effects and follow-the-sun; the incident definition,
  6 hours per incident, "2 per 12-hour on-call shift", median 0; operational underload, "once or twice a
  quarter"; "Clear escalation paths"; compensation: time off in lieu or cash, capped; "always two people
  on-call", "one week every month", six per site for "a substantial and critical mass", quantity and quality
  of on-call (what on-call is for; primary and secondary; one site or follow-the-sun; how much is
  sustainable; acknowledgment and escalation; compensation and fairness).
- [Google SRE Workbook, ch. 8 "On-Call"](https://sre.google/workbook/on-call/): "a maximum of two incidents per
  on-call shift"; "an established pager budget of two paging incidents per shift" (a team in overload); pager
  load trends and "a 21-day trailing average" (vigilance); five per site multi-site, eight single-site, plus "one extra engineer" per site (six and nine);
  12-hour shifts, "24 hours of on-call duty without reprieve isn't a sustainable setup"; "never alone";
  P1/P2/P3 event classes; reading and sending the handoff each shift; "Fairness", part-time work, laws on
  working hours (what on-call is for; follow-the-sun; sustainable; page, ticket or log; handover; quiet
  hours; fairness).
- [Google SRE book, ch. 6 "Monitoring Distributed Systems"](https://sre.google/sre-book/monitoring-distributed-systems/):
  tickets, email alerts and pages; "Every page should be actionable"; robotic responses shouldn't page; the
  questions before an alert may page, including "could it wait until morning" (page, ticket or log; quiet
  hours).
- [PagerDuty Going On-Call guide: Setting team norms](https://docs.pagerduty.com/ops-guides/going-on-call/setting-team-norms)
  (Apache-2.0): acknowledging "to stop any further escalation"; "Never hesitate to escalate!"; a ticket for
  issues that aren't time sensitive; formal handoffs and what to include; the person from the prior week as
  the second escalation step (primary and secondary; acknowledgment and escalation; handover; quiet hours).
- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): route timers
  `group_wait`, `group_interval`, `repeat_interval`; `mute_time_intervals` and `active_time_intervals`
  (acknowledgment and escalation; quiet hours).
- [Google SRE book, ch. 28 "Accelerating SREs to On-Call and Beyond"](https://sre.google/sre-book/accelerating-sre-on-call/):
  copying pages to a newcomer "at first only during business hours"; reverse shadowing, the experienced
  on-caller diagnosing "without modifying any state"; the on-call learning checklist; readiness by exam or
  checklist (getting ready).
- [Google SRE book, ch. 29 "Dealing with Interrupts"](https://sre.google/sre-book/dealing-with-interrupts/):
  pages, tickets and ongoing operational activities; "A 20-minute interruption..." and "a couple hours";
  tickets as "a full-time role"; "assign tickets randomly to victims"; never on call and on projects at once
  (page, ticket or log).
- [PagerDuty Going On-Call guide: Technical preparations](https://docs.pagerduty.com/ops-guides/going-on-call/technical-preparations)
  (Apache-2.0): access verified before joining a rotation; notification routes per team (getting ready;
  reaching the person). The "Setting team norms" page above also has the override function, picking up part
  of a shift, and "Driving down MTTA" (getting ready; reaching the person).
- [PagerDuty: Notification rules](https://docs.pagerduty.com/account-admin/user-profile/notification-rules):
  push, phone, SMS, email and Slack; per-rule delays, 0 minutes by default; a short delay between rules;
  "strongly recommends adding multiple channels"; push the most reliable method (reaching the person). Read
  Dec 25.
- [Prometheus: Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/):
  annotations for "alert descriptions or runbook links" (reaching the person).
- The SRE Workbook, ch. 8 above, also has: the new team's "checklist of two dozen focus areas", "Wheel of
  Misfortune" exercises and shadowing; short-term swaps, "half of Sunday", and "it must never change an already
  generated schedule"; "arm's reach of a charged and authenticated laptop", commute coverage, failing backups
  "within a few hours"; "Each alert should have a corresponding playbook entry" and pages that link to
  consoles (what on-call is for; getting ready; reaching the person).
- The SRE book, ch. 11 above, also has: on-call historically handled by dedicated operations teams; "SREs are
  on-call for the services they support"; the chapter written by Andrea Spadaccini; "Misconfigured monitoring is
  a common cause of operational overload", lending an experienced SRE, giving back the pager, rarely; the
  "Feeling Safe" section, its two ways of thinking citing Kah11, stress hormones that "impair cognitive
  functions", and the three resources that make on-call "less daunting" (Introduction; how much is sustainable;
  acknowledgment and escalation). Read Dec 26.
- [Google SRE book, ch. 1 "Introduction"](https://sre.google/sre-book/introduction/), by Benjamin Treynor Sloss:
  joined Google in 2003 to lead a seven-engineer "Production Team", founder of Google SRE; "what happens when
  you ask a software engineer to design an operations team"; the 50% cap and why, the excess returned to
  developers; "a maximum of two events per 8–12-hour on-call shift" and why (Introduction; how much is
  sustainable). Read Dec 26.
- [Google SRE book, Bibliography](https://sre.google/sre-book/bibliography/): Kah11, D. Kahneman, *Thinking,
  Fast and Slow*, Farrar, Straus and Giroux, 2011 (acknowledgment and escalation).
- [Google SRE book, Preface](https://sre.google/sre-book/preface/): *Site Reliability Engineering*, edited by
  Betsy Beyer, Chris Jones, Jennifer Petoff and Niall Richard Murphy, O'Reilly, copyright 2016 (Introduction).
- [Google SRE Workbook, Preface](https://sre.google/workbook/preface/): *The Site Reliability Workbook*, edited
  by Betsy Beyer, Niall Richard Murphy, David K. Rensin, Kent Kawahara and Stephen Thorne, O'Reilly, copyright
  2018; readers asking how to "turn them into practice" (Introduction). The on-call chapter's authors and its
  Mountain View and Evernote stories are from ch. 8 above, as are "real-world examples of on-call setups at Google
  and Evernote" and Evernote running "only on on-prem datacenters" before December 2016 (Introduction; read
  Jan 1 2027).
- [Lemelson-MIT, Al Gross](https://lemelson.mit.edu/resources/al-gross): he "invented and patented the telephone
  pager" in 1949; no patent number given (Introduction).
- [Google Research, Site Reliability
  Engineering](https://research.google/pubs/site-reliability-engineering-how-google-runs-production-systems/):
  publisher O'Reilly, year 2016; the SRE book's online copyright page reads 2017 (Introduction).
- [Virginia Tech, Al Gross Papers, Ms2001-011](https://aspace.lib.vt.edu/repositories/2/resources/2145),
  biographical note: the 1949 telephone pager, shown to doctors at a medical conference, "never caught on for
  Gross" (Introduction). Read Dec 26.
- [Popular Science, January 1951, "Pocket Radio Pages Doctor Night and
  Day"](https://archive.org/details/bub_gb_ZyEDAAAAMBAJ/page/n105), via the Internet Archive: the "new radio
  paging service" for New York City physicians (Introduction). Read Dec 26.
- [BetaKit, "Toronto-founded PagerDuty goes
  public"](https://betakit.com/toronto-founded-pagerduty-goes-public-sees-stocks-jump-in-market-debut/): three
  ex-Amazon engineers and University of Waterloo graduates, in 2009; founded in Toronto; Alex Solomon, Andrew
  Miklas and Baskar Puvanathasan; trading on the New York Stock Exchange (NYSE) from April 2019, "at least 11,000
  organizations", "one-third of companies listed on the Fortune 500" (Introduction). Read Dec 26; the
  article's figures read Jan 1 2027.
- [PagerDuty, Going On-Call](https://docs.pagerduty.com/ops-guides/going-on-call): the guide's Apache License
  2.0 and its source on GitHub (Introduction).
- The lab's values are from its own files: `labs/ops-oncall/shift/configs/mon.sh` (`oncall-clock`: a
  1200-second day, 300-second shifts, quiet hours 600–1200 s; `oncall-shift` FULL: the faults and the 900 s
  end; `alertmanager-found.yml` and `pager.yaml` as found; the alert rules) and the series' solutions
  (`route/solution/task1` receivers, `escalate/solution/task1` escalation after 60 s and 120 s).
- The worked example and the 12 pages of the short shift are from a run of the whole `oncall-shift` series
  through the project's test dispatcher, with each solution applied (capture of Dec 24 2026).

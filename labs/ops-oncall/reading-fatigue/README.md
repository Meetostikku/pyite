# Alert fatigue, measured over a shift

## Introduction

**Where this lesson picks up.** `oncall-primer` tells where on-call came from: the pager, Google's site
reliability engineering (SRE) books and PagerDuty's guide. This lesson takes that rotation as given and asks
what it costs the person holding the pager, in numbers.

**The problem: alert fatigue.** The SRE book's chapter on monitoring says what too many pages do to people:
"When pages occur too frequently, employees second-guess, skim, or even ignore incoming alerts". Sometimes a
real page masked by the noise is ignored too. That is the step from nuisance to risk, and `soc-primer` makes the
same point about a security team's queue. The book also gives the reason there is a limit at all: a person can
react with real urgency only "a few times a day" before they are fatigued ([SRE book ch.
6](https://sre.google/sre-book/monitoring-distributed-systems/)).

**The same problem in hospitals.** In hospitals the "cacophony of alarms" has left many health care providers
desensitized to them, and in 2013 the Joint Commission issued Sentinel Event Alert 50 on medical device alarm
safety: its database held 98 alarm-related events between 2009 and June 2012, 80 of them deaths, and because
reporting is voluntary that is likely a small share of the real number ([summary by the Agency for Healthcare
Research and Quality](https://psnet.ahrq.gov/issue/medical-device-alarm-safety-hospitals)).

The SRE book makes the link to on-call work itself. Its monitoring chapter, written by Rob Ewaschuk, gives its
paging questions a footnote that points to L. Holmwood's 2014 blog post "Applying Cardiac Alarm Management
Techniques to Your On-Call", as "an example of alert fatigue in another context" ([SRE book ch.
6](https://sre.google/sre-book/monitoring-distributed-systems/)).

**Where the rules came from: one document behind two sources.** Prometheus's alerting practices open by
recommending Ewaschuk's document, "My Philosophy on Alerting", based on his observations at Google; the one-line
rule quoted in this lesson is their summary of it ([Prometheus, Alerting
practices](https://prometheus.io/docs/practices/alerting/)).

**Prometheus.** The project began at SoundCloud in 2012 and joined the Cloud Native Computing Foundation (CNCF)
in 2016 as its second hosted project, after Kubernetes ([Prometheus,
Overview](https://prometheus.io/docs/introduction/overview/)).

**Where this lesson fits.** It is the second lesson of the module "On-call: who gets the page", after
`oncall-primer`. The big picture right below starts from a remark at Copperleaf's coffee machine. The counts it
defines are the ones `oncall-shift-fatigue` measures, and the Alertmanager settings it reads are the ones
`oncall-shift-route` and `oncall-shift-fatigue` change.

## Before you start

- `oncall-primer`: the rotation, primary and secondary, page against ticket against log, acknowledgment,
  escalation and quiet hours. This lesson measures how well those choices work.
- `auto-observability-alerts`: alert rules and `for:`, and Alertmanager's `group_by`, `group_wait`,
  `group_interval`, `repeat_interval` and webhook receivers. They are linked here, not taught again; this
  lesson reads them for what they do to the person holding the pager.
- `soc-primer`: alert fatigue as an idea, in a security team's alert queue. Here it is the same problem on a
  pager, and the step this lesson adds is counting it.

## The big picture

Two weeks into Copperleaf's rotation, jo says something at the coffee machine that lee doesn't like: "I
don't even read the subject line any more. Half of them are the same link going up and down." Nobody has
missed an outage yet. lee wants to know how close they are to missing one, and a feeling at the coffee
machine isn't something you can fix. A count is.

So this lesson turns "the pager is noisy" into numbers you can read off one shift, says what each number
points at, and then reads four Alertmanager settings for what they do to a person: how many pages one
failure makes, how often the same one comes back, whether the cause and the symptom both page, and which
hours a route may page in at all.

**The lab compresses a day into 20 minutes.** In `oncall-shift-fatigue`, a script plays the same four faults
every run: the `core1`–`core2` link flaps four times (down 15 seconds, then 30 seconds up before the next)
between 30 s and 180 s; `web1`'s log disk fills to 92% from 150 s until it is cleaned at 600 s; the Border
Gateway Protocol (BGP) session from `edge2` to `isp2` is shut for 45 seconds from 330 s; and from 630 s to 780 s
the shop is really down, nginx stopped on both web servers by a bad deploy.

You hold the pager in minutes 0–5 and 10–15, jo in
minutes 5–10 and 15–20, and minutes 10–20 are the lab's night. The shift plays the first 15 minutes of that
day, and the outage lands in the night on purpose.

```show
title: "One lab day: the four faults and who holds the pager"
text: "The scripted shift oncall-shift-fatigue plays on every run, laid over the rotation."
simplifies: "Six columns of 150 s each; the exact times are in the captions."
scene:
  type: lanes
  lanes: [{who: pager holder}, {link: core1–core2}, {disk: web1 log disk}, {bgp: edge2–isp2 BGP}, {shop: the shop}]
  slots: [{a: "0–150 s"}, {b: "150–300 s"}, {c: "300–450 s"}, {d: "450–600 s"}, {e: "600–750 s"}, {f: "750–900 s"}]
  items:
    - {id: you1, lane: who, at: a, span: 2, text: "you (day)"}
    - {id: jo1, lane: who, at: c, span: 2, text: "jo (day)"}
    - {id: you2, lane: who, at: e, span: 2, text: "you (night)"}
    - {id: flap, lane: link, at: a, span: 2, text: "flaps 4 times", hidden: true}
    - {id: fill, lane: disk, at: b, span: 3, text: "filling to 92%", hidden: true}
    - {id: blip, lane: bgp, at: c, text: "shut 45 s", hidden: true}
    - {id: down, lane: shop, at: e, span: 2, text: "down: nginx stopped", hidden: true}
  from: "labs/ops-oncall/shift/configs/mon.sh oncall-shift FULL"
simulate:
  - caption: "The day starts at 0 s with you on call. At 30 s the core1–core2 link starts to flap: down 15 s, up 30 s, four times, until 180 s."
    pins: {now: a}
    add: [flap]
    mark: {flap: warn}
  - caption: "From 150 s, web1's log disk fills to 92%. It stays full until it is cleaned at 600 s, so it spans your shift and jo's."
    pins: {now: b}
    add: [fill]
    mark: {fill: warn}
  - caption: "At 330 s, in jo's shift, edge2's BGP session to isp2 is shut for 45 s, then comes back by itself."
    pins: {now: c}
    add: [blip]
    mark: {blip: info}
  - caption: "At 600 s the night begins and the pager is yours again. At 630 s nginx stops on web1 and web2: the real outage, until 780 s."
    pins: {now: e}
    add: [down]
    mark: {down: bad, you2: warn}
  - caption: "Four faults, one of them an outage customers feel. The lesson's question: how many pages did that make, and how many of them mattered?"
    pins: {now: null}
```

The four settings this lesson reads all act between Prometheus and the pager. A route picks the receiver,
`group_by` decides which alerts share a notification, and before anything is sent, inhibition and the
route's time intervals can hold it back:

```mermaid
flowchart LR
  A["alerts from<br/>Prometheus"] --> R["route<br/>which receiver?"]
  R --> G["group_by<br/>one page or several?"]
  G --> H["inhibit_rules, time intervals<br/>send it now, or not?"]
  H --> P["pager<br/>the person on shift"]
  G -. "still firing" .-> T["repeat_interval<br/>send it again"]
  T -.-> H
```

The split into two programs is the Prometheus project's own: "Alerting with Prometheus is separated into two
parts". Alerting rules in Prometheus send alerts to an Alertmanager, which then handles "silencing, inhibition,
aggregation and sending out notifications" ([Prometheus, Alerting
overview](https://prometheus.io/docs/alerting/latest/overview/)). The documentation doesn't give a reason for
the split.

## Concepts for this lesson

- **Alert fatigue.** What happens to people who get too many alerts that don't matter: they read them less
  carefully, answer them more slowly, and in the end miss the one that does.
- **Pager load.** The number of pages a person on call receives over a shift: the term of Google's Site Reliability Engineering (SRE) Workbook.
- **Pager budget.** The most incidents a team agrees one shift may have.
- **Duplicate page.** A page for an alert that has already paged in the same shift.
- **Flapping.** An alert, or the thing it watches, going between firing and resolved again and again.
- **Inhibition.** Alertmanager muting some alerts while another alert is firing.
- **Time interval.** A named set of times in Alertmanager's configuration (hours, weekdays, dates) that a
  route refers to by name.
- **Active and mute time intervals.** A route that only sends during its intervals, and a route that never
  sends during them.
- **Location.** The time zone a time interval is read in.
- **Trailing average.** The average of the last so many days, recomputed each day, so a single day moves it
  only a little and a steady rise shows.
- **Alertmanager cluster.** Several Alertmanagers sharing silences and a record of what was sent, so one can
  fail without paging stopping and the others don't send the same page again.

## Why count pages at all

The Introduction says what too many pages do to people, and how hospitals meet the same problem.

Prometheus's own alerting practices fit the answer on one line: keep alerting simple, alert on symptoms, have
good consoles, "and avoid having pages where there is nothing to do" ([Prometheus, Alerting
practices](https://prometheus.io/docs/practices/alerting/)).

The SRE Workbook's on-call chapter opens with questions readers sent in, and one of them is jo's problem
grown up: an on-call engineer "gets paged about a hundred times in a typical 24-hour shift", and the real
problems are buried under the pile.

The chapter's tool for it is a measure. **Pager load** is the number of
paging incidents a person receives over a shift, and the Workbook stresses that one incident may involve
more than one page. It suggests tracking the trend and agreeing in advance on a threshold that raises a
ticket to the team's leads when load crosses it ([SRE Workbook ch. 8](https://sre.google/workbook/on-call/)).

Counting has one more benefit: it moves the conversation from people to configuration. "jo is grumpy" can't
be fixed; "this many of jo's pages needed no action, and these are the alerts" can, by changing alerts. In
the lab, the counting is done for you, from the pager's own log, so two runs of the same shift with two
configurations can be compared.

Before an alert may page, the SRE book asks a short list of questions. They are the yardstick every count in
this lesson is measured against:

```show
title: "The questions a page must pass"
text: "From the SRE book's chapter on monitoring, asked of every rule that pages."
simplifies: "Four of the book's questions, shortened; the chapter lists a few more."
scene:
  type: table
  from: "SRE book ch. 6, Monitoring Distributed Systems: the questions before an alert may page"
tables:
  questions:
    columns: [question, if not]
    rows:
      - ["urgent and user-visible now?", ""]
      - ["could it wait until morning?", ""]
      - ["could it be automated safely?", ""]
      - ["is someone else paged for it?", ""]
simulate:
  - caption: "Does the rule catch a condition that is urgent, actionable and visible to users now or soon? If not, it shouldn't page."
    tables: {questions: {set: [["urgent and user-visible now?", "not a page"]]}}
    mark: {questions: {"urgent and user-visible now?": warn}}
  - caption: "Could the action wait until morning? Then it is a ticket for working hours, not a page in the night."
    tables: {questions: {set: [["could it wait until morning?", "if yes: a ticket"]]}}
    mark: {questions: {"could it wait until morning?": warn}}
  - caption: "Could the action be safely automated? A page with a robotic response, the book says, shouldn't be a page."
    tables: {questions: {set: [["could it be automated safely?", "if yes: automate it"]]}}
    mark: {questions: {"could it be automated safely?": warn}}
  - caption: "Is someone else already paged for the same issue? Then at least one of the pages is unnecessary."
    tables: {questions: {set: [["is someone else paged for it?", "if yes: one is extra"]]}}
    mark: {questions: {"is someone else paged for it?": warn}}
```

<details class="deeper"><summary>Going deeper: two over-alerting stories from Google</summary>

The monitoring chapter tells two stories that show where these questions came from.

**Bigtable.** The team's service level objective (SLO) was based on the mean performance of a synthetic client
(a test program that acts as a user), while the worst 5% of requests were much slower than the rest. Email and
paging alerts fired so often that the team "often missed the problems that actually affected users". It answered
in three ways at once: work on Bigtable's performance, a temporary SLO set at the 75th percentile request
latency, and email alerts turned off. That bought "breathing room to actually fix the longer-term problems", and
on-call engineers were no longer kept up by pages at all hours.

**Gmail.** Alerts fired whenever individual tasks of the system Gmail ran on were "de-scheduled", and with
many thousands of tasks the alerting was "unmaintainable". Gmail SRE built a tool to "poke" the scheduler,
and the team debated automating the whole loop; some worried that the "workaround would delay a real fix".
The chapter's lesson is the one this lesson's counts look for: "Pages with rote, algorithmic responses should
be a red flag" ([SRE book ch. 6](https://sre.google/sre-book/monitoring-distributed-systems/)).

</details>

## Five numbers for one shift

Each number below is read from the pager's log for one shift. Each one points at a different kind of fix,
which is what makes it worth counting separately.

**Pages per shift.** Every notification that reached the person on call. Compare it with the pager budget,
but remember the budget counts incidents: the SRE book and Workbook both target at most two per shift, and
an incident is everything with one root cause. A shift with 2 incidents and 20 pages doesn't need fewer
failures; it needs fewer pages per failure. A shift with 6 incidents needs reliability work, not alert work.

**Pages in quiet hours.** Pages that arrived in the night. Each one is worth asking the SRE book's question:
could it have waited until morning? If yes, the alert belongs in a ticket, or its route should be muted at
night. If no, the page was right, and the real fix is in whatever keeps breaking at night.

**Pages that needed no action.** Pages after which the person did nothing, because nothing could be done or
nothing needed doing. They break the book's first rule, "Every page should be actionable". The fix is to
demote the alert to a ticket or the log, or, if the response is always the same steps, to automate it. The
SRE Workbook warns against the opposite mistake too: explaining a page away as "transient" invites it back.

**Duplicates.** Pages for something that has already paged this shift. The SRE book's target is plain:
noisy alerts that make more than one alert per incident should be tuned "to approach a 1:1 alert/incident
ratio". Duplicates point at grouping, inhibition and repeat settings, the next three sections.

**Flapping.** An alert that fires, resolves and fires again, often because the thing it watches is going up
and down, like the lab's `core1`–`core2` link. Each return can be a fresh page for the same problem, so in the
lab's count flapping shows up as duplicates. Two fixes work together: give the rule some slack with `for:`
(taught in `auto-observability-alerts`), which Prometheus's alerting practices recommend "to accommodate
small blips", and fix the link, which is a real fault and deserves a ticket.

```show
title: "What the lab counts, and where each count points"
text: "The tiles oncall-shift-fatigue shows for every run, read from the pager's log."
simplifies: "Five of the seven tiles; the Experiments tab also shows escalations and the time from the outage to its first page."
scene:
  type: table
  from: "labctl/pyite/shift.py: the shift workload's tiles"
tables:
  tiles:
    columns: [tile, counts, points at]
    rows:
      - [Pages to a person, "", ""]
      - [Pages in quiet hours, "", ""]
      - [Pages that needed nothing, "", ""]
      - [Duplicate pages, "", ""]
      - [Outage paged someone, "", ""]
simulate:
  - caption: "Pages to a person: notifications to whoever was on call first, escalations not counted. Too many per incident points at grouping."
    tables: {tiles: {set: [[Pages to a person, first notifications, "grouping, routing"]]}}
    mark: {tiles: {Pages to a person: info}}
  - caption: "Pages in quiet hours: pages in the lab's night, minutes 10–20 of each day. Each one asks: could it have waited?"
    tables: {tiles: {set: [[Pages in quiet hours, pages in minutes 10–20, "tickets, mute at night"]]}}
    mark: {tiles: {Pages in quiet hours: warn}}
  - caption: "Pages that needed nothing: marked no action on the pager, or never marked and not an alert the lab expects action on."
    tables: {tiles: {set: [[Pages that needed nothing, marked no action, "demote or automate"]]}}
    mark: {tiles: {Pages that needed nothing: warn}}
  - caption: "Duplicate pages: an alert that had already paged in this run. A flapping link shows up here."
    tables: {tiles: {set: [[Duplicate pages, alert already paged, "group, inhibit, for:"]]}}
    mark: {tiles: {Duplicate pages: warn}}
  - caption: "And the one that must not go to zero: did the real outage page anybody? A quiet pager that missed the outage is worse than a noisy one."
    tables: {tiles: {set: [[Outage paged someone, "yes or no", "never tune it away"]]}}
    mark: {tiles: {Outage paged someone: bad}}
```

```quiz
question: "A shift had 18 pages. Two root causes explain all of them, and every page was acted on. What should the team fix first?"
choices:
  - text: "How many pages each failure makes: 2 incidents is within budget, but 18 pages for them means grouping or inhibition is missing"
    correct: true
    why: "The budget counts incidents, and 2 is within it. The gap between incidents and pages is what an alert configuration can close."
  - text: "Reliability, because 18 pages is far over a budget of 2"
    why: "The budget is 2 incidents, not 2 pages. These 18 pages were 2 incidents."
  - text: "Nothing, because every page was acted on"
    why: "Acting on 9 pages for one problem is still 8 interruptions too many; the duplicates are the cost."
```

<details class="deeper"><summary>Going deeper: two Alertmanagers, one page</summary>

One Alertmanager is a single point of failure for every page, so production setups often run several as a
cluster. Alertmanager's documentation describes how they share the work: "In a high-availability
deployment, every Alertmanager instance receives alerts independently, while silences and notification state
are replicated between peers." Prometheus is pointed at all of them, never at one behind a load balancer:
"Configure Prometheus to send alerts to all Alertmanager instances, not via a load balancer." So every
instance has every alert, and every instance could send the page.

What stops the person from getting one page per instance is a shared record. The instances "communicate using a
gossip protocol", passing what they know from one to another, and their notification log "is replicated via
gossip, so all cluster members share the same send history". Each instance also waits before sending, by its
position in the alphabetically sorted list of peers: wait time is the peer's position times
`--cluster.peer-timeout`, 15 seconds by default. The first instance sends at once and writes the send into the
log; the second waits 15 seconds, sees that entry and skips its own notification.

The design chooses which way to fail. "During network partitions, Alertmanager prefers to send duplicate
notifications rather than miss critical alerts." For the person on call, that means a duplicate page now and
then from a cluster can be the design working as intended; the opposite failure, a missed page, is the one
it is built to avoid.

The lab runs one Alertmanager on `mon`, so every duplicate in its counts comes from configuration: grouping,
repeats and flapping. The pager marks those itself, with `dup_of` on a page whose alerts already have one open.

Clustering is older than the time intervals later in this lesson. Alertmanager's changelog lists "Alertmanager
clustering for high availability" in release 0.5.0 (2016-11-01), and memberlist as the underlying gossip
protocol in 0.15.0 (2018-06-22), when the command-line flags were renamed from "mesh" to "cluster"
([Alertmanager CHANGELOG](https://github.com/prometheus/alertmanager/blob/main/CHANGELOG.md)).

</details>

## The on-call review: reading the trend

One shift's counts are a snapshot. The SRE Workbook asks teams to look at the film: in its advice on
vigilance, it says to "regularly talk about trends in pager load based on the structured data collected", and
adds, "We've found a 21-day trailing average to be useful."

A trailing average of pages per shift moves slowly,
so it shows a pager that is getting noisier week by week even when no single night stands out. The Workbook
also suggests a guard so the trend can't be ignored: "Set up ticket alerts, possibly targeted at tech leads or
managers, for when pager load crosses a "warning" threshold" agreed in advance.

How often the review meets is the team's choice, and the Workbook's examples differ. The new Google team in
its chapter "attended weekly production meetings"; Evernote's team, in the same chapter, holds a monthly
service review where it looks at on-call burden and will "discuss remediation actions when we exceed our pager
budget". What matters is that it happens on a schedule, with the data in front of everyone, and ends with
owners.

A review reads the five numbers of the last section over many shifts, and asks one question of each: which
alerts made most of the pages, and what change would remove them? The answers are almost always tickets:
demote an alert, group it, inhibit it under its symptom, fix the flapping link. The Workbook also asks the
question the other way round, before an alert exists: when you add a paging alert, "predict the expected
consumption of your pager budget as a result of the new alert."

Copperleaf's first review can start from a real run. In the project's run of the whole series on Dec 24, the
lab's 70-second test shift, with the alert configuration as found, paged 12 times; the card below sorts those
pages the way a review would. The same shift with the tuned configuration paged once, and the outage still
paged. That pair, before and after, is what `oncall-shift-fatigue` asks you to produce and pin.

```show
title: "Copperleaf's first review, from a real shift"
text: "The 12 pages of the test shift with the found configuration, sorted by what each would ask the review to change."
simplifies: "The 70-second shift the lab's tests play, not a 21-day trend; a real review reads many shifts."
scene:
  type: table
  from: "oncall-shift-fatigue, whole-series dispatcher capture, Dec 24 2026 (oncall-shift pages)"
tables:
  review:
    columns: [pages for, pages, the review's ticket]
    rows:
      - [the outage, "6", ""]
      - [warnings, "3", ""]
      - [the link (info), "2", ""]
      - [a leftover test alert, "1", ""]
simulate:
  - caption: "The outage made six pages: one per customer for ShopDownFromCustomer, and one per customer and server for WebDown. One failure, six interruptions."
    tables: {review: {set: [[the outage, "6", "group; inhibit WebDown"]]}}
    mark: {review: {the outage: warn}}
  - caption: "Three warnings paged: the BGP blip, the disk and a test warning. They need someone in working hours, not now."
    tables: {review: {set: [[warnings, "3", "route warnings to tickets"]]}}
    mark: {review: {warnings: warn}}
  - caption: "Two LinkDown pages for the flapping link, an info alert nobody can act on at once."
    tables: {review: {set: [[the link (info), "2", "log only; fix the link"]]}}
    mark: {review: {the link (info): warn}}
  - caption: "One page was the route lab's test alert, still firing and repeating: a duplicate of an open page."
    tables: {review: {set: [[a leftover test alert, "1", "clear stale alerts"]]}}
    mark: {review: {a leftover test alert: info}}
  - caption: "After those changes, the same shift paged once, for the outage. The review's check: fewer pages, and the outage still pages."
    mark: {review: {the outage: ok}}
```

```quiz
question: "Pages per shift have no single bad night this month, but the 21-day trailing average has risen every week. What should the review do?"
choices:
  - text: "Treat it as a trend: find which alerts grew, and open tickets with owners to fix or demote them"
    correct: true
    why: "A trailing average exists to show slow growth that no single night reveals. The Workbook suggests talking about the trend and alerting the leads when it crosses an agreed threshold."
  - text: "Wait until one night goes over the pager budget"
    why: "By then the people on call have been absorbing the growth for weeks. The trend is the early warning."
  - text: "Raise the pager budget to match the new average"
    why: "The budget comes from how many incidents a person can handle in a shift. Moving it to fit the noise hides the problem instead of fixing it."
```

## group_by: how many pages one failure makes

`auto-observability-alerts` showed that Alertmanager collects alerts into **groups** and sends one message per
group. The labels in `group_by` decide what goes together. Alertmanager's own documentation states the aim
from the receiving end: "one only wants to get a single page while still being able to see exactly which
service instances were affected".

Read for a person, `group_by` is the setting that decides how many times your phone buzzes when one thing
breaks in several places. Leave a label out, and alerts that differ only in that label share one page. Put it
in, and each value gets its own. The configuration page also warns about the extreme: `group_by: ['...']`
groups by every label, which "effectively disables aggregation entirely". That is rarely what a person on
call wants.

Measured for this lesson on `mon` in `oncall-shift-fatigue`, with Alertmanager 0.27.0 and the lab's pager:
two `WebDown` alerts, one for `web1` and one for `web2`, both `severity="critical"`, fired together and routed
to the pager with `group_wait: 5s`. With `group_by: [alertname]`, the pager made one page listing both, 5.1
seconds after the alerts went in. With `group_by: [alertname, instance]`, it made two, in the same instant,
8.0 seconds after.

Neither is always right. One page per server is useful when the servers fail separately and the fix is per
server. One page for both is right when they fail together for one reason, as in the lab's bad deploy. The
person's question is "how many things do I have to do?", and `group_by` should give one page per thing.

```show
title: "Two web servers down, two ways to group"
text: "The same two alerts, fired twice into the lab's Alertmanager, once with each group_by. What the pager made of them."
simplifies: "show.py is a helper written for the capture: it prints the pager's page events since the alerts went in, seconds after them, and the alerts each page carries. Pages for the route lab's test alerts, still firing, are left out."
scene:
  - type: terminal
    id: one
    host: "group_by: [alertname]"
    prompt: "#"
    from: "oncall-shift-fatigue on mon, Alertmanager 0.27.0 + pyite-pager, capture Dec 25 2026"
  - type: terminal
    id: two
    host: "group_by: [alertname, instance]"
    prompt: "#"
    from: "oncall-shift-fatigue on mon, Alertmanager 0.27.0 + pyite-pager, capture Dec 25 2026"
simulate:
  - caption: "Both alerts arrive at once. Grouped by alertname only, they share a group, and after group_wait (5 s) the pager makes one page listing both."
    run:
      one:
        cmd: python3 /root/show.py group-alertname
        out: "+  5.1s P0008  2 alert(s): WebDown{web1}, WebDown{web2}"
        hl: {"2 alert(s)": ok}
  - caption: "Grouped by alertname and instance, web1 and web2 are two groups. The pager makes two pages in the same instant: two buzzes for one deploy."
    run:
      two:
        cmd: python3 /root/show.py group-instance
        out: |
          +  8.0s P0009  1 alert(s): WebDown{web2}
          +  8.0s P0010  1 alert(s): WebDown{web1}
        hl: {"WebDown{web2}": warn, "WebDown{web1}": warn}
```

```quiz
question: "Copperleaf groups by [alertname, instance]. A switch fails and 12 servers behind it raise InstanceDown at once. What does the person on call get?"
choices:
  - text: "Twelve pages, one per server, for one switch"
    correct: true
    why: "Each instance value is its own group, and each group is sent separately. One failure becomes twelve interruptions."
  - text: "One page listing twelve servers"
    why: "That is what group_by: [alertname] would do. With instance in the list, the servers don't share a group."
  - text: "One page for the switch, because Alertmanager finds the cause"
    why: "Alertmanager doesn't look for causes. Muting consequences of a known cause is inhibition, which has to be configured."
```

<details class="deeper"><summary>Going deeper: what '...' did to the lab's outage</summary>

Copperleaf's Alertmanager file as found, `alertmanager-found.yml` on `mon`, groups with `group_by: ['...']`:
every distinct set of labels is its own group, and so its own page. The shop's alert rules add labels from
where they were measured: `ShopDownFromCustomer` carries the `customer` it was probed from, and `WebDown`
carries the customer and the `target` server.

In the project's run of the whole series on Dec 24, the lab's 70-second test shift ran once with that file.
The outage, one bad deploy that stopped nginx on both web servers, made six pages in the same second: two
`ShopDownFromCustomer`, one per customer, and four `WebDown`, one per customer and server. Nothing about the
failure was six things; the labels were.

The same run then played the shift again with the fatigue lab's tuned file, which groups by
`[alertname, service]` and holds `WebDown` back under the outage with an inhibit rule. The outage made one
page. `oncall-shift pages` listed it as `P0018  critical ShopDownFromCustomer  (dup of P0011)`: the pager
called it a duplicate because the first run's outage page was still open, which is the pager's own
bookkeeping rather than a second page for the person.

That is the measurement this lesson's `group_by` card makes with two alerts, at the scale of a real outage:
the number of pages tracked the number of label sets, until the grouping matched what a person acts on.

</details>

## repeat_interval: how often the same page comes back

A group that is still firing is sent again after `repeat_interval`. Its default is 4 hours, and the
configuration page explains how it is timed: it is checked at each `group_interval`, so it should be a
multiple of it, and otherwise "is rounded up to the next multiple". A notification isn't repeated if
anything in the group changed since the last `group_interval`; that sends an update instead.

For a person, `repeat_interval` is a reminder that keeps coming until the problem is gone. That is the point:
if the first page was missed or forgotten, the second one may not be. It is also how a known, acknowledged,
slowly growing problem keeps waking someone every few hours of the night. Alertmanager knows nothing of the
pager's acknowledgment, so the repeat comes whether or not someone is already working on it, and the pager
decides what to do with it.

Measured for this lesson on `mon` in `oncall-shift-fatigue`, with `group_wait: 5s`, `group_interval: 10s` and
`repeat_interval: 30s`: one `DiskFilling` alert kept firing, and the pager made its first page 5.0 seconds
after the alert went in and the same page again at 45.1 seconds, a duplicate of the first.

The repeat came 40
seconds later, not 30, because the repeat is only checked at the group's 10-second ticks, and at the tick 30
seconds after the first notification the 30 seconds hadn't quite passed. The shape is the lesson: a repeat
lands on a `group_interval` tick, at or after `repeat_interval`.

So choose `repeat_interval` from the person's side. Long enough that an acknowledged problem doesn't
interrupt the work on it; short enough that a page nobody acted on comes back before the harm grows. And for
problems that can wait, no repeat at night at all: send them to a ticket, which doesn't need repeating.

```show
title: "One alert that won't go away"
text: "A firing DiskFilling alert with repeat_interval 30s on a 10-second group_interval, in the lab's Alertmanager."
simplifies: "Seconds instead of hours, so a repeat fits in one run; the capture read the pager's log about a minute after the alert went in. show.py, the capture's helper, prints the pages since then."
scene:
  type: terminal
  host: "repeat_interval: 30s"
  prompt: "#"
  from: "oncall-shift-fatigue on mon, Alertmanager 0.27.0 + pyite-pager, capture Dec 25 2026"
simulate:
  - caption: "The alert is new: after group_wait, the first page goes out at 5.0 s."
    run:
      cmd: python3 /root/show.py repeat
      out: "+  5.0s P0011  1 alert(s): DiskFilling{web1}"
      hl: {"+  5.0s": info}
  - caption: "Nothing changed, and the same notification is sent again: the reminder, a second page for the same alert, dup_of the first. It came 40 s later, not 30: at the tick 30 s after the first, 30 s hadn't quite passed, so it waited for the next 10-second tick."
    run:
      cmd: python3 /root/show.py repeat
      out: |
        +  5.0s P0011  1 alert(s): DiskFilling{web1}
        + 45.1s P0012  1 alert(s): DiskFilling{web1}  dup_of P0011
      hl: {"+ 45.1s": warn}
```

```quiz
question: "A team sets repeat_interval to 15m for everything, so nobody can forget a page. What will the person on call notice first, at night?"
choices:
  - text: "A problem they acknowledged and are already working on keeps paging them every 15 minutes"
    correct: true
    why: "Alertmanager repeats a firing group regardless of the pager's acknowledgment, so every unresolved problem keeps interrupting the work on it."
  - text: "Nothing, because acknowledged alerts stop repeating"
    why: "Acknowledgment lives in the pager; Alertmanager doesn't know about it and keeps repeating while the alert fires."
  - text: "Fewer pages, because repeats replace new alerts"
    why: "Repeats come on top of new alerts: new alerts start their own groups and their own notifications."
```

<details class="deeper"><summary>Going deeper: the repeat, tick by tick</summary>

The capture above used `group_wait: 5s`, `group_interval: 10s` and `repeat_interval: 30s`, and the repeat
came at 45.1 s instead of the 35 s you might expect. Laid out tick by tick, from the moment the alert went in:

| Time | What Alertmanager does with the group |
|---|---|
| +5 s | `group_wait` ends: the first notification, page `P0011` |
| +15 s, +25 s | `group_interval` ticks: nothing changed, and the repeat isn't due yet |
| +35 s | a tick 30 s after the first notification: in this run the 30 s hadn't quite passed |
| +45 s | the next tick: the repeat is due, and `P0012` goes out, `dup_of P0011` |

So a repeat is always "at the first tick at or after `repeat_interval`", and the configuration page's advice
to make it a multiple of `group_interval` keeps that tick from drifting further.

The lab's found file uses `group_interval: 30s` and `repeat_interval: 2m`, a multiple of four ticks. In the
full shift, `DiskFilling` fires once web1's log disk passes 85%, some time after the fill starts at 150 s, and
stays firing until the disk is cleaned at 600 s. On paper, that file would send it again about every two
minutes for as long as it fires, and the pager turns each repeat into a new page marked `dup_of`. The tuned file's `repeat_interval: 1h` can't repeat inside a 20-minute lab day at all.

</details>

## inhibit_rules: one failure, one page

When the shop goes down because nginx stopped on both web servers, three alerts are true at once: `ShopDown`
for the shop as customers see it, and `WebDown` for `web1` and for `web2`. Only one of them tells the person
what matters: customers can't buy. The other two describe where to look, and they don't need to interrupt.

Alertmanager's word for this is **inhibition**: "suppressing notifications for certain alerts if certain
other alerts are already firing", in its concepts page. An inhibit rule has **source matchers** (the alert
that, while firing, mutes others), **target matchers** (the alerts it mutes), and an `equal` list of labels
both must share. `equal` is what stops one service's outage from muting another service's alerts:

```yaml
inhibit_rules:
  - source_matchers: [alertname="ShopDown"]
    target_matchers: [alertname="WebDown"]
    equal: [service]
```

This follows Prometheus's own alerting practices: "alert on symptoms", and, for latency, page at only one
point in a stack. The symptom (`ShopDown`) pages; the causes (`WebDown`) are still firing and visible in
Alertmanager and in Prometheus, ready for the person who acknowledged the page to look at.

Two cautions from the configuration page. An alert that matches both the source and the target side can't
be muted by alerts that also match both, so pick matchers that never overlap. And inhibition only works
while the source fires: if `ShopDown` resolves first, the `WebDown` alerts are free to page.

```show
title: "The shop down: three alerts, with and without inhibition"
text: "ShopDown and two WebDown alerts, all service=shop, fired twice into the lab's Alertmanager: without and with one inhibit rule."
simplifies: "show.py, the capture's helper, prints the pager's pages since the alerts went in; grouped by alertname and service."
scene:
  - type: terminal
    id: without
    host: "no inhibit_rules"
    prompt: "#"
    from: "oncall-shift-fatigue on mon, Alertmanager 0.27.0 + pyite-pager, capture Dec 25 2026"
  - type: terminal
    id: with
    host: "ShopDown inhibits WebDown"
    prompt: "#"
    from: "oncall-shift-fatigue on mon, Alertmanager 0.27.0 + pyite-pager, capture Dec 25 2026"
simulate:
  - caption: "Without inhibition, the pager makes two pages, three seconds apart: ShopDown, and both WebDown alerts in their own group."
    run:
      without:
        cmd: python3 /root/show.py inhibit-none
        out: |
          +  5.0s P0013  1 alert(s): ShopDown
          +  8.0s P0014  2 alert(s): WebDown{web1}, WebDown{web2}
        hl: {"2 alert(s): WebDown{web1}, WebDown{web2}": warn}
  - caption: "With the rule, ShopDown fires and shares service=shop with the WebDown alerts, so they are muted. One failure, one page."
    run:
      with:
        cmd: python3 /root/show.py inhibit-with
        out: "+  8.0s P0015  1 alert(s): ShopDown"
        hl: {"ShopDown": ok}
```

```quiz
question: "The inhibit rule above has equal: [service]. A WebDown alert fires for the blog's server (service=blog) while ShopDown fires. Is the blog's alert muted?"
choices:
  - text: "No: the source and target must have the same service value, and shop isn't blog"
    correct: true
    why: "equal lists labels both alerts must share. Different service values mean the shop's outage can't mute the blog's alert."
  - text: "Yes: ShopDown mutes every WebDown alert while it fires"
    why: "That would be true without equal. The equal list is what limits the rule to the same service."
  - text: "Yes, but only in quiet hours"
    why: "Inhibition has nothing to do with time; it depends only on which alerts are firing and their labels."
```

<details class="deeper"><summary>Going deeper: the lab's own inhibit rule, and an exact name</summary>

The fatigue lab's tuned file has the rule this lesson shows, with one difference that matters:

```yaml
inhibit_rules:
  # while customers can't reach the shop at all, the per-server WebDown alerts say nothing new
  - source_matchers: ['alertname="ShopDownFromCustomer"']
    target_matchers: ['alertname="WebDown"']
    equal: [service]
```

The capture in this section used a test alert called `ShopDown`; the lab's real rule is named
`ShopDownFromCustomer`. A matcher compares the exact label value, so a rule written with the short name
would mute nothing in the lab, and `amtool check-config` would still accept it: it checks Alertmanager's file,
not which alert names Prometheus's rules can produce. The way to know is to watch it work, as the lab does by
playing the same shift twice and counting the `WebDown` pages.

Both shop rules have `for: 30s` and read the same probe, so `ShopDownFromCustomer` and the `WebDown` alerts
start firing at about the same moment. Inhibition is judged when a notification goes out, so the source has
to be firing by then; the tuned file's `group_wait: 10s` gives it that time. And because `equal: [service]`
is there, a server of another service would still page while the shop is down.

</details>

## Time intervals: rotations and quiet hours

The primer's rotation and quiet hours need Alertmanager to know what time it is. It does that with
**time intervals**: named sets of times, defined once under `time_intervals:` and referred to by name from
routes. A route with `active_time_intervals` sends only during those intervals. A route with
`mute_time_intervals` never sends during them. The older top-level `mute_time_intervals:` list is marked
deprecated in favor of `time_intervals:`.

The feature grew over several releases, which is why older configurations and blog posts look different. Active
intervals need release 0.24.0 or later, and a location needs 0.25.0 ([Alertmanager
CHANGELOG](https://github.com/prometheus/alertmanager/blob/main/CHANGELOG.md)); the fold below lists the releases.

<details class="deeper"><summary>Going deeper: how time intervals grew, release by release</summary>

Alertmanager's changelog dates each step ([Alertmanager
CHANGELOG](https://github.com/prometheus/alertmanager/blob/main/CHANGELOG.md)):

| Release | Date | What it brought |
|---|---|---|
| 0.22.0 | 2021-05-21 | time-based muting in the routing tree |
| 0.23.0 | 2021-08-25 | made sure interval comparisons are in Coordinated Universal Time (UTC) |
| 0.24.0 | 2022-03-24 | active time intervals; both kinds defined in the new list, the old one "supported until v1.0" |
| 0.25.0 | 2022-12-22 | location support |

</details>

A time interval can match times of day, weekdays, days of the month, months and years. All its fields must
match, and a field left out matches anything. Times include the start and exclude the end, so `17:00` to
`24:00` ends just before midnight.

A range can't cross midnight: tested for this lesson, `amtool check-config` rejects 22:00 to 07:00
with "start time cannot be equal or greater than end time", so a night is two ranges.

Here is a rotation and a quiet-hours interval for a team on the US west coast, checked with
`amtool check-config` on Alertmanager 0.27.0:

```yaml
time_intervals:
  - name: quiet-hours
    time_intervals:
      - times:
          - {start_time: "22:00", end_time: "24:00"}
          - {start_time: "00:00", end_time: "07:00"}
        location: America/Los_Angeles
  - name: weekdays-day
    time_intervals:
      - weekdays: ["monday:friday"]
        times:
          - {start_time: "09:00", end_time: "17:00"}
        location: America/Los_Angeles
```

**`location`** is the time zone the interval is read in, a name from the Internet Assigned Numbers Authority
(IANA) time zone database such as `America/Los_Angeles`, or `Local` for the machine's own zone. Leave it out
and the times are in Coordinated Universal Time (UTC). That default is the trap: an interval written in
local hours without a `location` is off by the zone's offset.

The lab's rotation is written in UTC on purpose, by a script (`oncall-clock`) that rewrites the intervals
each time a lab day starts. For a day starting at 14:00 UTC it has this shape; the routes refer to it, and
critical alerts use `continue: true` so that the second person's route is still tried:

```yaml
route:
  receiver: log
  group_by: [alertname, service]
  routes:
    - receiver: pager-you
      matchers: [severity="critical"]
      active_time_intervals: [you-shift]
      continue: true
    - receiver: pager-jo
      matchers: [severity="critical"]
      active_time_intervals: [jo-shift]
    - receiver: ticket
      matchers: [severity="warning"]
time_intervals:
  - name: you-shift
    time_intervals:
      - times:
          - {start_time: "14:00", end_time: "14:05"}
          - {start_time: "14:10", end_time: "14:15"}
  - name: jo-shift
    time_intervals:
      - times:
          - {start_time: "14:05", end_time: "14:10"}
# receivers: pager-you, pager-jo, ticket and log, all webhooks (left out here)
```

Three rules from the configuration page matter for a rotation. Neither setting is inherited by child routes,
and the top-level route can't have either. And a route outside its active time "otherwise acts normally",
which includes ending the search for a route unless `continue` is set: an inactive route still catches the
alert, and sends nothing.

```show
title: "The same interval, two locations"
text: "A route active only in you-shift, an 11-minute window that starts the minute the alert is fired. The two runs, a minute apart, differ only in location."
simplifies: "show.py, the capture's helper, prints the pager's pages since the alert went in; one critical DiskFilling alert each run. The default route's receiver is log. The capture ran show.py and the tail in one command; they are two steps here."
scene:
  - type: terminal
    id: utc
    host: "no location (UTC)"
    prompt: "#"
    from: "oncall-shift-fatigue on mon, Alertmanager 0.27.0 + pyite-pager, capture Dec 25 2026"
  - type: terminal
    id: la
    host: "location: America/Los_Angeles"
    prompt: "#"
    from: "oncall-shift-fatigue on mon, Alertmanager 0.27.0 + pyite-pager, capture Dec 25 2026"
simulate:
  - caption: "No location: you-shift, 02:35–02:46, is read in UTC. The alert went in at 02:35:46 UTC, the route is active, and the page goes out."
    run:
      utc:
        cmd: python3 /root/show.py location-utc
        out: "+  5.0s P0016  1 alert(s): DiskFilling{web1}"
        hl: {"DiskFilling{web1}": ok}
  - caption: "The same kind of window, 02:37–02:48, in America/Los_Angeles is 02:37–02:48 there, and it was 18:37 in Los Angeles. The route is inactive: no page at all."
    run:
      la:
        cmd: python3 /root/show.py location-la
        out: "(no page)"
        hl: {"(no page)": bad}
  - caption: "Nothing fell back to the default log receiver either: its log file was never even created in this run. The inactive route still caught the alert, so the search ended there."
    run:
      la:
        cmd: tail -n 2 /var/log/oncall-alerts.jsonl
        out: |
          tail: can't open '/var/log/oncall-alerts.jsonl': No such file or directory
          tail: no files
        hl: {"No such file or directory": warn}
```

```quiz
question: "A rotation interval says 09:00–17:00 with no location, for a team in New York. When is the route really active?"
choices:
  - text: "From 09:00 to 17:00 UTC, which is hours off from the team's own 09:00 to 17:00"
    correct: true
    why: "Without location, Alertmanager reads the times in UTC. Writing local hours needs location: America/New_York."
  - text: "From 09:00 to 17:00 New York time, because Alertmanager uses the server's zone"
    why: "That is what location: Local would do. The default, with no location, is UTC."
  - text: "Never: an interval without a location is rejected"
    why: "It is valid; amtool check-config accepts it. That is why the mistake is easy to make."
```

<details class="deeper"><summary>Going deeper: how the lab writes its rotation</summary>

Nobody types the lab's rotation by hand. `oncall-clock reset` on `mon` starts a lab day at the next full minute,
in UTC, and writes four time intervals for the 24 hours after it: `you-shift`, `jo-shift`, `quiet-hours` and
`office-hours`. It puts them between the lines `# oncall-clock: begin` and `# oncall-clock: end`, in
Alertmanager's file and in your working copy, reloads Alertmanager, and writes the day's start to
`/var/lib/oncall/clock.json` for the Experiments tab and the checks.

Its constants are the lab's whole calendar: `DAY, SHIFT = 1200, 300`, people `you` and `jo` in turn, and
`QUIET = [[600, 1200]]`, the second half of each day. It walks the 24 hours minute by minute and merges the
minutes that belong to each interval into ranges. Because a 20-minute day repeats 72 times in 24 hours, and
each person holds two 5-minute shifts per day, `you-shift` and `jo-shift` each come out as about 144 short
ranges. A range that would cross midnight stays as two, because, as this section says, times can't wrap.

None of the intervals has a `location`, so they are read in UTC, and the pager's own file says
`timezone: UTC`. Writing everything in UTC on purpose, in one program, is the lab's way of making the clock
easy to reason about: the routes only ever refer to the four names.

</details>

## Checking a routing tree with amtool

`amtool`, Alertmanager's command-line tool, can show the routing tree and say which receivers an alert with
given labels reaches. `amtool config routes` prints the tree. `amtool config routes test` takes labels as
`name=value` arguments and prints the receivers, comma-separated; `--verify.receivers` makes it exit with an
error if they differ from the list you give, which is how `oncall-shift-route` turns routing into a test.

One thing it doesn't do, as this lesson's run of the rotation above shows: it doesn't look at the clock. A
critical alert is reported as reaching both `pager-you` and `pager-jo`, because both routes match and the
first has `continue: true`. Which one actually sends depends on the time intervals at the moment the alert
arrives. So a routing test proves the tree; the time intervals need a test at a known time, which is what
the lab's clock is for.

`oncall-shift-route` turns this into a file of cases, one per line: the receivers an alert should reach, and
its labels. The lab's `oncall-routes-test` runs `amtool config routes test --verify.receivers` once per line
and prints PASS or FAIL.

In the project's run of the whole series on Dec 25, its six cases against the file as
found printed six lines like `FAIL  want ticket, got pager  <=  alertname=DiskFilling severity=warning
service=shop node=web1`, then `0 passed, 6 failed` and exit status 1: everything went to the one pager
receiver. Against the solved file, the same six cases printed `6 passed, 0 failed` and exit 0, including the
last, `log  <=  alertname=Unknown`: an alert with no severity at all falls through to the default receiver.

That last case is the one worth copying. A routing tree is mostly tested on the alerts its authors had in
mind; a case for an alert nobody expected checks where the tree sends everything else.

```show
title: "The rotation's tree, read by amtool"
text: "amtool on mon in the oncall-shift-route lab, with that lab's routes in use: the shape above, plus a log route for severity=info."
simplifies: "Three of the test commands; --config.file is the same file each time. amtool's --alertmanager.url warning line is left out."
scene:
  type: terminal
  host: "mon: /etc/alertmanager"
  prompt: "$"
  from: "oncall-shift-route solved, amtool 0.27.0 on mon, whole-series dispatcher run (Dec 25)"
simulate:
  - caption: "The tree: everything enters the default route, and four child routes match by severity. The first critical route continues."
    run:
      cmd: amtool config routes --config.file=alertmanager.yml
      out: |
        Routing tree:
        .
        └── default-route  receiver: log
            ├── {severity="critical"}  continue: true  receiver: pager-you
            ├── {severity="critical"}  receiver: pager-jo
            ├── {severity="warning"}  receiver: ticket
            └── {severity="info"}  receiver: log
      hl: {"continue: true": info}
  - caption: "A critical ShopDown reaches both pagers: amtool shows every route that matches, not which shift is on now."
    run:
      cmd: amtool config routes test --config.file=alertmanager.yml severity=critical alertname=ShopDown
      out: "pager-you,pager-jo"
      hl: {"pager-you,pager-jo": warn}
  - caption: "A warning reaches the ticket receiver only: no page, day or night."
    run:
      cmd: amtool config routes test --config.file=alertmanager.yml severity=warning alertname=DiskFilling
      out: "ticket"
      hl: {"ticket": ok}
```

```quiz
question: "amtool config routes test says a critical alert goes to pager-you,pager-jo. Does that mean both of you are paged?"
choices:
  - text: "Not necessarily: amtool shows the routes that match; each route's active_time_intervals decides whether it sends at that moment"
    correct: true
    why: "amtool reads the tree without the clock. In the lab, only the route whose shift is on sends."
  - text: "Yes, always: continue: true sends to both"
    why: "continue makes Alertmanager try the next route too, but a route outside its active intervals sends nothing."
  - text: "No: amtool is wrong, only the first route can match"
    why: "With continue: true on the first route, the second is tried as well, so both really match."
```

## What the lab's 20-minute day keeps, and what it loses

The lab compresses a day so a whole shift, night included, fits in one sitting. It is worth being exact
about what that keeps.

It keeps the **order** of events, which shift each one falls in, and whether it lands in the night. It keeps
every routing decision, since routes, groups, inhibitions and time intervals don't care how long a day is.
And because the same four faults are played on every run, it keeps **comparison**: two runs that differ only
in the alert configuration can be pinned side by side, and the difference in pages is the configuration's.

It loses the person. Nobody is tired after a 20-minute day, so the counts stand in for fatigue; they don't
produce it. It loses timers measured in hours: Alertmanager's default `repeat_interval` of 4 hours can never
fire inside a 20-minute day, so a lab configuration has to work in seconds and minutes, and its timings are
not advice for a real one. And it loses the work: the SRE book's 6 hours to handle an incident doesn't fit in
a 5-minute shift, so the lab's verdict counts pages, never how well anyone handled them.

The runs also show only system times, such as how long the pager took from receiving the outage's alert to
paging someone. They never time the learner.

```show
title: "A real day and the lab's day"
text: "What changes size in the oncall-shift labs, and what each value stands for."
simplifies: "The lab's values from its configs; the real column gives the sources' figures where they exist."
scene:
  type: table
  from: "labs/ops-oncall/shift/configs/mon.sh oncall-clock; SRE book ch. 11; Alertmanager defaults"
tables:
  scale:
    columns: [thing, real, in the lab]
    rows:
      - [a day, "24 hours", ""]
      - [a shift, "the team's choice", ""]
      - [quiet hours, "the team's choice", ""]
      - [agreed response time, "5 or 30 minutes (SRE book)", ""]
      - [repeat_interval default, "4h", ""]
simulate:
  - caption: "A day becomes 20 minutes, and a shift 5 minutes. Order and which shift an event falls in are kept."
    tables: {scale: {set: [[a day, "24 hours", "20 minutes"], [a shift, "the team's choice", "5 minutes"]]}}
    mark: {scale: {a day: info, a shift: info}}
  - caption: "The night becomes minutes 10–20 of each day: the outage is scheduled inside it."
    tables: {scale: {set: [[quiet hours, "the team's choice", "minutes 10–20"]]}}
    mark: {scale: {quiet hours: info}}
  - caption: "The SRE book's typical response times are 5 or 30 minutes. The lab escalates after 60 s: short enough to watch, not a recommendation."
    tables: {scale: {set: [[agreed response time, "5 or 30 minutes (SRE book)", "60 s, then escalate"]]}}
    mark: {scale: {agreed response time: warn}}
  - caption: "A 4-hour repeat can't happen in a 20-minute day. Timers in hours don't scale down by themselves; the lab's own are in seconds and minutes."
    tables: {scale: {set: [[repeat_interval default, "4h", "never inside one day"]]}}
    mark: {scale: {repeat_interval default: bad}}
```

## What goes wrong and how you'd see it

Each setting in this lesson has a typical way to go wrong, and each shows in a different place: in the
pager's log, in the counts, or not at all until the day it matters.

- **Grouping too fine.** `group_by` includes a label that differs between alerts with one cause, such as the
  server or the customer. You see bursts of pages with the same alert name, arriving in the same second, one
  per label value: the found file's six outage pages.
- **Repeating too often.** A short `repeat_interval` turns one acknowledged problem into a page every few
  minutes. You see a chain of pages marked `dup_of` the first one, at even spacing on `group_interval` ticks.
- **An inhibit rule that never fires.** A source matcher with the wrong alert name, or an `equal` label the
  two alerts don't share. `amtool check-config` passes, and you see the cause pages arrive next to the symptom
  page as if there were no rule.
- **Tuned until blind.** A configuration that cuts pages by muting the critical route at night. You see a calm
  pager and, in the fatigue lab's tiles, an outage that paged nobody.
- **Two Alertmanagers in a partition.** The same page twice, a few seconds apart. That one is the design
  failing open: duplicates rather than a missed alert.

```show
title: "Five settings gone wrong, and where each shows"
text: "What a mistake in each setting looks like to the person holding the pager."
simplifies: "One symptom each; the first and the inhibit rows are from this lesson's captures, the rest from the documented behavior."
scene:
  type: table
  from: "oncall-shift dispatcher captures Dec 24 and 25 2026; Alertmanager docs (HA)"
tables:
  wrong:
    columns: [setting, how you'd see it]
    rows:
      - [group_by too fine, ""]
      - [repeat too short, ""]
      - [inhibit never fires, ""]
      - [tuned until blind, ""]
      - [HA partition, ""]
simulate:
  - caption: "Grouping too fine: one outage, six pages in the same second, one per customer and server."
    tables: {wrong: {set: [[group_by too fine, "same alert, same second"]]}}
    mark: {wrong: {group_by too fine: bad}}
  - caption: "Repeating too often: a chain of dup_of pages on group_interval ticks, while someone already works on it."
    tables: {wrong: {set: [[repeat too short, "evenly spaced dup_of pages"]]}}
    mark: {wrong: {repeat too short: warn}}
  - caption: "An inhibit rule that never fires: the cause pages arrive next to the symptom page, as without inhibition."
    tables: {wrong: {set: [[inhibit never fires, "WebDown pages with ShopDown"]]}}
    mark: {wrong: {inhibit never fires: warn}}
  - caption: "Tuned until blind: few pages, and the outage paged nobody. The worst of the five."
    tables: {wrong: {set: [[tuned until blind, "Outage paged someone: no"]]}}
    mark: {wrong: {tuned until blind: bad}}
  - caption: "A partition between two Alertmanagers: the same page twice. The design prefers that to a missed page."
    tables: {wrong: {set: [[HA partition, "the same page twice"]]}}
    mark: {wrong: {HA partition: info}}
```

```quiz
question: "Copperleaf runs two Alertmanagers. During a network problem between them, the person on call gets every page twice. What is happening?"
choices:
  - text: "The cluster is failing open: each instance can't see the other's send history, so both send rather than risk missing an alert"
    correct: true
    why: "Alertmanager's high-availability design prefers duplicate notifications to missed ones during a partition. When the peers can talk again, the shared notification log dedups as before."
  - text: "group_by is wrong: the two copies are two label sets"
    why: "Grouping splits alerts with different labels. Two identical pages for the same alerts, from two instances, point at the cluster, not the grouping."
  - text: "Prometheus is sending through a load balancer, which doubles each alert"
    why: "A load balancer sends each alert to one instance, which can leave an instance without the alert. The docs warn against it for that reason, not because it doubles alerts."
```

## Summary

- Too many pages are a reliability risk: people who are paged too often skim or ignore alerts, and can react
  with real urgency only a few times a day.
- Count pages per shift, pages in quiet hours, pages that needed no action, duplicates and flapping. Each number
  points at a different fix.
- The pager budget counts incidents, not pages. Many pages for few incidents is a problem in the alert
  configuration; many incidents is a reliability problem.
- An on-call review reads the trend over many shifts and ends with tickets that have owners.
- Grouping should give one page per thing a person has to do, and a firing group is sent again whether or not
  anyone acknowledged it.
- An inhibit rule lets the symptom page and holds back the cause alerts that share its equal labels, only while
  the symptom fires.
- A time interval is read in UTC unless it names a location, and it can't cross midnight. A route outside its
  interval still catches the alert and sends nothing.
- Fewer pages are better only if the real outage still pages.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Alert fatigue | reading alerts less carefully and answering more slowly because too many of them don't matter | Why count pages at all |
| Pager load | the number of paging incidents a person receives over a shift | Why count pages at all |
| Duplicate page | a page for an alert that has already paged in the same shift | Five numbers for one shift |
| Flapping | an alert, or the thing it watches, going between firing and resolved again and again | Five numbers for one shift |
| Trailing average | the average of the last so many days, recomputed each day, so a steady rise shows | The on-call review: reading the trend |
| Alert group | the alerts that share the values of the grouping labels, sent as one message | group_by: how many pages one failure makes |
| Repeat interval | how long a group that is still firing waits before it is sent again | repeat_interval: how often the same page comes back |
| Inhibition | muting some alerts while another alert is firing | inhibit_rules: one failure, one page |
| Time interval | a named set of times that a route refers to, to send only then or never then | Time intervals: rotations and quiet hours |
| Location | the time zone a time interval is read in; UTC when it is left out | Time intervals: rotations and quiet hours |
| Alertmanager cluster | several Alertmanagers that share silences and a record of what was sent | Concepts for this lesson |

## Check your understanding

1. Why does the SRE book treat too many pages as a risk, and not only an annoyance?

   <details class="deeper"><summary>Answer</summary>

   People who are paged too often second-guess, skim or ignore alerts, and a real page can be ignored with
   the noise. A person can react with urgency only a few times a day.

   </details>

2. A shift had 3 incidents and 27 pages. What does the gap tell you, and which settings would you look at?

   <details class="deeper"><summary>Answer</summary>

   Each failure made many pages: duplicates. Look at `group_by` (one page per thing to do), `inhibit_rules`
   (the symptom pages, the causes don't), `for:` for flapping, and `repeat_interval`.

   </details>

3. What does `equal` do in an inhibit rule?

   <details class="deeper"><summary>Answer</summary>

   It lists labels the source and target must share. With `equal: [service]`, an outage of one service mutes
   only that service's cause alerts.

   </details>

4. A quiet-hours interval is written 22:00–07:00 local time with no `location`. What goes wrong, and how
   is it written correctly?

   <details class="deeper"><summary>Answer</summary>

   Without `location` the times are UTC, so the quiet hours are shifted by the zone's offset. A range also
   can't cross midnight. Write two ranges, 22:00–24:00 and 00:00–07:00, with the team's IANA zone in
   `location`.

   </details>

5. What can't the lab's 20-minute day show?

   <details class="deeper"><summary>Answer</summary>

   Real tiredness, timers measured in hours, and the hours of work an incident takes. It shows counts and
   order, and compares configurations on the same scripted shift.

   </details>

6. What does an on-call review read, and what should it end with?

   <details class="deeper"><summary>Answer</summary>

   The pager load over many shifts, as a trend such as a 21-day trailing average, and which alerts made most
   of the pages. It ends with tickets that have owners: demote, group or inhibit an alert, or fix what keeps
   breaking.

   </details>

7. Two Alertmanagers in a cluster both have every alert. Why doesn't the person get every page twice?

   <details class="deeper"><summary>Answer</summary>

   They share a notification log by gossip, and each waits by its position in the peer list before sending,
   so the second sees the first one's send and skips its own. In a partition they can't share it, and both
   send.

   </details>

## Where you'll see this

- `oncall-shift-route`: the routing tree above built for real, with time intervals for you and jo, and
  `amtool config routes test --verify.receivers` as the test.
- `oncall-shift-escalate`: acknowledgment, escalation and marking each page acted or no action, which the
  counts read.
- `oncall-shift-fatigue`: the shift played twice, before and after tuning, with the tiles from this lesson
  pinned side by side.
- [When paging itself breaks](lab:oncall-watchdog): an alert that always fires to prove the path, and silences.
- `oncall-troubleshooting`: tickets where the pages went wrong.
- `auto-observability-alerts`: `group_by`, `group_wait`, `group_interval` and `repeat_interval`, as first
  taught.

## Reference

- [Google SRE book, ch. 6 "Monitoring Distributed Systems"](https://sre.google/sre-book/monitoring-distributed-systems/):
  pages too frequent, "second-guess, skim, or even ignore"; urgency "a few times a day"; "Every page should
  be actionable"; robotic responses; the questions before an alert may page (why count pages; five numbers).
- [Google SRE book, ch. 11 "Being On-Call"](https://sre.google/sre-book/being-on-call/): 2 incidents per
  12-hour shift, the incident defined by its root cause, 6 hours per incident; "approach a 1:1
  alert/incident ratio" (five numbers; what the lab keeps).
- [Google SRE Workbook, ch. 8 "On-Call"](https://sre.google/workbook/on-call/): pager load and its
  definition, "about a hundred times" per shift, one incident can be several pages, pager budget, trend and
  warning threshold; explaining a page away as "transient" (why count; five numbers).
- [Prometheus: Alerting practices](https://prometheus.io/docs/practices/alerting/): "alert on symptoms",
  page on latency at one point in a stack, slack "to accommodate small blips" (five numbers; inhibition).
- [Alertmanager: concepts](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, "one only
  wants to get a single page"; inhibition, "suppressing notifications for certain alerts" (group_by;
  inhibit_rules).
- [Alertmanager: configuration](https://prometheus.io/docs/alerting/latest/configuration/): `group_by` and
  `'...'`; `repeat_interval` default 4h, checked at `group_interval`, rounded up; `group_wait` and flapping;
  `inhibit_rule` source, target and `equal`, and the both-sides case; `time_intervals` and the deprecated
  top-level `mute_time_intervals`; `time_interval_spec` fields, inclusive start and exclusive end,
  `location` from the IANA database, `Local`, UTC by default; `active_time_intervals` and
  `mute_time_intervals` not inherited, not on the root, a route outside its time "otherwise acts normally"
  (every Alertmanager section). Read Dec 23; the page documents the latest release, and every configuration
  shown here was checked against 0.27.0.
- Measured for this lesson on `mon` in `oncall-shift-fatigue` (Alertmanager 0.27.0 and pyite-pager, a capture
  through the project's test dispatcher, Dec 25): test alerts posted with `amtool alert add` and the pages the
  pager made: `group_by` with and without `instance`; one inhibit rule; `repeat_interval: 30s` on a 10 s
  `group_interval`; one interval with and without `location`. `amtool check-config`, `amtool config routes` and
  `amtool config routes test` on the configurations above: Alertmanager 0.27.0 in `pyite/host` (Dec 23).
- [Google SRE Workbook, ch. 8 "On-Call"](https://sre.google/workbook/on-call/), for the review: "regularly
  talk about trends in pager load", "We've found a 21-day trailing average to be useful", ticket alerts for
  tech leads or managers at a "warning" threshold, predicting a new alert's "consumption of your pager budget";
  the new team's "weekly production meetings" and Evernote's monthly review, "discuss remediation actions when
  we exceed our pager budget" (the on-call review).
- [Alertmanager: high availability](https://prometheus.io/docs/alerting/latest/high_availability/): gossip,
  the notification log "replicated via gossip", the wait by peer position times `--cluster.peer-timeout`
  (15 s by default), "prefers to send duplicate notifications rather than miss critical alerts", Prometheus
  sending to every instance, not through a load balancer. Read Dec 25 (going deeper: two Alertmanagers; what
  goes wrong).
- [Alertmanager: concepts](https://prometheus.io/docs/alerting/latest/alertmanager/), the architecture
  section: every instance "receives alerts independently", silences and notification state "replicated
  between peers" (going deeper: two Alertmanagers).
- The SRE book, ch. 6 above, also has: the byline "Written by Rob Ewaschuk"; footnote 24 on the paging questions
  (Introduction), pointing to Hol14 "for an example of alert fatigue in another context"; the stories "Bigtable
  SRE: A Tale of Over-Alerting" and "Gmail: Predictable, Scriptable Responses from Humans" (why count pages;
  going deeper: two over-alerting stories). Read Dec 26.
- [Google SRE book, Bibliography](https://sre.google/sre-book/bibliography/): Hol14, L. Holmwood, "Applying
  Cardiac Alarm Management Techniques to Your On-Call", blog post, 26 August 2014 (Introduction).
- [Agency for Healthcare Research and Quality, Patient Safety Network: "Medical device alarm safety in
  hospitals"](https://psnet.ahrq.gov/issue/medical-device-alarm-safety-hospitals), a summary of The Joint
  Commission's Sentinel Event Alert, issue 50, 2013: the "cacophony of alarms", desensitized providers, 98
  alarm-related events (80 deaths) between 2009 and June 2012, voluntary reporting (why count pages;
  Introduction). Read Dec 26.
- [Prometheus: Alerting practices](https://prometheus.io/docs/practices/alerting/), opening: "My Philosophy on
  Alerting", "based on Rob Ewaschuk's observations at Google", and its summary (why count pages; Introduction).
- [Prometheus: Alerting overview](https://prometheus.io/docs/alerting/latest/overview/): "separated into two
  parts"; what the Alertmanager does (the big picture). Read Dec 26.
- [Prometheus: Overview](https://prometheus.io/docs/introduction/overview/): built at SoundCloud, inception in
  2012, joined the CNCF in 2016 as the second hosted project after Kubernetes (Introduction). Read Dec 26.
- [Alertmanager CHANGELOG](https://github.com/prometheus/alertmanager/blob/main/CHANGELOG.md): 0.5.0
  (2016-11-01) clustering for high availability; 0.15.0 (2018-06-22) memberlist as the gossip protocol; 0.22.0
  (2021-05-21) time-based muting; 0.23.0 (2021-08-25) comparisons in UTC; 0.24.0 (2022-03-24) active time
  intervals and the deprecated list "supported until v1.0"; 0.25.0 (2022-12-22) location support (going
  deeper: two Alertmanagers; going deeper: how time intervals grew). Read Dec 26.
- The lab's values are from its own files: `labs/ops-oncall/shift/configs/mon.sh` (`oncall-shift` FULL and
  SHORT, `oncall-clock`, `alertmanager-found.yml`, the alert rules, `pager.yaml`) and
  `labs/ops-oncall/shift/fatigue/solution/task2` (the tuned file and its inhibit rule).
- A run of the whole `oncall-shift` series through the project's test dispatcher, with each solution applied
  (Dec 24 2026): the short shift's 12 pages with the found file and 1 with the tuned one (the review; going
  deeper on '...'); and the Dec 25 capture above, which also ran `oncall-routes-test` against the found and the
  solved file (amtool).

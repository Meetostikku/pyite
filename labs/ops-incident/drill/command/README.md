# Command: ask, decide, delegate, mitigate

## Introduction

**What commanding is, and the problem it solves.** Once an incident is declared, the room fills with ideas and
the shop is still down. Somebody has to decide which idea runs first, and make sure only one person touches the
network at a time. That is the commander's job: ask for the state, decide, hand the work to one named person and
write it down. The first decision is usually not "what broke?" but "how do customers get served again, now?".

**Where it came from.** `inc-primer` tells how incident command came from fire crews to computers, and
`inc-drill-declare` opened this incident. This lab's own idea, mitigating before the cause is known, is one the
Site Reliability Engineering (SRE) book puts as "stop the bleeding, restore service, and preserve the evidence"
([SRE book ch. 14](https://sre.google/sre-book/managing-incidents/)). The drain you will order borrows a tool built for
planned maintenance, described in Concepts.

**Where this lab fits.** This is the second of the four labs of the drill series `inc-drill` in module
`ops-incident`. It follows `inc-drill-declare` on the same network and the same incident, and
`inc-drill-comms` follows it.

## Before you start

- `inc-drill-declare`: the incident is open, you are its commander and sam is operations lead.
- `inc-primer`: why the commander delegates the hands-on work, and why mitigation comes before the cause.
- `tshoot-primer`: the diagnosis method. This lab keeps diagnosis short on purpose: sam does it, and you decide.
- `bgp-primer` or any Border Gateway Protocol (BGP) lab: what a BGP route and its next hop are, enough to read sam's status.
- The idea of a routing cost: routers inside a company prefer the path with the lowest one.

## Scenario

The incident is open, SEV-2: customers behind isp1 can't load the shop, customers behind isp2 can. sam has joined as
operations lead. Now the incident needs a commander's decisions: what is the state of the network, what changed,
and what gets customers back fastest. You don't log in to a router. You ask sam in the ticket, decide, and tell
sam what to do; sam's answers come from the live network.

The nodes are the same as in `inc-drill-declare`.

### What's real here, and what isn't

- **sam's answers are real.** Each `/ask sam …` or `/sam …` comment makes the bot run a command on `ctl`
  (`inc-status`, `inc-lastchange`, `inc-drain`, `inc-revert`) and post what it printed. The drain and the
  rollback really change edge1.
- **sam knows only a few phrases.** A comment that starts with `/sam` or `/ask sam` but matches no rule gets the
  list of phrases sam knows.

## Concepts for this lab

### The commander's loop

The commander does not fix. The commander keeps one loop turning: **ask** for the state, **decide** what happens
next, **delegate** it to one named person, and **record** it in the timeline.

The Site Reliability Engineering (SRE) book puts it as a rule: only
the operations team changes the system, and the commander holds every role nobody else holds. A commander who
starts typing on a router stops commanding: nobody is watching the whole, nobody is recording, and two people may
change the same thing at once (the book calls this freelancing).

PagerDuty's commander training says the same in its own words: the commander's job "is to coordinate the
response, not make technical changes", and it adds a rule for when every option looks bad: "Making the
'wrong' decision is better than making no decision"
([PagerDuty: Incident Commander](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander)).

```show
title: "The commander's loop"
text: "Step through one turn of the loop: who does what, and where it is written down."
simplifies: "One turn; in a real incident the loop turns until the incident is resolved."
stage:
  nodes:
    ic: {at: [90, 150], icon: "🧭", label: "you (commander)"}
    ticket: {at: [330, 50], icon: "🗂", label: "the ticket"}
    sam: {at: [570, 150], icon: "🛠", label: "sam (operations)"}
    net: {at: [570, 280], icon: "🌐", label: "the network"}
  links:
    - ic-ticket
    - ticket-sam
    - sam-net
simulate:
  - caption: "Ask: you ask for the state in the ticket, so the question and its answer are on the record."
    send: [{from: ic, to: ticket, label: "/ask sam status", color: "#1c7ed6"}]
  - caption: "sam reads the network (BGP, routes, the probes) and answers in the ticket."
    send: [{from: sam, to: net, label: "show", color: "#868e96"}, {from: sam, to: ticket, label: "answer", color: "#1c7ed6"}]
  - caption: "Decide and delegate: you choose one action and give it to sam, by name, in the ticket."
    send: [{from: ic, to: ticket, label: "/sam drain edge1", color: "#2f9e44"}]
  - caption: "sam makes the change and reports back. You record it in the timeline with the time sam reported."
    send: [{from: sam, to: net, label: "change", color: "#e8590c"}, {from: sam, to: ticket, label: "Done", color: "#2f9e44"}]
```

### Mitigate first

To **mitigate** is to stop the customers' pain without knowing, or removing, the cause. The SRE book's best
practice starts with "stop the bleeding"; the SRE Workbook says the first goal is to stop the impact. A
mitigation is usually something big and blunt that the team knows well: move the traffic away from the broken
part, turn off a new feature, roll back a release.

There are often two ways forward, and they are not equal while customers are down:

| Option | What it does | What it needs |
|---|---|---|
| move the traffic | stops the impact now, wherever the fault is, as long as the other path works | the other path to be healthy and big enough |
| roll back the suspect change | removes the cause, if it is the cause | the change to be the cause; a review and a deploy |

When a recent change is the obvious suspect, rolling it back is tempting. But a suspect is not a cause until
something shows it, and a rollback takes the pipeline's time (a pull request, an approval, a deploy). Moving the
traffic is the safer first move, and the rollback can follow with less pressure.

### Draining an edge router

At Copperleaf, "move the traffic" means **draining** an edge router: making both its BGP neighbor and the
company's own routers prefer the other edge, without cutting anything off. The team's `ops/edge-drain.sh` (in
`netops/network`, from `ops-runbooks`) does it in two halves:

| Half | What it does | Why it is needed |
|---|---|---|
| BGP graceful shutdown (Request for Comments (RFC) 8326) | edge1 marks the routes it sends to isp1 with the GRACEFUL_SHUTDOWN community, which isp1 honors by preferring every other path | traffic *to* the shop stops arriving at edge1 |
| Open Shortest Path First (OSPF) max-metric (RFC 6987) | edge1 advertises itself to core1 and core2 at the highest cost, so they send outbound traffic to edge2 | traffic *from* the shop stops leaving through edge1 |

Shutting the BGP session down alone is not enough here: the replies from the web servers would still head for
edge1 inside the network. That is why sam's drain does both and then checks with `ops/edge-verify.sh`.

The BGP half comes from planned work. RFC 8326 defines its well-known community, a tag that travels with a route, "for the purpose of reducing
the management overhead of gracefully shutting down BGP sessions" during maintenance, in a way that "does
not require any router reconfiguration at maintenance time" ([RFC 8326 §1](https://www.rfc-editor.org/rfc/rfc8326.html#section-1)).
Copperleaf's drain script wraps it for isp2's maintenance windows, and the module's primer lists the edge
drain among Copperleaf's generic mitigations: prepared and practiced before any outage.

<details class="deeper"><summary>Going deeper: where graceful shutdown comes from</summary>

RFC 8326 was published in March 2018. Its editors are Francois and Decraene, with Pelsser, Patel and Filsfils
([RFC 8326 §1](https://www.rfc-editor.org/rfc/rfc8326.html#section-1)).

</details>

A drain leaves a **residual risk**, and the commander says it in the record: while edge1 is drained, the shop is
**single-homed** (it depends on one provider), with every customer's traffic on edge2 and its one link to isp2, so
a fault there would now reach every customer.

A drain makes edge1 the last choice, not unusable (under RFC 8326 the provider lowers the
routes' preference so other paths win; it doesn't withdraw them), and edge1 still holds whatever caused tonight's
fault. That is why a drain is kept only as long as the repair takes.

### Your tools

All of them are comments on the incident, written with `inc say` on `ctl` or in Gitea:

| Comment | What sam does |
|---|---|
| `/ask sam status` | runs `inc-status` on ctl: each edge's BGP sessions, the route each edge uses toward each customer, and each customer's probe success over the last minute |
| `/ask sam rollback?` | runs `inc-lastchange`: the changes to the routers on main of `netops/network` in the last three days, in Coordinated Universal Time (UTC), and the last deploys |
| `/sam drain edge1` (or `edge2`), `/sam restore edge1` | runs the team's drain or restore script as sam, then the verify script; answers `Done:` or `That did not work:` |
| `/sam roll back CHG-n` | reverts the change's merge through the pipeline: a branch, a pull request, jo's approval, the merge and its deploy |

`inc tl --at TIME TEXT` records an event at the time it happened.

## Part 1 — Ask for the state

### See it

Ask in the ticket, so the question and the answer are both on the record:

```console
inc say '/ask sam status'
```

`inc say` posts its argument as a comment on the open incident, as you; the single quotes keep the shell from
reading the slash or spaces. After a few seconds, `inc show` has sam's answer:

In a run of this lab:

```text
--- you, 2026-12-25T21:59:45Z:
/ask sam status

--- sam, 2026-12-25T21:59:50Z:
Here's the network right now (2026-12-25T21:59:50.575Z):

edge1: BGP to edge2 (10.255.0.2): Established, 2 prefixes received
edge1: BGP to isp1 (100.64.1.0): Established, 2 prefixes received
edge2: BGP to edge1 (10.255.0.1): Established, 2 prefixes received
edge2: BGP to isp2 (100.64.2.0): Established, 2 prefixes received
edge1: forwards to 203.0.113.10 by 203.0.113.0/24 static via blackhole (dropped)
edge1: forwards to 192.0.2.10 by 192.0.2.0/24 bgp via 10.255.0.2
edge2: forwards to 203.0.113.10 by 203.0.113.0/24 bgp via 10.255.0.1
edge2: forwards to 192.0.2.10 by 192.0.2.0/24 bgp via 100.64.2.0
cust1: the shop answered 0 % of probes in the last minute
cust2: the shop answered 100 % of probes in the last minute
```

(sam's answer is in a text block in the ticket; its fence is left out here.) All four BGP sessions are up, so no
provider is gone. The line that stands out is edge1's route toward cust1 (203.0.113.10): a static route to
blackhole, so edge1 drops every reply to cust1, while edge2 sends its own replies for cust1 to edge1 by BGP.

| Part of sam's answer | What it tells you |
|---|---|
| each edge's BGP sessions | whether both providers are still connected (Established, with prefixes received) |
| the route each edge uses toward each customer | where the replies to cust1 and cust2 go from each edge |
| each customer's probe success | what the customers get now, over the last minute |

```show
title: "Reading sam's status"
text: "Step through what the status says, from the providers to the customers."
simplifies: "What the odd route on edge1 means is for sam and the postmortem; the commander needs only where the fault is."
scene: {type: table, from: "inc-status on ctl: vtysh show bgp summary and show ip route; Prometheus"}
tables:
  status:
    columns: [question, answer]
    rows:
      - ["providers connected?", ""]
      - ["replies to cust1?", ""]
      - ["replies to cust2?", ""]
simulate:
  - caption: "Both BGP sessions are up: the providers are connected, so this isn't an outage at isp1."
    tables: {status: {set: [["providers connected?", "yes, both"]]}}
    mark: {status: {"providers connected?": ok}}
  - caption: "edge1's route toward cust1's network isn't the BGP route through isp1: replies to cust1 end at edge1."
    tables: {status: {set: [["replies to cust1?", "end at edge1"]]}}
    mark: {status: {"replies to cust1?": bad}}
  - caption: "Replies to cust2 go out through edge2 to isp2, and cust2's probe answers. The fault is on one edge, on one path."
    tables: {status: {set: [["replies to cust2?", "via edge2: fine"]]}}
    mark: {status: {"replies to cust2?": ok}}
```

### Do it

**Task 1.** Ask sam for the network's state in the ticket, and read the answer.

When it's done, your question and sam's answer are in the ticket. The **Checks** panel tests it.

```quiz
question: "sam's status answer is in the ticket. What is the commander's next move?"
choices:
  - text: "Log in to the router sam named and look for yourself"
    why: "A commander at a router stops commanding: nobody watches the whole response, and two people may change the same thing (freelancing)."
  - text: "Decide what happens next, and give it to one named person in the ticket"
    correct: true
    why: "Ask, decide, delegate, record: the answer feeds the decision, and the decision goes to sam by name, on the record."
  - text: "Wait until sam has found the cause before deciding anything"
    why: "Customers are still affected. Mitigation comes before the cause; the diagnosis can go on while customers are served."
```

## Part 2 — Decide: get customers back

### The idea

You have a fault on edge1's path to isp1's customers, and a question: what changed? Ask sam, then decide. Keep the
diagnosis short: finding *why* is sam's work and the postmortem's (`tshoot-primer` has the method). Your decision
is *what gets customers back fastest with the least risk*.

**Predict.** Which option gets customers back sooner if the suspect change turns out not to be the cause?

```show
title: "Two ways forward"
text: "Step through the two options sam offers, and what each costs while customers wait."
simplifies: "Two options, as sam offers them; real incidents may have more."
scene: {type: table, from: "SRE book ch. 14 (stop the bleeding); SRE Workbook ch. 9 (stop the impact first)"}
tables:
  options:
    columns: [option, gets customers back, needs]
    rows:
      - [drain edge1, "", ""]
      - [roll back CHG-1014, "", ""]
simulate:
  - caption: "Drain edge1: traffic moves to edge2, which is healthy. Customers are back as soon as the routes move, whatever the cause is."
    tables: {options: {set: [[drain edge1, "yes, whatever the cause", "edge2 healthy"]]}}
    mark: {options: {drain edge1: ok}}
  - caption: "Roll back CHG-1014: removes the suspect. Customers are back only if it is the cause, and after a review and a deploy."
    tables: {options: {set: [[roll back CHG-1014, "only if it's the cause", "review, deploy"]]}}
    mark: {options: {roll back CHG-1014: warn}}
```

### Do it

```console
inc say '/ask sam rollback?'
```

sam's answer, in a run of this lab:

```text
--- sam, 2026-12-25T22:03:51Z:
What changed lately, from netops/network and the deploys:

Changes to routers/ on main, last 3 days (UTC):
  e2dcea5 2026-12-25T05:40:00Z sam: Merge pull request 'CHG-1014: null-route the scanner' (#3) from chg-1014 into main
Deploys (the deploy workflow's runs, newest first):
  run 1 workflow_dispatch: started 2026-12-25T21:49:19Z, completed success, commit e2dcea5

I can't tell you yet whether it's the cause. Undoing a change is one decision, yours: `/sam roll back
CHG-<number>` reverts it through the pipeline (a pull request, jo's approval, the deploy). If you'd rather
get customers back first without touching the change, `/sam drain edge1` moves the traffic to edge2.
```

One change on main in three days, merged last night, and one deploy: today's window, which started nine seconds before cust1's
first failed probe (21:49:28). That makes CHG-1014 the prime suspect, not the proven cause.

**Task 2.** Get every customer the shop again: decide, and tell sam in the ticket.

When it's done, both customers' probes answer again. The **Checks** panel tests it.

### What happened

You told sam `/sam drain edge1`, and he reported it (a run of this lab):

```text
--- sam, 2026-12-25T22:04:00Z:
Done: drain edge1, finished 2026-12-25T22:04:00.365Z.

+ ssh edge1 configure terminal
router bgp 64500
 bgp graceful-shutdown
waiting until edge2 reaches 203.0.113.0/24 through its own ISP (100.64.2.0)
+ ssh edge1 configure terminal
router ospf
 max-metric router-lsa administrative
drain edge1: done
edge1: bgp graceful-shutdown on, ospf max-metric on
edge2: best path to 203.0.113.0/24 via 100.64.2.0
verify: edge1 is drained
```

The drain didn't remove CHG-1014: edge1 still holds its blackhole route (`show ip route 203.0.113.10` on edge1):

```text
Routing entry for 203.0.113.0/24
  Known via "bgp", distance 200, metric 0
  Last update 00:04:13 ago
    10.255.0.2 (recursive), weight 1
      10.0.0.7, via eth4, weight 1

Routing entry for 203.0.113.0/24
  Known via "static", distance 1, metric 0, best
  Last update 00:18:51 ago
  * unreachable (blackhole), weight 1
```

What changed is the path. With graceful shutdown and the maximum OSPF metric, the cores send the shop's replies
to edge2 instead, and edge2 reaches cust1 through isp2. Customers are back; the suspect change is still in place,
which is why a mitigation is not the end of the incident.

```quiz
question: "sam reports the drain done, and both probes answer again. What has the drain done about the cause?"
choices:
  - text: "Nothing: it moved the traffic away from the broken path, and the cause is still in place"
    correct: true
    why: "That is what a mitigation is: it stops the customers' pain without knowing, or removing, the cause."
  - text: "It removed the cause, since the probes answer again"
    why: "Clean probes say customers are served, not why the path broke. The repair is still to come (inc-drill-handover)."
  - text: "It proved which change was the cause"
    why: "A drain works wherever the fault is on that edge; it proves nothing about which change, if any, caused it."
```

```quiz
question: "Customers are back through edge2. Why is the incident not over?"
choices:
  - text: "The status page still says investigating, so customers think the shop is down"
    why: "The page follows the response; changing its state doesn't end the incident. comms moves it on."
  - text: "The cause is still in place, and the shop now hangs on one edge and one provider"
    correct: true
    why: "A mitigation leaves a residual risk: everything depends on edge2 and isp2 until the repair, and the exit criteria aren't met."
  - text: "sam hasn't been told yet that the drain worked, so he can't move on"
    why: "sam reported the drain himself, with the verify script's result; he knows."
```

## Part 3 — Record the mitigation

### The idea

The mitigation is the incident's most important moment after its start: the customers' outage ended there. Record
it with the time sam reported it done, not the time you write the entry:

```console
inc tl --at 2026-12-25T22:04:00Z 'mitigated: sam drained edge1, all traffic through edge2; cust1 answers again'
```

| Part | Meaning |
|---|---|
| `inc tl` | a timeline entry on the open incident |
| `--at 2026-12-25T22:04:00Z` | the time the event happened, in UTC: sam's `finished` time, to the second (this run's; take yours from your ticket) |
| the quoted text | what happened, in one line |

```show
title: "The timeline so far"
text: "Step through the entries that matter, and the one this Part adds."
simplifies: "Times shortened."
scene: {type: table, from: "inc-primer (the record); ops/tracker README (timeline format)"}
tables:
  timeline:
    columns: [entry, from]
    rows:
      - [start, ""]
      - [declared, ""]
      - [mitigated, ""]
simulate:
  - caption: "The start and the declaration are in since inc-drill-declare."
    tables: {timeline: {set: [[start, "first failed probe"], [declared, "your entry"]]}}
    mark: {timeline: {start: bad, declared: info}}
  - caption: "Now the mitigation, at sam's time. From start to mitigated is how long customers were affected."
    tables: {timeline: {set: [[mitigated, "sam's Done, its time"]]}}
    mark: {timeline: {mitigated: ok}}
```

### Do it

**Task 3.** Add the mitigation to the timeline with the time it took effect.

When it's done, the timeline has the mitigation with its time. The **Checks** panel tests it.

### What happened

The timeline's entry, at the time sam reported the drain done (a run of this lab):

```text
--- you, 2026-12-25T22:08:50Z:
2026-12-25T22:04:00Z mitigated: sam drained edge1, all traffic through edge2; cust1's probe answers again
```

From the start (21:49:28) to the mitigation (22:04:00): fourteen and a half minutes during which customers of isp1
couldn't load the shop. In this drill most of that is the reference solution's pace; it is the number a postmortem
starts from. The entry itself was written at 22:08:50, nearly five minutes later: had it carried the time it was
written, the record would make the outage five minutes longer than it was.

```quiz
question: "Why does the mitigation entry carry sam's finished time, not the time you write it?"
choices:
  - text: "Because inc tl refuses entries without --at"
    why: "inc tl takes the time now when --at is left out. The choice of time is yours, and the record needs the right one."
  - text: "Because the timeline is about when things happened, and customers got the shop back then"
    correct: true
    why: "From the start to that time is how long customers were affected, the number a postmortem starts from. Your typing time would stretch it."
  - text: "Because the entry must come before sam's report in the ticket"
    why: "The entry is written after sam's report; only the time at its start is sam's. The ticket keeps both times."
```

```quiz
question: "The timeline has the start (the first failed probe) and the mitigation. What does the span between them measure?"
choices:
  - text: "How long it took to find the cause"
    why: "The cause wasn't confirmed at the mitigation; that comes later, with the rollback."
  - text: "How long the incident lasted, from start to close"
    why: "The incident goes on after the mitigation: the repair, the resolve and the close come later."
  - text: "How long isp1's customers couldn't load the shop"
    correct: true
    why: "Customers were affected from the first failed probe until the drain finished; that is the impact the postmortem measures."
```

## Summary

- The commander keeps one loop turning: ask for the state, decide, delegate to one named person, and record it.
- A commander who starts typing on a router stops commanding, and two people may change the same thing at once.
- Questions, answers and decisions go in the ticket, so they are on the record.
- To mitigate is to stop the customers' pain without knowing, or removing, the cause.
- A suspect is not a cause until something shows it, so compare options by what each one needs before it helps customers.
- A mitigation leaves a residual risk, and the commander says it in the record.
- A mitigation is recorded with the time it took effect, not the time the entry is written. From the start to that time is how long customers were affected.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Commander's loop | ask, decide, delegate, record, repeated until the incident is resolved | The commander's loop |
| Freelancing | changing the system during an incident outside the operations team | The commander's loop |
| Mitigate | to stop the customers' pain without knowing, or removing, the cause | Mitigate first |
| Drain | to make every neighbor prefer another router, without cutting anything off | Draining an edge router |
| BGP graceful shutdown | marking routes with a community that asks the neighbor to prefer every other path | Draining an edge router |
| OSPF max-metric | advertising a router at the highest cost, so the other routers go around it | Draining an edge router |
| Residual risk | what can still go wrong while the mitigation holds | Draining an edge router |
| Single-homed | depending on one Internet provider | Draining an edge router |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check inc-drill-command
```

## Security lens

- sam acts only on comments in an incident ticket, from people with access to `ops/tracker`. A bot that changes
  the network is as powerful as the account it runs as: who may write the comments it obeys is a security decision.
- The drain is a change made without a change ticket, under the incident's authority. Record it, and undo it
  through the normal process once the incident is over (`inc-drill-handover`).

## Further consideration

1. Draining edge1 halves Copperleaf's Internet capacity. How would you know whether edge2 alone can carry the
   evening's traffic, and what would you do if it couldn't?
2. sam offered the rollback while the cause was unknown. When is rolling back first the better choice?

## Reference

- [SRE book, ch. 14, Managing Incidents](https://sre.google/sre-book/managing-incidents/): only the operations team changes the system; freelancing; stop the bleeding (Introduction, Concepts)
- [SRE Workbook, ch. 9, Incident Response](https://sre.google/workbook/incident-response/): stop the impact first (Concepts)
- [PagerDuty: Incident Commander training](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander): coordinate the response, not make technical changes; a wrong decision is better than none (Concepts)
- [RFC 8326, Graceful BGP Session Shutdown](https://www.rfc-editor.org/rfc/rfc8326.html): the GRACEFUL_SHUTDOWN community; March 2018, editors Francois and Decraene with Pelsser, Patel, Filsfils; §1, its purpose (less management overhead for planned maintenance, no reconfiguration at maintenance time) (Concepts)
- [RFC 6987, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc6987.html): max-metric (Concepts)
- [FRR, BGP graceful shutdown](https://docs.frrouting.org/en/latest/bgp.html#graceful-shutdown): `bgp graceful-shutdown` (Concepts)

# A change window, step by step: drain, verify, roll back

## Introduction

**What a change window is.** A change window is the agreed time in which a change is carried out, chosen so that
a problem hurts the fewest people. What happens inside it decides whether customers notice anything at all. A
window is a sequence with a decision point before the work and a way out during it. Each step proves something
before the next one starts, the way the stages of a pipeline do.

**The problem inside the window.** The work itself often means taking a router out of service. Done abruptly,
that looks to the rest of the network like a sudden failure, and traffic is lost until the other routers notice
and find another path. So a window usually starts by **draining** the router: moving its traffic away while it
still forwards. The sections on Open Shortest Path First (OSPF) and the Border Gateway Protocol (BGP) below show
how, and what the traffic does without it.

**Where it came from.** `chg-primer` tells where change management itself came from: ITIL, NIST's guides, the
SRE book and DORA. The OSPF stub router, the first drain this lesson uses, is
older than its current Request for Comments (RFC), 6987. Alvaro Retana, Liem Nguyen and Russ White of Cisco
Systems, Alex Zinin of Nexsi Systems and Danny McPherson of Amber Networks published it as RFC 3137 in June 2001.
Their motivation was blunt: it is sometimes "desirable not to route transit traffic via a specific OSPF router.
However, OSPF does not specify a standard way to accomplish this" ([RFC 3137,
Abstract](https://www.rfc-editor.org/rfc/rfc3137.html)).

BGP's drain came a decade later. RFC 6198 (April 2011), the requirements for BGP graceful shutdown, is by Bruno
Decraene of France Telecom, Pierre Francois of the Universite catholique de Louvain, Cristel Pelsser of Internet
Initiative Japan and colleagues at Orange Business Services, Telefonica and NTT ([RFC
6198](https://www.rfc-editor.org/rfc/rfc6198.html)). RFC 8326, which answers it, was edited by Francois and
Decraene and published in March 2018 ([RFC 8326](https://www.rfc-editor.org/rfc/rfc8326.html)).

The window's other safety net, a change that undoes itself unless it is confirmed, was also asked for by
operators. At a workshop of the Internet Architecture Board (IAB) in June 2002, network operators listed what
management protocols lacked. Besides dumping and restoring configurations, they asked for this: "Support for
configuration transactions across a number of devices would significantly simplify network configuration
management" ([RFC 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3), Juergen Schoenwaelder's report
of the workshop). The lockout section tells how the confirmed commit answered it.

**Where it's used today.** Both drains are built into the routing software these labs run: FRRouting (FRR) has
`max-metric router-lsa` for OSPF and `bgp graceful-shutdown` for BGP ([FRR 10.4 documentation,
OSPFv2](https://docs.frrouting.org/en/stable-10.4/ospfd.html); [FRR 10.4 documentation,
BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html)).

**Where this lesson fits.** This is the second lesson of `ops-change`, after `chg-primer`. It takes one approved
change, CHG-1001, through its window step by step. The window series then runs each step on the live network:
`chg-window-request`, `chg-window-precheck`, `chg-window-run`, `chg-window-rollback`, `chg-window-drain` and
`chg-window-standard`.

## Before you start

- `chg-primer`: change requests, their states, and the kinds of change. This lesson opens one approved
  request, CHG-1001, and carries it out.
- `ntest-check-prepost` (optional): how a pre- and post-check script is written. The labs give you one
  ready-made, so this lesson is about using it, not writing it.
- `cicd-pipe-rollback`: a rollback as a revert through the pipeline. This lesson is about deciding to roll
  back; the revert itself is taught there.
- `ospf-convergence-max-metric-frr` and `bgp-policy-communities-customer-signaling-frr` (optional): OSPF's
  stub-router mode and BGP's well-known communities in depth, in the Networking area.
- Assumed from basic routing: what an OSPF adjacency and a link cost are, and that BGP picks one best path when
  it knows several. The commands are explained here.

## The big picture

CHG-1001 is approved: move `core2`'s uplink to a new port and restart its routing software. priya has
accepted the risk, and the change has a window, a time when a problem hurts the fewest customers. The
picture below is the whole lesson; each section after it takes one part.

```mermaid
flowchart LR
  P["plan<br/>(the approved request)"] --> PC["pre-check<br/>snapshot of 'before'"]
  PC --> G{"go /<br/>no-go"}
  G -->|no-go| X["stop: fix what was<br/>already wrong first"]
  G -->|go| D["drain<br/>and wait"]
  D --> I["implement"]
  I --> V{"verify:<br/>trigger crossed?"}
  V -->|yes| RB["roll back"]
  V -->|no| R["restore<br/>the drain"]
  RB --> PO["post-check<br/>against the snapshot"]
  R --> PO
  PO --> C["close: done,<br/>rolled back or failed"]
```

```show
title: "Who does what in CHG-1001's window"
text: "The people and systems in the window, step by step. Most of the work is checking, not changing."
simplifies: "The window as the labs run it; rows are who acts, columns are the window's steps in order. No values from a run here."
scene:
  type: lanes
  from: "labs/ops-change/window/series.yaml; the change form (configs-src/window/tracker)"
  lanes: [{me: you}, {sam: sam}, {priya: priya}, {pipe: pipeline}, {net: network}]
  slots: [{plan: plan}, {pre: pre-check}, {go: go}, {work: implement}, {ver: verify}, {post: post-check}, {close: close}]
simulate:
  - caption: "The plan is the approved request: what will be done, in what order, the rollback trigger and the way back. Nothing is touched yet."
    pins: {now: plan}
    mark: {me.plan: {text: read the plan, tone: info}, priya.plan: {text: approved it, tone: ok}}
  - caption: "The pre-check records how the network is right now: sessions, routes, the customer probes. That snapshot is what 'back to normal' will mean later."
    pins: {now: pre}
    mark: {me.pre: {text: run the pre-check, tone: info}, net.pre: {text: snapshot taken, tone: ok}}
  - caption: "Go or no-go: start only if the pre-check is clean and the window is open. sam is told the work is starting."
    pins: {now: go}
    mark: {me.go: {text: call go, tone: ok}, sam.go: {text: told, tone: info}}
  - caption: "Implement: drain the router, wait for the traffic to move, do the work, restore. The merged change goes out through the pipeline."
    pins: {now: work}
    mark: {me.work: {text: drain and work, tone: warn}, pipe.work: {text: deploys the change, tone: info}, net.work: {text: traffic moved, tone: warn}}
  - caption: "Verify, all the way through: is the rollback trigger crossed? If it is, the way out is the rollback, through the pipeline."
    pins: {now: ver}
    mark: {me.ver: {text: watch the trigger, tone: warn}, net.ver: {text: probes measured, tone: info}}
  - caption: "The post-check runs the pre-check again and compares. The only difference should be the intended change."
    pins: {now: post}
    mark: {me.post: {text: compare snapshots, tone: info}, net.post: {text: as before + change, tone: ok}}
  - caption: "Close: the request gets its outcome and the evidence, and priya hears how it went."
    pins: {now: close}
    mark: {me.close: {text: record the outcome, tone: ok}, priya.close: {text: told, tone: info}}
```

## Concepts for this lesson

- **Pre-check.** A set of measurements taken just before the work: what is up, what is reachable, what the
  customers see. Saved as a **snapshot**.
- **Post-check.** The same measurements after the work, compared with the snapshot.
- **Go / no-go.** The decision, just before the work, whether to start at all.
- **Rollback trigger.** A condition, measurable and written before the change, that means "undo it now".
- **Rollback.** Undoing the change, back to the pre-check state. **Fixing forward** means making a further
  change to repair the first one instead.
- **Drain.** Moving traffic off a device before working on it, while it still forwards, so that taking it
  down later loses nothing.
- **Open Shortest Path First (OSPF) stub router, max-metric.** A router telling its OSPF neighbors "don't
  send transit traffic through me", by advertising its links at the highest cost.
- **Border Gateway Protocol (BGP) graceful shutdown.** A router marking its routes with a community, a tag on a
  route, that tells its peers to prefer any other path. A peer in another network is an external BGP (eBGP)
  peer; one inside the same network is an internal BGP (iBGP) peer.
- **Restore.** Undoing the drain once the work is done.
- **Lockout.** A change that cuts the path you use to reach the router you are changing.
- **Confirmed commit.** A change that undoes itself unless it is confirmed within a timeout.
- **Maintenance notice.** The message that announces a window: yours to the people who depend on you, or a
  provider's to you.

## Plan, pre-check and go or no-go

The plan is the approved change request, read again at the start of the window, not remembered. It says
what will be done in what order, and it carries the two things the window can't do without: the
**rollback trigger** and the **rollback plan**.

The **pre-check** answers one question: is the network healthy now, before I touch it? It runs the same
script every time and saves the answer as a snapshot. For Copperleaf the script records the BGP sessions on
both edges, the OSPF neighbors of both cores, the routes that matter, and what `cust1`'s and `cust2`'s probes
measure. `ntest-check-prepost` shows how such a script is written; in this module you only run one.

The snapshot does two jobs. It lets you start from a known state, and it defines what "back to normal" will
mean at the end. Without it, after a rollback, nobody can say whether a session that is down was down
before. SP 800-53's CM-3 notes that auditing changes "includes activities before and after changes are made",
and this is the before.

```show
title: "A pre-check, as edge1 sees its neighbors"
text: "Two of the pre-check's questions, asked on edge1: are its OSPF neighbors, core1 and edge2, Full, and how does edge1 reach the two web LANs?"
simplifies: "Columns trimmed: the retransmit and request counters left out."
scene: {type: terminal, host: "edge1", prompt: "edge1#", from: "captured: chg-window-drain, PYITE run 2026-12-25"}
simulate:
  - caption: "First question: who are edge1's OSPF neighbors? core1 (10.255.0.3) and edge2 (10.255.0.2), both Full: they have exchanged their databases. The dash means a point-to-point link, with no designated router."
    run:
      cmd: show ip ospf neighbor
      out: |
        Neighbor ID     Pri State           Up Time         Dead Time Address         Interface
        10.255.0.3        1 Full/-          8m10s              3.237s 10.0.0.1        eth3:10.0.0.0
        10.255.0.2        1 Full/-          8m08s              3.812s 10.0.0.7        eth4:10.0.0.6
      hl: {"Full/-": ok}
  - caption: "Second question: how does edge1 reach web1's LAN? Through core1 (eth3), at metric 20."
    run:
      cmd: show ip route 198.51.100.0/26
      out: |
        Routing entry for 198.51.100.0/26
          Known via "ospf", distance 110, metric 20, best
          * 10.0.0.1, via eth3, weight 1
      hl: {"* 10.0.0.1, via eth3": ok}
  - caption: "And web2's LAN, behind core2: also through core1, at metric 30, one hop more."
    run:
      cmd: show ip route 198.51.100.64/26
      out: |
        Routing entry for 198.51.100.64/26
          Known via "ospf", distance 110, metric 30, best
          * 10.0.0.1, via eth3, weight 1
      hl: {"metric 30, best": info}
  - caption: "That is part of the snapshot's 'before': two neighbors Full, a route to each web LAN. After the work, the post-check must show the same."
    run:
      hl: {"metric 30, best": info}
```

Then comes the **go or no-go**. Go only if the pre-check is clean, the window is open, and the people the plan
names are reachable. The hard case is a pre-check that finds something already wrong. Starting anyway
mixes two problems: if customers complain later, nobody can tell whether the change or the old fault caused
it, and the rollback won't fix the old fault. So **a pre-existing fault is a no-go**. Fix it as its own
ticket, then run the pre-check again. `chg-window-precheck` gives you exactly that choice.

```quiz
question: "The pre-check shows isp2's BGP session to edge2 down. The change only touches core2. What should happen?"
choices:
  - text: "No-go: fix the session under its own ticket, run the pre-check again, then start"
    correct: true
    why: "With edge2's provider down, the shop has only one way out; working on core2 now adds risk, and any problem later would mix two causes."
  - text: "Go: the change doesn't touch edge2, so the session doesn't matter"
    why: "The blast radius is about what the change could hurt; a fault already present changes how much a mistake would hurt, and blurs the post-check."
  - text: "Go, and fix the session during the window too"
    why: "That is a second, unreviewed change inside the first one's window."
```

## The rollback trigger: deciding before you start

Here is the hardest part of a window, and it happens in the review, not in the window. When something
looks wrong halfway through, people under pressure argue: is it really the change, can we fix it quickly,
let's give it a minute. A **rollback trigger** ends that argument before it starts. It is a condition
written into the change request, agreed in the review, that means "undo it now", without a discussion.

A useful trigger has three parts: **a metric** the lab really measures, **a threshold**, and **a
duration**, the stretch of time the metric is read over. For example:

> Roll back if the customer probe loss is over 5 % for 30 s, or any BGP session to an ISP goes down.

The first half watches what customers see. The second half watches a cause that is known to hurt, even
before customers notice. "Roll back if things look bad" is not a trigger: nobody can say when it fired.

The numbers have to fit the measurement. Copperleaf's customers probe once a second, so 30 s holds about 30
probes, and one lost probe is 3.3 % of them. A threshold of 1 % would fire on every single loss; at 5 % one
stray loss passes, and a second one inside the same 30 s (6.7 %) fires. A higher threshold or a longer
duration lets more pass, and pays for it with customers who suffer longer before anyone acts. That is a
choice to make in the review.

In `chg-window-request`, sam's review asks for a trigger that can be measured, and the lab's check reads
it: it must name a metric the lab has and a threshold.

```show
title: "A rollback trigger, read by its parts"
text: "The example trigger from the text: the one Copperleaf writes on every change on the edges, as CHG-1002 records it."
simplifies: "One trigger with two conditions, its wording shortened; the numbers are what this team agreed in review, not a standard."
scene: {type: table, from: "the team's usual trigger: tracker-seed/chg-1002.md, Rollback trigger"}
tables:
  "rollback trigger":
    columns: [condition, metric, threshold, for how long]
    rows:
      - [customers, probe loss from cust1/cust2, over 5 %, 30 s]
      - [providers, BGP sessions to isp1/isp2, any one down, at once]
simulate:
  - caption: "The first condition watches what customers see: the probes that cust1 and cust2 run against the shop all the time."
    mark: {"rollback trigger": {customers: {metric: info}}}
  - caption: "A threshold and a duration together: loss over 5 %, measured over 30 s. At one probe a second, each reading rests on about 30 probes per customer."
    mark: {"rollback trigger": {customers: {threshold: warn, for how long: warn}}}
  - caption: "The second watches a known cause: a provider session down. That fires at once, before the customers' numbers move."
    mark: {"rollback trigger": {customers: null, providers: bad}}
```

```quiz
question: "Which of these is a rollback trigger the window can act on?"
choices:
  - text: "Roll back if the probe from cust1 loses more than 5 % for 30 s"
    correct: true
    why: "It names a metric the lab measures, a threshold and a duration, so anyone can tell when it fired."
  - text: "Roll back if customers complain"
    why: "A complaint comes late and isn't measured; by the time it arrives the window may be over."
  - text: "Roll back if sam thinks it isn't working"
    why: "That puts the argument back into the window, which is what a trigger is for avoiding."
```

## Draining a router first: OSPF max-metric

The quickest way to do CHG-1001 would be to restart `core2` and let OSPF sort it out. OSPF would: after
its dead interval, `edge2` would notice `core2` is gone and recompute. But until then, `edge2` keeps sending
its traffic for `web1` to a router that isn't there, and that traffic is lost. A **drain** moves the traffic
first, while `core2` still forwards, so that by the time it goes down nothing is using it.

OSPF has a standard way to do that, the **stub router** advertisement of Request for Comments (RFC) 6987.
Its goal, in its own words: "not to use a specific router as a transit point but to still route to it". One
use it names is "Graceful introduction and removal of the router to/from the network".

The router keeps
every adjacency up and re-advertises its own Router Link-State Advertisement (LSA) with the cost of every
link that other routers would cross, the non-stub links, set to MaxLinkMetric, "the 16-bit binary value of
all ones: 0xffff", 65535. Every other router runs its shortest-path calculation again, and paths through
`core2` now cost so much that they lose to any other. `core2`'s own addresses, stub links, keep their cost,
so you can still log in to it.

Why raise the costs instead of simply withdrawing the router? The RFC answers that directly. Flushing the
router's Router-LSA from the domain would keep traffic away from it, but then "other routers will not be able to
use links to router X", so its own addresses would be unreachable too. Raising every transit link to the maximum
solves both problems at once ([RFC 6987 §2](https://www.rfc-editor.org/rfc/rfc6987.html#section-2)), and the abstract
calls the result a "backward-compatible technique": the other routers need no new feature to honor it.

In FRRouting (FRR), the routing software on Copperleaf's routers, the command is given in the `router ospf`
section:

```text
max-metric router-lsa administrative
```

| Part | Meaning |
|---|---|
| `max-metric` | advertise this router's transit links at the maximum metric |
| `router-lsa` | in this router's own Router-LSA, the one that lists its links |
| `administrative` | turned on by hand, and left on until someone turns it off |

FRR's documentation describes the effect: other routers "will avoid calculating transit paths through the
router while still being able to reach networks through the router". It also lists two timed forms,
`on-startup` (for a number of seconds after the routing process starts) and `on-shutdown` (for a number of
seconds before it stops). And it warns about the administrative form: if the configuration is saved, the
command is saved too, and after a restart it "will then take effect until manually deconfigured". A drain
you forget to undo is still a drain, so the plan's last step is always the restore: `no max-metric
router-lsa administrative`.

```show
title: "core2 drains: what edge2 sees"
text: "max-metric on core2, read on its neighbor edge2: core2's Router-LSA, the routes to the two web LANs, and core2's own address."
simplifies: "Output trimmed: LSA headers, link data lines and timers left out, and core2's two link subnets (stub links at cost 10, like web2's LAN)."
scene:
  - {type: terminal, id: c2, host: "core2", prompt: "core2(config-router)#", from: "captured: chg-window-drain, PYITE run 2026-12-25"}
  - {type: terminal, id: e2, host: "edge2", prompt: "edge2#", from: "captured: chg-window-drain, PYITE run 2026-12-25"}
simulate:
  - caption: "Before the drain, edge2 reaches web1's LAN through core2 (eth5), at metric 30."
    run:
      e2:
        cmd: show ip route 198.51.100.0/26
        out: |
          Routing entry for 198.51.100.0/26
            Known via "ospf", distance 110, metric 30, best
            * 10.0.0.3, via eth5, weight 1
        hl: {"* 10.0.0.3, via eth5": info}
  - caption: "On core2, inside router ospf: turn the stub-router advertisement on. FRR prints nothing; show ip ospf confirms it is on, with no end time."
    run:
      c2:
        cmd: max-metric router-lsa administrative
        out: |
          Originating stub / maximum-distance Router-LSA
            Administratively activated (indefinitely)
        hl: {"Administratively activated (indefinitely)": warn}
  - caption: "core2 floods a new Router-LSA. On edge2 its two links to other routers, the ones traffic crosses, now cost 65535 each."
    run:
      e2:
        cmd: show ip ospf database router 10.255.0.4
        out: |
          Link connected to: Stub Network
           (Link ID) Net: 10.255.0.4
             TOS 0 Metric: 0
          Link connected to: another Router (point-to-point)
           (Link ID) Neighboring Router ID: 10.255.0.3
             TOS 0 Metric: 65535
          Link connected to: Stub Network
           (Link ID) Net: 198.51.100.64
             TOS 0 Metric: 10
          Link connected to: another Router (point-to-point)
           (Link ID) Neighboring Router ID: 10.255.0.2
             TOS 0 Metric: 65535
        hl: {"TOS 0 Metric: 65535": warn}
  - caption: "Its stub links keep their costs: its loopback 10.255.0.4 (0) and web2's LAN (10). The router is out of the path, not out of reach."
    run:
      e2:
        hl: {"Net: 198.51.100.64": ok, "Net: 10.255.0.4": ok}
  - caption: "edge2's route to web1's LAN now goes through edge1 (eth4), at metric 120 over the cost-100 edge link. Before the drain it went through core2."
    run:
      e2:
        cmd: show ip route 198.51.100.0/26
        out: |
          Routing entry for 198.51.100.0/26
            Known via "ospf", distance 110, metric 120, best
            * 10.0.0.6, via eth4, weight 1
        hl: {"* 10.0.0.6, via eth4": ok}
  - caption: "web2's LAN is a stub of core2 and core2 is its only gateway: that route stays on core2, at metric 20. Only transit moved."
    run:
      e2:
        cmd: show ip route 198.51.100.64/26
        out: |
          Routing entry for 198.51.100.64/26
            Known via "ospf", distance 110, metric 20, best
            * 10.0.0.3, via eth5, weight 1
        hl: {"metric 20, best": info}
  - caption: "core2's own loopback is still reached directly, through eth5 at metric 10: you can still log in to do the work."
    run:
      e2:
        cmd: show ip route 10.255.0.4/32
        out: |
          Routing entry for 10.255.0.4/32
            Known via "ospf", distance 110, metric 10, best
            * 10.0.0.3, via eth5, weight 1
        hl: {"via eth5": ok}
  - caption: "And the adjacency never dropped: core2 (10.255.0.4) is still Full. Nothing was torn down; the traffic simply chose the other way."
    run:
      e2:
        cmd: show ip ospf neighbor
        out: |
          Neighbor ID     Pri State           Up Time         Dead Time Address         Interface
          10.255.0.1        1 Full/-          13m14s             3.601s 10.0.0.6        eth4:10.0.0.7
          10.255.0.4        1 Full/-          9m26s              3.223s 10.0.0.3        eth5:10.0.0.2
        hl: {"10.255.0.4        1 Full/-": ok}
```

<details class="deeper"><summary>Going deeper: from RFC 3137 to RFC 6987, and OSPFv3's R-bit</summary>

The stub-router trick is older than its current RFC. RFC 3137 described it first; RFC 6987 "obsoletes [RFC
3137]" and, besides editorial changes, defines the constant MaxLinkMetric "to eliminate any confusion about the
interpretation of LSInfinity", the older name for the same all-ones value. It also adds OSPFv3, the IPv6
version: there, "the R-bit provides an indication of whether a router is active and should be used for transit
traffic", and RFC 6987 notes that clearing the R-bit "will consistently result in the router not being used for
transit". That is a harder drain than max-metric, which still lets a router carry traffic when it is the only
way left, as the text after these folds shows.

</details>

<details class="deeper"><summary>Going deeper: max-metric's timed forms</summary>

The administrative form is the one a change window wants, because it stays until someone removes it. FRR's
two timed forms solve other problems. `max-metric router-lsa on-startup` (5 to 86,400 seconds) keeps a router
that has just booted out of transit for a while, so it isn't used as a path before it is ready; RFC 6987's
first use case is a router in "a critical condition", short of memory or still building its routing table.
`max-metric router-lsa on-shutdown` (5 to 100 seconds) advertises the maximum metric for a short time before
the OSPF process stops, so neighbors move away before the router disappears. Neither replaces the window's
drain: they are about the router's own start and stop, not about the minutes of work in between.

</details>

A cost of 65535 is high but not unreachable. If the link between `edge1` and `edge2` failed during the work,
`edge2`'s only path left to `web1` would be through `core2` again, and OSPF would use it.
`ospf-convergence-max-metric-frr` shows that case.

The RFC stresses the limit itself: the technique "provides real benefits in networks designed with at
least some level of redundancy", and without it, traffic "may still be routed through" the stub router ([RFC
6987 §1](https://www.rfc-editor.org/rfc/rfc6987.html#section-1)). A drain can only move traffic to a path that
exists, which is why the pre-check confirms the other paths are up before the drain starts.

```quiz
question: "core2 is in max-metric. From edge1, an engineer can still ping core2's loopback. Is the drain broken?"
choices:
  - text: "No: stub links such as the loopback keep their cost, so the router stays reachable while transit avoids it"
    correct: true
    why: "RFC 6987 raises only the non-stub links; the point is to stop transit through the router, not to cut it off."
  - text: "Yes: a drained router should not be reachable at all"
    why: "Then nobody could log in to do the work. Reachability of the router itself is part of the design."
  - text: "Yes: max-metric should have brought the OSPF adjacencies down"
    why: "The adjacencies stay Full; that is what lets core2 keep forwarding while traffic moves away."
```

## Draining a router first: BGP graceful shutdown

The edges are drained differently, because traffic chooses between them with BGP, not OSPF. Taking `edge1`'s
session to its provider down abruptly has the same problem as rebooting `core2`: routers that used the path
through `edge1` lose it before they have learned another. RFC 8326, Graceful BGP Session Shutdown,
"standardizes a new well-known BGP community, GRACEFUL_SHUTDOWN", value 65535:0. A **community** is a tag on
a route that the receiving router's policy can act on.

The problem had been written down seven years before RFC 8326, in RFC 6198, "Requirements for the Graceful Shutdown of BGP
Sessions". It describes what happens without it: "When a BGP session is taken down, BGP behaves as if there were a
sudden link or router failure and withdraws the prefixes learned over that session, which may trigger traffic
loss." BGP had no way to say that a prefix "will soon be unreachable" ([RFC 6198
§1](https://www.rfc-editor.org/rfc/rfc6198.html#section-1)). RFC 8326 set out to meet those requirements "as best
possible without changing BGP", with a well-known community and operational procedures around it ([RFC 8326
§1](https://www.rfc-editor.org/rfc/rfc8326.html#section-1)).

The idea is to keep the routes but make them unattractive, so the old path is used "until alternate ones are
learned" and routers "always have a valid route available during the convergence process". RFC 8326 gives
each side a job:

- **The router being drained (the initiator, §4.2)** tags the routes it sends over the session with
  GRACEFUL_SHUTDOWN. It also tags the routes it receives over that session and sets their LOCAL_PREF, BGP's
  preference within one network, to a low value, so it stops preferring them itself.
- **The receiver (§4.1)**, at the other end, applies an inbound policy that matches the community and
  "sets the LOCAL_PREF attribute of the paths tagged with the GRACEFUL_SHUTDOWN community to a low value".
  The RFC's recommended value: "The RECOMMENDED value is 0."

In FRR the initiator's side is one command, in the `router bgp` section (or for all of BGP, at the top level):

```text
bgp graceful-shutdown
```

FRR's documentation says it works "by re-announcing routes to eBGP peers with the GRACEFUL_SHUTDOWN community
included", and the receiver part "happens automatically on a receiver running FRR; with other routing
protocol stacks, an inbound policy may have to be configured". It adds that FRR also announces "a LOCAL_PREF
of 0 to iBGP peers", the other routers inside the same network.

Like max-metric, it survives a restart if
saved, until it is "explicitly disabled" with `no bgp graceful-shutdown`. A real provider must support the
community for any of this to work; FRR's documentation says so in its list of well-known communities.

```show
title: "edge1 drains with graceful shutdown"
text: "Copperleaf, AS 64500, announces the shop's prefix 198.51.100.0/24 to isp1 (AS 64511) through edge1 and to isp2 (AS 64512) through edge2; isp1 and isp2 peer with each other. In chg-window-standard the edge-drain workflow drains edge1 for isp1's maintenance, then restores it."
simplifies: "Output trimmed: versions, Last update times and peer lists left out; in show bgp summary, the message and queue counters; of edge1's configuration, only the router bgp lines above its neighbors. The workflow also sets OSPF max-metric on edge1; this card follows the BGP half."
scene:
  - {type: terminal, id: isp, host: "isp1", prompt: "isp1#", from: "captured: chg-window-standard, PYITE run 2026-12-25"}
  - {type: terminal, id: e1, host: "edge1", prompt: "edge1#", from: "captured: chg-window-standard, PYITE run 2026-12-25"}
simulate:
  - caption: "Before: isp1 has two paths to the shop, straight from edge1 and through isp2. edge1's is best, because its AS path is shorter."
    run:
      isp:
        cmd: show bgp ipv4 unicast 198.51.100.0/24
        out: |
          Paths: (2 available, best #1, table default)
            64500
              100.64.1.1 from 100.64.1.1 (10.255.0.1)
                Origin IGP, metric 0, valid, external, best (AS Path)
            64512 64500
              100.64.0.1 from 100.64.0.1 (10.255.1.2)
                Origin IGP, valid, external
        hl: {"best (AS Path)": info}
  - caption: "The drain on edge1 is one line inside router bgp 64500, typed by the workflow. FRR prints nothing when it is entered; the running configuration shows it."
    run:
      e1:
        cmd: show running-config bgpd
        out: |
          router bgp 64500
           bgp router-id 10.255.0.1
           bgp log-neighbor-changes
           bgp graceful-shutdown
        hl: {"bgp graceful-shutdown": warn}
  - caption: "isp1 received edge1's route again, now with the community. isp1's inbound policy matched it and set LOCAL_PREF 0, and the path through isp2 became best."
    run:
      isp:
        cmd: show bgp ipv4 unicast 198.51.100.0/24
        out: |
          Paths: (2 available, best #1, table default)
            64512 64500
              100.64.0.1 from 100.64.0.1 (10.255.1.2)
                Origin IGP, valid, external, best (Local Pref)
            64500
              100.64.1.1 from 100.64.1.1 (10.255.0.1)
                Origin IGP, metric 0, localpref 0, valid, external
                Community: graceful-shutdown
        hl: {"best (Local Pref)": ok, "localpref 0": warn, "Community: graceful-shutdown": warn}
  - caption: "The other direction: edge1 tagged the route it learns from isp1 and set it to LOCAL_PREF 0 too, so it now sends outbound traffic through edge2 and isp2."
    run:
      e1:
        cmd: show bgp ipv4 unicast 203.0.113.0/24
        out: |
          Paths: (2 available, best #1, table default)
            64512 64511
              10.255.0.2 from 10.255.0.2 (10.255.0.2)
                Origin IGP, localpref 100, valid, internal, best (Local Pref)
            64511
              100.64.1.0 from 100.64.1.0 (10.255.1.1)
                Origin IGP, metric 0, localpref 0, valid, external
                Community: graceful-shutdown
        hl: {"internal, best (Local Pref)": ok, "localpref 0": warn}
  - caption: "Both directions moved, and isp1's sessions stayed up the whole time. Now edge1's session can drop during isp1's work without losing a path."
    run:
      isp:
        cmd: show bgp summary
        out: |
          Neighbor        V         AS  Up/Down State/PfxRcd   PfxSnt Desc
          100.64.0.1      4      64512 00:16:41            2        3 isp2
          100.64.1.1      4      64500 00:16:50            1        3 Copperleaf edge1
        hl: {"00:16:50": ok}
  - caption: "After the restore (the workflow's no bgp graceful-shutdown), isp1 went back to edge1's path: without LOCAL_PREF 0, the shorter AS path wins again."
    run:
      isp:
        cmd: show bgp ipv4 unicast 198.51.100.0/24
        out: |
          Paths: (2 available, best #1, table default)
            64500
              100.64.1.1 from 100.64.1.1 (10.255.0.1)
                Origin IGP, metric 0, valid, external, best (AS Path)
            64512 64500
              100.64.0.1 from 100.64.0.1 (10.255.1.2)
                Origin IGP, valid, external
        hl: {"best (AS Path)": ok}
```

The last step is worth remembering. Here the restore moved the traffic back by itself, and the reason is in
the output: edge1's path has the shorter AS path, the list of networks a route has crossed, so once the
LOCAL_PREF 0 is gone it wins again. In the lab's run every path came back as the pre-check had it. That is
BGP's path selection at work, not something a restore promises. Had the two paths tied on everything that came
before, FRR would have kept the one it already used, and the traffic would have stayed on `isp2`. The
post-check has to know which differences are harmless and which are not.

<details class="deeper"><summary>Going deeper: why a tie keeps the old path</summary>

FRR picks a best path by comparing two at a time down a fixed list: weight, local preference, locally
originated, AS path length, origin, MED, external over internal, IGP cost to the next hop, then a few
tie-breakers.

One of them, step 10 in FRR's "Route Selection" list, is the "Already-selected external check":
"Where both routes were received from eBGP peers, then prefer the route which is already selected." It exists
to stop needless flapping between two equally good external paths. After a drain, the path through the other
provider is the one already selected, so a restored path that only ties with it doesn't take its traffic
back. FRR's `bgp bestpath compare-routerid` skips that check and breaks the tie on router ID instead. At
Copperleaf no tie arises for the shop's prefix: isp1 sees AS path `64500` from edge1 against `64512 64500`
through isp2, and the shorter one wins at step 4.

</details>

<details class="deeper"><summary>Going deeper: graceful shutdown seen from the provider's side</summary>

The community is a request to a neighbor: please prefer another path to these routes. A neighbor could make the
same request for reasons that have nothing to do with maintenance. RFC 8326's security considerations say so:
"The neighbor could abuse the technique and do inbound traffic engineering", steering traffic away from one
link by declaring its routes about to go away. Its advice to a provider that doesn't want that: it "SHOULD
monitor the use of the graceful shutdown community". The isp1 router in these labs honors the community
through an explicit route-map, `FROM-COPPERLEAF`, which matches `graceful-shutdown` and sets local preference
0, as RFC 8326 §4.1 describes, so the receiving policy is visible in its configuration.

</details>

```quiz
question: "edge1 runs bgp graceful-shutdown. Its provider runs a router that ignores the GRACEFUL_SHUTDOWN community and has no inbound policy for it. What happens to traffic from the Internet to the shop?"
choices:
  - text: "The provider keeps preferring the path through edge1, because nothing on its side lowers that path's preference"
    correct: true
    why: "The receiver's inbound policy is what lowers LOCAL_PREF; FRR does it by itself, other routers may need it configured."
  - text: "It moves to edge2 anyway, because the community withdraws the route"
    why: "Graceful shutdown keeps the routes; they are only tagged. Without the receiver acting on the tag, nothing changes there."
  - text: "It stops, because the session is shut down at once"
    why: "The command doesn't shut the session down; it re-announces the routes with the community and leaves the session up."
```

## Wait for the drain to settle

A drain is a request to the rest of the network: please use another path. The rest of the network needs
time to act on it. The new LSA or the re-announced routes must reach every router, each must recompute,
and each must install the new path. Only then is the traffic really gone from the router you are about to
work on.

RFC 8326 writes the wait into the procedure (§4.2): before it shuts the session down, the initiator waits
for its routes to be re-announced over the external session and for BGP to converge on the border routers
at both ends.

A drain applied and the router rebooted straight away is not a drain. The
reboot arrives before the other routers have moved, so they are still sending traffic to it, and they find
out the hard way, when their timers expire. That is exactly the loss the drain was meant to prevent.

How do you know it has settled? Not by the clock, but by looking where the traffic decides:

- on the neighbors, the route table shows the other path as best, as edge2's did when its route to web1's LAN moved to `edge1`;
- on the drained router, its interfaces stop carrying transit traffic;
- the customer probes stay clean throughout.

Only when all three agree does the work start. `chg-window-drain` runs the same maintenance with and without a drain
and lets you compare what the probes measured; each run waits for the network to settle before the work starts.

```show
title: "Drain, wait, work, against drain and reboot at once"
text: "The same maintenance on core2, two ways. The difference is one step: waiting until the other routers have moved."
simplifies: "The order of events only; chg-window-drain measures what the probes lose each way."
scene:
  type: lanes
  from: "RFC 8326 §1 and §4.2; RFC 6987 §1; FRR 10.4 ospfd documentation"
  lanes: [{ok: "drain + wait"}, {bad: "reboot at once"}]
  slots: [{drain: drain sent}, {move: neighbors move}, {work: core2 goes down}, {after: traffic}]
simulate:
  - caption: "Both start the same way: core2 floods its max-metric Router-LSA, and it keeps forwarding."
    pins: {now: drain}
    mark: {ok.drain: {text: LSA flooded, tone: info}, bad.drain: {text: LSA flooded, tone: info}}
  - caption: "Top row: wait until the neighbors show the other path as best. Bottom row: core2 is rebooted at once, before anyone has moved."
    pins: {now: move}
    mark: {ok.move: {text: other path is best, tone: ok}, bad.move: {text: not yet, tone: warn}}
  - caption: "core2 goes down. In the top row nothing uses it any more. In the bottom row the neighbors are still sending traffic to it."
    pins: {now: work}
    mark: {ok.work: {text: nothing uses it, tone: ok}, bad.work: {text: still in use, tone: bad}}
  - caption: "Top row: no traffic was sent into a dead router. Bottom row: traffic is lost until the neighbors' timers notice core2 is gone."
    pins: {now: after}
    mark: {ok.after: {text: nothing lost, tone: ok}, bad.after: {text: lost until timeout, tone: bad}}
```

```quiz
question: "An engineer applies max-metric on core2 and, a moment later, runs the restart. The probes lose traffic. Why didn't the drain help?"
choices:
  - text: "The other routers hadn't moved yet: the restart came before they recomputed, so they were still sending traffic to core2"
    correct: true
    why: "A drain moves traffic only once the rest of the network has acted on it; the work has to wait until it has."
  - text: "max-metric doesn't work during a restart"
    why: "It works the same; the problem is the timing, not the feature."
  - text: "The restart cleared the max-metric setting"
    why: "Even a cleared setting wouldn't explain loss that started before the neighbors had moved."
```

## Don't cut off your own way in: lockout and confirmed commit

Some changes break the path you are using to make them. A filter that drops your own SSH session, a routing
change on the link your session crosses, the wrong port shut: the router accepts the command, your terminal
freezes, and the only way back is someone at the console. For `core2` that means a drive to Millbrook, the
second server room, which NetBox lists as 12 km away. Every minute of that drive is inside the window, with the
change half done.

There are two defenses, and they work best together.

**A management path the change can't touch.** Copperleaf's routers have their management address on the ops
local area network (LAN), `eth1`, which NetBox marks as management only. The lab's start-up script for the routers says why it is
built that way: the address is "set in the Linux kernel, not in FRR", "not in OSPF, never routed", like "a
management port the routing configuration never touches: a bad deploy can't cut the pipeline or ctl off".

So a mistake in `core2`'s OSPF or BGP can isolate `core2` from the shop, but not from you. A change to the
management path itself is the dangerous kind, and deserves its own plan.

**A change that undoes itself unless you confirm it.** NETCONF, the network configuration protocol of RFC 6241,
has a **confirmed commit** (§8.4). To commit is to make a set of changes the running configuration. You commit with a timeout; the new configuration runs; you check that you
can still reach the router and that it does what you meant; then you send a second, confirming commit.

If you don't, the router reverts on its own: "A confirmed <commit> operation MUST be reverted if a confirming commit
is not issued within the timeout period", 600 seconds unless you set `<confirm-timeout>`. And if the session
that made the change is cut, the server "MUST restore the configuration to its state before the confirmed
commit was issued". A change that locks you out puts itself back.

Operators had asked for this kind of safety long before: "A mechanism to dump and restore configurations is a
primitive operation needed by operators", a 2002 workshop's report says ([RFC 3535
§3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)).

Does FRR offer a confirmed commit? Not in the command-line interface (CLI) these labs use. FRR 10.4's user
documentation lists a `--tcli` start-up option, "Enable the transactional CLI mode", and describes no
confirmed commit. Its developer guide says the transactional CLI's `commit` takes only `force` and a comment,
that "Currently `vtysh` doesn't support any of these new commands", and that `--tcli` is for developers. In
`vtysh`'s ordinary configuration mode, a line changes the running router as soon as it is entered, as the
drain cards above show. So on Copperleaf's FRR routers the safety net is the separate management path, small
steps, and a rollback plan through the pipeline.

```show
title: "A change that cuts the session: plain apply against confirmed commit"
text: "The same mistaken change twice: once applied the way vtysh applies it, once as a NETCONF confirmed commit."
simplifies: "The order of events only; 600 s is RFC 6241's default timeout. FRR's vtysh, used in these labs, has no confirmed commit."
scene:
  type: lanes
  from: "RFC 6241 §8.4; FRR 10.4 docs and developer guide (transactional CLI)"
  lanes: [{plain: plain apply}, {conf: confirmed commit}]
  slots: [{apply: change applied}, {cut: session cut}, {wait: no confirm}, {end: result}]
simulate:
  - caption: "Both apply a change that, by mistake, breaks the path the engineer's session uses."
    pins: {now: apply}
    mark: {plain.apply: {text: applied at once, tone: info}, conf.apply: {text: "commit, timeout 600 s", tone: info}}
  - caption: "The session freezes. The router is still running the change."
    pins: {now: cut}
    mark: {plain.cut: {text: session lost, tone: bad}, conf.cut: {text: session lost, tone: bad}}
  - caption: "No confirming commit can arrive. With a confirmed commit, the session that made it has ended, so the server restores the old configuration; it would also at the timeout."
    pins: {now: wait}
    mark: {plain.wait: {text: nothing happens, tone: bad}, conf.wait: {text: server restores, tone: ok}}
  - caption: "Plain apply: someone goes to the console. Confirmed commit: the router is back at its old configuration, and the session can be opened again."
    pins: {now: end}
    mark: {plain.end: {text: drive to the console, tone: bad}, conf.end: {text: old config back, tone: ok}}
```

<details class="deeper"><summary>Going deeper: FRR's transactional CLI, and why it isn't used here</summary>

FRR is converting its daemons' commands to a new "northbound" model, and the transactional CLI is how that
model shows up at the command line: changes are collected, then applied with `commit`. FRR's developer guide is
plain about its state. It advises that "starting a daemon
with the transactional CLI is not advisable unless all of its commands have already been converted", says that
commands not yet converted "will change the running configuration directly", and that `--tcli` "should be used
only by developers until the northbound retrofitting process is complete".

Copperleaf's pipeline gets part of
the whole-configuration benefit another way: `netapply` on each router dry-runs the new `frr.conf` with
`vtysh --dryrun` and FRR's `frr-reload.py --test`, then applies only the difference.

</details>

<details class="deeper"><summary>Going deeper: where the confirmed commit came from</summary>

The confirmed commit first appeared as version 1.0 in RFC 4741, the original NETCONF by Rob Enns, in December 2006.
RFC 6241 (June 2011) is version 1.1, which added a way to cancel a pending confirmed commit and to let it outlive
the session that made it ([RFC 6241 §8.4.1](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4.1)).

</details>

```quiz
question: "An engineer makes a NETCONF confirmed commit with a 120 s timeout. The change cuts the very session that sent it. What does RFC 6241 say happens?"
choices:
  - text: "The router restores the configuration it had before the confirmed commit, because the session that issued it ended before the confirm"
    correct: true
    why: "§8.4.1: if that session is terminated for any reason before the timeout, the server must restore the earlier configuration; it also reverts when the timeout passes with no confirm."
  - text: "Nothing: the change stays until someone reaches the console and removes it"
    why: "That is a plain apply. The confirmed commit exists so that a change which cuts you off puts itself back."
  - text: "The router keeps the change, because a commit is final once applied"
    why: "A confirmed commit is provisional until the confirming commit arrives."
```

## Rolling back: who decides, and why not fix forward

Suppose the trigger fires. In `chg-window-rollback`, a second change, a BGP policy tweak on `edge1`, passes
its pre-check and then breaks part of the shop's traffic, and the probes cross the trigger. Three questions
come up at once: who decides, on what evidence, and why roll back rather than fix it?

**On what evidence:** the trigger itself. It was agreed in the review, it names a measurement, and the
measurement crossed it. That is enough, even if nobody yet knows why it broke. **Who decides:** whoever the
plan names, and the simplest rule is that the person doing the change calls it, at once, then tells the
reviewer and the service owner. Asking for permission at that moment puts the argument back in the window.

**Why not fix forward?** Google's Customer Reliability Engineering team describes the temptation: "build a
quick patch and then 'roll forward'". They don't recommend it when the problem is user-visible, because "a
hastily deployed roll-forward fix either fails to fix the original problem, or indeed makes things worse",
and it takes you "further from a known-good state". Their rule is "rollbacks are normal": the team "rolls
back first and investigates the problem second". A rollback goes to a state you have a snapshot of. A fix
goes to a state nobody has tested.

```show
title: "The trigger fires: roll back first, find out why second"
text: "What happens between the probe crossing the trigger and the network being back at its pre-check snapshot."
simplifies: "The order of events in chg-window-rollback; the lab records the trigger's real value and time."
scene:
  type: ladder
  from: "captured: chg-window-rollback, PYITE run 2026-12-27; Google Cloud blog (rollbacks)"
  parties: [{probe: "cust2 probe"}, {me: you}, {pipe: pipeline}, {edge: edge1}, {team: "sam, priya"}]
simulate:
  - caption: "cust2's probe loss crosses the trigger written in the request: 6.7 % against 5 %, in the lab's run. That measurement is the evidence; no one needs to know the cause yet."
    send: [{from: probe, to: me, label: "cust2 6.7 %: TRIGGER"}]
  - caption: "You call the rollback at once, as the plan says, and tell sam and priya. You don't ask; you inform."
    send: [{from: me, to: team, label: "trigger fired: rolling back"}]
  - caption: "The rollback is a revert through the pipeline, as cicd-pipe-rollback taught: a reviewed revert, merged, deployed."
    send: [{from: me, to: pipe, label: "merge the revert"}, {from: pipe, to: edge, label: "deploy the old policy", at: 0.6}]
  - caption: "The post-check runs and matches the pre-check snapshot. Now, with customers safe, the why can be found without hurry."
    send: [{from: probe, to: me, label: "loss back to normal"}]
    mark: {edge: {text: back to the snapshot, tone: ok}}
  - caption: "The request closes as rolled back, with the trigger's value and time. The fix becomes a new change request, reviewed like any other."
    send: [{from: me, to: team, label: "CHG closed: rolled back"}]
```

The same article gives one more piece of advice for making rollbacks trustworthy: rehearse them. "If
you haven't rolled back in a few weeks, you should do a rollback 'just because'". A rollback plan that has
never been run is a guess.

```quiz
question: "The trigger fires. sam says he can see the typo in the policy and can push a one-line fix in two minutes. What does the rollback-first advice say, and why?"
choices:
  - text: "Roll back first, then fix it as a new change: the revert goes to a known-good state, the quick fix to an untested one"
    correct: true
    why: "A hasty roll-forward can fail or make things worse, and under pressure mistakes are likely; the rollback ends the customers' problem with a known state."
  - text: "Push the fix: it is faster than a revert"
    why: "It might be, if it's right. If it isn't, the window now has two bad changes and no snapshot of where it is."
  - text: "Wait and watch: the trigger might be a false alarm"
    why: "The trigger was agreed in review exactly so that nobody has to decide this under pressure."
```

## Post-check and close

The **post-check** is the pre-check run again, compared with the snapshot. The comparison, not either
result alone, is the point: everything that was true before should still be true, and the only
differences should be the ones the change intended. SP 800-128 calls this verifying "that the change was
implemented correctly", and it is firm that a change request is not closed until it is confirmed "that the
change was deployed without issues".

Some differences are harmless, and the post-check has to say which. In the BGP run above, `isp1` went back
to `edge1`'s path after the restore. Had it kept the path through `isp2`, both paths would still have been
there, both sessions up, and customers would still have reached the shop, one AS hop longer. A good
post-check compares what matters (sessions up, routes present, probes clean) and treats a different best
path as a question to look at, not a failure on its own.

Copperleaf's `chg-check` is built for exactly this. `chg-check pre` and `chg-check post` run the same
script and save a snapshot each: every OSPF adjacency, every BGP session with its prefix count, every route
each router selected with its next hops, whether a router is drained, and each customer's probe loss.
`post` then compares the two. A drain still on is one of the things it records, which is how a forgotten
restore shows up before the request closes rather than a month later.

Then **close** the request with its outcome, done, rolled back or failed, and the evidence: the two
snapshots, the trigger's values, and what was told to whom. That record is what the change fail rate in
`chg-primer` is counted from, and what the next incident responder reads when they ask what changed.

```show
title: "Closing CHG-1001 with its evidence"
text: "What the closed request holds, and the state it ends in."
simplifies: "The fields the labs check when a change is closed; values are filled from the lab's own run."
scene: {type: table, from: "chg-check pre/post and the closing labels (configs-src/window/tracker/README.md)"}
tables:
  "CHG-1001, closed":
    columns: [part, what it holds]
    rows:
      - [pre-check, the snapshot before]
      - [post-check, the same checks after]
      - [difference, only the intended change]
      - [trigger, "the values seen, fired or not"]
      - [outcome, "done, rolled back or failed"]
simulate:
  - caption: "The two snapshots go on the request: the pre-check from before the drain and the post-check after the restore."
    mark: {"CHG-1001, closed": {pre-check: info, post-check: info}}
  - caption: "Their difference is the change itself and nothing else, or a difference the post-check knows is harmless."
    mark: {"CHG-1001, closed": {pre-check: null, post-check: null, difference: ok}}
  - caption: "The trigger's values: what the probes measured during the window, and whether it fired."
    mark: {"CHG-1001, closed": {difference: null, trigger: info}}
  - caption: "And the outcome. For CHG-1001, done: the uplink moved, core2 restarted, nothing lost."
    mark: {"CHG-1001, closed": {trigger: null, outcome: ok}}
```

```quiz
question: "After an edge drain and its restore, the post-check shows every session up, every route present and the probes clean, but isp1's best path to the shop goes through isp2 and edge2, not straight to edge1 as in the pre-check. Is the change a failure?"
choices:
  - text: "No: both paths exist and customers are served; it is a difference to explain (why didn't edge1's shorter path win back?), not a failure"
    correct: true
    why: "The comparison is about what matters for the service. A best path that didn't move back is worth a look, because with edge1's shorter AS path it should have, but it isn't a fault customers see."
  - text: "Yes: anything different from the snapshot is a failure"
    why: "Then every restore that left an older path selected would fail. The post-check must tell harmful differences from harmless ones."
  - text: "Yes, roll back: the trigger names the BGP sessions"
    why: "The trigger fires on a session down, and none is. A different best path doesn't cross it."
```

## Telling people: maintenance notices, both ways

A window has an audience. The change form's last field, Communication, asks who is told, when and how:
"before the window, at go, at the end, and if it rolls back". For Copperleaf that is priya and the shop
team. The notice before says when, what might be affected and what they would see; the one after says how
it ended. Short, and on time: a blip inside an announced window is expected, and the same blip unannounced
looks like an outage.

Notices also come the other way. In `chg-window-standard`, `isp1` has announced maintenance on `edge1`'s
circuit, and the lab notes providers do this every few weeks. A provider's notice is a change you didn't ask
for, inside your blast radius, and the response is a change of your own: here, a standard drain of `edge1`
before the provider's window opens and a restore after it closes.

Reading a notice is mostly matching. The notice names a circuit; NetBox holds the circuit ID on the device
it serves (`edge1`'s journal: "isp1 circuit id CL-ISP1-0042"); the device's services give the blast radius.

That matching is easier when notices are written for machines as well as people. A draft Best Current
Operational Practice (BCOP) from NANOG, the North American Network Operators' Group, "Maintenance Notification",
starts from the problem that "The format of
maintenance notification varies from sender to sender" and proposes one: an iCalendar event (RFC 5545) with
added properties. Among them: `X-MAINTNOTE-PROVIDER`, `X-MAINTNOTE-ACCOUNT`, `X-MAINTNOTE-MAINTENANCE-ID`,
`X-MAINTNOTE-OBJECT-ID` for each circuit or service in scope, `X-MAINTNOTE-IMPACT` and an optional
`X-MAINTNOTE-STATUS`. Because it is a calendar event, it lands in the calendar where the team plans its own windows.

```show
title: "A provider's notice, read against your own records"
text: "The draft BCOP's properties, what each one holds, and what Copperleaf does with it."
simplifies: "Six of the format's properties; the allowed values are the draft's, the right-hand column is this lesson's reading of them for Copperleaf."
scene: {type: table, from: "maintnote-std draft 0.1 (NANOG BCOP); copperleaf-netbox.yml, edge1 journal"}
tables:
  "MAINTNOTE":
    columns: [property, holds, at Copperleaf]
    rows:
      - [DTSTART / DTEND, the provider's window, "drain before, restore after"]
      - [X-MAINTNOTE-OBJECT-ID, each circuit in scope, "CL-ISP1-0042: edge1"]
      - [X-MAINTNOTE-IMPACT, "NO-IMPACT … OUTAGE", decides whether to drain]
      - [X-MAINTNOTE-STATUS, "TENTATIVE … COMPLETED", "COMPLETED: restore"]
simulate:
  - caption: "The times come first: the window is the provider's, and yours has to wrap around it."
    mark: {MAINTNOTE: {DTSTART / DTEND: info}}
  - caption: "The object ID is what makes the notice yours: the circuit, matched to edge1 through NetBox's journal entry."
    mark: {MAINTNOTE: {DTSTART / DTEND: null, X-MAINTNOTE-OBJECT-ID: warn}}
  - caption: "The impact runs NO-IMPACT, REDUCED-REDUNDANCY, DEGRADED, OUTAGE. A value a reader doesn't know is to be read as OUTAGE."
    mark: {MAINTNOTE: {X-MAINTNOTE-OBJECT-ID: null, X-MAINTNOTE-IMPACT: bad}}
  - caption: "The status follows the work: TENTATIVE, CONFIRMED, CANCELLED, IN-PROCESS, COMPLETED. COMPLETED is the cue for the restore."
    mark: {MAINTNOTE: {X-MAINTNOTE-IMPACT: null, X-MAINTNOTE-STATUS: ok}}
```

```quiz
question: "A provider's notice for CL-ISP1-0042 arrives with X-MAINTNOTE-IMPACT set to a value your script doesn't recognize. What does the draft BCOP say to do?"
choices:
  - text: "Treat it as OUTAGE, and plan for edge1's circuit to go down: drain edge1 before the window"
    correct: true
    why: "The draft makes OUTAGE the default and says unrecognized values should be read as OUTAGE: the safe reading when you don't know."
  - text: "Treat it as NO-IMPACT, since the provider didn't say outage"
    why: "That is the unsafe reading; the format chose the opposite default on purpose."
  - text: "Ignore the notice until the provider sends a valid one"
    why: "The window still happens. A notice you can't fully parse still names the circuit and the time."
```

## A worked example: CHG-1002's trigger fires

`chg-window-rollback` runs the window of CHG-1002, the route-map on `edge1` that makes outbound traffic prefer
`isp1`. Its trigger is the one from earlier in this lesson: probe loss over 5 % for 30 s from `cust1` or
`cust2`, or any BGP session to an ISP down. `chg-watch` is the tool that reads it. Every 5 seconds it prints,
for each customer, the share of probes lost in the last 30 s, and it adds `TRIGGER` when the threshold is
crossed. The metric, the threshold and the duration are all in one line of output.

The card shows the lab's recorded run. Before the merge, both customers are at 0.0 %. Once the pipeline has
deployed the route-map, `cust2` starts losing probes. One lost probe, 3.3 %, is under the threshold; at two of 30,
6.7 %, `chg-watch` prints the trigger with the value and the time, 04:23:05Z. Half a minute later it hasn't
settled: 6.7 %, 6.9 %, 6.5 %. `cust1` stays at 0.0 % throughout.

Read it the way the window asks. Is the trigger crossed? Yes: over 5 % for 30 s is exactly what the window
measures. Does anyone need to know why before acting? No. The cause, found afterward, is that `cust2`'s replies
now leave by `edge1` and reach `cust2` through a congested peering between the two providers, a path nobody's
diff showed. The rollback is the revert through the pipeline, the request is closed as rolled back with
`6.7 %` and `04:23:05Z` in its record, and the fix, if there is one, is a new request.

Notice also what the trigger did not need: a second opinion, a meeting, or the cause. The only judgment in the
window was made before it opened, when sam and priya agreed the threshold.

```show
title: "chg-watch as CHG-1002's trigger fires"
text: "The recorded run of chg-window-rollback: each customer's loss of the shop over the last 30 s, after the route-map was deployed."
simplifies: "Six lines of chg-watch --once from two rounds, each cut after the time (…); the readings before them, under the trigger (0.0 to 3.3 %), are left out."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-rollback, PYITE run 2026-12-27"}
simulate:
  - caption: "After the deploy: cust2 has lost 2 of 30 probes in 30 s, 6.7 %, and chg-watch prints TRIGGER with the value. The third reading, one lost probe, is under it."
    run:
      cmd: "for i in 1 2 3; do chg-watch --once; sleep 5; done"
      out: |
        04:23:05Z  … cust1   0.0% (0/31)   cust2   6.7% (2/30)   TRIGGER: over 5.0% (cust2 6.7%)
        04:23:10Z  … cust1   0.0% (0/30)   cust2   6.7% (2/30)   TRIGGER: over 5.0% (cust2 6.7%)
        04:23:15Z  … cust1   0.0% (0/30)   cust2   3.3% (1/30)
      hl: {"TRIGGER: over 5.0% (cust2 6.7%)": bad}
  - caption: "The same line holds the trigger's three parts: the metric (probe loss), the threshold (5.0 %), and the duration (the 30 probes of the last 30 s)."
    run:
      hl: {"(2/30)": warn, "over 5.0%": warn}
  - caption: "Not a blip: half a minute later cust2 is over the trigger in every reading, 6.5 to 6.9 %. cust1 stays at 0.0 %, so whatever broke, it broke for one provider's customers."
    run:
      cmd: "for i in 1 2 3; do chg-watch --once; sleep 5; done"
      out: |
        04:23:41Z  … cust1   0.0% (0/30)   cust2   6.7% (2/30)   TRIGGER: over 5.0% (cust2 6.7%)
        04:23:46Z  … cust1   0.0% (0/30)   cust2   6.9% (2/29)   TRIGGER: over 5.0% (cust2 6.9%)
        04:23:51Z  … cust1   0.0% (0/30)   cust2   6.5% (2/31)   TRIGGER: over 5.0% (cust2 6.5%)
      hl: {"cust2   6.9%": bad, "cust1   0.0%": ok}
```

## What goes wrong and how you'd see it

Windows go wrong in a few familiar ways. Each leaves a mark you can look for.

- **The drain that was never undone.** The restore step was skipped, or failed quietly. The network works,
  but one router carries no transit, and the next drain of its partner has nowhere better to send the traffic:
  both now advertise the same "avoid me".
  You see it in `show ip ospf`
  ("Administratively activated (indefinitely)") or `bgp graceful-shutdown` in the running configuration, long
  after the request closed. At Copperleaf a deploy doesn't clear it either: `netapply` keeps a drain it finds,
  on purpose, so a deploy in the middle of a window can't undrain a router under the engineer's hands.
- **Work before the drain settled.** The probes show a burst of loss at the moment of the restart, although
  the drain was "on". The neighbors' route tables, read a moment before, still pointed at the router.
- **A trigger nobody can read.** The window reaches the "verify" step and the team argues whether things look
  bad. You see it in the request: a trigger with no number, or a number for a metric nothing measures.
- **A no-go that went ahead.** The pre-check snapshot shows a session already down, and the change went in
  anyway. Later, nobody can tell which fault the customers saw.
- **A post-check that compares nothing.** The request closes with "looks fine". There is no second snapshot to
  set against the first, so a difference, harmful or not, goes unseen.
- **The lockout.** The engineer's session freezes halfway through the change. With no separate management path
  and no confirmed commit, the window now waits for someone at the console.

```show
title: "Where each window failure shows"
text: "Six ways a window goes wrong, and the evidence each one leaves."
simplifies: "One row per failure; the evidence is what this module's labs show: FRR's own output, chg-check's snapshots and chg-watch's lines, the change request's fields."
scene: {type: table, from: "chg-window labs: show ip ospf, chg-check, chg-watch; netapply (router-init.sh)"}
tables:
  "failure → evidence":
    columns: [failure, where you'd see it]
    rows:
      - [drain never undone, "max-metric still on, CHG closed"]
      - [work before settling, "loss burst at the restart"]
      - [unreadable trigger, "no number in the trigger field"]
      - [no-go that went ahead, "pre-check snapshot shows a fault"]
      - [empty post-check, "one snapshot, not two"]
      - [lockout, "session frozen mid-change"]
simulate:
  - caption: "The two drain mistakes: left on after the window, or not waited for before the work."
    mark: {"failure → evidence": {drain never undone: warn, work before settling: bad}}
  - caption: "The two decision mistakes: a trigger nobody can read, and a no-go overruled."
    mark: {"failure → evidence": {drain never undone: null, work before settling: null, unreadable trigger: warn, no-go that went ahead: bad}}
  - caption: "And the two at the edges of the window: closing without a comparison, and losing the way in."
    mark: {"failure → evidence": {unreadable trigger: null, no-go that went ahead: null, empty post-check: warn, lockout: bad}}
```

```quiz
question: "A month after CHG-1001 closed as done, the weekly review notices that core2 carries no traffic between the edges and the shop, although all its OSPF neighbors are Full and nothing is broken. What is the first thing to check on core2?"
choices:
  - text: "Whether core2 is still drained: max-metric router-lsa administrative left on from the window, which show ip ospf reports as administratively activated"
    correct: true
    why: "A drain that was never restored keeps core2 out of transit while every other path is up. FRR keeps the administrative form until it is removed, and a later deploy here doesn't clear it."
  - text: "Whether core2's OSPF adjacencies have flapped"
    why: "They are Full, as the question says, and a drained router keeps them Full. That is why a forgotten drain is easy to miss."
  - text: "Whether the change request was approved"
    why: "It was; the approval doesn't tell you the state the window left the router in."
```


## Summary

- A window runs in a fixed order: pre-check, go or no-go, drain and wait, implement, verify, restore or roll back, post-check, close.
- The pre-check snapshot shows whether it is safe to start and defines what "back to normal" means; a fault that was already there is a no-go.
- A rollback trigger names a metric, a threshold and a duration, agreed in the review, so nobody argues in the window.
- OSPF max-metric raises a router's transit links to 65535: through traffic moves to another path, if there is one, while the router stays reachable.
- BGP graceful shutdown keeps the routes but tags them, and the receiving side has to act on the tag by lowering local preference.
- A drain is finished when the neighbors have chosen another path, not when the command is typed, and it stays on until someone removes it.
- When the trigger fires, roll back first and look for the cause second: the snapshot is a known state, a quick fix is not.
- A management path the change can't touch, or a confirmed commit where the platform has one, keeps a mistake from locking you out.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Snapshot | the pre-check's saved measurements, which the post-check is compared with | Plan, pre-check and go or no-go |
| Go / no-go | the decision, just before the work, whether to start at all | Plan, pre-check and go or no-go |
| Rollback trigger | a measured condition, written before the change, that means "undo it now" | The rollback trigger: deciding before you start |
| Drain | moving traffic off a device while it still forwards, before working on it | Draining a router first: OSPF max-metric |
| Stub router (max-metric) | a router that advertises its transit links at the highest cost, so others route around it but can still reach it | Draining a router first: OSPF max-metric |
| BGP community | a tag on a route that the receiving router's policy can act on | Draining a router first: BGP graceful shutdown |
| Graceful shutdown | tagging a session's routes so that peers prefer another path before the session goes down | Draining a router first: BGP graceful shutdown |
| LOCAL_PREF | BGP's preference within one network; a higher value wins | Draining a router first: BGP graceful shutdown |
| Lockout | a change that cuts the path you use to reach the router | Don't cut off your own way in: lockout and confirmed commit |
| Confirmed commit | a change that undoes itself unless it is confirmed within a timeout | Don't cut off your own way in: lockout and confirmed commit |
| Fixing forward | making a further change to repair the first one, instead of undoing it | Rolling back: who decides, and why not fix forward |
| Maintenance notice | the message that announces a window: yours to your users, or a provider's to you | Telling people: maintenance notices, both ways |

## Check your understanding

1. Why is a pre-existing fault found by the pre-check a no-go, even when the change doesn't touch it?

   <details class="deeper"><summary>Answer</summary>

   It mixes two problems: if anything goes wrong, nobody can tell which caused it, the rollback won't fix
   the old fault, and the network already has less spare capacity than the plan assumed. Fix it under its own
   ticket, then pre-check again.

   </details>

2. Rewrite "roll back if the shop seems slow" as a trigger the window can act on.

   <details class="deeper"><summary>Answer</summary>

   Name a metric the lab measures, a threshold and a duration, for example: roll back if the customer
   probe's loss is over 5 % for 30 s, or if any BGP session to an ISP goes down.

   </details>

3. During `core2`'s drain, `edge1` still reaches `core2`'s loopback. What does that tell you about how
   max-metric works?

   <details class="deeper"><summary>Answer</summary>

   Only the transit (non-stub) links go to 65535; stub links such as the loopback keep their cost. The
   router stops carrying through traffic but stays reachable, so it can be worked on.

   </details>

4. With `bgp graceful-shutdown` on `edge1`, what does `edge1` do, what does its eBGP peer do, and what do
   its iBGP peers see?

   <details class="deeper"><summary>Answer</summary>

   `edge1` re-announces its routes to the eBGP peer with the GRACEFUL_SHUTDOWN community and lowers the
   LOCAL_PREF of the routes it receives over that session. The peer matches the community and sets LOCAL_PREF
   low (FRR does this by itself, other software may need a policy). In FRR, iBGP peers get the routes with
   LOCAL_PREF 0.

   </details>

5. The trigger fires and a colleague has a quick fix. Why roll back first?

   <details class="deeper"><summary>Answer</summary>

   The rollback returns to the pre-check state, which is known and measured; a quick fix under pressure
   goes to a state nobody has tested, and may fail or make it worse. The fix can follow as a new change.

   </details>

6. Why can't a mistake in `core2`'s OSPF configuration cut `ctl` off from `core2` in these labs, and what
   would protect you on a router that had no such path?

   <details class="deeper"><summary>Answer</summary>

   The routers' management address is on the ops LAN, set in the Linux kernel, not in FRR, and never routed,
   so no routing change touches it. Without that, a confirmed commit (RFC 6241 §8.4) would: the change reverts
   by itself unless it is confirmed, and at once if the session that made it is cut. FRR's vtysh has none.

   </details>

7. A provider's notice names circuit CL-ISP1-0042, with impact `OUTAGE`. What do you do with it?

   <details class="deeper"><summary>Answer</summary>

   Match the circuit to its device in NetBox (`edge1`), read the blast radius from the services that depend on
   it, and plan a change of your own around the provider's window: here the standard drain of `edge1` before
   it opens and the restore after it closes, with the shop team told both times.

   </details>

## Where you'll see this

- `chg-window-request`: write CHG-1001's rollback trigger so that sam's review can accept it.
- `chg-window-precheck`: run the pre-check, find something already wrong, and decide go or no-go.
- `chg-window-run`: drain `core2` with max-metric, do the work, restore, and post-check against the snapshot.
- `chg-window-rollback`: a policy change on `edge1` crosses its trigger; decide, roll back through the
  pipeline, record it.
- `chg-window-drain`: the same maintenance with and without a drain, the customers' probe loss compared.
- `chg-window-standard`: the drain and restore become a standard change.
- The canary lab, after the window series: a change in stages, its trigger watched after the first stage.
- `chg-troubleshooting`: three tickets from change windows that went wrong.

## Reference

- [RFC 6987, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc6987.html): §1 "not to use a specific router as a transit point but to still route to it", graceful introduction and removal; §2 non-stub links at MaxLinkMetric; §3 MaxLinkMetric 0xffff; §2.1 and §4 OSPFv3's R-bit; Appendix A, obsoletes RFC 3137, MaxLinkMetric in place of LSInfinity; §1 the limit in networks without redundancy; §2 why not flush the router-LSA (no back link to the router's own prefixes); the abstract's "backward-compatible technique" (draining with max-metric).
- [RFC 3137, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc3137.html) (June 2001): authors Alvaro Retana, Liem Nguyen, Russ White (Cisco Systems), Alex Zinin (Nexsi Systems), Danny McPherson (Amber Networks); the abstract, OSPF had no standard way to keep transit traffic off a router (Introduction; draining with max-metric).
- [FRR 10.4 documentation, OSPFv2](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `max-metric router-lsa [on-startup (5-86400)|on-shutdown (5-100)]` and `max-metric router-lsa administrative`; transit paths avoided while networks stay reachable; the administrative form saved to the configuration takes effect after a restart "until manually deconfigured" (Introduction; draining with max-metric).
- [RFC 8326, Graceful BGP Session Shutdown](https://www.rfc-editor.org/rfc/rfc8326.html): the GRACEFUL_SHUTDOWN well-known community (0xFFFF0000, 65535:0); §1 old path used until alternates are learned; §4 recommended LOCAL_PREF 0; §4.1 the receiver's inbound policy; §4.2 the initiator tags sent and received paths, lowers LOCAL_PREF on received paths, and waits for re-advertisement and convergence before shutting the session down; §6 a neighbor could abuse it for inbound traffic engineering, providers should monitor its use; editors P. Francois and B. Decraene, March 2018; §1 meet RFC 6198's requirements "without changing BGP" (Introduction; graceful shutdown; waiting for the drain).
- [RFC 6198, Requirements for the Graceful Shutdown of BGP Sessions](https://www.rfc-editor.org/rfc/rfc6198.html) (April 2011): authors Bruno Decraene (France Telecom), Pierre Francois (Universite catholique de Louvain), Cristel Pelsser (Internet Initiative Japan), Zubair Ahmad (Orange Business Services), A.J. Elizondo Armengol (Telefonica I+D), T. Takeda (NTT); §1 a session taken down behaves like a sudden failure and its prefixes are withdrawn; no way to signal a prefix will soon be unreachable (Introduction; graceful shutdown).
- [FRR 10.4 documentation, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `bgp graceful-shutdown` per instance or global; re-announces to eBGP peers with the community; automatic on an FRR receiver, an inbound policy elsewhere; LOCAL_PREF 0 to iBGP peers; persists if saved; the `graceful-shutdown` well-known community and that peers must support it; Route Selection, step 10 "Already-selected external check", and `bgp bestpath compare-routerid` (Introduction; graceful shutdown; why a tie keeps the old path).
- [Google Cloud blog, "Reliable releases and rollbacks — CRE life lessons" (Adrian Hilton, 2017)](https://cloud.google.com/blog/products/gcp/reliable-releases-and-rollbacks-cre-life-lessons): rolling forward and its risks, "rollbacks are normal", roll back first and investigate second, rehearse rollbacks (rolling back).
- [NIST SP 800-128](https://csrc.nist.gov/pubs/sp/800/128/upd1/final) ([PDF](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-128.pdf)) §3.3.2 steps viii and ix: verify that the change was implemented correctly; not closed until deployed without issues (post-check and close).
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), CM-3 discussion, via [NIST's OSCAL catalog](https://github.com/usnistgov/oscal-content): auditing of changes includes activities before and after changes are made (pre-check).
- [RFC 6241, Network Configuration Protocol (NETCONF)](https://www.rfc-editor.org/rfc/rfc6241.html): §8.4 Confirmed Commit, reverted if no confirming commit within the timeout (default 600 s, `<confirm-timeout>`), and restored if the issuing session ends first; §8.4.1 version 1.0 in RFC 4741, version 1.1 adds cancel-commit, persist and persist-id; editors Rob Enns, Martin Bjorklund, Juergen Schoenwaelder, Andy Bierman, June 2011; reference to RFC 4741 (R. Enns, December 2006) (lockout and confirmed commit).
- [RFC 3535, Overview of the 2002 IAB Network Management Workshop](https://www.rfc-editor.org/rfc/rfc3535.html) (Juergen Schoenwaelder, May 2003): the workshop of June 4 to 6, 2002; §3 Operator Requirements 5 (configuration transactions across devices) and 7 (dump and restore configurations) (Introduction; lockout and confirmed commit).
- [FRR 10.4 documentation, Basic commands](https://docs.frrouting.org/en/stable-10.4/basic.html): the `--tcli` option, "Enable the transactional CLI mode"; no confirmed commit described. [FRR developer guide, Transactional CLI](https://docs.frrouting.org/projects/dev-guide/en/latest/northbound/transactional-cli.html): `commit` with `force` and a comment only; vtysh doesn't support the commands; `--tcli` for developers until the northbound conversion is complete (lockout and confirmed commit).
- [Maintenance Notification BCOP, draft 0.1](https://github.com/jda/maintnote-std/blob/master/standard.md) (a draft NANOG BCOP): an iCalendar (RFC 5545) event with X-MAINTNOTE- properties; IMPACT values, OUTAGE the default and the reading for unknown values; STATUS values (maintenance notices).
- Copperleaf's lab configuration, in this module's `configs-src/window`: `router-init.sh` (the routers' management address on the ops LAN, outside FRR; `netapply`, its dry run and its keeping of a drain), `copperleaf-netbox.yml` (Millbrook 12 km away; `eth1` management only; `edge1`'s journal with isp1's circuit ID), `isp1.conf` (the route-map `FROM-COPPERLEAF`), `tools/chg-check` (what a snapshot holds), `tracker-seed/chg-1002.md` (the team's rollback trigger), the change form's Communication field (`tracker/.gitea/ISSUE_TEMPLATE/change.yaml`).
- Recorded runs, on FRR 10.4.1: `chg-window-standard`, Dec 25 (UTC), captured with `dispatch.py --capture` before the drain (Task 2), with `edge1` drained (Task 3) and after the restore (Task 4): the graceful-shutdown card. `chg-window-drain`, Dec 25: the pre-check and max-metric cards. `chg-window-rollback`, Dec 27: the worked example and the rollback ladder's trigger value.

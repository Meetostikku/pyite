<!-- only: srl -->
# Inter-area summarization and blackhole aggregates
<!-- /only -->
<!-- only: frr -->
# Inter-area summarization and discard routes
<!-- /only -->

## Introduction

**Areas in brief.** Open Shortest Path First (OSPF) splits a large network into areas. Inside an area
every router holds the full map; an Area Border Router (ABR) passes only a price for each prefix to
the backbone. The first lab of this series, `ospf-multi-area-abr-summary`, shows that, and
`ospf-adjacencies-hellos` tells OSPF's story.

**The problem: one summary per prefix is still a lot.** An ABR that passes on every prefix one by one
still spreads every added or removed subnet across the whole network. If an area's prefixes share one
block of addresses, the ABR can advertise the block instead.

**Where it came from.** The OSPF version 2 standard, Request for Comments (RFC) 2328, calls these
**area address ranges**. An ABR advertises a single route for each range to the backbone, and
outside the area the network can hide even the fact that it is subnetted (RFC 2328 §3.5). How the
cost of that one route is chosen changed in 1997, to stop a routing loop; a box in the Concepts tells
that story.

**Where this lab fits.** This is the second of three labs in the multi-area series. It keeps `r2` as
the ABR from `abr-summary` and collapses its three summaries into one. The last lab of the series,
`virtual-links`, repairs an area that has no link to the backbone.

## Before you start

<!-- only: srl -->
- `ospf-multi-area-abr-summary`: how a router becomes an Area Border Router (ABR), and how Type 3 Summary-LSAs carry a prefix
<!-- /only -->
<!-- only: frr -->
- `ospf-multi-area-abr-summary-frr`: how a router becomes an Area Border Router (ABR), and how Type 3 Summary-LSAs carry a prefix
<!-- /only -->
  and its cost from one area to the next through Area 0.

## Scenario

<!-- only: srl -->
In the last lab `r2` became an ABR between Area 1 and Area 0. It at once injected three separate Type 3 Summary Link-State Advertisements (Summary-LSAs) into Area 0, one each for `r1`'s `172.16.1.0/24`, `172.16.2.0/24`, and `172.16.3.0/24`. In this lab you collapse those three `/24`s into a single `172.16.0.0/22` summary on `r2`. Then you protect the unassigned `172.16.0.0/24` slice with a local blackhole discard route.
<!-- /only -->
<!-- only: frr -->
In the last lab `r2` became an ABR between Area 1 and Area 0. It at once injected three separate Type 3 Summary Link-State Advertisements (Summary-LSAs) into Area 0, one each for `r1`'s `172.16.1.0/24`, `172.16.2.0/24`, and `172.16.3.0/24`. In this lab you collapse those three `/24`s into a single `172.16.0.0/22` summary on `r2`. Then you see how the local discard route FRR adds protects the unassigned `172.16.0.0/24` slice.
<!-- /only -->

| Node | Platform | Role | Relevant Prefixes |
|------|----------|------|-------------------|
<!-- only: srl -->
| `r1` | Nokia SR Linux | Area 1 internal router | `lo0.1–3`: `172.16.1.1/24`, `172.16.2.1/24`, `172.16.3.1/24` |
| `r2` | Nokia SR Linux | ABR (Area 1 ↔ Area 0) | summarizes Area 1 into `172.16.0.0/22` |
| `r3` | FRRouting (FRR) | ABR (Area 0 ↔ Area 2) | receives `172.16.0.0/22` Type 3 Summary-LSA |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRRouting (FRR) | Area 1 internal router | `lo0`: `172.16.1.1/24`, `172.16.2.1/24`, `172.16.3.1/24` |
| `r2` | FRR | ABR (Area 1 ↔ Area 0) | summarizes Area 1 into `172.16.0.0/22` |
| `r3` | FRR | ABR (Area 0 ↔ Area 2) | receives `172.16.0.0/22` Type 3 Summary-LSA |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In `ospf-multi-area-abr-summary` you saw `r2` originate one Type 3 Summary-LSA per prefix into Area 0. For the full multi-area overview, read `ospf-reading-areas-external-and-stubs`. This lab adds **area-range summarization**, **summary metric selection**, and **local blackhole discard routes**.
<!-- /only -->
<!-- only: frr -->
In `ospf-multi-area-abr-summary-frr` you saw `r2` originate one Type 3 Summary-LSA per prefix into Area 0. For the full multi-area overview, read `ospf-reading-areas-external-and-stubs`. This lab adds **area-range summarization**, **summary metric selection**, and **local discard (blackhole) routes**.
<!-- /only -->

### Area ranges and summary metric rules

**The problem.** By default, an ABR injects one Type 3 Summary-LSA per internal subnet. Area 1 hides its Router-LSAs, but not its prefixes. So a flapping loopback on `r1` still withdraws and re-originates a Type 3 Summary-LSA across Area 0 and Area 2.

<!-- only: srl -->
**The fix.** Configure an **area range** (Request for Comments (RFC) 2328 §3.5) on the originating ABR. It collapses every matching intra-area subnet into a single Type 3 Summary-LSA. (With `advertise false`, it suppresses them completely instead, to hide internal management subnets.) Two rules follow:
<!-- /only -->
<!-- only: frr -->
**The fix.** Configure an **area range** (Request for Comments (RFC) 2328 §3.5) on the originating ABR. It collapses every matching intra-area subnet into a single Type 3 Summary-LSA. (With `not-advertise`, it suppresses them completely instead, to hide internal management subnets.) Two rules follow:
<!-- /only -->

- **Flap isolation.** The subnets inside a range are its **components**. As long as at least one component stays up in Area 1, the ABR keeps advertising the single summary, and internal flaps stay hidden. Only when the **last** component disappears does the ABR flush the summary, with `MaxAge = 3600`.
- **Maximum component metric (RFC 2328 §12.4.3).** Suppose an area holds three `/24` subnets at costs `10`, `20`, and `35` from the ABR. The ABR sets the `/22` summary's metric to **`35`**: the **maximum** cost among its active components, not the minimum or average. If the cost-`35` subnet fails, the summary stays up and its metric drops to `20`. If the cost-`10` subnet flaps, nothing floods out of the area.

Step through the cost-`10`/`20`/`35` example as `r2` would see it:

<!-- only: srl -->
```show
title: One summary hides flaps and carries the highest cost
text: r2 already advertises 172.16.0.0/22 into Area 0. Its three components sit in Area 1 at costs 10, 20 and 35.
simplifies: Uses the example costs above, not this lab's; acknowledgments and Area 2 are left out.
tables:
  "r2: 172.16.0.0/22 components":
    columns: [component, cost, state]
    rows:
      - [172.16.1.0/24, "10", up]
      - [172.16.2.0/24, "20", up]
      - [172.16.3.0/24, "35", up]
  "r3: Type 3 from r2":
    columns: [prefix, metric]
    rows:
      - [172.16.0.0/22, "35"]
simulate:
  - caption: The summary's metric is the highest active component cost, 35, so no router underestimates the distance to any part of the range.
  - caption: 172.16.1.0/24 (cost 10) flaps. Two components are still up and the highest is still 35, so the summary doesn't change and nothing floods into Area 0.
    tables: {"r2: 172.16.0.0/22 components": {set: [[172.16.1.0/24, "10", flapping]]}}
    ports: {r2:e1-2: {text: nothing sent, tone: muted}}
  - caption: Now 172.16.3.0/24 (cost 35) fails. The summary stays up, but its highest active component is now 20, so r2 re-originates it with metric 20.
    send: [{from: r2, to: r3, label: "Type 3 · /22 · metric 20", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 172.16.0.0, Mask: 255.255.252.0, Metric: 20}, tag: [Mask, Metric], new: [Metric], color: "#1c7ed6"}]
    ports: {r2:e1-2: null}
    tables: {"r2: 172.16.0.0/22 components": {set: [[172.16.1.0/24, "10", up], [172.16.3.0/24, "35", down]]}, "r3: Type 3 from r2": {set: [[172.16.0.0/22, "20"]]}}
  - caption: Only if every component went down would r2 flush the summary with LS Age 3600 (MaxAge).
```
<!-- /only -->
<!-- only: frr -->
```show
title: One summary hides flaps and carries the highest cost
text: r2 already advertises 172.16.0.0/22 into Area 0. Its three components sit in Area 1 at costs 10, 20 and 35.
simplifies: Uses the example costs above, not this lab's; acknowledgments and Area 2 are left out.
tables:
  "r2: 172.16.0.0/22 components":
    columns: [component, cost, state]
    rows:
      - [172.16.1.0/24, "10", up]
      - [172.16.2.0/24, "20", up]
      - [172.16.3.0/24, "35", up]
  "r3: Type 3 from r2":
    columns: [prefix, metric]
    rows:
      - [172.16.0.0/22, "35"]
simulate:
  - caption: The summary's metric is the highest active component cost, 35, so no router underestimates the distance to any part of the range.
  - caption: 172.16.1.0/24 (cost 10) flaps. Two components are still up and the highest is still 35, so the summary doesn't change and nothing floods into Area 0.
    tables: {"r2: 172.16.0.0/22 components": {set: [[172.16.1.0/24, "10", flapping]]}}
    ports: {r2:eth2: {text: nothing sent, tone: muted}}
  - caption: Now 172.16.3.0/24 (cost 35) fails. The summary stays up, but its highest active component is now 20, so r2 re-originates it with metric 20.
    send: [{from: r2, to: r3, label: "Type 3 · /22 · metric 20", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 172.16.0.0, Mask: 255.255.252.0, Metric: 20}, tag: [Mask, Metric], new: [Metric], color: "#1c7ed6"}]
    ports: {r2:eth2: null}
    tables: {"r2: 172.16.0.0/22 components": {set: [[172.16.1.0/24, "10", up], [172.16.3.0/24, "35", down]]}, "r3: Type 3 from r2": {set: [[172.16.0.0/22, "20"]]}}
  - caption: Only if every component went down would r2 flush the summary with LS Age 3600 (MaxAge).
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: how an ABR applies a range, step by step (RFC 2328 §12.4.3)</summary>

An area range is a list entry on the ABR: an address, a mask and a flag, *advertise* or *do not
advertise*. Every time the ABR rebuilds its summaries, it walks its intra-area routes for that area:

1. A route that falls inside a range is not summarized on its own. It counts as a **component** of
   the range, and the range becomes **active** (at least one reachable component).
2. For each active range set to *advertise*, the ABR originates one Type 3 with the range's address
   and mask; its metric is the **largest** component cost.
3. A range set to *do not advertise* (`advertise false` on SR Linux, `not-advertise` on FRR) hides
   all its components and advertises nothing: a filter, not a summary.
4. An inactive range advertises nothing, and any summary it had is flushed with MaxAge.

The *largest* cost is a change RFC 2178 made: RFC 1583 used the smallest. FRR 10.4 takes the
maximum, lets you override it with `area 0.0.0.1 range 172.16.0.0/22 cost N`, and replaces it with
the max-metric value while the router is in max-metric mode.

Ranges apply only to **intra-area**
routes of the area they're configured on; to shrink what an area receives you need a stub area or a
filter, not a range. External routes use a separate mechanism (`summary-address` on FRR at the
router that redistributes them, or Type-7 address ranges on the translator of a not-so-stubby area, RFC 3101 §2.2).

</details>

**Why the largest cost?** It prevents routing loops for some external routes that point inside a summarized range ([RFC 2178 Appendix G.7](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.7)). The box below describes the loop.

<details class="deeper"><summary>Going deeper: where the largest-cost rule comes from</summary>

**Where the largest-cost rule comes from.** The change came in 1997 as part of a fix for routing loops. One loop, found by Dennis Ferguson, involved external routes that point to an address inside a summarized range. As a packet crossed the area boundary, the cost to that address could suddenly look worse, so the routers there chose a different external route, and the packet looped. The RFC lists the largest-cost rule as one of two changes made to prevent these loops ([RFC 2178 Appendix G.7](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.7)).

</details>

<!-- only: srl -->
### Why summarizing requires a blackhole discard route
<!-- /only -->
<!-- only: frr -->
### Why summarizing requires a discard route
<!-- /only -->

**The problem.** A summary promises more than the area holds whenever part of it is unassigned. Suppose `r2` advertises `172.16.0.0/22` into Area 0, but `172.16.0.0/24` does not exist inside Area 1.

A packet for `172.16.0.99` arrives at `r3`, and `r3` forwards it to `r2` along the `/22` summary. Now suppose `r2` has no `/24` for `172.16.0.0/24`, and holds a default route (`0.0.0.0/0`) pointing back toward `r3`. Then `r2` bounces the packet right back to `r3`. It loops until its Time to Live (TTL), the hop counter in the packet, hits zero.

<!-- only: srl -->
```mermaid
sequenceDiagram
  participant R3 as r3 (Area 0)
  participant R2 as r2 (ABR)
  Note over R3,R2: Without blackhole-aggregate (loop!)
  R3->>R2: Dst 172.16.0.99 (matches /22)
  R2->>R3: Dst 172.16.0.99 (matches 0.0.0.0/0 -> TTL loop)
  Note over R3,R2: With blackhole-aggregate (clean drop)
  R3->>R2: Dst 172.16.0.99 (matches /22)
  Note over R2: Hits local /22 discard -> drop!
```
<!-- /only -->
<!-- only: frr -->
```mermaid
sequenceDiagram
  participant R3 as r3 (Area 0)
  participant R2 as r2 (ABR)
  Note over R3,R2: Without a discard route (loop!)
  R3->>R2: Dst 172.16.0.99 (matches /22)
  R2->>R3: Dst 172.16.0.99 (matches 0.0.0.0/0 -> TTL loop)
  Note over R3,R2: With the /22 discard route (clean drop)
  R3->>R2: Dst 172.16.0.99 (matches /22)
  Note over R2: Hits local /22 discard -> drop!
```
<!-- /only -->

<!-- only: srl -->
**The fix.** Install a local **blackhole (discard) aggregate route** for `172.16.0.0/22` on `r2`. The real `/24` subnets (`172.16.1–3.0/24`) still win by longest-prefix match. Unassigned addresses inside the `/22` now match the discard route instead of `0.0.0.0/0`, and drop cleanly at `r2`.
<!-- /only -->
<!-- only: frr -->
**The fix.** Install a local **discard (blackhole) route** for `172.16.0.0/22` on `r2`. The real `/24` subnets (`172.16.1–3.0/24`) still win by longest-prefix match. Unassigned addresses inside the `/22` now match the discard route instead of `0.0.0.0/0`, and drop cleanly at `r2`.
<!-- /only -->

Step through the loop and its fix, one hop at a time:

<!-- only: srl -->
```show
title: A summary loop, and the discard route that stops it
text: A packet with destination address 172.16.0.99, inside the /22 but in no real /24.
simplifies: TTL starts at 4 to keep the loop short; real packets start at 64 and bounce many more times.
tables:
  "Packet with destination 172.16.0.99":
    columns: [hop, matched route, TTL left]
    rows: []
simulate:
  - caption: r3 matches 172.16.0.0/22, learned from r2's summary, and sends the packet out eth1.
    send: [{from: r3, to: r2, label: "dst 172.16.0.99", color: "#e8590c"}]
    tables: {"Packet with destination 172.16.0.99": {set: [[r3, /22 via r2, "3"]]}}
  - caption: Without a discard route, r2 has no /24 for 172.16.0.0, so its best match is 0.0.0.0/0, which points back out e1-2.
    send: [{from: r2, to: r3, label: "dst 172.16.0.99", color: "#c92a2a"}]
    tables: {"Packet with destination 172.16.0.99": {set: [[r2, 0.0.0.0/0 via r3, "2"]]}}
  - caption: The two routers bounce it until the TTL reaches 0, wasting the link both ways.
    send: [{path: [r3, r2, r3], label: "dst 172.16.0.99", color: "#c92a2a", drop: TTL expired}]
    tables: {"Packet with destination 172.16.0.99": {set: [[loop, "/22, then 0/0", "0"]]}}
  - caption: With a blackhole aggregate for 172.16.0.0/22 on r2, real /24s still win by longest-prefix match, but 172.16.0.99 now matches the local /22 discard route before the default. r2 drops it at once.
    send: [{from: r3, to: r2, label: "dst 172.16.0.99", color: "#e8590c", drop: "discard /22"}]
    tables: {"Packet with destination 172.16.0.99": {set: [[r2 (fixed), /22 discard, dropped]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: A summary loop, and the discard route that stops it
text: A packet with destination address 172.16.0.99, inside the /22 but in no real /24.
simplifies: TTL starts at 4 to keep the loop short; real packets start at 64 and bounce many more times.
tables:
  "Packet with destination 172.16.0.99":
    columns: [hop, matched route, TTL left]
    rows: []
simulate:
  - caption: r3 matches 172.16.0.0/22, learned from r2's summary, and sends the packet out eth1.
    send: [{from: r3, to: r2, label: "dst 172.16.0.99", color: "#e8590c"}]
    tables: {"Packet with destination 172.16.0.99": {set: [[r3, /22 via r2, "3"]]}}
  - caption: Without a discard route, r2 has no /24 for 172.16.0.0, so its best match is 0.0.0.0/0, which points back out eth2.
    send: [{from: r2, to: r3, label: "dst 172.16.0.99", color: "#c92a2a"}]
    tables: {"Packet with destination 172.16.0.99": {set: [[r2, 0.0.0.0/0 via r3, "2"]]}}
  - caption: The two routers bounce it until the TTL reaches 0, wasting the link both ways.
    send: [{path: [r3, r2, r3], label: "dst 172.16.0.99", color: "#c92a2a", drop: TTL expired}]
    tables: {"Packet with destination 172.16.0.99": {set: [[loop, "/22, then 0/0", "0"]]}}
  - caption: With the discard route FRR installs on r2 for every active area range, real /24s still win by longest-prefix match, but 172.16.0.99 now matches the local /22 discard route before the default. r2 drops it at once.
    send: [{from: r3, to: r2, label: "dst 172.16.0.99", color: "#e8590c", drop: "discard /22"}]
    tables: {"Packet with destination 172.16.0.99": {set: [[r2 (fixed), /22 discard, dropped]]}}
```
<!-- /only -->

<!-- only: srl -->
### Reading SR Linux's discard route entry
<!-- /only -->
<!-- only: frr -->
### Reading FRR's discard route entry
<!-- /only -->

<!-- only: srl -->
`show network-instance default route-table ipv4-unicast prefix 172.16.0.0/22` prints one row for the discard route. The columns that matter:
<!-- /only -->
<!-- only: frr -->
FRR installs the discard route for you as soon as an `area range` has an active component. `show ip route 172.16.0.0/22` on `r2` shows it. The parts that matter:
<!-- /only -->

| You see | It means |
|---|---|
<!-- only: srl -->
| `ospfv2` | Open Shortest Path First (OSPF) installed the aggregate |
| `True` | it is active in the Forwarding Information Base (FIB) |
| `Pref 255` | a high preference number. SR Linux prefers the lowest value ([SR Linux routing functions](https://documentation.nokia.com/srlinux/25-3/books/product-overview/sr-linux-rout-functions.html)), so any real `/22` route would beat it. The `/22` still beats `0.0.0.0/0` by longest-prefix match. |
| `blackholed [discard]` | traffic to unassigned space drops locally |
<!-- /only -->
<!-- only: frr -->
| `Known via "ospf"` | Open Shortest Path First (OSPF) installed it |
| `distance 110` | OSPF's administrative distance |
| `metric 0` | a local aggregate, not a path through a neighbor |
| `best` | it won Routing Information Base (RIB) selection |
| **`* unreachable (blackhole)`** (the next-hop line) | it sits in the Forwarding Information Base (FIB) and drops what it matches |
<!-- /only -->

<!-- only: srl -->
Step through that row on `r2` after Task 1, column by column:

```show
title: Reading r2's discard route, column by column
text: r2 (SR Linux) after Task 1 summarizes Area 1 into 172.16.0.0/22.
simplifies: "The one row for the /22, without the table's header lines and without its last column, the next-hop interface (also blackholed)."
scene: {type: terminal, host: "r2 (SR Linux 25.10.1)", prompt: "A:r2#", from: "ospf-multi-area-summarization, r2 after Task 1 (README output)"}
simulate:
  - caption: "OSPF put the /22 in r2's routing table itself: the owner reads ospfv2, and True means it is active, so it is in the FIB."
    run:
      cmd: show network-instance default route-table ipv4-unicast prefix 172.16.0.0/22
      out: |
        | 172.16.0.0/22 | 0 | ospfv2 | ospf_mgr | True | default | 10 | 255 | blackholed [discard] |
      hl: {ospfv2: info, "True": ok}
  - caption: "Metric 10 is the cost the summary carries too: the largest of its components' costs, which are all 10. Preference 255 is a high number, so a low priority: SR Linux prefers the lowest value, and any real route for the /22 would win over this one."
    run: {hl: {"| 255 |": warn}}
  - caption: "The next hop is blackholed [discard]: a packet for a part of 172.16.0.0/22 that no /24 covers is dropped right here, instead of following a default route out and looping back."
    run: {hl: {"blackholed [discard]": bad}}
```
<!-- /only -->
<!-- only: frr -->
The `/24`s still beat it by longest-prefix match, and the `/22` still beats `0.0.0.0/0`.
<!-- /only -->

## Summarize Area 1 into one /22

Look at `r3`'s Area 0 Link-State Database (LSDB) right now. `r2` injected **three separate Type 3 Summary-LSAs**, for `172.16.1.0/24`, `172.16.2.0/24`, and `172.16.3.0/24`. Now you collapse them into one `/22` summary on `r2`.

<!-- only: srl -->
**Predict.** When you summarize Area 1 into `172.16.0.0/22` on `r2`, what happens to the three old `/24` Type 3 LSAs in `r3`'s database? And what metric will the one `/22` carry? (Lab 1 measured `10` from `r2` to each `/24`.)
<!-- /only -->
<!-- only: frr -->
**Predict.** When you summarize Area 1 into `172.16.0.0/22` on `r2`, what happens to the three old `/24` Type 3 LSAs in `r3`'s database? And what metric will the one `/22` carry? (Lab 1 measured `20` from `r2` to each `/24`.)
<!-- /only -->

<!-- only: srl -->
**Task 1.** On ABR `r2`, summarize Area `0.0.0.1` into `172.16.0.0/22` (`advertise true`). The discard route depends on the area's `blackhole-aggregate` setting. SR Linux 25.10 already has it on: `r2`'s state read `blackhole-aggregate true` before anything was configured. The task sets it anyway, so the intent is written down where the next engineer will read it:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On ABR `r2`, summarize Area `0.0.0.1` into `172.16.0.0/22` (an area range is advertised unless you add `not-advertise`):
<!-- /only -->

<!-- only: srl -->
```on:r2
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.1 area-range 172.16.0.0/22 advertise true
set / network-instance default protocols ospf instance main area 0.0.0.1 blackhole-aggregate true
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
router ospf
 area 0.0.0.1 range 172.16.0.0/22
exit
end
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    router ospf 1
     area 1 range 172.16.0.0 255.255.252.0
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: |
    /configure router "Base" ospf 0 area 0.0.0.1 area-range 172.16.0.0/22 advertise true
    /configure router "Base" ospf 0 area 0.0.0.1 blackhole-aggregate true
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

<!-- only: srl -->
Check that `r3` now holds a single `172.16.0.0/22` summary, and that `r2` installed the local blackhole discard route:
<!-- /only -->
<!-- only: frr -->
Check that `r3` now holds a single `172.16.0.0/22` summary, and that `r2` installed a local discard route on its own:
<!-- /only -->

```on:r3
show ip ospf database summary
show ip ospf database summary 172.16.0.0
```

<!-- only: srl -->
```on:r2
show network-instance default route-table ipv4-unicast prefix 172.16.0.0/22
```
<!-- /only -->
<!-- only: frr -->
```on:r2
show ip route 172.16.0.0/22
```
<!-- /only -->

<!-- only: srl -->
```text
| 172.16.0.0/22 | 0 | ospfv2 | ospf_mgr | True | default | 10 | 255 | blackholed [discard] | blackholed |
```
<!-- /only -->
<!-- only: frr -->
```text
Routing entry for 172.16.0.0/22
  Known via "ospf", distance 110, metric 0, best
  Last update 00:00:04 ago
  * unreachable (blackhole), weight 1
```
<!-- /only -->

Test both paths in **Tests**. **Ping r3 → summarized prefix (172.16.1.1)** succeeds. **Ping r3 → unassigned address inside summary (172.16.0.99)** drops immediately at `r2`.

### What happened

<!-- only: srl -->
`r2` flushed the three `/24` Type 3 LSAs with `MaxAge = 3600`. It originated one `172.16.0.0/22` Type 3 Summary-LSA instead, at `Metric: 10`: the largest of its components' costs, which were all `10`. Both the Area 0 and Area 2 LSDBs shrank. Because `blackhole-aggregate` is on, the range also installed the `/22` discard route at preference `255`. That is a low priority, but the route is more specific than `0.0.0.0/0`, so it closes any potential summary loop.
<!-- /only -->
<!-- only: frr -->
`r2` flushed the three `/24` Type 3 LSAs. For a while you can see them at `LS age: 3600` (`MaxAge`) before they disappear. In one run they were still listed on `r2` and `r3` about 45 seconds after the commit, and gone some 20 seconds later. `r2` originated one `172.16.0.0/22` Type 3 Summary-LSA instead, at `Metric: 20`: the largest cost among its components. Both the Area 0 and Area 2 LSDBs shrank.

Without being asked, `ospfd` also installed the `/22` as an OSPF route pointing to `unreachable (blackhole)`. The real `/24`s still win by longest-prefix match. Anything else inside the `/22` is dropped at `r2` instead of looping.
<!-- /only -->

The summary itself is an ordinary Type 3 Summary-LSA. Its header names the prefix (Link State ID `172.16.0.0`) and the ABR that made it (Advertising Router `10.255.0.2`). Its body carries only a mask and one metric (RFC 2328 §A.4.4). These are the values `r3` showed for `r2`'s summary after Task 1:

<!-- only: srl -->
```figure
type: header
title: Body of r2's Summary-LSA for 172.16.0.0/22 after Task 1
note: "Layout from RFC 2328 A.4.4."
fields:
  - {name: Network Mask, bits: 32, value: 255.255.252.0, highlight: true, about: "The /22: together with the Link State ID 172.16.0.0 in the header, the prefix"}
  - {name: "0", bits: 8, value: 0, about: "Unused, always 0"}
  - {name: Metric, bits: 24, value: 10, about: "The cost from the ABR to the range: the largest cost among its components"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: Body of r2's Summary-LSA for 172.16.0.0/22 after Task 1
note: "Layout from RFC 2328 A.4.4."
fields:
  - {name: Network Mask, bits: 32, value: 255.255.252.0, highlight: true, about: "The /22: together with the Link State ID 172.16.0.0 in the header, the prefix"}
  - {name: "0", bits: 8, value: 0, about: "Unused, always 0"}
  - {name: Metric, bits: 24, value: 20, about: "The cost from the ABR to the range: the largest cost among its components"}
```
<!-- /only -->

The metric is 24 bits wide, wider than a router link's 16-bit cost. Its largest value, `0xffffff`, is LSInfinity, meaning "unreachable".

Step through the new summary and the two pings from the **Tests** panel:

<!-- only: srl -->
```show
title: "Summarizing Area 1 into 172.16.0.0/22 and dropping unassigned space"
text: "After Task 1, r3 holds one 172.16.0.0/22 Type 3 Summary-LSA. Watch where a ping to a real /24 goes, and where a ping to unassigned space stops."
simulate:
  - caption: "r2 flushes its three /24 Type 3 LSAs by flooding them with LS Age 3600 (MaxAge) and originates one 172.16.0.0/22 Type 3 at metric 10 into Area 0. r3 now has one entry where it had three."
    send:
      - {from: r2, to: r3, label: "Type 3 172.16.0.0/22", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 172.16.0.0, Mask: /22, Adv Router: 10.255.0.2, Metric: 10}, tag: [LSA, Mask, Metric]}
  - caption: "A ping with destination address 172.16.1.1 leaves r3, which matches only the /22 and sends it to r2. r2 holds the real 172.16.1.0/24, the longest match, so it forwards the packet to r1."
    send:
      - {path: [r3, r2, r1], label: "172.16.1.1 (matches /24 → r1)", color: "#2b8a3e", pdu: {proto: ICMP Echo request, Dst address: 172.16.1.1}}
  - caption: "A ping with destination address 172.16.0.99 also follows the /22 to r2. r2 has no /24 for 172.16.0.0, so its best match is the /22 discard route, more specific than 0.0.0.0/0. r2 drops the packet instead of sending it back out to Area 0."
    send:
      - {from: r3, to: r2, label: "172.16.0.99 (matches /22)", color: "#c92a2a", drop: "/22 discard route", pdu: {proto: ICMP Echo request, Dst address: 172.16.0.99}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Summarizing Area 1 into 172.16.0.0/22 and dropping unassigned space"
text: "After Task 1, r3 holds one 172.16.0.0/22 Type 3 Summary-LSA. Watch where a ping to a real /24 goes, and where a ping to unassigned space stops."
simulate:
  - caption: "r2 flushes its three /24 Type 3 LSAs by flooding them with LS Age 3600 (MaxAge) and originates one 172.16.0.0/22 Type 3 into Area 0 at metric 20, the largest cost among its components. r3 now has one entry where it had three."
    send:
      - {from: r2, to: r3, label: "Type 3 172.16.0.0/22", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 172.16.0.0, Mask: /22, Adv Router: 10.255.0.2, Metric: 20}, tag: [LSA, Mask, Metric]}
  - caption: "A ping with destination address 172.16.1.1 leaves r3, which matches only the /22 and sends it to r2. r2 holds the real 172.16.1.0/24, the longest match, so it forwards the packet to r1."
    send:
      - {path: [r3, r2, r1], label: "172.16.1.1 (matches /24 → r1)", color: "#2b8a3e", pdu: {proto: ICMP Echo request, Dst address: 172.16.1.1}}
  - caption: "A ping with destination address 172.16.0.99 also follows the /22 to r2. r2 has no /24 for 172.16.0.0, so its best match is the /22 blackhole route ospfd installed with the range, more specific than 0.0.0.0/0. r2 drops the packet instead of sending it back out to Area 0."
    send:
      - {from: r3, to: r2, label: "172.16.0.99 (matches /22)", color: "#c92a2a", drop: "/22 discard route", pdu: {proto: ICMP Echo request, Dst address: 172.16.0.99}}
```
<!-- /only -->

<!-- only: srl -->
### What if: no discard route, and a default route pointing back
<!-- /only -->
<!-- only: frr -->
### What if: choose the summary's cost, or hide the range
<!-- /only -->

<!-- only: srl -->
The loop in Concepts needs two things this lab doesn't have: no discard route on `r2`, and a default route on `r2` that points back at `r3`. Without a default route, `r2` simply has no match. In one run, with the discard route off, a ping from `r3` to `172.16.0.99` came back `Destination Net Unreachable` from `10.0.2.0` (`r2`). So build the dangerous case on purpose, watch it, then undo it.
<!-- /only -->
<!-- only: frr -->
FRR lets you override the largest-component rule. Give the range a fixed cost and look at `r3`:
<!-- /only -->

<!-- only: srl -->
Turn the discard route off and give `r2` a static default via `r3`:
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
router ospf
 area 0.0.0.1 range 172.16.0.0/22 cost 50
end
```
<!-- /only -->

<!-- only: srl -->
```on:r2
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.1 blackhole-aggregate false
set / network-instance default next-hop-groups group up nexthop 1 ip-address 10.0.2.1
set / network-instance default static-routes route 0.0.0.0/0 next-hop-group up
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r3
show ip ospf database summary 172.16.0.0
show ip route 172.16.0.0/22
```
<!-- /only -->

<!-- only: srl -->
Start this card, then ping `172.16.0.99` once from `h2` (`ping -c1 172.16.0.99`). Every dot is the same packet, going round again:
<!-- /only -->
<!-- only: frr -->
In one run, `r2`'s Summary-LSA came back with `Metric: 50` and a new sequence number, `80000003`. `r3`'s own summary of it into Area 2 showed `Metric: 60`, and `r3`'s route showed `metric 60`. A fixed cost is how operators make several ABRs advertise the same summary at deliberately different costs.
<!-- /only -->

<!-- only: srl -->
```show
title: Pings on the r2–r3 link
text: Live. With the discard route off and r2's default pointing at r3, one ping from h2 to 172.16.0.99 bounces until its TTL runs out.
live:
  link: r3:eth1
  filter: icmp
  label: "dst 172.16.0.99"
  color: "#c92a2a"
```
<!-- /only -->
<!-- only: frr -->
Now replace it with `not-advertise`, which turns the range into a filter:
<!-- /only -->

<!-- only: srl -->
In one run, a capture on `r3`'s `eth1` counted **62 copies** of that one echo request. Its Internet Protocol (IP) TTL went `62, 61, 60 …` down to `1`:
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
router ospf
 area 0.0.0.1 range 172.16.0.0/22 not-advertise
end
```
<!-- /only -->

<!-- only: srl -->
```text
15:52:12.578806 IP (tos 0x0, ttl 62, id 24822, ... proto ICMP (1), length 84)
15:52:12.578959 IP (tos 0x0, ttl 61, id 24822, ... proto ICMP (1), length 84)
15:52:12.578965 IP (tos 0x0, ttl 60, id 24822, ... proto ICMP (1), length 84)
...
15:52:12.580492 IP (tos 0x0, ttl 2, id 24822, ... proto ICMP (1), length 84)
15:52:12.580520 IP (tos 0x0, ttl 1, id 24822, ... proto ICMP (1), length 84)
```
<!-- /only -->
<!-- only: frr -->
`r3` now has no `172.16` route at all, and `r2` has no discard route either. Restore the lab's range, so the checks stay as the lab expects:
<!-- /only -->

<!-- only: srl -->
`h2` sent it with TTL 64. `r4` and `r3` took two off before it first reached the link, and each router in the loop takes one more. All 62 trips took under 2 milliseconds. With `blackhole-aggregate` back on, the same ping crossed the link once and stopped at `r2`. Put it back:
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
router ospf
 no area 0.0.0.1 range 172.16.0.0/22
 area 0.0.0.1 range 172.16.0.0/22
end
```
<!-- /only -->

<!-- only: srl -->
```on:r2
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.1 blackhole-aggregate true
delete / network-instance default static-routes
delete / network-instance default next-hop-groups
commit now
```
<!-- /only -->
<!-- only: frr -->
With the range back, in one run, a ping from `h2` to `172.16.0.99` crossed the `r2–r3` link exactly once. It stopped silently at `r2`'s discard route. Watch it yourself with this card while you ping:
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: SR Linux vs FRR blackhole defaults and overlapping Link State IDs</summary>
<!-- /only -->
<!-- only: frr -->
```show
title: Pings on the r2–r3 link
text: Live. Ping 172.16.0.99 from h2 (it stops at r2) and 172.16.1.1 (it carries on to r1).
live:
  link: r3:eth1
  filter: icmp
  label: "ICMP"
  color: "#e8590c"
```
<!-- /only -->

<!-- only: srl -->
- **Discard-route defaults:** both platforms in this series install it without being asked. FRR adds a `blackhole` route for every active, advertised `area range` (ospf_abr_manage_discard_routes() in the source); SR Linux adds one when the area's `blackhole-aggregate` is `true`, which is its default (`Pref 255`, `blackholed`). The what-if above turns it off to show what it protects against.
- **Why the discard route is local only:** neither implementation advertises the discard route. It exists in `r2`'s routing table to catch what the summary attracts. Other routers see only the Type 3. Remove the range and the discard route goes with it.
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: discard-route defaults and overlapping Link State IDs</summary>

- **Discard-route defaults:** FRR installs the local `blackhole` route automatically for every active `area range` (metric `0`, distance `110`). FRR 10.4 has no setting to turn it off. SR Linux 25.10 does the same by default, through its `blackhole-aggregate` setting (see the SR Linux version of this lab). With `not-advertise`, nothing is advertised and no discard route is installed. In one run, `show ip route 172.16.0.0/22` on `r2` then answered `% Network not in table`.
- **Why the discard route is local only:** FRR does not advertise the discard route. It exists in `r2`'s routing table to catch what the summary attracts. Other routers see only the Type 3. Remove the range and the discard route goes with it.
<!-- /only -->
- **Overlapping Link State IDs:** a Summary-LSA is named by its network address, so a `/22` and a `/24` that both start at `172.16.0.0` would want the same Link State ID. RFC 2328 Appendix E resolves it by giving the more specific one an ID with its host bits set. In one run of the FRR version of this lab with an extra `172.16.0.1/24` on `r1` and no range, `r2` advertised that `/24` as Link State ID `172.16.0.255` next to a `/22` at `172.16.0.0`. This lab leaves `172.16.0.0/24` unassigned, so the discard route has a real gap to catch.

</details>

```quiz
question: "After Task 1, `r1`'s `172.16.2.0/24` flaps. What does `r3` see?"
choices:
  - text: "A withdrawn and then re-advertised Type 3 for 172.16.2.0/24"
    why: "That /24 isn't advertised into Area 0 any more; only the /22 is."
  - text: "Nothing: the /22 stays up while any component is up"
    correct: true
    why: "The flap stays inside Area 1. The summary only changes if its highest component cost changes or every component disappears."
  - text: "The /22 is flushed and re-originated"
    why: "The /22 is only flushed when the last component goes down. Two others are still up."
```

<!-- only: srl -->
```quiz
question: "Why does `r2`'s `172.16.0.0/22` discard route not break traffic for `172.16.1.1`?"
choices:
  - text: "Longest-prefix match: the real 172.16.1.0/24 is more specific than the /22"
    correct: true
    why: "The router always prefers the most specific route. Only addresses with no /24 fall through to the discard /22."
  - text: "The discard route has preference 255, so any other route wins"
    why: "Preference only compares routes for the same prefix. The /24 wins because it is more specific, before preference is even looked at."
  - text: "Discard routes only apply to traffic arriving from Area 0"
    why: "A route applies to every packet the router forwards, whatever its ingress interface."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why does `r2`'s `172.16.0.0/22` discard route not break traffic for `172.16.1.1`?"
choices:
  - text: "Longest-prefix match: the real 172.16.1.0/24 is more specific than the /22"
    correct: true
    why: "The router always prefers the most specific route. Only addresses with no /24 fall through to the discard /22."
  - text: "The discard route has a weak administrative distance, so any other route wins"
    why: "Distance only compares routes for the same prefix. The /24 wins because it is more specific, before distance is even looked at."
  - text: "Discard routes only apply to traffic arriving from Area 0"
    why: "A route applies to every packet the router forwards, whatever its ingress interface."
```
<!-- /only -->

```quiz
question: "Without the discard route, why does a packet with destination `172.16.0.99` loop between `r2` and `r3`?"
choices:
  - text: "r3 sends it to r2 because of the /22, and r2 sends it back because its only match is the default route"
    correct: true
    why: "Each router follows its own best match, and those two matches point at each other until the TTL runs out."
  - text: "r2 floods it like an LSA"
    why: "Data packets are forwarded, never flooded. The loop comes from two routes pointing at each other."
  - text: "OSPF sends an error back to r3, which retries"
    why: "OSPF doesn't carry data traffic or errors for it. The packet itself bounces until its TTL hits 0."
```

## Summary

- By default an Area Border Router (ABR) sends one Summary-LSA per subnet, so a flapping subnet still causes
  updates in other areas.
- An area range replaces those subnets with a single summary. The summary stays up as long as one component is up.
- The summary's metric is the largest cost among its active components, not the smallest or the average.
- A summary attracts traffic for addresses that don't exist. If the ABR then follows a default route back, the
  packet loops until its Time to Live (TTL) runs out.
- A discard route for the summary on the ABR stops the loop. Real subnets still win, because they are more specific.
<!-- only: srl -->
- You replaced three summaries with one /22 on r2, and r3 then held one entry at metric 10.
- With the discard route turned off and a default route added, one echo request crossed the r2–r3 link 62 times. With
  the discard route back on, it crossed once.
<!-- /only -->
<!-- only: frr -->
- You replaced three summaries with one /22 on r2, and r3 then held one entry at metric 20.
- You then gave the range a fixed cost, and hid it completely. With the range restored, one ping to an unassigned
  address crossed the r2–r3 link once and stopped at the discard route.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Area range | An address and mask on the ABR that collapses matching subnets into one summary | Area ranges and summary metric rules |
| Component | A subnet inside a range | Area ranges and summary metric rules |
| Flap isolation | The summary stays unchanged while components inside the area go up and down | Area ranges and summary metric rules |
| Maximum component metric | The rule that a summary carries the largest cost among its active components | Area ranges and summary metric rules |
<!-- only: srl -->
| Discard (blackhole) route | A local route that drops whatever matches it | Why summarizing requires a blackhole discard route |
| Longest-prefix match | The most specific matching route wins | Why summarizing requires a blackhole discard route |
| Route preference | The number SR Linux uses to choose between routes for the same prefix; the lowest wins | Reading SR Linux's discard route entry |
<!-- /only -->
<!-- only: frr -->
| Discard (blackhole) route | A local route that drops whatever matches it | Why summarizing requires a discard route |
| Longest-prefix match | The most specific matching route wins | Why summarizing requires a discard route |
| Administrative distance | The number FRR shows as the distance of a route; 110 for OSPF, including this discard route | Reading FRR's discard route entry |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-multi-area-summarization
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-multi-area-summarization-frr
```
<!-- /only -->

## Security lens

<!-- only: srl -->
- Picture a summarizing ABR with no local discard route, and a default route pointing back at the backbone. An attacker can scan unassigned addresses inside `172.16.0.0/22` to trigger a forwarding loop between the two. In this lab's what-if, one echo request crossed the `r2–r3` link 62 times before its TTL ran out. That is a routing-loop Denial of Service (DoS).
- Notice it: `show network-instance default route-table ipv4-unicast prefix 172.16.0.0/22` (SR Linux) or `show ip route 172.16.0.0/22` (FRR) should show a local `blackholed` / `blackhole` discard route.
- Stop it: always keep `blackhole-aggregate true` (or automatic discard routes) enabled whenever summarizing on an ABR.
<!-- /only -->
<!-- only: frr -->
- Picture a summarizing ABR with no local discard route, and a default route pointing back at the backbone. An attacker can scan unassigned addresses inside `172.16.0.0/22` to trigger a forwarding loop between the two. In the SR Linux version of this lab, with its discard route turned off, one echo request crossed the `r2–r3` link 62 times before its TTL ran out. That is a routing-loop Denial of Service (DoS).
- Notice it: `show ip route 172.16.0.0/22` on the ABR should show a local `blackhole` discard route.
- Stop it: keep a discard route for every summary an ABR advertises. FRR adds it automatically; on platforms that don't (Nokia's `blackhole-aggregate`, in the vendor tabs), turn it on.
<!-- /only -->

## Further consideration

1. If Area 1 had **two** ABRs (`r2a` and `r2b`) both summarizing `172.16.0.0/22` into Area 0, how can summarization hide intra-area distance and pull Area 0 traffic to the wrong ABR — or black-hole traffic if Area 1 partitions internally?
2. Why does RFC 2328 §12.4.3 set a summary LSA's metric to the *maximum* cost among its active component subnets (rather than the minimum or average)?

## Reference

- [RFC 2328 §3.5 & §12.4.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-3): Area address ranges and summary metric rules; one route per range, hiding the subnetting (§3.5, Introduction)
- [RFC 2178 Appendix G.7](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.7): changes from RFC 1583, including the maximum summary-cost rule; the routing loop that led to the change
- [RFC 3101 §2.2](https://www.rfc-editor.org/rfc/rfc3101.html#section-2.2): Type-7 address ranges on NSSA border routers
<!-- only: srl -->
- [Nokia SR Linux 25.3 routing functions](https://documentation.nokia.com/srlinux/25-3/books/product-overview/sr-linux-rout-functions.html): lowest route preference value wins
<!-- /only -->
- [RFC 2328 Appendix E](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-E): Overlapping Link State IDs for different prefix lengths
- [RFC 2328 §A.4.4](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): Summary-LSA body (mask, 24-bit metric); LSInfinity
- [FRR source ospfd/ospf_abr.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_abr.c): range cost = largest component, `cost` override, `OSPF_STUB_MAX_METRIC_SUMMARY_COST` in max-metric mode
<!-- only: srl -->
- Live output from this lab (Dec 2026): `r3`'s LSDB before and after, `r2`'s discard route and `blackhole-aggregate` state, the Net Unreachable and the 62-copy loop in the what-if
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `area-range` and `blackhole-aggregate`
<!-- /only -->
<!-- only: frr -->
- [FRR source ospfd/ospf_zebra.c and ospf_vty.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_zebra.c): `ospf_zebra_add_discard()` installs the blackhole route; no CLI command turns it off
- Live output from this lab (Dec 2026): `r3`'s LSDB and routes, `r2`'s discard route, the `cost 50` and `not-advertise` runs, the single-crossing ping, the overlapping Link State ID run
<!-- /only -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area range` and automatic discard routes

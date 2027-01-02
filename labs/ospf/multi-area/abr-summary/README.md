# Why areas exist, ABRs, and Type 3 Summary-LSAs

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: each router
floods a description of its own links, and every router holds the same map and computes its routes
from it. The module's first lab, `ospf-adjacencies-hellos`, tells OSPF's story.

**The problem: one map for everyone gets big.** In a single area every router stores every
description and reruns its shortest-path calculation after every change, anywhere. **Areas** split
the network so that each router holds the detailed map of its own area only. An Area Border Router
(ABR) joins an area to the backbone and passes a short summary across, a price for each prefix
instead of the links behind it.

**Where it came from.** Areas are OSPF's own addition: its Internet Engineering Task Force (IETF)
working group added an area routing scheme to the link-state ideas it inherited,
"enabling information hiding/protection/reduction" (Request for Comments (RFC) 2328 §1.3). In 1991
John Moy, who wrote the OSPF specification, judged router memory the most likely limit on an OSPF network's size: his
example router had 2 megabytes in all (RFC 1245 §3.3, §3.6). The reading
`ospf-reading-areas-external-and-stubs` tells how the first networks met that limit.

**Where this lab fits.** This is the first of three labs in the multi-area series. It brings `r2` into
the backbone and watches summaries cross the border. The next labs, `summarization` and
`virtual-links`, shrink those summaries and repair an area cut off from the backbone.

## Before you start

<!-- only: srl -->
- `ospf-lsdb-spf-ecmp`: reading the Open Shortest Path First (OSPF) database on SR Linux and FRR, what Type 1 Router-LSAs and
<!-- /only -->
<!-- only: frr -->
- `ospf-lsdb-spf-ecmp-frr`: reading the Open Shortest Path First (OSPF) database, what Type 1 Router-LSAs and
<!-- /only -->
  Type 2 Network-LSAs describe, how flooding works, and how Dijkstra's Shortest Path First (SPF) calculation adds up link costs.

## Scenario

<!-- only: srl -->
Four routers span a multi-area OSPF network. `r1` and `r2` run Nokia SR Linux; `r3` and `r4` run FRRouting (FRR). Area 1 (`r1–r2`) and Area 2 (`r3–r4`) are already up. `r1` originates `h1`'s Local Area Network (LAN), `192.168.1.0/24`, plus three `/24` subnets, `172.16.1–3.0/24`. `r2` has not yet enabled Area `0.0.0.0` toward `r3`. In this lab you bring `r2` into the backbone and watch Type 3 Summary Link-State Advertisements (Summary-LSAs) cross the area border.
<!-- /only -->
<!-- only: frr -->
Four FRRouting (FRR) routers span a multi-area OSPF network. Area 1 (`r1–r2`) and Area 2 (`r3–r4`) are already up. `r1` originates `h1`'s Local Area Network (LAN), `192.168.1.0/24`, plus three `/24` subnets, `172.16.1–3.0/24`. `r2` has not yet enabled Area `0.0.0.0` toward `r3`. In this lab you bring `r2` into the backbone and watch Type 3 Summary Link-State Advertisements (Summary-LSAs) cross the area border.
<!-- /only -->

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
<!-- only: srl -->
| `r1` | SR Linux | Area 1 internal router | `10.255.0.1/32` (`system0`), `lo0.1–3` `172.16.1–3.1/24` | `e1-1` `192.168.1.1/24` → h1, `e1-2` `10.0.1.0/31` → r2 (Area 1) |
| `r2` | SR Linux | Area Border Router (ABR), Area 1 ↔ Area 0 | `10.255.0.2/32` (`system0`) | `e1-1` `10.0.1.1/31` → r1 (Area 1), `e1-2` `10.0.2.0/31` → r3 (Area 0) |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Area 1 internal router | `10.255.0.1/32` (`lo`), `lo0` `172.16.1–3.1/24` | `eth1` `192.168.1.1/24` → h1, `eth2` `10.0.1.0/31` → r2 (Area 1) |
| `r2` | FRR | Area Border Router (ABR), Area 1 ↔ Area 0 | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1 (Area 1), `eth2` `10.0.2.0/31` → r3 (Area 0) |
<!-- /only -->
| `r3` | FRR | ABR (Area 0 ↔ Area 2) | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r2 (Area 0), `eth2` `10.0.3.0/31` → r4 (Area 2) |
| `r4` | FRR | Area 2 ↔ Area 3 border | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r3 (Area 2), `eth2` `192.168.2.1/24` → h2 (Area 3) |

## Concepts for this lab

For the full background on multi-area OSPF, summarization, virtual links, external routes, and stub areas, read `ospf-reading-areas-external-and-stubs`. Everything you need for this lab is taught here.

### Why areas exist and how ABRs work

<!-- only: srl -->
**The problem.** In one flat area (`ospf-lsdb-spf-lsa-flooding`), every router holds the map of every link. When one link flaps anywhere, a new Router-LSA floods across the whole network. Every router then re-runs the full Dijkstra SPF calculation.
<!-- /only -->
<!-- only: frr -->
**The problem.** In one flat area (`ospf-lsdb-spf-lsa-flooding-frr`), every router holds the map of every link. When one link flaps anywhere, a new Router-LSA floods across the whole network. Every router then re-runs the full Dijkstra SPF calculation.
<!-- /only -->

**The fix.** Request for Comments (RFC) 2328 §3 limits that blast radius. It splits the network into **areas**, arranged around a central **backbone, Area `0.0.0.0`** (Area 0 for short):

- Each area keeps its own **Link-State Database (LSDB)**: its own Type 1 Router-LSAs and Type 2 Network-LSAs. `r1`'s Router-LSA never leaves Area 1. So a link flap inside Area 1 triggers a full SPF run only on Area 1 routers.
- An **ABR** connects Area 0 to one or more non-backbone areas (RFC 2328 §3.3). It keeps a separate LSDB for each area it touches. It sets the **`B`-bit** (`0x1`) in its Router-LSAs to say "I am a border router". And it translates what it knows inside one area into **Type 3 Summary-LSAs** for the others (RFC 2328 §12.4.3).
<!-- only: srl -->
- Which routers count as ABRs? Under the original RFC 2328, interfaces in two areas were enough. FRR 10.4 follows the later **RFC 3509** by default ([FRR ospf abr-type](https://docs.frrouting.org/en/latest/ospfd.html)), and SR Linux lists RFC 3509 among its supported standards ([Nokia SR Linux standards](https://documentation.nokia.com/srlinux/23-10/books/product-overview/dita_standards.html)); in this lab r2 (SR Linux) behaved as the RFC describes. RFC 3509 requires an **active Area `0.0.0.0` attachment** before a router acts as an ABR and originates Type 3 summaries. That stops a border router with no way into the backbone from advertising paths it can't deliver.
<!-- /only -->
<!-- only: frr -->
- Which routers count as ABRs? Under the original RFC 2328, interfaces in two areas were enough. FRR 10.4 follows the later **RFC 3509** by default (`ospf abr-type cisco`; [FRR documentation](https://docs.frrouting.org/en/latest/ospfd.html)). RFC 3509 requires an **active Area `0.0.0.0` attachment** before a router acts as an ABR and originates Type 3 summaries. That stops a border router with no way into the backbone from advertising paths it can't deliver.
<!-- /only -->

<details class="deeper"><summary>Going deeper: exactly what RFC 3509 requires</summary>

RFC 3509 §2.1 defines two levels of "attached". They matter at different moments:

- An area is **actively attached** if the router has at least one interface in it that is not
  `Down`. Under the Cisco interpretation (FRR's default, `ospf abr-type cisco`), a router is an
  ABR when it has more than one actively attached area and one of them is Area 0. So the moment
<!-- only: srl -->
  Task 1 brings `e1-2` up in Area 0, `r2` is an ABR. It sets the B-bit and summarizes Area 1's
<!-- /only -->
<!-- only: frr -->
  Task 1 brings `r2`'s Area 0 interface up in Area 0, `r2` is an ABR. It sets the B-bit and summarizes Area 1's
<!-- /only -->
  **intra-area** routes into Area 0, even before `r3` answers.
- A router has an **active backbone connection** when Area 0 is actively attached *and* it has at
  least one `Full` neighbor there. Only then does it also summarize **inter-area** routes (learned
  from Area 0) into its other areas. That's the step that lets `r1` learn Area 2.

`r4` has interfaces in Areas 2 and 3 and none in Area 0, so it is not an ABR at all: no B-bit and
no summaries. It still runs SPF over both areas. It can use summaries it hears in Area 2 for its
own routing. But nothing it knows about Area 3 leaves it. The RFC's second interpretation differs
only in requiring Area 0 to be *configured* rather than actively attached.

**Why RFC 3509 was written.** Its authors, from Alcatel, Redback and Procket, describe a trap in the original rule. A router in two areas calls itself an ABR, so it may use only the summaries it hears from the backbone. If it has no backbone connection, it hears none. Routers behind it may still choose it as the best way out, and it drops their traffic. The memo then defines two vendors' interpretations, Cisco's and International Business Machines (IBM)'s, that avoid this ([RFC 3509 §1.2](https://www.rfc-editor.org/rfc/rfc3509.html#section-1.2)).

</details>

Step through what makes `r2` an ABR under RFC 3509:

<!-- only: srl -->
```show
title: Two areas aren't enough; an ABR needs Area 0
text: r2 has interfaces in Area 1 today. Watch when it starts summarizing.
simplifies: Shows one prefix, 172.16.1.0/24; the Hellos and database exchange on the new Area 0 link are compressed into one step.
start:
  ports:
    r2:e1-2: {text: no Area 0 yet, tone: warn}
simulate:
  - caption: r1 floods its Router-LSA (Type 1) with 172.16.1.0/24. It stays in Area 1, where r2 holds the full Area 1 map.
    send: [{from: r1, to: r2, label: "Type 1 · Area 1", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, Area: 0.0.0.1, LSA: Router-LSA 10.255.0.1, Stub: 172.16.1.0/24}, tag: [Area, LSA], color: "#1c7ed6"}]
  - caption: Without an active Area 0 attachment, RFC 3509 says r2 is not an ABR, so it originates no Type 3 summaries at all. Nothing about Area 1 leaves r2.
    ports: {r2:e1-1: {text: not an ABR, tone: muted}}
  - caption: Once e1-2 runs in Area 0.0.0.0, r2 sets the B-bit in its Router-LSAs and starts summarizing Area 1 into Area 0 as Type 3 Summary-LSAs. They reach r3 once the two routers go Full.
    send: [{from: r2, to: r3, label: "Type 3 · 172.16.1.0/24", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 172.16.1.0, Adv Router: 10.255.0.2, Mask: 255.255.255.0, Metric: 10}, tag: [LSA, Metric], color: "#2b8a3e"}]
    ports: {r2:e1-2: {text: Area 0 · Full, tone: ok}, r2:e1-1: {text: ABR · B-bit, tone: ok}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Two areas aren't enough; an ABR needs Area 0
text: r2 has interfaces in Area 1 today. Watch when it starts summarizing.
simplifies: Shows one prefix, 192.168.1.0/24; the Hellos and database exchange on the new Area 0 link are compressed into one step.
start:
  ports:
    r2:eth2: {text: no Area 0 yet, tone: warn}
simulate:
  - caption: r1 floods its Router-LSA (Type 1) with 192.168.1.0/24. It stays in Area 1, where r2 holds the full Area 1 map.
    send: [{from: r1, to: r2, label: "Type 1 · Area 1", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, Area: 0.0.0.1, LSA: Router-LSA 10.255.0.1, Stub: 192.168.1.0/24}, tag: [Area, LSA], color: "#1c7ed6"}]
  - caption: Without an active Area 0 attachment, RFC 3509 says r2 is not an ABR, so it originates no Type 3 summaries at all. Nothing about Area 1 leaves r2.
    ports: {r2:eth1: {text: not an ABR, tone: muted}}
  - caption: Once eth2 runs in Area 0.0.0.0, r2 sets the B-bit in its Router-LSAs and starts summarizing Area 1 into Area 0 as Type 3 Summary-LSAs. They reach r3 once the two routers go Full.
    send: [{from: r2, to: r3, label: "Type 3 · 192.168.1.0/24", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 192.168.1.0, Adv Router: 10.255.0.2, Mask: 255.255.255.0, Metric: 20}, tag: [LSA, Metric], color: "#2b8a3e"}]
    ports: {r2:eth2: {text: Area 0 · Full, tone: ok}, r2:eth1: {text: ABR · B-bit, tone: ok}}
```
<!-- /only -->

### Type 3 Summary-LSAs: a price, not a map

**The gist.** An ABR doesn't copy one area's map into the next. It tells the next area only *what* it can reach and *how far away* it is.

<!-- only: srl -->
```figure
type: header
title: Type 3 Summary-LSA body, for 172.16.1.0/24 advertised by r3
note: "Layout from RFC 2328 Appendix A.4.4. The 20-byte LSA header comes first."
fields:
  - {name: Network Mask, bits: 32, value: "255.255.255.0", about: "Mask of the destination prefix; the prefix itself is the Link State ID in the LSA header"}
  - {name: TOS, bits: 8, value: 0, about: "Always 0 (RFC 2328 A.4.4). The per-TOS metrics that can follow were never deployed (RFC 4915)"}
  - {name: Metric, bits: 24, value: 20, highlight: true, about: "Cost from the ABR to the destination"}
```
<!-- /only -->
<!-- only: frr -->
```figure
type: header
title: Type 3 Summary-LSA body, for 172.16.1.0/24 advertised by r3
note: "Layout from RFC 2328 Appendix A.4.4. The 20-byte LSA header comes first."
fields:
  - {name: Network Mask, bits: 32, value: "255.255.255.0", about: "Mask of the destination prefix; the prefix itself is the Link State ID in the LSA header"}
  - {name: TOS, bits: 8, value: 0, about: "Always 0 (RFC 2328 A.4.4). The per-TOS metrics that can follow were never deployed (RFC 4915)"}
  - {name: Metric, bits: 24, value: 30, highlight: true, about: "Cost from the ABR to the destination"}
```
<!-- /only -->

A **Type 3 Summary-LSA** answers one question: *which prefix can this ABR reach, and at what cost?* It carries **no link map at all**. It holds only the destination prefix (`Link State ID` plus `Network Mask`) and a 24-bit cumulative `Metric`.

<!-- only: srl -->
Think of international mail. Inside a country (one area), the postal service knows every street address. At the border (an ABR), it hands over a pouch labeled only *"for Country B, cost 20"*. The street map stays inside.
<!-- /only -->
<!-- only: frr -->
Think of international mail. Inside a country (one area), the postal service knows every street address. At the border (an ABR), it hands over a pouch labeled only *"for Country B, cost 30"*. The street map stays inside.
<!-- /only -->

To price an inter-area route, a router does **not** re-run Dijkstra on the remote area (RFC 2328 §16.2). It does one addition:

`total cost = (intra-area SPF cost to the Advertising ABR) + (Metric inside the Type 3 Summary-LSA)`

<!-- only: srl -->
For example, `r4` in Area 2 has intra-area cost `10` to ABR `r3`. `r3` advertises `172.16.1.0/24` in a Type 3 Summary-LSA with `Metric: 20`. So `r4` installs `172.16.1.0/24` at total cost `10 + 20 = 30`, via `r3`.
<!-- /only -->
<!-- only: frr -->
For example, `r4` in Area 2 has intra-area cost `10` to ABR `r3`. `r3` advertises `172.16.1.0/24` in a Type 3 Summary-LSA with `Metric: 30`. So `r4` installs `172.16.1.0/24` at total cost `10 + 30 = 40`, via `r3`.
<!-- /only -->

Step through `r4`'s one addition:

<!-- only: srl -->
```show
title: r4 adds two numbers instead of running SPF on Area 1
text: r4 in Area 2 prices 172.16.1.0/24 using only its own Area 2 map and r3's Type 3.
simplifies: Uses the costs from the example above; SPF over Area 2 itself is shown as its result only.
tables:
  "r4: inter-area route to 172.16.1.0/24":
    columns: [part, value]
    rows: []
simulate:
  - caption: r3 floods a Type 3 into Area 2, "I reach 172.16.1.0/24 at cost 20", with Advertising Router 10.255.0.3.
    send: [{from: r3, to: r4, label: "Type 3 · 172.16.1.0/24 · 20", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.2, LSA: Summary-LSA 172.16.1.0, Adv Router: 10.255.0.3, Mask: 255.255.255.0, Metric: 20}, tag: [Adv Router, Metric], color: "#1c7ed6"}]
    tables: {"r4: inter-area route to 172.16.1.0/24": {set: [[Type 3 metric from r3, "20"]]}}
  - caption: r4's own SPF over Area 2 already says ABR r3 is 10 away, out eth1.
    tables: {"r4: inter-area route to 172.16.1.0/24": {set: [[r4's cost to r3, "10"]]}}
  - caption: r4 adds them and installs 172.16.1.0/24 as an inter-area route (O IA) at 30 via r3. It never saw r1's links or Area 0's.
    tables: {"r4: inter-area route to 172.16.1.0/24": {set: [[total, "30 via r3 (O IA)"]]}}
  - caption: A packet with destination address 172.16.1.1 follows that route via r3, which knows the next step.
    send: [{path: [r4, r3, r2, r1], label: "dst 172.16.1.1", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: r4 adds two numbers instead of running SPF on Area 1
text: r4 in Area 2 prices 172.16.1.0/24 using only its own Area 2 map and r3's Type 3.
simplifies: Uses the costs from the example above; SPF over Area 2 itself is shown as its result only.
tables:
  "r4: inter-area route to 172.16.1.0/24":
    columns: [part, value]
    rows: []
simulate:
  - caption: r3 floods a Type 3 into Area 2, "I reach 172.16.1.0/24 at cost 30", with Advertising Router 10.255.0.3.
    send: [{from: r3, to: r4, label: "Type 3 · 172.16.1.0/24 · 30", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.2, LSA: Summary-LSA 172.16.1.0, Adv Router: 10.255.0.3, Mask: 255.255.255.0, Metric: 30}, tag: [Adv Router, Metric], color: "#1c7ed6"}]
    tables: {"r4: inter-area route to 172.16.1.0/24": {set: [[Type 3 metric from r3, "30"]]}}
  - caption: r4's own SPF over Area 2 already says ABR r3 is 10 away, out eth1.
    tables: {"r4: inter-area route to 172.16.1.0/24": {set: [[r4's cost to r3, "10"]]}}
  - caption: r4 adds them and installs 172.16.1.0/24 as an inter-area route (O IA) at 40 via r3. It never saw r1's links or Area 0's.
    tables: {"r4: inter-area route to 172.16.1.0/24": {set: [[total, "40 via r3 (O IA)"]]}}
  - caption: A packet with destination address 172.16.1.1 follows that route via r3, which knows the next step.
    send: [{path: [r4, r3, r2, r1], label: "dst 172.16.1.1", color: "#e8590c"}]
```
<!-- /only -->

### Between areas, OSPF trusts the price: the Backbone Rule

ABRs pass on cumulative costs without maps. So **between areas, OSPF behaves like a distance-vector protocol**: a router trusts the cost its neighbor reports instead of checking the map itself. That has a known danger. Picture Areas 1, 2 and 3 wired in a triangle, with no central hub. An ABR could re-advertise a prefix around the ring, and a classic routing loop forms.

To make inter-area loops impossible, **RFC 2328 §3.2** enforces the **Backbone Rule**:

1. Every non-backbone area must attach to Area `0.0.0.0`, and Area 0 must be contiguous (in one piece). Together they form a loop-free hub-and-spoke tree of areas.
2. Into Area 0, an ABR summarizes only routes **inside its own areas** (intra-area). Into a non-backbone area, it summarizes both intra-area and inter-area routes (RFC 2328 §12.4.3). So a summary learned from a non-backbone area is never advertised back into Area 0.
3. An ABR builds its inter-area routes only from summaries heard **in Area 0** (§16.2). So all inter-area traffic crosses the backbone.
4. Every router prefers an **intra-area (`O`)** route over an **inter-area (`O IA`)** route, whatever the cost (RFC 2328 §16.2, step 6). So a router inside Area 1 never detours through Area 0 to reach a prefix in its own area.

### Reading a Summary-LSA

<!-- only: srl -->
On FRR, `show ip ospf database summary 172.16.1.0` prints every Type 3 for that prefix, grouped by area. An ABR such as `r3` holds a copy in each area it touches, so the same prefix appears twice:
<!-- /only -->
<!-- only: frr -->
`show ip ospf database summary 172.16.1.0` prints every Type 3 for that prefix, grouped by area. An ABR such as `r3` holds a copy in each area it touches, so the same prefix appears twice:
<!-- /only -->

| Field | What it tells you | On `r3` in Area 0 | On `r3` in Area 2 |
|---|---|---|---|
| `Link State ID` | the prefix's network address | `172.16.1.0` | `172.16.1.0` |
| `Network Mask` | the prefix length | `/24` | `/24` |
| `Advertising Router` | the ABR that originated this copy; it changes at each border | `10.255.0.2` | `10.255.0.3` (re-originated) |
<!-- only: srl -->
| `TOS 0 Metric` | the cumulative cost from that ABR | `10` | `20` |
<!-- /only -->
<!-- only: frr -->
| `TOS 0 Metric` | the cumulative cost from that ABR | `20` | `30` |
<!-- /only -->

<!-- only: srl -->
On SR Linux, `show network-instance default protocols ospf database` lists these entries as `summary-lsa`.

Step through that output on `r3` in a real run, before and after Task 1:

```show
title: Reading r3's two copies of one Summary-LSA
text: "r3 (FRR) is the ABR between Area 0 and Area 2. Read before Task 1 makes r2 an ABR, then 30 s after."
simplifies: "The Options and flags lines are left out of each LSA, and the routing table is cut to the three Area 1 routes."
scene: {type: terminal, host: "r3 (FRR 10.4.1)", prompt: "r3#", from: "ospf-multi-area-abr-summary, r3 before and after Task 1 (throwaway run, Dec 21)"}
simulate:
  - caption: "Before Task 1, r2 is not yet an ABR, so nothing summarizes Area 1: both of r3's areas hold no Type 3 for 172.16.1.0."
    run:
      cmd: show ip ospf database summary 172.16.1.0
      out: |2
                        Summary Link States (Area 0.0.0.0)

                        Summary Link States (Area 0.0.0.2)
      hl: {"Summary Link States": muted}
  - caption: "After: in Area 0, the copy r2 originated. Link State ID and mask name the prefix, Advertising Router is r2, and the metric is r2's own cost to it, 10."
    run:
      cmd: show ip ospf database summary 172.16.1.0
      out: |2
                        Summary Link States (Area 0.0.0.0)
          Link State ID: 172.16.1.0 (summary Network Number)
          Advertising Router: 10.255.0.2
          LS Seq Number: 80000002
          Network Mask: /24
                TOS: 0  Metric: 10
      hl: {"Advertising Router: 10.255.0.2": info, "Metric: 10": ok}
  - caption: "In Area 2, a different LSA for the same prefix: r3 re-originated it. The Advertising Router is now r3, and the metric is cumulative: r3's 10 to r2 plus r2's 10 = 20."
    run:
      cmd: ""
      out: |2
                        Summary Link States (Area 0.0.0.2)
          Link State ID: 172.16.1.0 (summary Network Number)
          Advertising Router: 10.255.0.3
          LS Seq Number: 80000001
          Network Mask: /24
                TOS: 0  Metric: 20
      hl: {"Advertising Router: 10.255.0.3": warn, "Metric: 20": ok}
  - caption: "r3's own route to the prefix uses the Area 0 copy: N IA (inter-area) at 20, via r2. So do the other two Area 1 /24s."
    run:
      cmd: show ip ospf route
      out: |
        N IA 172.16.1.0/24         [20] area: 0.0.0.0
                                   via 10.0.2.0, eth1
        N IA 172.16.2.0/24         [20] area: 0.0.0.0
                                   via 10.0.2.0, eth1
        N IA 172.16.3.0/24         [20] area: 0.0.0.0
                                   via 10.0.2.0, eth1
      hl: {"N IA 172.16.1.0/24         [20]": ok}
```
<!-- /only -->
<!-- only: frr -->
In the plain `show ip ospf database` table, the same LSAs appear under the heading `Summary Link States (Area 0.0.0.x)`, one line per prefix and ABR.
<!-- /only -->

## Bring r2 into the backbone

After Task 1, `r3`'s database will hold this real pair for `172.16.1.0/24`, one copy from each ABR it crosses:

<!-- only: srl -->
```text
# Learned by r3 in Area 0 from ABR r2:
  Link State ID: 172.16.1.0 | Advertising Router: 10.255.0.2 | Mask: /24 | Metric: 10

# Re-originated by r3 into Area 2 (new Advertising Router, cumulative cost!):
  Link State ID: 172.16.1.0 | Advertising Router: 10.255.0.3 | Mask: /24 | Metric: 20
```
<!-- /only -->
<!-- only: frr -->
```text
# Learned by r3 in Area 0 from ABR r2:
  Link State ID: 172.16.1.0 | Advertising Router: 10.255.0.2 | Mask: /24 | Metric: 20

# Re-originated by r3 into Area 2 (new Advertising Router, cumulative cost!):
  Link State ID: 172.16.1.0 | Advertising Router: 10.255.0.3 | Mask: /24 | Metric: 30
```
<!-- /only -->

```mermaid
flowchart LR
  A1["Area 1<br/>(link-state)"] --- R2["r2 ABR"]
  R2 -- "Type 3 (Adv=r2)" --> A0["Area 0 Backbone<br/>(hub)"]
  A0 --- R3["r3 ABR"]
  R3 -- "Type 3 (Adv=r3)" --> A2["Area 2<br/>(link-state)"]
```

Right now `r2` sits only in Area 1, so nothing crosses between areas. See the starting point first. `r1`'s Area 1 LSDB holds just 2 Router-LSAs and no Summary-LSAs. Then look at `r3`'s Area 0 LSDB:

<!-- only: srl -->
```on:r1
show network-instance default protocols ospf database
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf database
```
<!-- /only -->

```on:r3
show ip ospf database
```

<!-- only: frr -->
Before `r2` joins, `r3`'s Area 0 holds only its own Router-LSA, and `r1` sees just the two Area 1 Router-LSAs:

```text
                Router Link States (Area 0.0.0.1)

Link ID         ADV Router      Age  Seq#       CkSum  Link count
10.255.0.1     10.255.0.1        23 0x80000007 0xffc9 7
10.255.0.2     10.255.0.2        24 0x80000002 0x9264 2
```

<!-- /only -->
Before you change anything, step through what Task 1 sets off. Press **▶ Live** and leave the card running while you do the task to watch the real LS Updates cross `r2–r3`:

<!-- only: srl -->
```show
title: "Type 3 Summary-LSA origination and re-origination across Area 0"
text: "Live mode captures LS Updates on r2:e1-2 during Task 1. Simulate steps through one Area 1 prefix going out to Area 2, and one Area 2 prefix coming back to Area 1."
live: {link: "r2:e1-2", filter: "proto 89", match: "LS Update", label: "Type 3 LSU", color: "#2b8a3e"}
simulate:
  - caption: "r1 floods its Router-LSA (Type 1), which lists 172.16.1.0/24 as a stub link. Its scope is Area 1, so it reaches r2 and stops there."
    send:
      - {from: r1, to: r2, label: "Area 1 Type 1 (172.16.1.0/24)", color: "#1c7ed6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, Area: 0.0.0.1, LSA: Router-LSA 10.255.0.1, Stub: 172.16.1.0/24}, tag: [Area, LSA]}
  - caption: "With e1-2 now in Area 0, r2 is an ABR. It doesn't pass r1's map on; it originates a Type 3 Summary-LSA into Area 0 instead: 172.16.1.0/24 at metric 10, Advertising Router 10.255.0.2."
    send:
      - {from: r2, to: r3, label: "Area 0 Type 3 (Adv=r2, metric 10)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 172.16.1.0, Adv Router: 10.255.0.2, Metric: 10}, tag: [Adv Router, Metric]}
  - caption: "r3, the ABR into Area 2, doesn't forward r2's summary. It originates its own for the same prefix, with itself as Advertising Router (10.255.0.3) and the cost added up: 10 to reach r2 plus r2's 10 = 20."
    send:
      - {from: r3, to: r4, label: "Area 2 Type 3 (Adv=r3, metric 20)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.2, LSA: Summary-LSA 172.16.1.0, Adv Router: 10.255.0.3, Metric: 20}, new: [Adv Router, Metric], tag: [Adv Router, Metric]}
  - caption: "The same happens the other way. r3 summarizes r4's loopback 10.255.0.4/32 from Area 2 into Area 0 at metric 10, and r2 re-originates it into Area 1 at metric 20, so r1 now learns Area 2. Area 3's 192.168.2.0/24 still never appears: r4 has no Area 0 link, so it isn't an ABR."
    send:
      - {from: r3, to: r2, label: "Area 0 Type 3 (10.255.0.4, metric 10)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.0, LSA: Summary-LSA 10.255.0.4, Adv Router: 10.255.0.3, Metric: 10}, tag: [LSA, Metric]}
      - {from: r2, to: r1, label: "Area 1 Type 3 (Adv=r2, metric 20)", color: "#e8590c", at: 0.9, pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 10.255.0.4, Adv Router: 10.255.0.2, Metric: 20}, tag: [Adv Router, Metric]}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Type 3 Summary-LSA origination and re-origination across Area 0"
text: "Live mode captures LS Updates on r2:eth2 during Task 1. Simulate steps through one Area 1 prefix going out to Area 2, and one Area 2 prefix coming back to Area 1."
live: {link: "r2:eth2", filter: "proto 89", match: "LS Update", label: "Type 3 LSU", color: "#2b8a3e"}
simulate:
  - caption: "r1 floods its Router-LSA (Type 1), which lists 192.168.1.0/24 as a stub link. Its scope is Area 1, so it reaches r2 and stops there."
    send:
      - {from: r1, to: r2, label: "Area 1 Type 1 (192.168.1.0/24)", color: "#1c7ed6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, Area: 0.0.0.1, LSA: Router-LSA 10.255.0.1, Stub: 192.168.1.0/24}, tag: [Area, LSA]}
  - caption: "With eth2 now in Area 0, r2 is an ABR. It doesn't pass r1's map on; it originates a Type 3 Summary-LSA into Area 0 instead: 192.168.1.0/24 at metric 20 (the r2–r1 link's 10 plus r1's 10 on eth1), Advertising Router 10.255.0.2."
    send:
      - {from: r2, to: r3, label: "Area 0 Type 3 (Adv=r2, metric 20)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 192.168.1.0, Adv Router: 10.255.0.2, Metric: 20}, tag: [Adv Router, Metric]}
  - caption: "r3, the ABR into Area 2, doesn't forward r2's summary. It originates its own for the same prefix, with itself as Advertising Router (10.255.0.3) and the cost added up: 10 to reach r2 plus r2's 20 = 30."
    send:
      - {from: r3, to: r4, label: "Area 2 Type 3 (Adv=r3, metric 30)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.2, LSA: Summary-LSA 192.168.1.0, Adv Router: 10.255.0.3, Metric: 30}, new: [Adv Router, Metric], tag: [Adv Router, Metric]}
  - caption: "The same happens the other way. r3 summarizes r4's loopback 10.255.0.4/32 from Area 2 into Area 0 at metric 10, and r2 re-originates it into Area 1 at metric 20, so r1 now learns Area 2. Area 3's 192.168.2.0/24 still never appears: r4 has no Area 0 link, so it isn't an ABR."
    send:
      - {from: r3, to: r2, label: "Area 0 Type 3 (10.255.0.4, metric 10)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.0, LSA: Summary-LSA 10.255.0.4, Adv Router: 10.255.0.3, Metric: 10}, tag: [LSA, Metric]}
      - {from: r2, to: r1, label: "Area 1 Type 3 (Adv=r2, metric 20)", color: "#e8590c", at: 0.9, pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 10.255.0.4, Adv Router: 10.255.0.2, Metric: 20}, tag: [Adv Router, Metric]}
```
<!-- /only -->

<!-- only: srl -->
**Predict.** In the card, `r2` advertises `172.16.1.0/24` at metric `10`. What metric will it advertise for `h1`'s LAN, `192.168.1.0/24`: the same `10`, or something else? Hint: `r1`'s interface toward `h1` has no metric configured, so SR Linux has to choose one.
<!-- /only -->
<!-- only: frr -->
**Predict.** In the card, `r2` advertises `192.168.1.0/24` at metric `20`: its `10` to `r1` plus `r1`'s `10` on `eth1`. What metric will it advertise for `r1`'s loopback, `10.255.0.1/32`: the same `20`, or something else? Why?
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `r2`, add two interfaces to Area `0.0.0.0`: `system0.0` (passive) and `ethernet-1/2.0` (`point-to-point`, metric `10`). This makes `r2` an ABR between Area 1 and Area 0:
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r2`, add two interfaces to Area `0.0.0.0`: `lo` (passive) and `eth2` (`point-to-point`, cost `10`). This makes `r2` an ABR between Area 1 and Area 0:
<!-- /only -->

<!-- only: srl -->
```on:r2
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.0 interface system0.0 passive true
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/2.0 interface-type point-to-point
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/2.0 metric 10
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
interface lo
 ip ospf area 0.0.0.0
 ip ospf passive
exit
interface eth2
 ip ospf area 0.0.0.0
 ip ospf network point-to-point
 ip ospf cost 10
exit
end
```
<!-- /only -->

On `r3`, compare the two copies of `172.16.1.0/24`, in Area 0 and in Area 2. Then look at `r1`'s LSDB again: it now holds Summary-LSAs.

```on:r3
show ip ospf database
show ip ospf database summary 172.16.1.0
```

```vendors
ios-xe:
  cmd: show ip ospf database summary 172.16.1.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
sros:
  cmd: show router ospf database type summary
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

<!-- only: srl -->
```on:r1
show network-instance default protocols ospf database
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf database
```

On `r3`, the same prefix now appears twice, once per area:

```text
                Summary Link States (Area 0.0.0.0)
  Link State ID: 172.16.1.0 (summary Network Number)
  Advertising Router: 10.255.0.2
  Network Mask: /24
        TOS: 0  Metric: 20

                Summary Link States (Area 0.0.0.2)
  Link State ID: 172.16.1.0 (summary Network Number)
  Advertising Router: 10.255.0.3
  Network Mask: /24
        TOS: 0  Metric: 30
```
<!-- /only -->

### What happened

<!-- only: srl -->
Enabling Area `0.0.0.0` made `r2` an ABR. As RFC 3509 describes, an interface up in Area 0 makes `r2` an ABR (SR Linux lists RFC 3509 among its supported standards). Its `Full` adjacency with `r3` adds the active backbone connection it needs to pass inter-area routes on.
<!-- /only -->
<!-- only: frr -->
Enabling Area `0.0.0.0` made `r2` an ABR. FRR 10.4 follows RFC 3509 (`ospf abr-type cisco` is its default). It acts as an ABR only once it has an active Area 0 interface. `show ip ospf` now says `This router is an ABR, ABR type is: Alternative Cisco`.
<!-- /only -->

<!-- only: srl -->
`r2` kept `r1`'s Type 1 Router-LSA inside Area 1. Into Area 0 it injected one Type 3 Summary-LSA per prefix. Measured on `r3` with `show ip ospf database summary adv-router 10.255.0.2`:
<!-- /only -->
<!-- only: frr -->
`r2` kept `r1`'s Type 1 Router-LSA inside Area 1. Into Area 0 it injected one Type 3 Summary-LSA per prefix, each at its cost from `r2`:
<!-- /only -->

<!-- only: srl -->
| Prefix from Area 1 | Metric from `r2` | Metric after `r3` re-originates it into Area 2 |
<!-- /only -->
<!-- only: frr -->
| Prefix from Area 1 | Metric from `r2` | Why |
<!-- /only -->
|---|---|---|
<!-- only: srl -->
| `172.16.1–3.0/24`, `10.255.0.1/32`, and the `r1–r2` link `10.0.1.0/31` | `10` | `20` |
| `192.168.1.0/24` (`h1`'s LAN) | `26` | `36` |
<!-- /only -->
<!-- only: frr -->
| `10.255.0.1/32` (`r1`'s loopback) | `10` | the `r2–r1` link `10`; a loopback costs `0` |
| `192.168.1.0/24`, `172.16.1–3.0/24` (the subnets behind `r1`) | `20` | the `r2–r1` link `10`, plus the `10` that FRR gives an Ethernet or dummy interface |
<!-- /only -->

<!-- only: srl -->
Why `26`? It is `r2`'s `10` to `r1`, plus `16` for `r1`'s passive `ethernet-1/1.0` toward `h1`. That interface has no metric configured, so SR Linux derives one from the reference bandwidth. `400000000` kb/s (400 Gb/s) divided by the 25 Gb/s port speed gives `16`. You can see both numbers: the reference bandwidth in `info from state network-instance default protocols ospf instance main`, and the interface's `metric 16`.

`r3` then re-originated every one into Area 2 with `Advertising Router: 10.255.0.3`, adding its own `10` to `r2`. `r1` now has Type 3 summaries for Area 0 and Area 2. **But it still has nothing from Area 3 (`192.168.2.0/24`).** The virtual-links lab, two labs from here, solves that.
<!-- /only -->
<!-- only: frr -->
`r3` then re-originated every one into Area 2 with `Advertising Router: 10.255.0.3` and its own cost added: `172.16.1.0/24` goes from `20` to `30`. `r1` now has Type 3 summaries for Area 0 and Area 2. **But it still has nothing from Area 3 (`192.168.2.0/24`).** The virtual-links lab, two labs from here, solves that.
<!-- /only -->

> **Think about it:** If a router learns the same prefix via an intra-area Type 1 Router-LSA (cost `500`) and via an inter-area Type 3 Summary-LSA (cost `10`), RFC 2328 §16.2 always picks the intra-area route. Why?

<!-- only: srl -->
```quiz
question: "Before Task 1, `r2` already had interfaces in Area 1. Why didn't it send any Type 3 summaries?"
choices:
  - text: "Area 1 had no prefixes worth summarizing"
    why: "Area 1 had 192.168.1.0/24 and the three 172.16 /24s. The blocker was r2's role, not the prefixes."
  - text: "Under RFC 3509, r2 isn't an ABR until it has an active Area 0 attachment"
    correct: true
    why: "Both FRR and SR Linux follow RFC 3509: interfaces in several areas aren't enough without Area 0. Task 1 gave r2 that attachment."
  - text: "r3 had to send its summaries first"
    why: "ABRs summarize independently. r2 originates its own Type 3s as soon as it is an ABR."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Before Task 1, `r2` already had interfaces in Area 1. Why didn't it send any Type 3 summaries?"
choices:
  - text: "Area 1 had no prefixes worth summarizing"
    why: "Area 1 had 192.168.1.0/24 and the three 172.16 /24s. The blocker was r2's role, not the prefixes."
  - text: "Under RFC 3509, r2 isn't an ABR until it has an active Area 0 attachment"
    correct: true
    why: "FRR follows RFC 3509 (its default abr-type cisco): interfaces in several areas aren't enough without Area 0. Task 1 gave r2 that attachment."
  - text: "r3 had to send its summaries first"
    why: "ABRs summarize independently. r2 originates its own Type 3s as soon as it is an ABR."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "On `r3`, `172.16.1.0/24` appears in Area 0 with metric 10 (Advertising Router r2) and in Area 2 with metric 20. Where does the 20 come from?"
choices:
  - text: "r3 added its own cost to r2 (10) to r2's metric (10)"
    correct: true
    why: "Each ABR re-originates a summary under its own name with its full cost to the prefix: its intra-area cost to r2 plus r2's advertised metric."
  - text: "r3 doubled r2's metric because it crosses two areas"
    why: "Nothing is doubled; the numbers just happen to match. A cost-15 link to r2 would give 25."
  - text: "Area 2 adds 10 to every Type 3 by default"
    why: "Areas don't add cost. Only links do, through the ABR's own SPF."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "On `r3`, `172.16.1.0/24` appears in Area 0 with metric 20 (Advertising Router r2) and in Area 2 with metric 30. Where does the 30 come from?"
choices:
  - text: "r3 added its own cost to r2 (10) to r2's metric (20)"
    correct: true
    why: "Each ABR re-originates a summary under its own name with its full cost to the prefix: its intra-area cost to r2 plus r2's advertised metric."
  - text: "r3 added the cost of its own Area 2 link to r4 (10)"
    why: "That link lies beyond r3, not between r3 and the prefix. r3's cost runs towards r2: a cost-15 link to r2 would give 35."
  - text: "Area 2 adds 10 to every Type 3 by default"
    why: "Areas don't add cost. Only links do, through the ABR's own SPF."
```
<!-- /only -->

```quiz
question: "Which rule stops an ABR from advertising a summary learned in Area 2 back into Area 0, around a ring of areas?"
choices:
  - text: "The Backbone Rule: inter-area routes only flow through Area 0, never from a non-backbone area back into it"
    correct: true
    why: "Between areas OSPF trusts costs like a distance-vector protocol, so it needs a loop-free hub-and-spoke shape, with Area 0 as the hub."
  - text: "Split horizon on each interface"
    why: "Split horizon is a distance-vector technique. OSPF's equivalent between areas is the Backbone Rule."
  - text: "The higher sequence number on the original LSA"
    why: "Sequence numbers decide which copy of one LSA is newer. They can't stop a summary looping between areas."
```

<details class="deeper"><summary>Going deeper: what areas really save, and what they cost</summary>

Areas cut two things. **Flooding**: a Router- or Network-LSA change reaches only the routers in
its own area, and other areas see at most a Type 3 change (none at all if the prefix and its cost
are unchanged, or if the ABR summarizes, the next lab). **SPF**: a change in Area 1 makes Area 2's
routers recompute only the affected inter-area routes, a few additions each (RFC 2328 §16.5), not
a Dijkstra run.

What areas do *not* cut is the number of routes: without summarization, every prefix in Area 1
still appears in every other area as its own Type 3. And they cost something: an ABR trusts the
cost another ABR advertises, so with two ABRs into an area, traffic may take a path that is
shortest *to the ABR* but not end to end. That's the price of hiding the map.

Area IDs are 32-bit numbers written like addresses: `0.0.0.1` and `1` are the same area, and FRR
accepts either form. Only `0.0.0.0` is special.

</details>

## Summary

- Splitting a network into areas limits how far a change travels. Router-LSAs and Network-LSAs stay inside their
  area, so a link flap makes only that area's routers run a full Shortest Path First (SPF) calculation.
- An Area Border Router (ABR) joins the backbone, Area 0, to other areas. It keeps one database per area and tells
  each area about the others with Type 3 Summary-LSAs.
- Under RFC 3509 a router needs an active attachment to Area 0 before it acts as an ABR.
- A Summary-LSA is a price, not a map: a prefix, its mask and one cumulative cost.
- A router adds its own cost to reach the ABR to the metric in the Summary-LSA. It runs no Dijkstra calculation for
  the remote area.
- Between areas OSPF trusts reported costs, so the Backbone Rule sends all inter-area traffic through Area 0 to rule
  out loops.
- You added two of r2's interfaces to Area 0, which made it an ABR, and r3's database gained one summary for each of
  Area 1's prefixes.
<!-- only: srl -->
- You saw 172.16.1.0/24 twice on r3: from r2 in Area 0 at 10, and from r3 itself in Area 2 at 20. Each ABR
<!-- /only -->
<!-- only: frr -->
- You saw 172.16.1.0/24 twice on r3: from r2 in Area 0 at 20, and from r3 itself in Area 2 at 30. Each ABR
<!-- /only -->
  re-originates the prefix under its own name with its own cost added.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Area | A part of the network with its own Link-State Database | Why areas exist and how ABRs work |
| Backbone (Area 0) | The central area that every other area attaches to | Why areas exist and how ABRs work |
| Area Border Router (ABR) | A router that connects Area 0 to one or more other areas | Why areas exist and how ABRs work |
| B-bit | The Router-LSA flag that says "I am a border router" | Why areas exist and how ABRs work |
| Actively attached area | An area in which the router has at least one interface that is not Down | Why areas exist and how ABRs work |
| Summary-LSA (Type 3) | An ABR's advertisement of one prefix and its cost, with no link map | Type 3 Summary-LSAs: a price, not a map |
| Advertising Router | The ABR that originated this copy of a summary; it changes at each border | Reading a Summary-LSA |
| Intra-area route | A route to a prefix in the router's own area, preferred whatever the cost | Between areas, OSPF trusts the price: the Backbone Rule |
| Inter-area route | A route to a prefix in another area, learned from a summary | Between areas, OSPF trusts the price: the Backbone Rule |
| Backbone Rule | Every area attaches to Area 0, and inter-area routes pass only through it | Between areas, OSPF trusts the price: the Backbone Rule |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-multi-area-abr-summary
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-multi-area-abr-summary-frr
```
<!-- /only -->

## Security lens

- Type 3 Summary-LSAs carry no topology graph, so nobody can check them against a map. A compromised ABR can inject forged inter-area prefixes with artificially low metrics into Area 0. That silently diverts traffic from every other area.
<!-- only: srl -->
- Notice it: `show ip ospf database summary` (FRR) or `show network-instance default protocols ospf database` (SR Linux) reveals which ABR (`Advertising Router`) originated each inter-area prefix.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show ip ospf database summary` reveals which ABR (`Advertising Router`) originated each inter-area prefix.
<!-- /only -->
- Stop it: apply prefix filtering (`filter-list` / import-export policy) at ABR boundaries, so non-backbone areas can only advertise their assigned address blocks into Area 0. And authenticate Area 0 links.

## Further consideration

1. What forwarding loop would occur if an ABR preferred a lower-cost Type 3 Summary-LSA learned through Area 0 (`O IA`) over its own area's Type 1 intra-area path (`O`)?
2. Why does isolating Area 1 from Area 0 shrink the SPF Central Processing Unit (CPU) load when a link flaps inside Area 1 — and what still leaks into Area 0 if you don't summarize (the next lab)?

## Reference

- [RFC 2328 §3.1–§3.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-3): Areas, the Backbone Rule (§3.2), and ABRs (§3.3); [§1.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-1.3): the area routing scheme added by the OSPF working group (Introduction)
- J. Moy, ["OSPF Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1245.html), RFC 1245, July 1991: router memory as the most likely limit, and the 2-megabyte example router (§3.3, §3.6) (Introduction)
- [RFC 2328 §12.4.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): Type 3 Summary-LSAs
- [RFC 2328 §16.2](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): Inter-area route calculation
<!-- only: srl -->
- [Nokia SR Linux standards and protocol support](https://documentation.nokia.com/srlinux/23-10/books/product-overview/dita_standards.html): RFC 3509 listed as supported
<!-- /only -->
- [RFC 3509 §2.1–2.2](https://www.rfc-editor.org/rfc/rfc3509.html#section-2.1): Alternative Implementations of OSPF Area Border Routers (actively attached, active backbone connection, ABR definition)
- [RFC 2328 §16.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): incremental updates for summary-LSA changes
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `show ip ospf database summary`
- A. Zinin, A. Lindem and D. Yeung, ["Alternative Implementations of OSPF Area Border Routers"](https://www.rfc-editor.org/rfc/rfc3509.html), RFC 3509, April 2003: the ABR that attracts and drops transit traffic (§1.2) (Going deeper: exactly what RFC 3509 requires)

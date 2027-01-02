# Areas, external routes, stub areas and NSSA

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: each router
floods a description of its own links, and every router computes its routes from the map they all
share. The `ospf-primer` lesson tells OSPF's full story.

In a single Open Shortest Path First (OSPF) area, every link flap floods to every router. Every router then re-runs Dijkstra's Shortest Path First (SPF) algorithm over the whole network. As the network grows, that gets expensive: one flap anywhere costs work everywhere.

This lesson explains three tools. OSPF divides a network into **areas**. It brings outside routes in through **Autonomous System Boundary Routers (ASBRs)**. And it shields small branch areas with **Stub**, **Totally Stubby** and **Not-So-Stubby Areas (NSSAs)**.

**What the first networks measured.** When OSPF's designers sized it up in 1991, using numbers from the first networks that ran it, two
costs stood out. Every router stores every LSA, and LSAs for outside routes (external LSAs, covered
later in this lesson) usually made up most of the database.

John Moy, who wrote the OSPF
specification, estimated about 64 bytes of router memory per external LSA, so 10,000 of them took 640
kilobytes. His example, a router made by Proteon, had 2 megabytes in all, shared by its program, data
and packet buffers. Memory, he concluded, was the most likely limit on an OSPF network's size. The
other cost was processor time: every router reruns Dijkstra's algorithm over the whole map, from
scratch.

BARRNet, the regional network for Northern California, hit the memory limit. In 1991 it carried
1,816 external routes, most of them from the national NSFNet backbone, and some of its routers had too
little memory to hold them all. Its first OSPF deployment led OSPF version 2 to add two features. One
was the Forwarding Address, covered later. The other was the stub area: an area that external LSAs
never enter, whose routers reach outside destinations by a default route alone. (Sources: [RFC 1245 §3.3 and §3.6](https://www.rfc-editor.org/rfc/rfc1245.html#section-3.3) and [RFC 1246 §6.2](https://www.rfc-editor.org/rfc/rfc1246.html#section-6.2).)

**Where this lesson fits.** This is the third reading of the OSPF module, after
`ospf-reading-lsas-lsdb-and-spf`. It goes with two series of labs: `ospf-multi-area-abr-summary`,
`ospf-multi-area-summarization` and `ospf-multi-area-virtual-links` for areas, and
`ospf-external-stub-nssa-asbr-external`, `ospf-external-stub-nssa-totally-stubby` and
`ospf-external-stub-nssa-nssa` for outside routes and special areas. The next reading,
`ospf-reading-ospfv3`, brings OSPF to IPv6.

## Before you start

This lesson assumes the two OSPF reading lessons before it: how two routers become neighbors, and which settings in a Hello must match; what a **Link-State Advertisement (LSA)** is, a router's description of its own links, flooded to the other routers; and how each router runs SPF over its Link-State Database (LSDB) to find the lowest total cost.

## Why areas exist and the Backbone Rule

Two costs grow with an OSPF network. The first is memory: every router stores every LSA, and LSAs for
outside routes (external LSAs, covered later in this lesson) can make up most of the database. The second is
processor time: every router reruns Dijkstra's algorithm over the whole map.

One early regional network hit the memory limit, and its experience led to the stub area: an area that external LSAs never enter,
whose routers reach outside destinations by a default route alone. The Introduction tells the story, and
this card replays it:

```play
show: next
say: >-
  When OSPF's designers sized it up in 1991, using numbers from the first networks that ran it, two costs
  stood out. Every router stores every LSA, and LSAs for outside routes, called external LSAs, usually made
  up most of the database. John Moy, who wrote the OSPF specification, estimated about 64 bytes of router
  memory per external LSA, so 10,000 of them took 640 kilobytes. His example router had 2 megabytes in
  all, shared by its program, data and packet buffers. Memory, he concluded, was the most likely limit on an
  OSPF network's size. The other cost was processor time: every router reruns Dijkstra's algorithm over the
  whole map, from scratch. BARRNet, the regional network for Northern California, hit the memory limit
  first. In 1991 it carried 1,816 external routes, and some of its routers had too little memory to hold
  them all. Here, an Autonomous System Boundary Router, an ASBR, floods one external LSA for each outside
  route, and every router must store them, the small one too. Its first OSPF deployment led OSPF version 2
  to add the stub area: an area that external LSAs never enter. The Area Border Router, the ABR, stops them
  at the border, and sends a default route into the stub area instead. So OSPF divides a network into
  areas, and each router stores, and runs SPF over, only its own area's detailed map. An area whose routers
  can't afford the outside routes can be made a stub.
card: [{still: 0}, ~, ~, ~, ~, ~, ~, ~, 1, 2, 3, ~, ~]
mark: [(none), ~, (none), ~, ~, ~, (none), "ASBR · 1,816 externals", [small router, memory full], [stub area, ABR], [default only, small router], [area 0, area 1], [stub area, default only]]
```

```show
title: External LSAs fill a small router; a stub area keeps them out
text: An ASBR imports outside routes. Watch what a small router in area 1 has to store, before and after area 1 becomes a stub.
simplifies: One ASBR, one ABR and one small router stand for a regional network like BARRNet's; the Type 3 summaries for area 0's own subnets are left out.
stage:
  nodes:
    asbr: {at: [40, 40], label: "ASBR · 1,816 externals"}
    bb: {at: [360, 40], label: backbone}
    abr: {at: [360, 240], label: ABR}
    sm: {at: [40, 240], label: small router}
  links: [{asbr-bb: area 0}, {bb-abr: area 0}, {abr-sm: area 1}]
simulate:
  - caption: The ASBR floods one external LSA per outside route, and every router stores them all, the small router in area 1 too. It runs out of memory.
    send: [{path: [asbr, bb, abr, sm], label: external LSAs, color: "#c92a2a"}]
    ports: {sm:abr: {text: memory full, tone: bad}}
  - caption: Area 1 becomes a stub area. The ABR stops external LSAs at the border, so the small router never has to store them.
    send: [{path: [asbr, bb, abr], label: external LSAs, color: "#c92a2a", drop: kept out}]
    ports: {sm:abr: null, abr:sm: {text: stub area, tone: info}}
  - caption: Instead, the ABR sends a default route into the stub area. The small router reaches every outside destination through the ABR.
    send: [{from: abr, to: sm, label: default route, color: "#1c7ed6"}]
    ports: {sm:abr: {text: default only, tone: ok}}
```

**So OSPF divides a network into areas: each router stores, and runs SPF over, only its own area's
detailed map, and an area whose routers can't afford the outside routes can be made a stub.** The rest
of this Part shows how the areas fit together.

An **area** is a flooding boundary (Request for Comments (RFC) 2328 §3.1). Every router inside Area 1 holds the full, detailed map of Area 1 in its Link-State Database (LSDB). That map is made of two kinds of LSA: Type 1 Router-LSAs and Type 2 Network-LSAs. The routers in Area 1 hold **none** of the link map of Area 0 or Area 2. So when a link flaps inside Area 1, Area 0 and Area 2 never see a Router-LSA change.

An **Area Border Router (ABR)** sits at the boundary between areas. It holds a separate LSDB for each area it is attached to, and sets the `B`-bit in its Router-LSA.

FRRouting (FRR) defaults to the Cisco model of **RFC 3509** ([FRR ospf abr-type](https://docs.frrouting.org/en/latest/ospfd.html)), and Nokia lists RFC 3509 among SR Linux's supported standards ([Nokia SR Linux standards](https://documentation.nokia.com/srlinux/23-10/books/product-overview/dita_standards.html)). Under the Cisco model, a router acts as an active ABR only if it has an **active attachment to Area `0.0.0.0`**, the **Backbone** ([RFC 3509 §2.1](https://www.rfc-editor.org/rfc/rfc3509.html#section-2.1)).

An ABR doesn't flood Type 1 Router-LSAs across an area border. Instead, it turns each reachable prefix into a **Type 3 Summary-LSA** (RFC 2328 §12.4.3): *"I (`Advertising Router`) can reach prefix `172.16.1.0/24` at cost `10`."* Notice what is missing: **there is no map of links**.

```play
zoom: next
say: >-
  In a single OSPF area, every link flap floods to every router, and every router re-runs the shortest path
  first calculation over the whole network. As the network grows, one flap anywhere costs work everywhere.
  OSPF's answer is to divide the network into areas, and an area is a flooding boundary. Every router inside
  Area 1 holds the full, detailed map of Area 1 in its link-state database: Type 1 Router-LSAs and Type 2
  Network-LSAs. Those routers hold none of the link map of Area 0 or Area 2, so when a link flaps inside Area 1,
  Area 0 and Area 2 never see a Router-LSA change. An Area Border Router, or ABR, sits at the boundary between
  areas. It holds a separate database for each area it is attached to, and sets the B bit in its Router-LSA.
  FRR and Nokia SR Linux follow RFC 3509, where a router acts as an active ABR only if it has an active
  attachment to Area 0, the backbone. An ABR doesn't flood Router-LSAs across an area border. Instead, it turns
  each reachable prefix into a Type 3 Summary-LSA: I, the advertising router, can reach this prefix at this
  cost. Notice what is missing: there is no map of links. Think of international mail. Inside a country, the
  postal service knows every street. At the border, it hands over a pouch labeled only: for Country B, cost 20.
  So when a prefix crosses two ABRs, r2 originates a Type 3 into Area 0, with advertising router r2 and metric
  10. r3 then re-originates a brand-new Type 3 into Area 2, with advertising router r3 and metric 20: its own
  cost to r2, plus r2's advertised metric. Between areas, ABRs pass on a total cost without the link map behind
  it. That means OSPF behaves like a distance-vector protocol between areas, and distance vector can loop.
mark: [(none), ~, ["Area 1(Type 1/2 LSDB)", "Area 0 Backbone(hub)", "Area 2(Type 1/2 LSDB)"], "Area 1(Type 1/2 LSDB)", ["Area 0 Backbone(hub)", "Area 2(Type 1/2 LSDB)"], [ABR r2, ABR r3], ~, "Area 0 Backbone(hub)", [ABR r2, ABR r3], "Type 3 (Adv=r2, cost 10)", ~, (none), "Area 1(Type 1/2 LSDB)", [ABR r2, ABR r3], "Type 3 (Adv=r2, cost 10)", "Type 3 (Adv=r3, cost 20)", ["Type 3 (Adv=r2, cost 10)", "Type 3 (Adv=r3, cost 20)"], ~]
```
```mermaid
flowchart LR
  A1["Area 1<br/>(Type 1/2 LSDB)"] --- R2["ABR r2"]
  R2 -- "Type 3 (Adv=r2, cost 10)" --> A0["Area 0 Backbone<br/>(hub)"]
  A0 --- R3["ABR r3"]
  R3 -- "Type 3 (Adv=r3, cost 20)" --> A2["Area 2<br/>(Type 1/2 LSDB)"]
```

When a prefix crosses two ABRs (`r2` then `r3`), `r2` originates a Type 3 Summary-LSA into Area 0 with `Advertising Router = r2` and `Metric = 10`. `r3` then **re-originates** a brand-new Type 3 Summary-LSA into Area 2 with `Advertising Router = r3` and `Metric = 20` (its own cost to `r2` plus `r2`'s advertised metric).

Think of international mail. Inside a country (one area), the postal service knows every street. At the border (an ABR), it hands over a pouch labeled only *"for Country B, cost 20"*.

So between areas, ABRs pass on a total cost without the link map behind it. That means **OSPF behaves like a distance-vector protocol between areas**, and distance vector can loop. RFC 2328 keeps inter-area routing loop-free by fixing the shape the areas may form. These are the **Backbone Rules**:

1. Every non-backbone area must connect to **Area 0**, and Area 0 itself must be in one piece (§3.2). The areas form a hub and spokes.
2. Into Area 0, an ABR summarizes only its **intra-area** routes. Into a non-backbone area, it summarizes both intra-area and inter-area routes (§12.4.3). So a summary can never travel from one non-backbone area into Area 0 and back out to another as if it were local.
3. An ABR computes inter-area routes only from summaries it hears **in Area 0** (§16.2), so all inter-area traffic crosses the backbone.
4. Every router prefers an intra-area route (`O`) over an inter-area route (`O IA`) for the same prefix, whatever the metrics (§11).

```play
zoom: next
say: >-
  RFC 2328 keeps inter-area routing loop-free by fixing the shape the areas may form, with four Backbone Rules.
  One: every non-backbone area must connect to Area 0, and Area 0 itself must be in one piece, so the areas form
  a hub and spokes. Two: into Area 0, an ABR summarizes only its intra-area routes. Into a non-backbone area, it
  summarizes both intra-area and inter-area routes. So a summary can never travel from one non-backbone area into
  Area 0, and back out to another as if it were local. Three: an ABR computes inter-area routes only from
  summaries it hears in Area 0, so all inter-area traffic crosses the backbone. Four: every router prefers an
  intra-area route, O, over an inter-area route, O IA, for the same prefix, whatever the metrics.
mark: [(none), ["1", "Every non-backbone area connects to Area 0; Area 0 is in one piece", "§3.2"], ["2", "Into Area 0: intra-area routes only; into other areas: intra- and inter-area", "§12.4.3"], ~, ~, ["3", "Inter-area routes come only from summaries heard in Area 0", "§16.2"], ["4", "Intra-area (O) beats inter-area (O IA), whatever the metrics", "§11"]]
```
| Rule | In short | RFC 2328 |
|---|---|---|
| 1 | Every non-backbone area connects to Area 0; Area 0 is in one piece | §3.2 |
| 2 | Into Area 0: intra-area routes only; into other areas: intra- and inter-area | §12.4.3 |
| 3 | Inter-area routes come only from summaries heard in Area 0 | §16.2 |
| 4 | Intra-area (`O`) beats inter-area (`O IA`), whatever the metrics | §11 |

<details class="deeper"><summary>Going deeper: the Summary-LSA format and how a router computes an inter-area route</summary>

Type 3 and Type 4 Summary-LSAs share one format (RFC 2328 Appendix A.4.4): after the 20-byte
header, a 4-byte **Network Mask** (0 for a Type 4), one zero byte, and a **24-bit metric**, so a
summary is 28 bytes. For a Type 3 the Link State ID is the network address (`172.16.1.0`); for a
Type 4 it is the ASBR's Router ID. Two summaries for the same address with different masks
(`10.0.0.0/8` and `10.0.0.0/16`) would collide on the key, so RFC 2328 Appendix E sets host bits in
the Link State ID of the second one to keep them apart.

A router turns summaries into routes with §16.2, one LSA at a time:

1. Skip it if the metric is LSInfinity or the router advertised it itself.
2. Look up the advertising ABR in this area's routing table. No intra-area path to that ABR, no route.
3. Cost = cost to the ABR + the summary's metric. Next hops = the next hops to the ABR.
4. If no intra-area route exists for the prefix, keep the cheapest inter-area result; equal costs
   from two ABRs become equal-cost multipath next hops.

An ABR attached to several areas runs this only on Area 0's summaries. That one restriction is rule
3 above, in code.

</details>

Step through a link flap in Area 1 and the summaries that cross two ABRs:

```play
show: next
say: >-
  Now watch how far each kind of LSA travels when a link in Area 1 flaps. r1's link to 172.16.1.0/24 flaps,
  so r1 floods a new Router-LSA, a Type 1. Its flooding scope is Area 1, so only r2 receives it, and Areas 0
  and 2 never see the flap itself. r2, the ABR, runs SPF over Area 1, and originates a Type 3 Summary-LSA into
  Area 0. It carries a prefix and a cost, 172.16.1.0/24 at cost 10, and no link map. r3 doesn't forward r2's
  Type 3: it re-originates a brand-new Type 3 into Area 2, under its own name. Its metric is 20: its own cost
  to r2, 10, plus r2's metric, 10. r4 only knows that r3 can reach the prefix at 20. Like a distance-vector
  protocol, it trusts that number. The Backbone Rules keep this safe: every area hangs off Area 0, and r3 never
  sends a summary learned in Area 2 back into Area 0. So when this link keeps flapping, which routers re-run a
  full SPF over Area 1's map?
card: [0, 1, ~, 2, ~, 3, ~, 4, ~, ~, ~]
mark: [(none), "Area 1 · 172.16.1.0/24", [Area 1, Type 1 Router, r1, stub link], "ABR 1–0", [Area 0, Type 3 Summary, r2, "10"], "ABR 0–2", [Area 0, Type 3 Summary, r2, "10", Area 2, r3, "20"], ["trusts r3's cost", Area 2, r3, "20"], "trusts r3's cost", "ABR 0–2", "Area 1 · 172.16.1.0/24"]
think: 4
wait: 1
```
```show
title: Type 3 summaries cross the areas, the link map doesn't
text: r1's link in Area 1 flaps. Watch how far each kind of LSA travels.
simplifies: One prefix and costs of 10 per link; acknowledgments and the Area 0 and Area 2 Router-LSAs are left out.
stage:
  nodes:
    r1: {at: [40, 130], label: "Area 1 · 172.16.1.0/24"}
    r2: {at: [300, 130], label: "ABR 1–0"}
    r3: {at: [560, 130], label: "ABR 0–2"}
    r4: {at: [820, 130], label: Area 2}
  links: [{r1-r2: area 1}, {r2-r3: area 0}, {r3-r4: area 2}]
tables:
  "LSA for 172.16.1.0/24 in each area":
    columns: [area, LSA, Advertising Router, metric]
    rows: []
simulate:
  - caption: r1's link to 172.16.1.0/24 flaps, so r1 floods a new Router-LSA (Type 1). Its flooding scope is Area 1, so only r2 receives it. Areas 0 and 2 never see the flap itself.
    send: [{from: r1, to: r2, label: "Type 1 · r1", pdu: {proto: OSPF LS Update, Area: 1, LSA: Router-LSA of r1, Stub: 172.16.1.0/24, Scope: Area 1 only}, tag: [LSA, Scope], color: "#1c7ed6"}]
    tables: {"LSA for 172.16.1.0/24 in each area": {set: [[Area 1, Type 1 Router, r1, "stub link"]]}}
  - caption: r2, the ABR, runs SPF over Area 1 and originates a Type 3 Summary-LSA into Area 0. It carries a prefix and a cost, "172.16.1.0/24, cost 10", and no link map.
    send: [{from: r2, to: r3, label: "Type 3 · Adv r2 · 10", pdu: {proto: OSPF LS Update, Area: 0, LSA: Summary-LSA 172.16.1.0, Mask: 255.255.255.0, Adv Router: r2, Metric: 10}, tag: [Adv Router, Metric], color: "#1c7ed6"}]
    tables: {"LSA for 172.16.1.0/24 in each area": {set: [[Area 0, Type 3 Summary, r2, "10"]]}}
  - caption: r3 doesn't forward r2's Type 3. It re-originates a brand-new Type 3 into Area 2 under its own name, adding its cost to r2 (10) to r2's metric (10).
    send: [{from: r3, to: r4, label: "Type 3 · Adv r3 · 20", pdu: {proto: OSPF LS Update, Area: 2, LSA: Summary-LSA 172.16.1.0, Mask: 255.255.255.0, Adv Router: r3, Metric: 20}, tag: [Adv Router, Metric], new: [Adv Router, Metric], color: "#1c7ed6"}]
    tables: {"LSA for 172.16.1.0/24 in each area": {set: [[Area 2, Type 3 Summary, r3, "20"]]}}
  - caption: r4 only knows "r3 can reach it at 20". Like a distance-vector protocol, it trusts that number. The Backbone Rules keep this safe. Every area hangs off Area 0, and r3 never sends a summary learned in Area 2 back into Area 0.
    ports: {r3:r4: {text: trusts r3's cost, tone: info}}
```

```play
show: Type 3 summaries cross the areas, the link map doesn't
say: >-
  Only the routers in Area 1, including the ABR r2. Type 1 and Type 2 LSAs stay inside Area 1. The other areas
  only see a Type 3 change if the prefix or its cost actually changes.
card: [{still: 4}, ~, ~]
mark: [["Area 1 · 172.16.1.0/24", "ABR 1–0"], [Area 1, Type 1 Router, r1, stub link], [Area 0, Type 3 Summary, r2, "10", Area 2, Type 3 Summary, r3, "20"]]
```

**Why the star shape?** Inside an area, OSPF is a link-state protocol. Between areas it works by distance vector: an ABR passes on a price, not a map. Distance-vector routing can suffer from "counting to infinity", where routers keep passing each other an ever-worsening price for a dead destination. RFC 3509 gives this as the reason every area must touch the backbone: a strict hierarchy avoids the problem ([RFC 3509 §1.2](https://www.rfc-editor.org/rfc/rfc3509.html#section-1.2)).

```quiz
question: "A link inside Area 1 flaps repeatedly. Which routers re-run a full SPF over the flapping link's area map?"
choices:
  - text: "Every router in every area"
    why: "That is what areas prevent. Router-LSAs only flood inside their own area."
  - text: "Only the routers in Area 1, including the ABR r2"
    correct: true
    why: "Type 1 and Type 2 LSAs stay inside Area 1. Other areas only see a Type 3 change if the prefix or its cost actually changes."
  - text: "Only the ABRs, which then tell everyone else"
    why: "Every router in Area 1 holds the full Area 1 map and runs SPF over it, not just the ABR."
```

```quiz
question: "r4 in Area 2 learns 172.16.1.0/24 from a Type 3 with Advertising Router r3. Why not r2's original Type 3?"
choices:
  - text: "r3 filtered r2's LSA because its cost was too high"
    why: "No filtering happens. Type 3 LSAs are area-scoped, so r2's copy stays in Area 0."
  - text: "Each ABR re-originates summaries under its own Router ID into each area it touches"
    correct: true
    why: "r3 computes its own cost to the prefix and originates a new Type 3 into Area 2, so r4 only ever sees r3's."
  - text: "r2's LSA expired before reaching Area 2"
    why: "Expiry takes an hour (MaxAge). The real reason is the Type 3 flooding scope: one area."
```

<details class="deeper"><summary>Going deeper: the trap at the edge of the Backbone Rule</summary>

**The trap at the edge of the Backbone Rule.** RFC 3509 is dated April 2003. Its authors, from Alcatel, Redback and Procket, went on to describe what goes wrong at the edges of the rule. A router in two areas with no backbone connection could attract traffic for the rest of the network and then drop it. ([RFC 3509 §1.2](https://www.rfc-editor.org/rfc/rfc3509.html#section-1.2))

</details>

## Inter-area summarization and blackhole routes

Even with areas, an ABR by default injects one Type 3 Summary-LSA per internal subnet. If Area 1 has `172.16.1.0/24`, `172.16.2.0/24`, and `172.16.3.0/24`, any flap on one `/24` still triggers a Type 3 withdrawal across Area 0 and Area 2.

Configuring an **area range** on the ABR collapses contiguous intra-area subnets into a single **summary** (for example `172.16.0.0/22`, RFC 2328 §3.5):

- As long as at least one component `/24` is up in Area 1, the ABR advertises only `172.16.0.0/22` into Area 0. Individual flaps inside Area 1 stay completely invisible to Area 0.
- Per **RFC 2328 §12.4.3**, the summary's advertised metric equals the **maximum** cost among its active component subnets (preventing suboptimal routing when components have different distances).

Summarization has one classic trap. Say `172.16.0.0/24`, inside `172.16.0.0/22`, is not used. Area 0 still sends traffic for `172.16.0.99` to the ABR, because of the `/22`. If the ABR has a default route pointing back into Area 0, that packet loops back and forth until its Time to Live (TTL) runs out.

The fix is a local **blackhole (discard) aggregate route** on the ABR for `172.16.0.0/22`. The real `/24` subnets still win by longest-prefix match. Unused addresses match only the `/22` discard route, and are dropped cleanly at the ABR.

Step through a summary, a flap it hides, and the loop a missing discard route causes:

```play
show: next
say: >-
  Even with areas, an ABR by default injects one Type 3 Summary-LSA per internal subnet. Here Area 1 has
  172.16.1.0/24, 172.16.2.0/24 and 172.16.3.0/24, so a flap on any one of them still triggers a Type 3
  withdrawal across Area 0. An area range, configured on the ABR, collapses contiguous intra-area subnets into a
  single summary: here, 172.16.0.0/22. r2 withdraws the three /24 summaries, and advertises only the /22 into
  Area 0. By RFC 2328, the summary's metric is the maximum cost among its active components, 30, which prevents
  suboptimal routing when the components have different distances. As long as at least one component /24 is up
  in Area 1, the ABR advertises only the /22. So when 172.16.2.0/24 flaps inside Area 1, the /22 stays exactly
  as it was: Area 0 sends nothing and runs no SPF. Summarization has one classic trap. Say 172.16.0.0/24, inside
  the /22, is not used. A packet for 172.16.0.99 still arrives at r2, because of the /22, and r2 has a default
  route pointing back into Area 0, so without a discard route, the packet loops back and forth until its Time to
  Live runs out. The fix is a local blackhole, or discard, aggregate route on r2, for 172.16.0.0/22. The real /24
  subnets still win by longest-prefix match. Unused addresses like 172.16.0.99 match only the /22 discard route,
  and are dropped cleanly at r2.
card: [0, ~, 1, ~, ~, 2, ~, ~, ~, 3, 4, ~, ~]
mark: [[172.16.1.0/24, "10", 172.16.2.0/24, "20", 172.16.3.0/24, "30"], ~, ["ABR 1–0", 172.16.0.0/22, "30"], [172.16.0.0/22, "30"], ~, [172.16.0.0/22, "30"], [".2/24 flapping", 172.16.0.0/22, "30"], (none), (none), ["ABR 1–0", Area 0], ["ABR 1–0", 172.16.0.0/22, "30"], "ABR 1–0", ~]
```
```show
title: One /22 summary, a hidden flap, and a discard route
text: r2 summarizes Area 1's three /24s into 172.16.0.0/22. 172.16.0.0/24 is not used.
simplifies: Component costs of 10, 20 and 30, and r2 has a default route pointing back into Area 0 for the loop step. Acknowledgments are left out.
stage:
  nodes:
    r1: {at: [40, 130], label: "Area 1 · .1, .2, .3/24"}
    r2: {at: [300, 130], label: "ABR 1–0"}
    r3: {at: [560, 130], label: Area 0}
  links: [{r1-r2: area 1}, {r2-r3: area 0}]
tables:
  "r2's Type 3 into Area 0":
    columns: [prefix, metric]
    rows:
      - [172.16.1.0/24, "10"]
      - [172.16.2.0/24, "20"]
      - [172.16.3.0/24, "30"]
simulate:
  - caption: With an area range configured, r2 withdraws the three /24 summaries and advertises one 172.16.0.0/22. Its metric is the highest of the active components, 30.
    send: [{from: r2, to: r3, label: "Type 3 · 172.16.0.0/22 · 30", pdu: {proto: OSPF LS Update, Area: 0, LSA: Summary-LSA 172.16.0.0, Mask: 255.255.252.0, Adv Router: r2, Metric: 30}, tag: [Mask, Metric], color: "#1c7ed6"}]
    tables: {"r2's Type 3 into Area 0": {del: [172.16.1.0/24, 172.16.2.0/24, 172.16.3.0/24], set: [[172.16.0.0/22, "30"]]}}
  - caption: 172.16.2.0/24 flaps inside Area 1. At least one component is still up, so the /22 stays exactly as it was. Area 0 sends nothing and runs no SPF.
    links: {r1:r2: blocked}
    ports: {r1:r2: {text: .2/24 flapping, tone: warn}}
  - caption: A packet with destination address 172.16.0.99, in the unused /24, arrives at r2 because of the /22. Without a discard route, r2's best match is its default route, which points back into Area 0.
    links: {r1:r2: up}
    ports: {r1:r2: null}
    send: [{path: [r3, r2, r3, r2, r3], label: "dst 172.16.0.99", color: "#c92a2a", drop: TTL expired}]
  - caption: With a local discard route for 172.16.0.0/22 on r2, the real /24s still win by longest-prefix match, and 172.16.0.99 matches only the /22 and is dropped cleanly at r2.
    send: [{from: r3, to: r2, label: "dst 172.16.0.99", color: "#e8590c", drop: "discard /22"}]
```

The highest-cost rule also prevents some routing loops. It is one of the changes RFC 2178 made for that reason ([RFC 2178 Appendix G.7](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.7); see the box at the end of this Part).

```quiz
question: "r2 summarizes 172.16.1.0/24 (cost 10), 172.16.2.0/24 (cost 20) and 172.16.3.0/24 (cost 30) into a /22. What metric does the summary carry?"
choices:
  - text: "10, the cheapest component"
    why: "RFC 2328 §12.4.3 uses the highest component cost, so routers never underestimate the distance to any part of the range."
  - text: "30, the highest component cost"
    correct: true
    why: "The summary's metric is the maximum cost among its active components."
  - text: "60, the sum of the components"
    why: "Costs of different destinations are never added; the summary just covers the most distant one."
```

<details class="deeper"><summary>Going deeper: two people who found loops</summary>

**Two people who found loops.** The highest-cost rule arrived in 1997 as part of a set of loop fixes. RFC 2178 credits two people with finding the loops. Dennis Ferguson found one involving a Forwarding Address inside a summarized range. As a packet crossed the area boundary, the cost to that address could suddenly look worse, so the routers there preferred a different external route, and the packet looped. Richard Woundy found another, caused by how routers compared exits in different areas ([RFC 2178 Appendix G.7](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.7)).

Because old and new routers could disagree, the RFC also added a compatibility setting, so that a network can run one set of rules everywhere.

</details>

## Virtual Links: repairing a disconnected area

What if a merger or link cut leaves Area 3 attached only to Area 2, with no physical connection to Area 0? Under RFC 3509, the border router between Area 2 and Area 3 has no active Area 0 link, so it is **not** an ABR and refuses to relay Area 3's routes.

**RFC 2328 §15** provides an emergency repair: an **OSPF Virtual Link** configured between two Router IDs across a normal (non-stub) **transit area** (Area 2). A virtual link acts as an unnumbered Area `0.0.0.0` point-to-point link:

- Its OSPF packets travel **unicast** (not multicast `224.0.0.5`) across the transit area, carrying **`Area ID = 0.0.0.0`** in the common OSPF header.
- Both endpoints add a **Link Type 4 (Virtual Link)** inside their Area 0 Router-LSAs and set the **`V`-bit** (`VL-endpoint`) in their transit-area Router-LSAs.
- Because the remote border router now has an active Area 0 adjacency, it promotes into a real ABR and floods Area 3's Type 3 Summary-LSAs into Area 0.

Virtual links are always treated as temporary band-aids:

- They cannot be configured through stub areas ([RFC 2328 §3.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-3)), and an NSSA can't be a transit area either ([RFC 3101 §1.3](https://www.rfc-editor.org/rfc/rfc3101.html#section-1.3)). For OSPFv3, RFC 5340 states both rules together ([Appendix C.2](https://www.rfc-editor.org/rfc/rfc5340.html#appendix-C.2)).
- They depend on reachability across the transit area.
- Some routers don't terminate them at all. SR Linux 25.10's OSPF data model has no virtual-link configuration (`srl_nokia-ospf.yang` in the 25.10.1 image). Its Area 0 SPF still uses the virtual-link records in other routers' Router-LSAs (measured in `ospf-multi-area-virtual-links`).

Step through Area 3 stranded behind Area 2, and the virtual link that repairs it:

```play
show: next
say: >-
  What if a merger or a link cut leaves Area 3 attached only to Area 2, with no physical connection to Area 0?
  Here r3 touches Areas 2 and 3, but has no Area 0 link. Under RFC 3509 it is not an ABR, so it refuses to relay
  Area 3's routes. Area 3's prefix, 10.3.0.0/24, reaches r3 in a Router-LSA, but r3 originates no Type 3 for it.
  So Areas 0 and 2 never learn 10.3.0.0/24. RFC 2328 provides an emergency repair: a virtual link, configured
  between two Router IDs across a normal, non-stub transit area, here Area 2. A virtual link acts as an
  unnumbered Area 0 point-to-point link. r3 sends a unicast Hello, not multicast 224.0.0.5, with destination
  address r2, and Area ID 0.0.0.0 in its OSPF header, routed hop by hop through Area 2. r2 answers the same way,
  and the two go Full over the virtual link. Both endpoints list a virtual link, link type 4, in their Area 0
  Router-LSAs, and set the V bit in their Area 2 Router-LSAs. Because r3 now has an active Area 0 adjacency, it
  becomes a real ABR, and originates a Type 3 for 10.3.0.0/24 into Area 0 over the virtual link. r2 passes it on,
  and r1 can reach Area 3. Virtual links are always treated as temporary band-aids. They depend on reachability
  across the transit area, and they cannot cross stub areas or NSSAs. Why can't this virtual link cross a stub
  area instead of Area 2?
card: [0, ~, ~, 1, ~, ~, ~, 2, 3, ~, 4, ~, ~, ~, ~]
mark: ["Area 3 · 10.3.0.0/24", "Area 2–3, no Area 0", ["Area 2–3, no Area 0", "not an ABR"], "Area 3 · 10.3.0.0/24", [Area 0, Area 2 transit], Area 2 transit, ~, ["Area 2–3, no Area 0", "ABR 0–2"], "VL · Full", ~, "Area 2–3, no Area 0", Area 0, (none), Area 2 transit, ~]
think: 4
wait: 1
```
```show
title: A virtual link gives r3 its Area 0 attachment
text: r3 touches Areas 2 and 3 but has no Area 0 link, so it isn't an ABR. r2 is a real ABR between Areas 0 and 2.
simplifies: One transit router in Area 2 and one prefix in Area 3; the full adjacency over the virtual link is shown as one step.
stage:
  nodes:
    r1: {at: [40, 130], label: Area 0}
    r2: {at: [250, 130], label: "ABR 0–2"}
    t: {at: [460, 130], label: Area 2 transit}
    r3: {at: [670, 130], label: "Area 2–3, no Area 0"}
    r4: {at: [880, 130], label: "Area 3 · 10.3.0.0/24"}
  links: [{r1-r2: area 0}, {r2-t: area 2}, {t-r3: area 2}, {r3-r4: area 3}]
start:
  ports: {r3:t: {text: not an ABR, tone: bad}}
simulate:
  - caption: Area 3's prefix reaches r3 in a Router-LSA. r3 has no active Area 0 link, so under RFC 3509 it isn't an ABR and originates no Type 3 for it. Areas 0 and 2 never learn 10.3.0.0/24.
    send: [{from: r4, to: r3, label: "Type 1 · 10.3.0.0/24", pdu: {proto: OSPF LS Update, Area: 3, LSA: Router-LSA of r4, Stub: 10.3.0.0/24}, tag: [Area, LSA], color: "#1c7ed6"}]
  - caption: A virtual link between r2 and r3 is configured across Area 2. r3 sends a unicast Hello with destination address r2 and Area ID 0.0.0.0 in its header, routed hop by hop through Area 2.
    send: [{path: [r3, t, r2], label: "Hello · area 0 · unicast", pdu: {proto: OSPF Hello, Sent by: r3, Area: 0.0.0.0, Dst: r2's address (unicast), Crosses: Area 2}, tag: [Area, Dst], color: "#1c7ed6"}]
  - caption: r2 answers the same way and the two go Full over the virtual link. Both list a virtual link (link type 4) in their Area 0 Router-LSAs and set the V-bit in Area 2.
    send: [{path: [r2, t, r3], label: "Hello · area 0 · unicast", pdu: {proto: OSPF Hello, Sent by: r2, Area: 0.0.0.0, Dst: r3's address (unicast), Crosses: Area 2}, tag: [Area, Dst], color: "#1c7ed6"}]
    ports: {r3:t: {text: VL · Full, tone: ok}, r2:t: {text: VL · Full, tone: ok}}
  - caption: r3 now has an active Area 0 adjacency, so it becomes an ABR and originates a Type 3 for 10.3.0.0/24 into Area 0 over the virtual link. r2 passes it on, and r1 can reach Area 3.
    send: [{path: [r3, t, r2, r1], label: "Type 3 · 10.3.0.0/24", pdu: {proto: OSPF LS Update, Area: 0, LSA: Summary-LSA 10.3.0.0, Mask: 255.255.255.0, Adv Router: r3}, tag: [Area, LSA], color: "#2b8a3e"}]
```

```play
show: A virtual link gives r3 its Area 0 attachment
say: >-
  A virtual link's transit area must be a normal area that can carry the full routing information. Routers in a
  stub area or an NSSA don't hold the external routes of the whole Autonomous System, so they can't serve as
  backbone transit.
card: [{still: 4}, ~]
mark: [Area 2 transit, ~]
```

```quiz
question: "Why can't the virtual link in the card cross a stub area instead of Area 2?"
choices:
  - text: "Stub areas block unicast packets"
    why: "Stub areas carry unicast traffic normally; they only block certain LSAs."
  - text: "A virtual link's transit area must be a normal area that can carry the full routing information"
    correct: true
    why: "RFC 2328 forbids virtual links through stub areas, and RFC 3101 says an NSSA can't be a transit area. Their routers don't hold the external routes of the whole Autonomous System (AS), so they can't serve as backbone transit."
  - text: "Stub areas have no ABR to terminate the link"
    why: "Stub areas do have ABRs. The restriction is on the transit area's type, not its routers."
```

<details class="deeper"><summary>Going deeper: virtual links in 1991</summary>

**Virtual links in 1991.** In 1991, virtual links were still unproven. Moy's report from that year says that neither regular areas nor virtual links had yet been used in a working network, only in interoperability tests ([RFC 1246 §6.5](https://www.rfc-editor.org/rfc/rfc1246.html#section-6.5)). In one of those tests, at 3Com in Santa Clara in February 1991, engineers built a backbone in separate pieces on purpose and joined it with virtual links.

</details>

## External routes: ASBRs, Type 4/5 LSAs, E1 vs E2, and Forwarding Address

Some routes are learned outside OSPF: static routes, connected customer subnets, or Border Gateway Protocol (BGP) prefixes. They enter OSPF by **redistribution** on an **ASBR**. The ASBR sets the `E`-bit in its Router-LSA.

**Type 5 AS-External LSAs** (RFC 2328 §12.4.4) are not like Type 3 summaries. Their flooding scope is the whole Autonomous System (AS), the entire OSPF domain. They cross every normal area **unchanged**, still naming the original ASBR as `Advertising Router`.

That creates a lookup problem for routers in other areas. `r1` in Area 1 receives a Type 5 LSA saying *"ASBR `10.255.0.3` knows `203.0.113.0/24`"*. But `r3`'s Type 1 Router-LSA never left Area 0, so `r1` doesn't know where `10.255.0.3` is.

To bridge that gap, every ABR originates a **Type 4 ASBR-Summary LSA** (RFC 2328 §12.4.3) into its non-backbone areas: *"I can reach ASBR `10.255.0.3` at cost `10`."*

```play
show: Type 5 floods unchanged, Type 4 points the way, E1 and E2 add up differently
say: >-
  Some routes are learned outside OSPF: static routes, connected customer subnets, or BGP prefixes. They enter
  OSPF by redistribution, on an Autonomous System Boundary Router, or ASBR, which sets the E bit in its
  Router-LSA. Here ASBR r3, in Area 0, redistributes two static routes, both at metric 50: 203.0.113.0/24 as E2,
  and 198.51.100.0/24 as E1. It floods two Type 5 AS-External LSAs, with Advertising Router 10.255.0.3, and
  Forwarding Address 0.0.0.0. Type 5 LSAs are not like Type 3 summaries. Their flooding scope is the whole
  Autonomous System, the entire OSPF domain, so r2 floods them into Area 1 unchanged, still naming r3 as the
  Advertising Router. That creates a lookup problem. r3's Router-LSA never left Area 0, so r1 doesn't know where
  10.255.0.3 is. To bridge that gap, every ABR originates a Type 4 ASBR-Summary LSA into its non-backbone areas.
  Here r2 says: I can reach ASBR 10.255.0.3 at cost 10. r1 adds its own 10 to reach r2, and now prices r3 at 20.
  So with r3 at cost 20, what cost does r1 give the E2 route, and what cost the E1 route?
card: [0, ~, 1, ~, ~, 2, ~, ~, 3, ~, ~, ~]
mark: [outside OSPF, "ASBR · 10.255.0.3", ~, ["ASBR · 10.255.0.3", "10.255.0.3"], (none), "ABR 1–0", "where is r3?", ["where is r3?", "ASBR · 10.255.0.3"], "ABR 1–0", "ABR 1–0", "r3 at cost 20", ~]
think: 4
wait: 1
```
```play
show: Type 5 floods unchanged, Type 4 points the way, E1 and E2 add up differently
say: >-
  The E2 route keeps only the external metric, 50. The internal cost of 20 is tracked separately, only as a
  tie-breaker. The E1 route adds both: 20 plus 50, for a total of 70. And even with the bigger number, an E1
  route always beats an E2 route for the same prefix.
card: [4, ~, ~, ~]
mark: [[203.0.113.0/24, E2, "50"], ["r3 at cost 20", 203.0.113.0/24, E2, "50"], [198.51.100.0/24, E1, "70"], [198.51.100.0/24, E1, "70"]]
```
```play
zoom: next
say: >-
  Inside, a Type 5 body follows the 20-byte LSA header. Network Mask is the mask of the external destination. E
  is the external metric type: 1 means E2, the cost outside OSPF only, and 0 means E1. TOS is the type of
  service the metric applies to, 0 in practice. Metric is the cost of the route as seen from the ASBR, here 50.
  Forwarding Address says where to send traffic, and 0.0.0.0 means via the ASBR itself. And the External Route
  Tag is a free tag for policy, which OSPF ignores.
mark: [(none), Network Mask, E, TOS, Metric, Forwarding Address, External Route Tag]
```
```figure
type: header
title: Type 5 AS-External LSA body, after the 20-byte LSA header
note: "Layout from RFC 2328 Appendix A.4.5."
fields:
  - {name: Network Mask, bits: 32, about: "Mask of the external destination"}
  - {name: E, bits: 1, highlight: true, about: "External metric type: 1 means E2 (cost outside OSPF only), 0 means E1"}
  - {name: TOS, bits: 7, value: 0, about: "Type of Service the following metric applies to; 0 in practice"}
  - {name: Metric, bits: 24, value: 50, about: "Cost of the route as seen from the ASBR"}
  - {name: Forwarding Address, short: Forward Addr, bits: 32, highlight: true, about: "Where to send traffic; 0.0.0.0 means via the ASBR itself"}
  - {name: External Route Tag, short: Route Tag, bits: 32, about: "Free tag for policy; OSPF ignores it"}
```

Every Type 5 LSA carries three key decision fields (RFC 2328 §16.4):

```play
zoom: next
say: >-
  Three of these fields decide what a router does with the route. The metric type, in the E bit, is Type 2 when
  E is 1, and Type 1 when E is 0. E2, the default, compares only the external metric, using the internal cost
  to the ASBR only as a tie-breaker. E1 adds the internal cost to the ASBR and the external metric, and E1 always
  beats E2. The metric, 24 bits, here 50, is the external seed cost assigned at redistribution. The Forwarding
  Address is 0.0.0.0 or, for example, 10.255.0.5. If it's 0.0.0.0, traffic goes toward the ASBR, the
  Advertising Router. If it's non-zero, the router looks up that address through an OSPF intra-area or
  inter-area route, and forwards straight there. And if OSPF can't reach the Forwarding Address, the external
  route is not installed.
mark: [["Metric Type (E-bit)", "Metric (24 bits)", "Forwarding Address (FA)"], ["Metric Type (E-bit)", "Type 2 (E=1) or Type 1 (E=0)"], ["Metric Type (E-bit)", "E2 (default) compares only the external metric (using internal cost to the ASBR only as a tie-breaker). E1 adds internal_cost_to_ASBR + external_metric. E1 always beats E2."], ~, ["Metric (24 bits)", "50", "External seed cost assigned at redistribution"], ["Forwarding Address (FA)", "0.0.0.0 or 10.255.0.5"], ["Forwarding Address (FA)", "If 0.0.0.0, forward toward the ASBR (Advertising Router). If non-zero, look up the FA through an OSPF intra-area or inter-area route and forward straight there. If OSPF can't reach the FA, the external route is not installed."], ~, ~]
```
| Field | Worked example | How OSPF uses it |
|---|---|---|
| **Metric Type (`E`-bit)** | `Type 2` (`E=1`) or `Type 1` (`E=0`) | **E2** (default) compares *only* the external metric (using internal cost to the ASBR only as a tie-breaker). **E1** adds `internal_cost_to_ASBR + external_metric`. **E1 always beats E2.** |
| **Metric (24 bits)** | `50` | External seed cost assigned at redistribution |
| **Forwarding Address (FA)** | `0.0.0.0` or `10.255.0.5` | If `0.0.0.0`, forward toward the ASBR (`Advertising Router`). If non-zero, look up the FA through an **OSPF intra-area or inter-area** route and forward straight there. If OSPF can't reach the FA, the external route is **not installed**. |

For example, if `r1` is at internal OSPF cost `20` from ASBR `r3`, and `r3` redistributes two prefixes at external metric `50`:
- The **E2** prefix shows cost `50` on `r1` (internal cost `20` is tracked separately only for tie-breaking).
- The **E1** prefix shows total cost `20 + 50 = 70` on `r1`.

Step through an external route from `r3` reaching `r1` in Area 1, and the two metric types:

```show
title: Type 5 floods unchanged, Type 4 points the way, E1 and E2 add up differently
text: ASBR r3 in Area 0 redistributes two static routes at metric 50, one as E2 and one as E1. r1 is at internal cost 20 from r3.
simplifies: Two prefixes stand in for any external routes; costs are 10 per link, and acknowledgments are left out.
stage:
  nodes:
    r1: {at: [40, 130], label: Area 1}
    r2: {at: [300, 130], label: "ABR 1–0"}
    r3: {at: [560, 130], label: "ASBR · 10.255.0.3"}
    isp: {at: [820, 130], label: outside OSPF}
  links: [{r1-r2: "10"}, {r2-r3: "10"}, {r3-isp: static}]
tables:
  "r1's external routes":
    columns: [prefix, type, cost on r1]
    rows: []
simulate:
  - caption: r3 redistributes 203.0.113.0/24 as E2 and 198.51.100.0/24 as E1, both at metric 50, and floods two Type 5 LSAs with Advertising Router 10.255.0.3 and Forwarding Address 0.0.0.0.
    send: [{from: r3, to: r2, label: "Type 5 × 2 · Adv r3", pdu: {proto: OSPF LS Update, LSAs: "AS-External ×2", Prefixes: "203.0.113.0/24 E2, 198.51.100.0/24 E1", Metric: 50, Adv Router: 10.255.0.3}, tag: [LSAs, Adv Router], color: "#1c7ed6"}]
  - caption: Type 5 LSAs have AS-wide scope, so r2 floods them into Area 1 unchanged, still naming r3. But r3's Router-LSA never left Area 0, so r1 has no idea where 10.255.0.3 is.
    send: [{from: r2, to: r1, label: "Type 5 × 2 · Adv r3", pdu: {proto: OSPF LS Update, Area: 1, LSAs: "AS-External ×2 (unchanged)", Adv Router: 10.255.0.3}, tag: [LSAs, Adv Router], color: "#1c7ed6"}]
    ports: {r1:r2: {text: "where is r3?", tone: warn}}
  - caption: r2 fills the gap with a Type 4 ASBR-Summary, "I reach ASBR 10.255.0.3 at cost 10". r1 now prices r3 at 10 + 10 = 20.
    send: [{from: r2, to: r1, label: "Type 4 · r3 at 10", pdu: {proto: OSPF LS Update, Area: 1, LSA: ASBR-Summary 10.255.0.3, Adv Router: r2, Metric: 10}, tag: [LSA, Metric], color: "#2b8a3e"}]
    ports: {r1:r2: {text: r3 at cost 20, tone: ok}}
  - caption: The E2 route keeps only the external metric, 50; the 20 is kept aside as a tie-breaker. The E1 route adds both, 20 + 50 = 70. Even with the bigger number, an E1 route beats an E2 route for the same prefix.
    tables: {"r1's external routes": {set: [[203.0.113.0/24, E2, "50"], [198.51.100.0/24, E1, "70"]]}}
```

Across all LSA types, OSPF applies a route preference order before it compares any metric (RFC 2328 §11 and §16.4, RFC 3101 §2.5):

**Intra-area (`O`) > Inter-area (`O IA`) > type 1 external (`E1` or `N1`) > type 2 external (`E2` or `N2`)**

RFC 3101 has no fixed `E1 > N1 > E2 > N2` order; it ranks by metric type first, with E1 and N1 alike. Within one tier, cost decides. A Type 5 (`E`) and a Type 7 (`N`) route of the same metric type are compared by cost, like any two externals. Only when they are fully equal (same cost and forwarding address) does RFC 3101 §2.5 break the tie. It prefers a Type 7 with the P-bit set, then a Type 5, then the higher Router ID.

```play
zoom: next
say: >-
  Across all LSA types, OSPF applies a route preference order before it compares any metric. Intra-area routes,
  O, come first. Then inter-area routes, O IA. Then type 1 externals, E1 or N1. And last, type 2 externals, E2 or
  N2. Within one tier, cost decides. A Type 5 route, E, and a Type 7 route, N, of the same metric type are
  compared by cost, like any two externals. Only when they are fully equal, with the same cost and forwarding
  address, does RFC 3101 break the tie. It prefers a Type 7 with the P bit set, then a Type 5, then the higher
  Router ID.
mark: [(none), "Intra-area (O)", "Inter-area (O IA)", "Type 1 external (E1 or N1)", "Type 2 external (E2 or N2)", (none), ["Type 1 external (E1 or N1)", "Type 2 external (E2 or N2)"], ~, ~]
```

```mermaid
flowchart LR
  O["Intra-area (O)"] -- beats --> IA["Inter-area (O IA)"]
  IA -- beats --> T1["Type 1 external (E1 or N1)"]
  T1 -- beats --> T2["Type 2 external (E2 or N2)"]
```

<details class="deeper"><summary>Going deeper: how the Forwarding Address is set and resolved</summary>

An ASBR puts a non-zero Forwarding Address in a Type 5 when traffic can go *straight* to the
external next hop instead of through the ASBR: the next hop sits on a network that OSPF knows as an
internal route (RFC 2328 §12.4.4.1). Picture two routers on an Ethernet segment where only one runs the static
route to a partner: with FA = the partner's address, the other router on the segment delivers directly,
saving a hop through the ASBR.

A router computing the route (§16.4) then needs an **intra-area or inter-area** OSPF route to the
FA; the route's cost is the cost to the FA (plus the external metric for E1). An FA reachable only
through another external route, or not at all, makes the LSA unusable, though it stays in the LSDB.

In an NSSA the rule is stricter. A Type 7 with the P-bit set **must** carry a non-zero FA (RFC 3101
§2.3), because once translated the Type 5's Advertising Router is the translator, not the real ASBR.
The translator copies the FA unchanged, and may be told to zero it (`suppress-fa` in FRR), at the
cost of pulling all that traffic through the translator itself.

</details>

**What each type assumes.** RFC 2328 explains that Type 2 metrics assume the trip between networks is the major cost of routing a packet, so distances inside yours hardly matter. They also save you from converting an outside metric into OSPF costs ([RFC 2328 §2.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-2)). Type 1 metrics are in the same units as link costs, so adding the two makes sense only if you have picked the external number with your own costs in mind.

```quiz
question: "A router in Area 1 holds a Type 5 LSA from ASBR 10.255.0.3 in Area 0, with Forwarding Address 0.0.0.0. What else does it need to install the route?"
choices:
  - text: "The ASBR's Router-LSA, flooded in from Area 0"
    why: "Router-LSAs never leave their area. That's exactly the gap the Type 4 fills."
  - text: "A Type 4 ASBR-Summary from its ABR, giving a path and cost to the ASBR"
    correct: true
    why: "The Type 5 names the ASBR, and the Type 4 tells routers outside the ASBR's area how far away it is."
  - text: "Nothing: Type 5 LSAs carry the full path"
    why: "A Type 5 carries only a prefix, a metric and the ASBR's name, never a path."
```

```quiz
question: "The same prefix arrives as E2 with cost 30 and as E1 with total cost 70. Which does OSPF install?"
choices:
  - text: "The E2 route, because 30 is lower"
    why: "Metrics are only compared within the same route type. The type is checked first."
  - text: "The E1 route"
    correct: true
    why: "The type is compared before the metric: intra-area, inter-area, then type 1 externals (E1/N1), then type 2 externals (E2/N2). E1 beats E2."
  - text: "Both, as equal-cost paths"
    why: "Different route types are never treated as equal-cost alternatives."
```

## Stub, Totally Stubby and NSSA areas

A branch area with only one way out, through one ABR, doesn't need thousands of Type 5 external LSAs. It may not even need the Type 3 inter-area summaries. Think of a cul-de-sac with one exit road: one sign reading *"All other destinations → Main Highway"* replaces a whole national atlas.

OSPF defines four area types that control which LSAs enter an area:

```play
zoom: next
say: >-
  A branch area with only one way out, through one ABR, doesn't need thousands of Type 5 external LSAs. It may
  not even need the Type 3 inter-area summaries. Think of a cul-de-sac with one exit road: one sign reading "All
  other destinations, Main Highway" replaces a whole national atlas. OSPF defines four area types that control
  which LSAs enter an area. First, the options in their Hellos. A normal area sends E=1 and N=0. Stub and
  totally stubby areas both send E=0 and N=0, and an NSSA sends E=0 and N=1. Next, the LSAs each one blocks. A
  normal area blocks none. Stub areas and NSSAs both block Type 4 and Type 5. A totally stubby area blocks Type
  3 as well. Stub and totally stubby areas get an automatic Type 3 default route, 0.0.0.0/0, from the ABR. A
  normal area gets none unless one is configured. For an NSSA, RFC 3101 requires a default from each ABR: a
  Type 7 default with P=0, or a Type 3 when summaries are blocked. Last, only a normal area and an NSSA allow a
  local ASBR: with Type 5 LSAs in a normal area, and with Type 7 LSAs in an NSSA. Notice that stub and totally
  stubby areas use exactly the same Hello options. Every router in the area must be set to stub, and only the
  ABR adds no-summary to block the Type 3s too.
mark: [(none), ~, ~, [Normal, Stub (RFC 2328 §3.6), Totally Stubby, NSSA (RFC 3101)], (none), [Normal, "E=1, N=0"], [Stub (RFC 2328 §3.6), Totally Stubby, "E=0, N=0", NSSA (RFC 3101), "E=0, N=1"], (none), [Normal, None], [Stub (RFC 2328 §3.6), NSSA (RFC 3101), "Type 4, Type 5"], [Totally Stubby, "Type 3, Type 4, Type 5"], [Stub (RFC 2328 §3.6), Totally Stubby, "Yes (automatic Type 3 0.0.0.0/0)"], [Normal, No (unless configured)], [NSSA (RFC 3101), "RFC 3101 §2.4 requires one from each ABR: a Type 7 default (P=0), or a Type 3 when summaries are blocked (no-summary); FRR sends the Type 7 only when configured"], [Normal, Yes (Type 5), NSSA (RFC 3101), Yes (Type 7)], [Stub (RFC 2328 §3.6), Totally Stubby, "E=0, N=0"], ["Totally Stubby", "Type 3, Type 4, Type 5"]]
```
| Area type | Hello Options | Blocked LSAs | Default route injected by ABR? | Local ASBR allowed? |
|---|---|---|---|---|
| **Normal** | `E=1, N=0` | None | No (unless configured) | Yes (Type 5) |
| **Stub** (RFC 2328 §3.6) | `E=0, N=0` | Type 4, Type 5 | Yes (automatic Type 3 `0.0.0.0/0`) | No |
| **Totally Stubby** | `E=0, N=0` | Type 3, Type 4, Type 5 | Yes (automatic Type 3 `0.0.0.0/0`) | No |
| **NSSA** (RFC 3101) | `E=0, N=1` | Type 4, Type 5 | RFC 3101 §2.4 requires one from each ABR: a Type 7 default (`P=0`), or a Type 3 when summaries are blocked (`no-summary`); FRR sends the Type 7 only when configured | Yes (Type 7) |

Notice that **Stub** and **Totally Stubby** use exactly the same Hello Options (`E=0, N=0`). Every router in the area must be set to stub. Only the ABR adds `no-summary` / `summaries false` to block Type 3 LSAs too.

Step through what reaches a branch area as it turns stub and then totally stubby:

```play
show: next
say: >-
  Here are the LSAs counted in r1's database, in a real run of the totally stubby lab. r1 sits in Area 1 behind
  ABR r2, and r3 is an ASBR in Area 0, with 2 external routes. As a normal area, Area 1 gets every inter-area
  summary, 7 of them, the Type 4 that says how to reach r3, and r3's 2 external routes. So r1 holds 12 LSAs, yet
  it only ever leaves one way, via r2. Now every router in Area 1 is set to stub, so their Hellos carry E=0. r2
  stops flooding Type 4 and Type 5 into the area, and injects a Type 3 default route instead. That leaves 10
  LSAs. Then, only on the ABR, r2 also stops the summaries, and Area 1 becomes totally stubby. The 7 inter-area
  summaries go too. r1 keeps its area's 2 Router-LSAs and the default: 3 LSAs. And it still reaches everything,
  via r2.
card: [1, ~, ~, ~, 2, ~, ~, 3, ~, ~, ~]
mark: [(none), ~, [Type 3 (inter-area summaries), "7", Type 4 (way to the ASBR), Type 5 (external)], [all LSAs, "12"], (none), [Type 4 (way to the ASBR), Type 5 (external), Type 3 default], [all LSAs, "10"], (none), Type 3 (inter-area summaries), [Type 1 (routers in Area 1), Type 3 default, all LSAs, "3"], ~]
```
```show
title: Stub and Totally Stubby shrink a branch area's database
text: "Counted in a real run of ospf-external-stub-nssa-totally-stubby: r1 sits in Area 1 behind ABR r2, and r3 is an ASBR in Area 0 with 2 external routes. Normal at the start, stub on r1 and r2, then no summaries on r2."
simplifies: "Only the counts per LSA type in r1's database, not each LSA."
scene:
  type: table
  from: "ospf-external-stub-nssa-totally-stubby, r1's database at each step (throwaway run, Dec 21)"
tables:
  "LSAs in r1's database":
    columns: [LSA type, normal, stub, totally stubby]
    rows:
      - [Type 1 (routers in Area 1), "2", "", ""]
      - [Type 3 (inter-area summaries), "7", "", ""]
      - [Type 4 (way to the ASBR), "1", "", ""]
      - [Type 5 (external), "2", "", ""]
      - [Type 3 default, "0", "", ""]
      - [all LSAs, "12", "", ""]
simulate:
  - caption: "As a normal area, Area 1 gets every inter-area summary, the Type 4 that says how to reach r3, and r3's external routes. r1 holds 12 LSAs, yet it only ever leaves one way, via r2."
    mark: {"LSAs in r1's database": {Type 4 (way to the ASBR): {normal: warn}, Type 5 (external): {normal: warn}}}
  - caption: "Every router in Area 1 is set to stub, so Hellos now carry E=0. r2 stops flooding Type 4 and Type 5 into the area and injects a Type 3 default route instead: 10 LSAs."
    tables: {"LSAs in r1's database": {set: [[Type 1 (routers in Area 1), "2", "2", ""], [Type 3 (inter-area summaries), "7", "7", ""], [Type 4 (way to the ASBR), "1", "0", ""], [Type 5 (external), "2", "0", ""], [Type 3 default, "0", "1", ""], [all LSAs, "12", "10", ""]]}}
    mark: {"LSAs in r1's database": {Type 3 default: {stub: ok}}}
  - caption: "Only on the ABR, r2 also stops the summaries. Area 1 becomes totally stubby: the 7 inter-area summaries go too, and r1 keeps its area's 2 Router-LSAs and the default, 3 LSAs. It still reaches everything, via r2."
    tables: {"LSAs in r1's database": {set: [[Type 1 (routers in Area 1), "2", "2", "2"], [Type 3 (inter-area summaries), "7", "7", "0"], [Type 4 (way to the ASBR), "1", "0", "0"], [Type 5 (external), "2", "0", "0"], [Type 3 default, "0", "1", "1"], [all LSAs, "12", "10", "3"]]}}
    mark: {"LSAs in r1's database": {all LSAs: {totally stubby: ok}}}
```

An **NSSA** (RFC 3101, which replaced RFC 1587) solves a problem that stub areas can't. A branch area wants to block Area 0's thousands of Type 5 routes. Yet it still has one local router that must redistribute a partner's subnet or a static route into OSPF.

```play
zoom: next
say: >-
  An NSSA, defined in RFC 3101, which replaced RFC 1587, solves a problem that stub areas can't. A branch area wants
  to block Area 0's thousands of Type 5 routes. Yet it still has one local router that must redistribute a
  partner's subnet or a static route into OSPF. Step one: the NSSA's ASBR advertises its redistributed prefix
  inside the NSSA as a Type 7 NSSA-External LSA. A Type 7 is area-scoped: it never leaves the NSSA. The ASBR sets
  the P bit, Propagate equals 1, and fills in a non-zero forwarding address, taken from one of its active OSPF
  interfaces in the NSSA. Step two, translator election. If an NSSA has several ABRs, only one translates, so
  Area 0 doesn't get duplicate Type 5s. The ABR with the highest Router ID becomes the translator. An ABR
  configured to translate always sets the Nt bit in its Router-LSA, and wins over the elected one. A translator
  that loses the election keeps translating for TranslatorStabilityInterval, 40 seconds, so external routes
  don't flap during the handover. Step three: the translator turns every Type 7 with P=1 into a normal Type 5,
  and floods it into Area 0. It sets the Advertising Router to its own Router ID, and copies the non-zero
  forwarding address unchanged, so Area 0 routers know the real target is the NSSA's ASBR. Step four, the
  default route. RFC 3101 says every NSSA ABR must originate a default route into its NSSAs. While summaries are
  imported, it must be a Type 7 default with P=0, so it is never translated back into Area 0. If the ABR blocks
  summaries, it should be a Type 3 instead, as in a totally stubby area. FRR sends the Type 7
  default only when configured. And FRR 10.4 also sends a Type 3 default into every NSSA, with or without
  no-summary, which RFC 3101 rules out while summaries are imported.
mark: [(none), "Area 0 Backbone", NSSA ASBR r5, [NSSA ASBR r5, "Type 7 (P=1, non-zero FA)"], ~, ~, NSSA ABR Translator r4, ~, ~, ~, ~, "Translated Type 5(Adv=r4, same FA)", ~, "Default: Type 7 (P=0) or Type 3", ~, ~, ~, ~, ~]
```

```mermaid
flowchart LR
  ASBR["NSSA ASBR r5"] -- "Type 7 (P=1, non-zero FA)" --> ABR["NSSA ABR Translator r4"]
  ABR -- "Translated Type 5<br/>(Adv=r4, same FA)" --> A0["Area 0 Backbone"]
  ABR -. "Default: Type 7 (P=0) or Type 3" .-> ASBR
```

1. **Type 7 origination (RFC 3101 §2.3).** The NSSA's ASBR advertises its redistributed prefix inside the NSSA as a **Type 7 NSSA-External LSA**. A Type 7 is area-scoped: it never leaves the NSSA. The ASBR sets the **`P`-bit (Propagate = 1)** and fills in a **non-zero Forwarding Address**, taken from one of its active OSPF interfaces in the NSSA.
2. **Translator election (RFC 3101 §3.1).** If an NSSA has several ABRs, only one translates, so Area 0 doesn't get duplicate Type 5 LSAs. The ABR with the **highest Router ID** becomes the **Translator**.
   - An ABR configured to "translate always" sets the **Nt** bit in its Router-LSA and wins over the elected one.
   - A translator that loses the election keeps translating for **TranslatorStabilityInterval** (40 seconds), so external routes don't flap during the handover.
3. **Type 7 → Type 5 translation (RFC 3101 §3.2).** The Translator turns every `P=1` Type 7 LSA into a normal **Type 5 AS-External LSA** and floods it into Area 0. It sets `Advertising Router` to its own Router ID. It **copies the non-zero Forwarding Address unchanged**, so Area 0 routers know the real target is the NSSA's ASBR.
4. **Default route.** RFC 3101 §2.4 says every NSSA ABR must originate a default route into its NSSAs.
   - While summaries are imported, it must be a Type 7 default with **`P=0`**, so it is never translated back into Area 0.
   - If the ABR blocks summaries (`no-summary`), it should be a Type 3 instead, as in a totally stubby area (§2.7).
   - FRR sends the Type 7 default only when configured (`default-information-originate`, ospf_abr_nssa_type7_defaults() in ospfd/ospf_abr.c).
   - FRR 10.4 also sends a Type 3 default into every NSSA, with or without `no-summary` (`ospf_abr_announce_stub_defaults()` in `ospfd/ospf_abr.c`). §2.7 rules that out while summaries are imported.

Step through an NSSA ASBR's route reaching Area 0:

```play
show: next
say: >-
  Now step through it. Area 2 is an NSSA: r5 redistributes a partner subnet, and r4 is the NSSA ABR and the
  translator. First, an ASBR in Area 0 floods a Type 5, and r4 blocks it at the NSSA border, just like a stub
  area would. r5 redistributes 198.18.0.0/24 as a Type 7 NSSA-External LSA. It sets the P bit, please propagate,
  and a non-zero forwarding address, 10.255.0.5, one of its own NSSA addresses. Type 7 LSAs never leave the
  NSSA. So r4, the translator, originates a Type 5 into Area 0, with its own Router ID as the Advertising Router,
  and copies the forwarding address unchanged. The translator's name is in the Advertising Router field, but the
  forwarding address still names r5. Routers in Area 0 resolve the forwarding address, 10.255.0.5, through OSPF,
  and send traffic for 198.18.0.0/24 straight towards r5. So traffic takes the best path to r5,
  even if the NSSA has several ABRs.
card: [0, ~, 1, 2, ~, ~, 3, ~, 4, ~]
mark: [(none), ["NSSA ASBR · 10.255.0.5", "NSSA ABR · translator"], "no type 5", "NSSA ASBR · 10.255.0.5", ["NSSA ASBR · 10.255.0.5", "10.255.0.5"], "NSSA ABR · translator", ["NSSA ABR · translator", "10.255.0.5"], ~, "NSSA ASBR · 10.255.0.5", ~]
```
```show
title: Type 7 inside the NSSA, Type 5 outside it
text: Area 2 is an NSSA. r5 redistributes a partner subnet; r4 is the NSSA ABR and translator.
simplifies: One external prefix and one ABR; with several ABRs the one with the highest Router ID translates.
stage:
  nodes:
    r1: {at: [40, 130], label: "Area 0 · ASBR"}
    r3: {at: [250, 130], label: Area 0}
    r4: {at: [460, 130], label: "NSSA ABR · translator"}
    r5: {at: [670, 130], label: "NSSA ASBR · 10.255.0.5"}
    ext: {at: [880, 130], label: partner}
  links: [{r1-r3: area 0}, {r3-r4: area 0}, {r4-r5: NSSA}, {r5-ext: static}]
simulate:
  - caption: An ASBR in Area 0 floods a Type 5. r4 blocks it at the NSSA border, just like a stub area would.
    send: [{path: [r1, r3, r4], label: "Type 5 · Adv r1", pdu: {proto: OSPF LS Update, LSA: AS-External, Adv Router: r1, Scope: AS (not into NSSA)}, tag: [LSA, Scope], color: "#1c7ed6"}]
    ports: {r4:r5: {text: no type 5, tone: warn}}
  - caption: r5 redistributes 198.18.0.0/24 as a Type 7 NSSA-External LSA. It sets the P-bit (please propagate) and a non-zero Forwarding Address, 10.255.0.5, one of its own NSSA addresses.
    send: [{from: r5, to: r4, label: "Type 7 · P=1 · FA .5", pdu: {proto: OSPF LS Update, Area: NSSA, LSA: NSSA-External 198.18.0.0, Adv Router: 10.255.0.5, P-bit: 1 (propagate), Fwd Address: 10.255.0.5}, tag: [P-bit, Fwd Address], color: "#1c7ed6"}]
  - caption: Type 7 LSAs never leave the NSSA. r4, the translator, originates a Type 5 into Area 0 with its own Router ID as Advertising Router, and copies the Forwarding Address unchanged.
    send: [{path: [r4, r3, r1], label: "Type 5 · Adv r4 · FA .5", pdu: {proto: OSPF LS Update, Area: 0, LSA: AS-External 198.18.0.0, Adv Router: r4 (translator), Fwd Address: 10.255.0.5}, tag: [Adv Router, Fwd Address], new: [Adv Router], color: "#2b8a3e"}]
  - caption: Routers in Area 0 resolve the Forwarding Address 10.255.0.5 through OSPF and send traffic for 198.18.0.0/24 straight towards r5.
    send: [{path: [r1, r3, r4, r5, ext], label: "dst 198.18.0.1", color: "#e8590c"}]
```

```quiz
question: "Area 2 is Stub on r3 but Normal on r4, and r3 and r4 share a link. What do you see?"
choices:
  - text: "They reach Full, but r4 gets no default route"
    why: "They never get that far: the E-bit in their Hellos differs, so each drops the other's Hellos."
  - text: "No neighbor at all on that link"
    correct: true
    why: "Area type must match. A Hello with E=0 meets an interface expecting E=1 and is dropped before Init."
  - text: "r3 converts r4's area to stub"
    why: "OSPF never changes another router's configuration; area type is set on every router."
```

```quiz
question: "In an NSSA, why does the translator ABR keep r5's Forwarding Address in the Type 5 it originates?"
choices:
  - text: "So Area 0 routers can send traffic straight towards the real ASBR, r5"
    correct: true
    why: "The translator puts its own Router ID in Advertising Router; the Forwarding Address still names r5, so traffic takes the best path to r5 even if the NSSA has several ABRs."
  - text: "Because the Type 5 LSA would be invalid without it"
    why: "A Type 5 is valid with Forwarding Address 0.0.0.0; the field is kept for better paths, not validity."
  - text: "So Area 0 routers can flood it back into the NSSA"
    why: "Type 5 LSAs are blocked at an NSSA border, so it never comes back in."
```

<details class="deeper"><summary>Going deeper: the not-so-stubby name</summary>

**The not-so-stubby name.** The name is a joke that stuck. RFC 1587, in March 1994, calls the new area type "somewhat humorously referred to as a 'not-so-stubby' area". Its authors were Rob Coltun, of RainbowBridge Communications, and Vince Fuller, then at Stanford University, and their example is a real one from BARRNet. A customer site had to be a normal area to share its routes, but its router couldn't be asked to hold all of BARRNet's external routes. So BARRNet stopped OSPF one router short and ran RIP over the last link ([RFC 1587 §2.1](https://www.rfc-editor.org/rfc/rfc1587.html#section-2.1)). An NSSA let OSPF go all the way.

</details>

## What goes wrong and how you see it

- **Disconnected area (Backbone Rule broken):** A router touches Area 2 and Area 3 with no Area 0 link. Both areas' adjacencies are `Full`, yet zero Type 3 summaries cross between them.
- **Overlapping summaries, or a missing discard route:** two ABRs summarize overlapping blocks. Or an ABR summarizes a range with unused space in it, without a local discard route. Traffic to the unused addresses loops, or gets pulled to the wrong ABR and dropped by its blackhole aggregate.
- **Area type mismatch (`E`-bit / `N`-bit):** one side of a link is Normal (`E=1`) and the other is Stub (`E=0`) or NSSA (`N=1`). Each drops the other's Hellos before `Init`, leaving an empty neighbor table.
- **Unreachable Forwarding Address:** a translated Type 5 LSA arrives in Area 0 with a non-zero FA (say `10.255.0.5`). The LSA sits in the LSDB for all to see. Yet the route is missing from the routing table, because the FA's subnet was filtered out of Area 0.

```play
zoom: next
say: >-
  Here is what goes wrong, and how you see it. A disconnected area breaks the Backbone Rule: a router touches
  Area 2 and Area 3 with no Area 0 link. Both areas' adjacencies are Full, yet zero Type 3 summaries cross between
  them. Next, two ABRs summarize overlapping blocks, or an ABR summarizes a range with unused space in it, without
  a local discard route. Traffic to the unused addresses loops, or gets pulled to the wrong ABR and dropped there.
  An area type mismatch: one side of a link is normal, with E=1, and the other is stub, with E=0, or NSSA, with
  N=1. Each drops the other's Hellos before Init, leaving an empty neighbor table. And an unreachable forwarding
  address: a translated Type 5 arrives in Area 0 with a non-zero forwarding address, say 10.255.0.5. The LSA sits
  in the LSDB for all to see. Yet the route is missing from the routing table, because the forwarding address's
  subnet was filtered out of Area 0.
mark: [(none), [Disconnected area, Breaks the Backbone Rule], [Disconnected area, "Both areas Full, zero Type 3 summaries between them"], [Overlapping summaries or no discard route, "Overlapping blocks, or unused space with no discard route"], [Overlapping summaries or no discard route, "Traffic to unused addresses loops, or is dropped at the wrong ABR"], [Area type mismatch, "E=1 against E=0, or N=1"], [Area type mismatch, "Hellos dropped before Init, empty neighbor table"], [Unreachable Forwarding Address, "Non-zero FA filtered out of Area 0"], [Unreachable Forwarding Address, "Type 5 in the LSDB, route missing from the routing table"], ~]
```

| Fault | Cause | What you see |
|---|---|---|
| Disconnected area | Breaks the Backbone Rule | Both areas `Full`, zero Type 3 summaries between them |
| Overlapping summaries or no discard route | Overlapping blocks, or unused space with no discard route | Traffic to unused addresses loops, or is dropped at the wrong ABR |
| Area type mismatch | `E=1` against `E=0`, or `N=1` | Hellos dropped before `Init`, empty neighbor table |
| Unreachable Forwarding Address | Non-zero FA filtered out of Area 0 | Type 5 in the LSDB, route missing from the routing table |

Step through the last fault in the list, an external route with an unreachable Forwarding Address:

```play
show: next
say: >-
  Now the last fault, in a real run of the NSSA lab. r5, the NSSA ASBR, redistributes 192.168.2.0/24, and r4
  translates it, with forwarding address 10.255.0.5. Before any filter, r3 in Area 0 holds the translated Type 5
  for 192.168.2.0/24, advertised by r4, 10.255.0.4. It's an E1 route, metric type 1, metric 20, with forwarding
  address 10.255.0.5: send the traffic towards r5, not r4. r3 can reach that forwarding address: an inter-area
  route to 10.255.0.5/32, at 20, from r4's Type 3. So the external route is installed, E1 at 40: 20 to the
  forwarding address, plus 20 outside. Now one line on r4 filters 10.255.0.5/32 out of Area 0, and r4 flushes its
  Type 3 for 10.255.0.5. r3's copy now has age 3600, MaxAge, and is on its way out. The Type 5 is still there,
  with the same forwarding address. r4 even re-sent it, with a new sequence number. Anyone reading the database
  sees a valid external route. But the route to 10.255.0.5 is gone, and so the external table is empty. With its
  forwarding address unreachable, OSPF skips the LSA. And r3's routing table agrees: there is no route to
  192.168.2.0/24 at all. It's in the LSDB, yet missing from the routing table.
card: [1, ~, ~, ~, 2, ~, 3, ~, 4, ~, ~, 5, ~, 6, ~]
mark: [(none), "Forward Address: 10.255.0.5", ["Link State ID: 192.168.2.0", "Advertising Router: 10.255.0.4"], ["Metric Type: 1", "Metric: 20", "Forward Address: 10.255.0.5"], ["N IA 10.255.0.5/32", "[20] area: 0.0.0.0"], "N E1 192.168.2.0/24        [40]", "Link State ID: 10.255.0.5", "LS age: 3600", "Forward Address: 10.255.0.5", ["80000004", "Forward Address: 10.255.0.5"], ~, "OSPF external routing table", ~, "% Network not in table", ~]
```
```show
title: In the LSDB, missing from the routing table
text: "A real run of ospf-external-stub-nssa-nssa after its Task 1: r5 (NSSA ASBR) redistributes 192.168.2.0/24, r4 translates it with Forwarding Address 10.255.0.5. Then one line on r4 filters 10.255.0.5/32 out of Area 0. Read on r3 in Area 0."
simplifies: "Each output trimmed to the lines that change; the filter is area 0.0.0.2 range 10.255.0.5/32 not-advertise on r4, added for this run only."
scene: {type: terminal, host: "r3 (FRR 10.4.1)", prompt: "r3#", from: "ospf-external-stub-nssa-nssa after Task 1, then an FA filter on r4 (throwaway run, Dec 21)"}
simulate:
  - caption: "Before the filter. The translated Type 5 for 192.168.2.0/24, from r4, E1 metric 20, with Forwarding Address 10.255.0.5: send the traffic towards r5, not r4."
    run:
      cmd: show ip ospf database external 192.168.2.0
      out: |2
          Link State ID: 192.168.2.0 (External Network Number)
          Advertising Router: 10.255.0.4
          LS Seq Number: 80000003
          Network Mask: /24
                Metric Type: 1
                Metric: 20
                Forward Address: 10.255.0.5
      hl: {"Forward Address: 10.255.0.5": warn, "Advertising Router: 10.255.0.4": info}
  - caption: "r3 can reach the Forwarding Address: an inter-area route to 10.255.0.5/32 at 20, from r4's Type 3. So the external route is installed, E1 at 40 (20 to the FA plus 20 outside)."
    run:
      cmd: show ip ospf route
      out: |
        N IA 10.255.0.5/32         [20] area: 0.0.0.0
                                   via 10.0.3.1, eth2
        ============ OSPF external routing table ===========
        N E1 192.168.2.0/24        [40] tag: 0
                                   via 10.0.3.1, eth2
      hl: {"N IA 10.255.0.5/32": ok, "N E1 192.168.2.0/24        [40]": ok}
  - caption: "The filter goes on r4. r4 flushes its Type 3 for 10.255.0.5: r3's copy now has age 3600, MaxAge, and is on its way out."
    run:
      cmd: show ip ospf database summary 10.255.0.5
      out: |2
          LS age: 3600
          Link State ID: 10.255.0.5 (summary Network Number)
          Advertising Router: 10.255.0.4
      hl: {"LS age: 3600": bad}
  - caption: "The Type 5 is still there, with the same Forwarding Address (r4 even re-sent it, sequence 80000004). Anyone reading the database sees a valid external route."
    run:
      cmd: show ip ospf database external 192.168.2.0
      out: |2
          Link State ID: 192.168.2.0 (External Network Number)
          Advertising Router: 10.255.0.4
          LS Seq Number: 80000004
                Forward Address: 10.255.0.5
      hl: {"Forward Address: 10.255.0.5": warn, "80000004": info}
  - caption: "But the route to 10.255.0.5 is gone, and so the external table is empty: with its Forwarding Address unreachable, OSPF skips the LSA (RFC 2328 §16.4)."
    run:
      cmd: show ip ospf route
      out: |
        N IA 192.168.1.0/24        [36] area: 0.0.0.0
                                   via 10.0.2.0, eth1
        ============ OSPF external routing table ===========
      hl: {"OSPF external routing table": bad}
  - caption: "And r3's routing table agrees: no route to 192.168.2.0/24 at all. In the LSDB, missing from the routing table."
    run:
      cmd: show ip route 192.168.2.0/24
      out: |
        % Network not in table
      hl: {"% Network not in table": bad}
```

## Seen in a running lab

In `ospf-external-stub-nssa-asbr-external`, Task 1 makes `r3` (Area 0) an ASBR: it redistributes
`203.0.113.0/24` as E2 and `198.51.100.0/24` as E1, both with metric 50. `r5` sits in Area 2,
behind ABR `r4`:

```text
r5# show ip ospf route
============ OSPF network routing table ============
N IA 10.0.1.0/31           [40] area: 0.0.0.2
                           via 10.0.4.0, eth1
...
N    10.0.4.0/31           [10] area: 0.0.0.2
                           directly attached to eth1
...
N IA 192.168.1.0/24        [56] area: 0.0.0.2
                           via 10.0.4.0, eth1

============ OSPF router routing table =============
R    10.255.0.3         IA [20] area: 0.0.0.2, ASBR
                           via 10.0.4.0, eth1
R    10.255.0.4            [10] area: 0.0.0.2, ABR
                           via 10.0.4.0, eth1

============ OSPF external routing table ===========
N E1 198.51.100.0/24       [70] tag: 0
                           via 10.0.4.0, eth1
N E2 203.0.113.0/24        [20/50] tag: 0
                           via 10.0.4.0, eth1
```

The three tables follow the three kinds of route this lesson covers:

- **Network table.** `N` without `IA` is a route in r5's own area. `N IA` routes came from Type 3
  Summary-LSAs that r4 built.
- **Router table.** It lists the border routers r5 can reach: r4 as its own area's ABR, and r3 as an
  ASBR in another area (`IA`). r5 only knows r3 through r4's Type 4 LSA.
- **External table.** The E1 route's 70 is the internal cost to the ASBR (20) plus the external metric
  (50). The E2 route shows both numbers, `[20/50]`, and is ranked on the 50 alone.

The Type 4 LSA itself:

```text
r5# show ip ospf database asbr-summary
...
                ASBR-Summary Link States (Area 0.0.0.2)

  LS age: 47
  Options: 0x2  : *|-|-|-|-|-|E|-
  LS Flags: 0x6
  LS Type: summary-LSA
  Link State ID: 10.255.0.3 (AS Boundary Router address)
  Advertising Router: 10.255.0.4
  LS Seq Number: 80000001
  Checksum: 0xae88
  Length: 28

  Network Mask: /0
        TOS: 0  Metric: 10
```

The Link State ID is the ASBR's Router ID, the Advertising Router is the ABR that re-originated it
into Area 2, and the metric is r4's own cost to r3 (10). r5 adds its 10 to reach r4, which gives the
20 in the router table.

Step through the same two commands on `r5`, one table at a time:

```play
show: next
say: >-
  Finally, the three kinds of route, seen in a running lab. In the ASBR lab, Task 1 makes r3, in Area 0, an
  ASBR. r5 sits in Area 2, behind ABR r4. First, the network table. N without IA is a route in r5's own area,
  like 10.0.4.0/31, directly attached to eth1. N IA routes came from Type 3 Summary-LSAs that r4 built, like
  192.168.1.0/24, which is in Area 1, at cost 56. Next, the router table. It lists the border routers r5 can
  reach. r4, 10.255.0.4, is its own area's ABR, at cost 10. And r3, 10.255.0.3, is an ASBR in another area,
  marked IA, at cost 20. r5 only knows r3 through r4's Type 4 LSA. Then the external table. r3 redistributes
  198.51.100.0/24 as E1, and 203.0.113.0/24 as E2, both with metric 50. The E1 route's 70 is the internal cost to
  the ASBR, 20, plus the external metric, 50. The E2 route shows both numbers, 20 and 50, and is ranked on the 50
  alone. And last, the Type 4 itself. Its Link State ID is the ASBR's Router ID, 10.255.0.3. Its Advertising
  Router is r4, 10.255.0.4, the ABR that re-originated it into Area 2. And its metric is r4's own cost to r3, 10.
  r5 adds its 10 to reach r4, which gives the 20 in the router table.
card: [1, ~, ~, ~, ~, ~, 2, ~, ~, ~, ~, 3, ~, ~, ~, 4, ~, ~, ~, ~]
mark: [(none), (none), (none), "OSPF network routing table", "N    10.0.4.0/31", ["N IA", "192.168.1.0/24", "[56] area: 0.0.0.2"], "OSPF router routing table", ~, ["10.255.0.4", "[10] area: 0.0.0.2, ABR"], ["10.255.0.3", "IA [20] area: 0.0.0.2, ASBR"], ~, "OSPF external routing table", ["N E1 198.51.100.0/24", "N E2 203.0.113.0/24"], ["[70]", "IA [20] area: 0.0.0.2, ASBR"], "[20/50]", "ASBR-Summary Link States (Area 0.0.0.2)", "10.255.0.3 (AS Boundary Router address)", "Advertising Router: 10.255.0.4", "Metric: 10", ["Metric: 10", "IA [20] area: 0.0.0.2, ASBR"]]
```
```show
title: Three kinds of route, read on r5
text: r5 in Area 2 after Task 1 of ospf-external-stub-nssa-asbr-external, which made r3 an ASBR.
simplifies: The routing table shown one table per step, the network table trimmed to three routes; the Type 4 trimmed to the lines the text reads.
scene: {type: terminal, host: "r5 (FRR 10.4.1)", prompt: "r5#", from: "ospf-external-stub-nssa-asbr-external, r5 20 s after Task 1 (throwaway run, Dec 21)"}
simulate:
  - caption: "The network table. N is a route inside r5's own area; N IA came from a Type 3 summary that r4, the ABR, built. 192.168.1.0/24 is in Area 1, at cost 56."
    run:
      cmd: show ip ospf route
      out: |
        ============ OSPF network routing table ============
        N IA 10.0.1.0/31           [40] area: 0.0.0.2
                                   via 10.0.4.0, eth1
        N    10.0.4.0/31           [10] area: 0.0.0.2
                                   directly attached to eth1
        N IA 192.168.1.0/24        [56] area: 0.0.0.2
                                   via 10.0.4.0, eth1
      hl: {"N IA": info, "N    10.0.4.0/31": ok}
  - caption: "The router table lists the border routers r5 can reach: r4 as its own area's ABR at 10, and r3 as an ASBR in another area (IA) at 20. r5 knows r3 only through r4's Type 4."
    run:
      cmd: show ip ospf route
      out: |
        ============ OSPF router routing table =============
        R    10.255.0.3         IA [20] area: 0.0.0.2, ASBR
                                   via 10.0.4.0, eth1
        R    10.255.0.4            [10] area: 0.0.0.2, ABR
                                   via 10.0.4.0, eth1
      hl: {"IA [20] area: 0.0.0.2, ASBR": warn, "[10] area: 0.0.0.2, ABR": info}
  - caption: "The external table. E1 adds the inside cost to the outside one: 20 + 50 = 70. E2 prints both, [20/50], and is ranked on the 50 alone."
    run:
      cmd: show ip ospf route
      out: |
        ============ OSPF external routing table ===========
        N E1 198.51.100.0/24       [70] tag: 0
                                   via 10.0.4.0, eth1
        N E2 203.0.113.0/24        [20/50] tag: 0
                                   via 10.0.4.0, eth1
      hl: {"[70]": ok, "[20/50]": ok}
  - caption: "The Type 4 itself: its Link State ID is the ASBR's Router ID, its Advertising Router is r4, and its metric is r4's own cost to r3, 10. r5 adds its 10 to r4 to get the 20 above."
    run:
      cmd: show ip ospf database asbr-summary
      out: |2
                        ASBR-Summary Link States (Area 0.0.0.2)
          LS Type: summary-LSA
          Link State ID: 10.255.0.3 (AS Boundary Router address)
          Advertising Router: 10.255.0.4
          Network Mask: /0
                TOS: 0  Metric: 10
      hl: {"10.255.0.3 (AS Boundary Router address)": warn, "Advertising Router: 10.255.0.4": info, "Metric: 10": ok}
```

## Summary

- Areas limit flooding and calculation. Router-LSAs and Network-LSAs stay inside their area, so only that area's routers
  rerun the full SPF calculation when a link flaps.
- An Area Border Router (ABR) passes a prefix and a total cost to the next area, never the map. Inter-area routes must
  cross Area 0, which keeps them free of loops.
- An area range replaces many summaries with one. It carries the highest component cost and needs a local discard
  route on the ABR.
- A virtual link is a repair: it carries Area 0 across a normal area to a border router that has no Area 0 link of its own.
- An Autonomous System Boundary Router (ASBR) brings outside routes in as Type 5 LSAs. Routers in other areas also need a
  Type 4 LSA, to find the ASBR.
- An E2 route compares only the external metric. An E1 route adds the internal cost to the ASBR. OSPF checks the
  route type before any metric.
- A stub area blocks external LSAs and gets a default route instead, and a totally stubby area blocks Type 3 summaries
  as well.
- A Not-So-Stubby Area (NSSA) may still have its own ASBR. It sends Type 7 LSAs, and one ABR translates them into Type 5.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Area | A flooding boundary; every router inside holds that area's full map | Why areas exist and the Backbone Rule |
| Area Border Router (ABR) | A router attached to several areas, with a separate database for each | Why areas exist and the Backbone Rule |
| Summary-LSA (Type 3) | An ABR's statement that it can reach a prefix at a given cost | Why areas exist and the Backbone Rule |
| Area range | A setting that collapses contiguous subnets of an area into one summary | Inter-area summarization and blackhole routes |
| Discard (blackhole) route | A local route that drops traffic for unused addresses inside a summary | Inter-area summarization and blackhole routes |
| Virtual link | An unnumbered Area 0 point-to-point link across a transit area | Virtual Links: repairing a disconnected area |
| ASBR | A router that brings routes from outside OSPF in by redistribution | External routes: ASBRs, Type 4/5 LSAs, E1 vs E2, and Forwarding Address |
| AS-External LSA (Type 5) | An outside route, flooded unchanged through every normal area | External routes: ASBRs, Type 4/5 LSAs, E1 vs E2, and Forwarding Address |
| ASBR-Summary LSA (Type 4) | An ABR's statement of its cost to an ASBR | External routes: ASBRs, Type 4/5 LSAs, E1 vs E2, and Forwarding Address |
| Forwarding Address | Where to send traffic for an external route; 0.0.0.0 means toward the ASBR | External routes: ASBRs, Type 4/5 LSAs, E1 vs E2, and Forwarding Address |
| Stub area | An area that blocks Type 4 and Type 5 LSAs and uses a default route | Stub, Totally Stubby and NSSA areas |
| NSSA | An area that blocks Type 5 LSAs but may hold its own ASBR, which sends Type 7 | Stub, Totally Stubby and NSSA areas |

## Check your understanding

1. ABR `r2` summarizes `172.16.1.0/24` (cost 10), `172.16.2.0/24` (cost 20), and `172.16.3.0/24` (cost 30) into `172.16.0.0/22`. What metric does `r2` advertise in the Type 3 Summary-LSA per RFC 2328 §12.4.3, and why does `r2` need a local discard route for `172.16.0.0/22`?

   <details class="deeper"><summary>Answer</summary>

   `r2` advertises metric `30` (the maximum cost among active component subnets). It needs a local discard route for `172.16.0.0/22` so traffic to the unassigned `172.16.0.0/24` slice drops cleanly at `r2` instead of following a default route back to Area 0 in a forwarding loop.

   </details>

2. Why does a router in Area 1 need a **Type 4 ASBR-Summary LSA** to install a **Type 5 AS-External LSA** originated by an ASBR in Area 0 (when `FA = 0.0.0.0`)?

   <details class="deeper"><summary>Answer</summary>

   Type 5 LSAs flood unchanged with `Advertising Router` set to the ASBR's Router ID, but the ASBR's Type 1 Router-LSA never leaves Area 0. Without a Type 4 ASBR-Summary LSA from its ABR, a router in Area 1 has no path or cost to reach that ASBR.

   </details>

3. Router `r1` is at internal cost `20` from ASBR `r3`. `r3` redistributes prefix A as E2 metric `50` and prefix B as E1 metric `50`. What total cost does `r1` compute for each?

   <details class="deeper"><summary>Answer</summary>

   Prefix A (E2) has external metric `50` (ignoring the internal cost `20` unless tying another E2 route). Prefix B (E1) adds internal + external cost for a total of `20 + 50 = 70`.

   </details>

4. In an NSSA, why does the Translator ABR copy the Type 7 LSA's non-zero Forwarding Address into the translated Type 5 LSA?

   <details class="deeper"><summary>Answer</summary>

   Because the Translator ABR puts its own Router ID in `Advertising Router` of the Type 5 LSA. Preserving the NSSA ASBR's non-zero Forwarding Address lets routers compute the optimal path straight toward the actual ASBR (important when an NSSA has multiple ABRs).

   </details>

## Where you'll see this

- `ospf-multi-area-abr-summary`: ABR promotion, Type 3 Summary-LSA origination and re-origination, and cumulative inter-area cost.
- `ospf-multi-area-summarization`: collapsing `/24`s into a `/22` area range and testing the local blackhole aggregate route.
- `ospf-multi-area-virtual-links`: connecting a stranded Area 3 across transit Area 2 with a unicast Area 0 Virtual Link.
- `ospf-external-stub-nssa-asbr-external`: ASBR redistribution, Type 4/5 LSAs, and comparing E1 vs E2 metrics.
- `ospf-external-stub-nssa-totally-stubby`: shrinking an area's LSDB down to 3 LSAs with a Totally Stubby area.
- `ospf-external-stub-nssa-nssa`: NSSA Type 7 origination, Type 7 → Type 5 translation, and recursive Forwarding Address resolution.
- `ospf-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- J. Moy, ["OSPF Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1245.html), RFC 1245, 1991: areas protect routing from outside information and cut the cost of Dijkstra, stub areas for routers with insufficient memory (§2.0); about 64 bytes per external LSA, 640 kilobytes for 10,000, the 2 megabytes of Proteon's router (§3.3); Dijkstra rebuilt from scratch and limited to one area (§3.4); memory as the most likely limit, BARRNet's 1,816 external LSAs (§3.6)
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, 1991: BARRNet as the NSFNet regional network in Northern California, 1,816 imported externals, mostly NSFNet routes (§6.2, §6.2.1); its first deployment led OSPF version 2 to add the forwarding address and stub areas, for routers with insufficient memory (§6.2.2); areas and virtual links tested only in interoperability rounds by 1991 (§6.5, §7.4)
- [RFC 2328](https://www.rfc-editor.org/rfc/rfc2328.html): the backbone (§3.2), path-type order (§11), summary origination (§12.4.3), Forwarding Address (§12.4.4.1), inter-area and external route calculation (§16.2, §16.4), Summary-LSA format (Appendix A.4.4), Link State ID choice (Appendix E); what Type 1 and Type 2 external metrics assume (§2.3)
- [RFC 3101](https://www.rfc-editor.org/rfc/rfc3101.html): NSSAs can't be transit areas (§1.3), Type 7 Forwarding Address (§2.3), the ABR's default into an NSSA (§2.4, §2.7), Type 7 route calculation and tie-breaks (§2.5), translator election, Nt bit and TranslatorStabilityInterval (§3.1), translation (§3.2).
- [FRR `ospfd/ospf_abr.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_abr.c): `ospf_abr_announce_stub_defaults()`, the Type 3 default FRR sends into every stub and NSSA area; ospf_abr_nssa_type7_defaults(), the Type 7 default only when configured.
- A. Zinin, A. Lindem and D. Yeung, ["Alternative Implementations of OSPF Area Border Routers"](https://www.rfc-editor.org/rfc/rfc3509.html), RFC 3509, April 2003: why areas form a star around the backbone, the ABR that drops transit traffic, and virtual links as extra work (§1.2); the Cisco ABR definition (§2.1)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2178.html), RFC 2178, July 1997: the routing loops found by Dennis Ferguson and Richard Woundy, and the compatibility setting that came with the fix (Appendix G.7)
- R. Coltun and V. Fuller, ["The OSPF NSSA Option"](https://www.rfc-editor.org/rfc/rfc1587.html), RFC 1587, March 1994: the not-so-stubby name (§1.0, §2.2) and the BARRNet site that needed it (§2.1)
- [FRR 10.4 OSPFv2 documentation](https://docs.frrouting.org/en/latest/ospfd.html): ospf abr-type, default cisco.
- [Nokia SR Linux standards and protocol support](https://documentation.nokia.com/srlinux/23-10/books/product-overview/dita_standards.html): RFC 3509 listed as supported.

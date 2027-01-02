# Flex-Algo definitions, participation and per-algorithm SIDs

## Introduction

**The story so far.** `srmpls-reading-policies-and-flex-algo` tells the story of segment routing
traffic engineering, and the labs before this one steered traffic with explicit Segment Routing
(SR) policies, one headend and endpoint at a time.

**The problem this lab solves.** Plain Intermediate System to Intermediate System (IS-IS) computes
one set of shortest paths, with one metric, for every packet. Traffic that wants something else, such
as low delay, needs either a policy for every pair of routers or a second rule for computing paths.

**Where it came from.** The second rule is Flexible Algorithm (Flex-Algo), standardized in Request for Comments (RFC) 9350 ([RFC 9350](https://www.rfc-editor.org/rfc/rfc9350.html)); `srmpls-reading-policies-and-flex-algo` tells who wrote it, when, and the mismatch it starts from (Where Flex-Algo came from).

It built on an older hook. The segment routing architecture, with its algorithm identifier in every Prefix Segment Identifier (Prefix-SID) advertisement, was published in July 2018 ([RFC 8402 §3.1.1](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.1)).

**Where this lab fits.** This is the first of three labs in the Flexible Algorithm series, after
the traffic engineering labs that end with `srmpls-traffic-engineering-color-steering`. You define
algorithm 128, let the routers take part in it, and give every loopback a second Prefix-SID. The
next labs, `srmpls-flex-algo-constraints` and `srmpls-flex-algo-low-latency`, keep the algorithm off
a slow link and steer one service onto it.

## Before you start

- `srmpls-reading-policies-and-flex-algo`: Flexible Algorithm Definitions, election, participation, and per-algorithm Prefix Segment Identifiers (Prefix-SIDs).
- `srmpls-segment-routing-prefix-node-sids`: how a prefix SID becomes the same label on every hop.
- `srmpls-traffic-engineering-color-steering`: Border Gateway Protocol (BGP) color and Segment Routing (SR) policies.

## Scenario

This is the SR core from the traffic-engineering labs, with one change. The north link `r2–r3`
is now a long-haul circuit with 15 ms of delay each way. Its Intermediate System to
Intermediate System (IS-IS) metric is low, so everything takes it. Gold (`h3`) is a trading feed
that wants low delay. In this series you give IS-IS a second way to compute paths, a **Flexible
Algorithm** (Flex-Algo), and put Gold on it. This lab builds the algorithm and a second SID per
loopback.

| Node | Loopback | Algorithm 0 SID | Algorithm 128 SID | Role |
|---|---|---|---|---|
| r1 | 10.255.0.1 | 16001 | 16101 | Provider Edge (PE), headend; `eth1` north, `eth2` south |
| r2 | 10.255.0.2 | 16002 | 16102 | north, `eth2` to r3 (long haul, 15 ms) |
| r3 | 10.255.0.3 | 16003 | 16103 | north, `eth1` to r2 (long haul, 15 ms) |
| r4 | 10.255.0.4 | 16004 | 16104 | south |
| r6 | 10.255.0.6 | 16006 | 16106 | south |
| r5 | 10.255.0.5 | 16005 | 16105 | PE, tailend; Bulk `h2` 192.168.2.0/24, Gold `h3` 192.168.3.0/24 |

North links have metric 10, south links 20, in one IS-IS Level 1 area. The Segment Routing Global
Block (SRGB) is 16000–23999. BGP runs r1–r5; r5 tags Gold with color 100.

## Concepts for this lab

**The problem: one rule for every packet.** Plain IS-IS runs one Shortest Path First (SPF) computation, Algorithm `0`, over one Interior Gateway Protocol (IGP) metric. Every router agrees on the same shortest path. That is why one Node-SID, such as `16005`, gets a packet to `r5` from anywhere in the domain. The cost is that bulk file transfers and a delay-sensitive trading feed share exactly the same links.

Explicit Segment Routing Traffic Engineering (SR-TE) policies can fix this, but only one `(headend, endpoint)` pair at a time. In a 500-PE network that means up to `250,000` policies, each one computed and maintained on its own. Part 1 shows the problem on this lab's network.

RFC 9350 opens with this mismatch: metrics set for bandwidth, and users who care about delay ([RFC 9350 §1](https://www.rfc-editor.org/rfc/rfc9350.html#section-1)).

**The idea: several rules on the same map (Flexible Algorithm, Flex-Algo, RFC 9350).** Flex-Algo lets IS-IS compute *extra* shortest-path trees from the same Link-State Database (LSDB). Each tree follows its own rule, a **Flexible Algorithm Definition (FAD)**. Algorithm numbers `0–127` are registered by the Internet Engineering Task Force (IETF) only through standards action (`0` = default SPF, `1` = Strict-SPF). Flex-Algo uses **`128–255`** ([RFC 9350 §4](https://www.rfc-editor.org/rfc/rfc9350.html#section-4); [IANA registry](https://www.iana.org/assignments/igp-parameters/igp-parameters.xhtml#igp-algorithm-types)).

**What it buys, and what it costs.** The routers compute the special paths themselves, and recompute them after a failure as they do the ordinary ones. A headend needs one label, not a list of waypoints. In return, every algorithm costs each participating router one more SPF computation, one more Prefix-SID to configure, and one more label entry per destination. The numbering leaves room for 128 such algorithms, but the RFC expects a network to use only a limited subset ([RFC 9350 §15.5](https://www.rfc-editor.org/rfc/rfc9350.html#section-15.5)). The rule is also the same for everyone: an algorithm can't treat one customer differently from another.

**Why the definition has to be advertised.** Nobody needs to announce what Algorithm 0 means, because a standard fixed it. Nobody has standardized 128. The RFC leaves its meaning to you, for flexibility, and attaches one condition: traffic doesn't loop as long as all routers in the domain understand the number the same way ([RFC 9350 §4](https://www.rfc-editor.org/rfc/rfc9350.html#section-4)). So the meaning travels inside IS-IS, next to the topology it applies to. The figure shows the message that carries it.

```figure
type: header
title: IS-IS Flexible Algorithm Definition sub-TLV 26, inside Router Capability TLV 242
note: "Layout from RFC 9350 §5.1."
fields:
  - {name: Type, bits: 8, value: 26, about: "26 means FAD"}
  - {name: Length, bits: 8, about: "Length of the rest in bytes"}
  - {name: Flex-Algorithm, short: Algo, bits: 8, value: 128, highlight: true, about: "The algorithm being defined, 128 to 255"}
  - {name: Metric-Type, short: Metric, bits: 8, highlight: true, about: "0 IGP metric, 1 min unidirectional link delay, 2 TE metric"}
  - {name: Calc-Type, short: Calc, bits: 8, value: 0, about: "0 means shortest path first"}
  - {name: Priority, bits: 8, about: "Higher wins when routers advertise different definitions"}
  - {name: Sub-TLVs, bits: var, about: "Constraints such as exclude or include admin groups"}
```

**What a FAD carries (RFC 9350 §5.1).** A FAD travels as sub-TLV 26 inside the IS-IS Router Capability Type-Length-Value (TLV) 242. Its four fixed fields answer the questions every router must answer identically before it computes anything: which number, which metric, which computation, and whose version counts. Optional constraint sub-TLVs follow:

- **`Flex-Algorithm` (`128`):** the algorithm number being defined.
- **`Metric-Type`:** which link metric SPF minimizes (`0` = IGP metric, `1` = Minimum Unidirectional Link Delay, `2` = Traffic Engineering Default Metric).
- **`Calc-Type` (`0` = SPF):** the path calculation algorithm.
- **`Priority` (`0–255`):** the tie-breaker used to elect one winning FAD across the area.

Three more ideas carry the rest of the lab:

- **Election (RFC 9350 §5.3, Part 2).** The routers agree on one definition.
  - Every router computing algorithm `128` must use the *identical* definition. Otherwise neighboring hops could compute different trees and form forwarding loops.
  - So when routers advertise a FAD for `128`, each one picks the same winner on its own: **highest Priority**, then **highest System ID** (the router's IS-IS identifier).
  - Example: `r1` (`0000.0000.0001`, priority `200`) and `r2` (`0000.0000.0002`, priority `100`) both advertise FAD `128`. `r1` wins everywhere, because `200 > 100`. If both used priority `200`, `r2` would win, because `0000.0000.0002 > 0000.0000.0001`.
  - Only a subset of the routers need to advertise a definition, so you can advertise it from one or two chosen routers and the rest follow the winner.
- **Participation (RFC 9350 §11; RFC 8667 §3.2, Part 2).** Receiving a FAD is not enough. A router that joins algorithm `128` lists `128` in its IS-IS **SR-Algorithm** sub-TLV (Type 19 in TLV 242). A router that leaves `128` out, or can't support the winning FAD's metric or calculation type, is cut out of the algorithm `128` SPF graph. So no neighbor ever sends a `161xx` label to a router that can't forward it.
- **Per-algorithm Prefix-SIDs (RFC 9350 §14.1; RFC 8667 §2.1, Part 3).** One loopback (`10.255.0.5/32`) advertises one Prefix-SID sub-TLV per algorithm: Type 3, inside Extended Internet Protocol (IP) Reachability TLV 135. Its `Algorithm` byte says which algorithm it belongs to. Here that is index `5` (`16005`) for Algorithm `0` and index `105` (`16105`) for Algorithm `128`. Both come from the same SRGB (`16000–23999`). So one Multiprotocol Label Switching (MPLS) label says *both* where to go (`r5`) *and* which tree every hop must follow.

**Why a priority decides.** Two routers may advertise different definitions, for instance halfway through a change. The ordered rules let every router reach the same answer from the same database, without negotiating ([RFC 9350 §5.3](https://www.rfc-editor.org/rfc/rfc9350.html#section-5.3)). Only some of the participants need to advertise a definition, so, in this lesson's reasoning, a second advertiser can cover for the first. The price is that the election can't tell a good definition from a bad one. A typing mistake with a high priority beats a careful definition with a lower one.

**Why joining is a separate announcement.** A router can only prune the non-participants if it knows who they are, so each participant says so. The RFC requires SR routers to prune every router that doesn't advertise participation ([RFC 9350 §13](https://www.rfc-editor.org/rfc/rfc9350.html#section-13)).

Being configured for an algorithm isn't enough. If there is no valid definition, or the winner asks for something a router doesn't support, that router must stop taking part: it withdraws the announcement and removes the algorithm's forwarding state ([RFC 9350 §5.3](https://www.rfc-editor.org/rfc/rfc9350.html#section-5.3)). That avoids loops, but it can surprise you. A new constraint that one older router doesn't know removes that router from the algorithm, and possibly the only path through it. So after any change, count the participants, as you do in Part 2.

**Why a second Prefix-SID, not a second address.** The hook is older than Flex-Algo. The segment routing architecture already put an algorithm identifier in every Prefix-SID advertisement, and left each algorithm's rules to the document that defines it ([RFC 8402 §3.1.1](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.1)). The two announcements also check each other. A receiver must ignore a Prefix-SID whose algorithm its sender doesn't list as one it takes part in ([RFC 8667 §2.1](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1)). And without a Prefix-SID for the algorithm, the path can't be installed in the MPLS tables at all ([RFC 9350 §14.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-14.1)).

<details class="deeper"><summary>Going deeper: how far a definition reaches</summary>

A definition is valid for one IS-IS area or level. The Router Capability TLV that carries it must have its S bit clear, which keeps it from being flooded out of the level where it started ([RFC 9350 §15.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-15.1)). The same number may therefore mean different things in different areas, such as lowest delay in one and the IGP metric in another.

If you want one meaning everywhere, a router that sits in both levels may be configured to repeat the winning Level 2 definition into Level 1, unchanged. The reverse is forbidden: a definition never goes from Level 1 up to Level 2 ([RFC 9350 §5.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-5.1)). So a definition meant for all levels has to start in Level 2. This lab has one Level 1 area, so none of this applies here.

</details>

See `srmpls-reading-policies-and-flex-algo` for the full comparison with SR-TE.

## Part 1 — Why one shortest path is not enough

**The problem.** Every IS-IS router runs the same SPF computation on the same map and metric. That's why a prefix SID works: every router agrees how to reach r5, so 16005 means
the same everywhere. But the network then has one idea of "best" for every packet.

**Predict.** Is Gold's path north or south? What round-trip time will you see? Run **Ping Gold
(h1 → h3)** in **Tests**:

```bash on:h1
ping -c 5 -q 192.168.3.10
```

```text
rtt min/avg/max/mdev = 30.404/31.958/33.378/1.217 ms
```

Thirty milliseconds: 15 ms out across `r2–r3` and 15 ms back. The south path has no long-haul
link, but its metric is 60 against the north's 30, so nothing uses it.

Step through Gold's round trip on the one tree every router shares.

```show
title: One tree for every packet
text: Step through Gold's ping crossing the long haul both ways while the south plane sits idle.
simplifies: The 15 ms delay sits on the r2–r3 link in both directions (netem on r2:eth2 and r3:eth1). Other link delays are tiny and not shown.
start:
  ports:
    r2:eth2: {text: 15 ms, tone: warn}
    r3:eth1: {text: 15 ms, tone: warn}
tables:
  "Algorithm 0 (IGP metric)":
    columns: [path, metric, one-way delay]
    rows:
      - ["north r1–r2–r3–r5", "30", "about 15 ms"]
      - ["south r1–r4–r6–r5", "60", "about 0 ms"]
simulate:
  - caption: Every router computes the same lowest-metric tree, so r1 sends Gold's echo request north with 16005, across the long haul.
    send: [{path: [h1, r1, r2, r3, r5, h3], label: "16005", color: "#e8590c"}]
  - caption: r5 does the same for the reply, with r1's Node-SID 16001. It crosses the long haul again, so the round trip is about 30 ms.
    send: [{path: [h3, r5, r3, r2, r1, h1], label: "16001", color: "#c2255c"}]
  - caption: The south plane has almost no delay, but its metric is 60, so no packet ever uses it. The IGP has only one idea of best.
    ports: {r1:eth2: {text: idle, tone: muted}}
```

An SR policy (the traffic-engineering labs) fixes this, but only per headend and endpoint.

**The gist of Flex-Algo** (RFC 9350). Let the IGP compute *several* shortest-path trees, each
with its own rule, a FAD. Like a sat-nav planning "fastest" or "avoid tolls": same roads, a different
question. Every loopback gets one prefix SID per rule, so a label says *where* and *by which rule*.

```mermaid
flowchart LR
  LSDB[(one link-state map)] --> A0["algorithm 0: IGP metric"]
  LSDB --> A128["algorithm 128: FAD rule"]
  A0 --> L0["16005 = r5, metric path"]
  A128 --> L128["16105 = r5, rule-128 path"]
```

Algorithms 0–127 are fixed by standards (0 is plain SPF); Flex-Algo numbers are 128–255.

```quiz
question: "Gold's round trip is about 30 ms though the south plane has almost no delay. Why does IS-IS not use the south plane?"
choices:
  - text: "Algorithm 0 minimizes the IGP metric, and north costs 30 against south's 60; delay isn't part of the computation"
    correct: true
    why: "Every router runs the same SPF on the same metric, so every packet to r5 goes north, whatever its needs."
  - text: "The south plane is down"
    why: "It's up, just never the shortest by metric."
  - text: "Gold traffic is load-balanced and half of it goes south"
    why: "ECMP only splits traffic over equal-cost paths; 30 and 60 aren't equal."
```

## Part 2 — The definition and who takes part

A FAD is small. It travels inside the IS-IS Router Capability TLV as the FAD sub-TLV
(RFC 9350 §5.1):

| Field | Question it answers | In this lab |
|---|---|---|
| Flex-Algorithm | which number is this rule for? | 128 |
| Metric-Type | which metric is added up? 0 IGP, 1 delay, 2 TE | 0 for now |
| Calc-Type | which computation? 0 is SPF | 0 |
| Priority | if two routers define 128, whose wins? | 200 |
| sub-TLVs | constraints, such as links to avoid | none yet (next lab) |

**Election.** Any router may advertise a FAD for 128, so they could disagree. Every router picks
the same winner: highest priority, then highest system ID (§5.3). So you advertise it from one or
two routers and the rest follow.

**Participation.** A router must also say it takes part, by listing 128 in its SR-Algorithm
sub-TLV next to its SRGB (§11; RFC 8667 §3.2). Routers that don't are cut out of the 128 tree, so
nobody sends algorithm 128 traffic to a router that can't forward it.

Step through the definition flooding and the other routers saying they take part.

```show
title: r1 floods its definition
text: Step through r1's FAD reaching every router, then the others joining algorithm 128. After Task 1, use Live to see the real link-state packets cross r1–r2.
live: {link: "r1:eth1", filter: "isis", match: "LSP", label: "LSP", color: "#1c7ed6"}
simulate:
  - caption: r1 re-originates its LSP with a FAD for 128 in its Router Capability TLV (IGP metric, SPF, priority 200) and 128 in its SR-Algorithm list. It floods both ways round, north through r2 and r3 to r5, south through r4 to r6.
    send:
      - {path: [r1, r2, r3, r5], label: "FAD 128, prio 200", color: "#1c7ed6", pdu: {proto: IS-IS L1 LSP, LSP ID: r1.00-00, FAD: "algo 128", Metric-Type: "0 (IGP)", Calc-Type: "0 (SPF)", Priority: "200", SR-Algorithm: "0, 128"}, tag: [FAD, Priority]}
      - {path: [r1, r4, r6], label: "FAD 128, prio 200", color: "#1c7ed6", pdu: {proto: IS-IS L1 LSP, LSP ID: r1.00-00, FAD: "algo 128", Metric-Type: "0 (IGP)", Calc-Type: "0 (SPF)", Priority: "200", SR-Algorithm: "0, 128"}, tag: [FAD, Priority]}
  - caption: Every router holds one FAD for 128, r1's, so they all elect it. The other routers advertise no definition of their own; they only add 128 to their SR-Algorithm sub-TLV to say "I take part", and flood that.
    send:
      - {from: r6, to: r4, label: "SR-Algorithm: 0, 128", color: "#2b8a3e", pdu: {proto: IS-IS L1 LSP, LSP ID: r6.00-00, SR-Algorithm: "0, 128", FAD: none}, new: [SR-Algorithm], tag: [SR-Algorithm]}
      - {from: r3, to: r2, label: "SR-Algorithm: 0, 128", color: "#2b8a3e", pdu: {proto: IS-IS L1 LSP, LSP ID: r3.00-00, SR-Algorithm: "0, 128", FAD: none}, new: [SR-Algorithm], tag: [SR-Algorithm]}
```

**Predict.** Task 1 gives algorithm 128 the same rule as algorithm 0: IGP metric, plain SPF, no
constraints. Will any traffic change path?

**Task 1.** Define algorithm 128 on all six routers, with the SR-MPLS data plane. On r1 also
advertise the definition, with priority 200:

```on:r1
configure terminal
router isis core
 flex-algo 128
  dataplane sr-mpls
  advertise-definition
  priority 200
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     flex-algo 128
      priority 100
      advertise-definition
  doc: https://www.cisco.com/c/en/us/support/docs/ip/integrated-intermediate-system-to-intermediate-system-is-is/224805-understand-and-troubleshoot-flexible.html
```

On r2, r3, r4, r5 and r6, the same without the definition: they take part and follow the winner.

```on:r2
configure terminal
router isis core
 flex-algo 128
  dataplane sr-mpls
 exit
exit
end
```

Repeat that block on r3, r4, r5 and r6. Then ask r6 which definition it runs. Each router waits a moment before it sends its new link-state packet (Link State Protocol Data Unit, LSP). So if r6 still shows `Source: Not found`, or fewer than six routers list `Flex-Algo 128` below, wait half a minute and ask again. It took up to about 45 s in our run:

```on:r6
show isis flex-algo 128
```

```vendors
ios-xr:
  cmd: show isis flex-algo 128
  doc: https://www.cisco.com/c/en/us/support/docs/ip/integrated-intermediate-system-to-intermediate-system-is-is/224805-understand-and-troubleshoot-flexible.html
```

```text
 Elected and running Flexible-Algorithm Definition:
  Source: 0000.0000.0001
  Priority: 200
  Equal to local: yes
  Local state: enabled
  Calculation type: spf
  Metric type: igp
```

Now look at who takes part, and at r1's link-state packet:

```on:r1
show isis segment-routing node algorithm 128
show isis database detail r1.00-00
```

```text
    SR Algorithm:
      0: SPF
      128: Flex-Algo
    Flex-Algo Definition: 128
      Metric-Type: 0
      Calc-Type: 0
      Priority: 200
```

### What happened

Read `show isis flex-algo 128` on `r6` field by field. It confirms the election result:

- **`Source: 0000.0000.0001`** is the winning FAD's originator, `r1`.
- **`Priority: 200`** is its election priority.
- **`Equal to local: yes`** means `r6`'s local definition matches the winner.
- **`Local state: enabled`** confirms `r6` supports and runs the winning FAD.
- **`Calculation type: spf`** and **`Metric type: igp`** show the active rule.

Step through Task 1 as the routers experience it.

```show
title: One definition, elected everywhere
text: Step through r1 advertising its FAD and every router joining algorithm 128.
simplifies: Flooding is drawn on two links. Only the fields the election uses are in the table.
tables:
  "r6: show isis flex-algo 128":
    columns: [field, value]
    rows: []
simulate:
  - caption: r1 adds a FAD for 128 (IGP metric, SPF, priority 200) and lists 128 in its SR-Algorithm sub-TLV. It floods its new LSP.
    send:
      - {from: r1, to: r2, label: "LSP r1: FAD 128 p200", color: "#1c7ed6"}
      - {from: r1, to: r4, label: "LSP r1: FAD 128 p200", color: "#1c7ed6"}
  - caption: r2 to r6 list 128 in their own SR-Algorithm sub-TLVs, but advertise no definition. They take part and follow the winner.
    send:
      - {from: r6, to: r4, label: "LSP r6: algo 0, 128", color: "#1c7ed6"}
      - {from: r3, to: r2, label: "LSP r3: algo 0, 128", color: "#1c7ed6"}
  - caption: Each router runs the election. There is one candidate, r1's, so it wins everywhere and every router runs the same rule.
    tables: {"r6: show isis flex-algo 128": {set: [[Source, "0000.0000.0001"], [Priority, "200"], [Local state, enabled], [Metric type, igp]]}}
```

The same election, from a real run on all six routers:

```show
title: "The election, as each router printed it"
text: "A real run of this lab with the solutions in: show isis flex-algo 128 on all six routers. One row per router."
scene:
  type: table
  from: "srmpls-flex-algo-definitions solved, show isis flex-algo 128 on r1–r6"
simplifies: "Only four of the fields are shown; every router also printed metric type igp and calculation type spf."
tables:
  "elected FAD for 128":
    columns: [router, winner (source), priority, equal to local, state]
    rows: []
simulate:
  - caption: "r1 advertises the only definition, so it elects itself."
    tables: {"elected FAD for 128": {set: [[r1, "0000.0000.0001", "200", "yes", enabled]]}}
    mark: {"elected FAD for 128": {r1: ok}}
  - caption: "r2 to r6 advertise none, but each runs the same election over the same database and gets the same winner: r1's FAD, priority 200."
    tables: {"elected FAD for 128": {set: [[r2, "0000.0000.0001", "200", "yes", enabled], [r3, "0000.0000.0001", "200", "yes", enabled], [r4, "0000.0000.0001", "200", "yes", enabled], [r5, "0000.0000.0001", "200", "yes", enabled], [r6, "0000.0000.0001", "200", "yes", enabled]]}}
  - caption: "Equal to local: yes everywhere, because each router's own algorithm 128 settings match r1's. Had one differed, it would still run the winner's rule."
    mark: {"elected FAD for 128": {r6: {equal to local: info}}}
```


r1 put two things into its link-state packet: the FAD, and `128` in its SR-Algorithm list. The others added only `128` to their list. Each router then ran the election and found one candidate, `r1`. Had `r6`'s own definition differed (**Equal to local: no**), it would still run `r1`'s winning definition.

```quiz
question: "r6 has algorithm 128 configured but no `advertise-definition`. Why does it still compute algorithm 128?"
choices:
  - text: "It lists 128 in its SR-Algorithm sub-TLV and runs the elected definition, r1's"
    correct: true
    why: "Participation and definition are separate: one router defines the rule, every participant follows the winner."
  - text: "It copies r1's configuration file"
    why: "Nothing is copied; the FAD travels in r1's IS-IS LSP and every router reads it from the LSDB."
  - text: "It doesn't; only r1 computes algorithm 128"
    why: "Every participating router computes the algorithm 128 tree, or labels like 16105 couldn't be forwarded hop by hop."
```

```quiz
question: "A router doesn't list 128 in its SR-Algorithm sub-TLV. What happens to it in the algorithm 128 topology?"
choices:
  - text: "It is cut out, so no router sends algorithm 128 traffic through it"
    correct: true
    why: "Only participants are kept in the algorithm 128 graph, so labels like 16105 never reach a router that can't forward them."
  - text: "It forwards algorithm 128 traffic using algorithm 0"
    why: "That would break the rule the algorithm promises; non-participants are simply left out."
  - text: "Its links stay in the graph with a higher metric"
    why: "It is removed from the graph, not penalized."
```

## Part 3 — A second prefix SID per loopback

A label must say which tree it follows, so each algorithm gets its own prefix SID (§14.1). Both
ride in the loopback's prefix entry, each with an Algorithm field (RFC 8667 §2.1). This lab uses index 100 + router number, so r5's algorithm 128 SID is 16105.

```mermaid
flowchart LR
  P["r5 advertises 10.255.0.5/32"] --> S0["Prefix-SID index 5, algorithm 0"]
  P --> S1["Prefix-SID index 105, algorithm 128"]
  S0 --> T0["16005: follow the algorithm 0 tree"]
  S1 --> T1["16105: follow the algorithm 128 tree"]
```

**Predict.** After Task 2, which interface will r1 use for 16105, and why?

**Task 2.** On each router, add an algorithm 128 prefix SID to its loopback. On r1:

```on:r1
configure terminal
router isis core
 segment-routing prefix 10.255.0.1/32 algorithm 128 index 101
exit
end
```

```vendors
ios-xr:
  cmd: |
    interface Loopback0
     prefix-sid algorithm 128 index 101
  doc: https://www.cisco.com/c/en/us/support/docs/ip/integrated-intermediate-system-to-intermediate-system-is-is/224805-understand-and-troubleshoot-flexible.html
```

Do the same on r2 to r6 with their own loopback and index: `10.255.0.2/32 … index 102` on r2, up
to `10.255.0.6/32 … index 106` on r6. Then compare r1's two sets of labels:

```on:r1
show mpls table
show isis database detail r5.00-00
```

```text
 16005          SR (IS-IS)  10.0.1.1  16005
 16105          SR (IS-IS)  10.0.1.1  16105

  Extended IP Reachability: 10.255.0.5/32 (Metric: 10)
      SR Prefix-SID Index: 5, Algorithm: 0, Flags: NODE PHP
      SR Prefix-SID Index: 105, Algorithm: 128, Flags: NODE PHP
```

### What happened

r1 now holds two labels for r5, one per tree. They point the same way because the two rules are
the same: algorithm 128 adds up the IGP metric with nothing excluded, so its tree is algorithm 0's
tree. The mechanism works, but it buys nothing yet. A Flex-Algo only matters when its rule differs.
That's the next lab.

Step through the two labels r1 now holds for r5, and why they point the same way for now.

```show
title: 16005 and 16105, two trees that happen to match
text: Step through r5's two Prefix-SIDs and a packet on each.
simplifies: Algorithm 128 still uses the plain IGP metric with no constraints, so its tree equals algorithm 0's.
tables:
  "r1 LFIB for r5":
    columns: [label, algorithm, nexthop]
    rows: []
simulate:
  - caption: r5's loopback entry now carries two Prefix-SIDs, index 5 with Algorithm 0 and index 105 with Algorithm 128. Both flood in its LSP.
    send: [{path: [r5, r3, r2, r1], label: "LSP r5: idx 5, idx 105", color: "#1c7ed6"}]
  - caption: r1 runs one SPF per algorithm and installs one label per tree. Both trees use the IGP metric, so both point out eth1.
    tables: {"r1 LFIB for r5": {set: [["16005", "0", "10.0.1.1 eth1"], ["16105", "128", "10.0.1.1 eth1"]]}}
  - caption: A packet on 16105 follows exactly the same north path as one on 16005. The mechanism works; the next lab gives algorithm 128 a different rule.
    send:
      - {path: [r1, r2, r3, r5], label: "16005", color: "#e8590c"}
      - {path: [r1, r2, r3, r5], label: "16105", color: "#2b8a3e"}
```

```quiz
question: "After Task 2, why does r1 send 16105 out eth1, the same interface as 16005?"
choices:
  - text: "Algorithm 128's rule is the same as algorithm 0's (IGP metric, no constraint), so its tree is identical"
    correct: true
    why: "A second algorithm only diverges when its definition differs, which the next lab adds."
  - text: "16105 is forwarded by algorithm 0 because algorithm 128 is not running"
    why: "Algorithm 128 is running; it just computes the same tree."
  - text: "Labels in the 161xx range always follow the north plane"
    why: "Label ranges carry no direction; each label follows its algorithm's tree."
```

```quiz
question: "Why does each algorithm need its own Prefix-SID for the same loopback?"
choices:
  - text: "The label must tell every router which tree to follow, not only where to go"
    correct: true
    why: "16005 and 16105 both mean r5, but each selects a different algorithm's tree at every hop."
  - text: "Because the SRGB is too small for one label"
    why: "The SRGB has room for both; the reason is to encode the algorithm in the label."
  - text: "Because algorithm 128 needs a different loopback address"
    why: "Both SIDs are attached to the same 10.255.0.5/32."
```

<details class="deeper"><summary>Going deeper: what a Flex-Algo installs, and what it never touches</summary>

**Only labels, not IP routes.** Algorithm 128 produces MPLS entries keyed by its own Prefix-SIDs
(`16101`–`16106`) and nothing else. The IP routing table, and therefore any packet that arrives
unlabeled, still follows algorithm 0. RFC 9350 §14.1 says a Flex-Algo path "MUST be installed in
the MPLS forwarding plane using the MPLS label that corresponds to the Prefix-SID that was
advertised for that Flex-algorithm". So traffic uses algorithm 128 only when something pushes a
`161xx` label: a policy, a BGP color, or a static push.

**One SPF per algorithm.** Every participating router runs a separate SPF for each algorithm it
joins, over the LSDB pruned for that algorithm (§13). Six routers and two algorithms is trivial;
a large network with many algorithms and fast reroute per algorithm multiplies the work, and
§15.5 expects only "a limited subset" of the 128 possible algorithms to be deployed.

**No path, no entry.** If the pruned topology has no path to `r5`, there is no `16105` entry, and
traffic that is supposed to use that algorithm (packets carrying `16105`, say) must be dropped (§14.1). Fast
reroute inside an algorithm must obey the same constraints and use only that algorithm's SIDs.

**Changing a live definition.** Editing the winning FAD (a new constraint, a new metric type) makes
every router recompute algorithm 128 at once. RFC 9350 §5.3 and §15.4 warn that a change may
temporarily disrupt traffic on that algorithm, like any event that needs network-wide convergence.

</details>

## Implementation notes

<details class="deeper"><summary>Going deeper: FRR 10.4 and Flex-Algo</summary>

- **Level 1 only.** FRR 10.4 elects the FAD from the Level 1 database only (`isis_flex_algo.c`),
  so in a `level-2-only` area no definition is ever elected and algorithm 128 never runs. That's
  why this series runs Level 1, unlike the earlier SR labs. Changing `is-type` on a running
  router with `flex-algo` configured also restarted `isisd` in our tests, so set it first.
- **Metric types.** FRR advertises a FAD with `metric-type delay` or `te`, but won't take part in
  one: only the IGP metric is computed. The next lab lets you see that.
- **Data plane.** The 10.4.1 source elects a definition only for an algorithm whose SR-MPLS data plane
  is switched on, the only one it supports. That's why Task 1 sets it on every router (read in the source, not tested by leaving it out).
- **What "equal to local" compares.** In the same source, FRR compares the winner's metric, calculation
  type, flags and constraints with the router's own settings for that algorithm. The priority isn't
  compared, so r6 can say yes although only r1 sets priority 200.
- **Nokia SR Linux** supports Flex-Algo for SR-MPLS with the delay metric
  (`flexible-algorithm-definitions` and `segment-routing flexible-algorithm-binding`), using
  measured link delay. This lab uses FRR, so it reaches "low latency" by excluding the slow link.

</details>

## Summary

- Plain IS-IS has one idea of the best path, so bulk traffic and a delay-sensitive feed share the same links.
- Flex-Algo computes extra shortest-path trees from the same database, each by its own rule.
- The rule, a Flexible Algorithm Definition, travels inside IS-IS. Traffic doesn't loop as long as every router understands the number the same way.
- The highest priority wins the election, then the highest system ID. It can't tell a good definition from a bad one.
- A router takes part only if it announces the algorithm. All others are left out of that tree.
- Each algorithm needs its own Prefix-SID, so one label says both where to go and by which rule.
- You ran algorithm 128 on six routers. Its rule equals the default, so 16105 and 16005 still leave r1 the same way.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flexible Algorithm (Flex-Algo) | An extra shortest-path computation inside IS-IS, numbered 128 to 255, with its own rule | Concepts for this lab |
| Algorithm 0 | The default shortest-path computation over the IGP metric | Concepts for this lab |
| Flexible Algorithm Definition (FAD) | The advertised rule: algorithm number, metric type, calculation type, priority and optional constraints | Concepts for this lab; Part 2 |
| Metric-Type | Which link metric the algorithm adds up: IGP metric, delay or TE metric | Part 2 |
| Priority | The number, 0 to 255, that decides which advertised definition wins | Part 2 |
| System ID | A router's IS-IS identifier, the tie-breaker when priorities are equal | Concepts for this lab |
| Election | Every router picking the same winning definition from the same database, on its own | Part 2 |
| Participation | A router listing the algorithm in its SR-Algorithm sub-TLV, so others may send it that traffic | Part 2 |
| Per-algorithm Prefix-SID | One Prefix-SID per algorithm on the same loopback; 16005 and 16105 both mean r5 | Part 3 |
| SR-Algorithm sub-TLV | The list of algorithms a router takes part in, sent next to its label block | Part 2 |

## Verify

```console
labctl check srmpls-flex-algo-definitions
```

## Security lens

- The highest-priority FAD wins everywhere: one router advertising a wrong definition at priority
  255 rewrites every router's algorithm 128 paths.
- Notice it: `show isis flex-algo 128` shows a **Source** you didn't expect, or **Equal to local: no**.
- Stop it: protect IS-IS with authentication so outsiders can't inject a link-state packet; the RFC
  names the existing IS-IS authentication extensions (RFC 5304, RFC 5310) as the answer to this hijack.
  Authentication has a limit, which the RFC spells out: a router that has been taken over still passes it, and can advertise any
  definition it likes ([RFC 9350 §17](https://www.rfc-editor.org/rfc/rfc9350.html#section-17)).

## Further consideration

1. If r3 took part in algorithm 128 but had no algorithm 128 SID for its loopback, what could
   other routers still do through r3, and what couldn't they reach?
2. Why might an operator advertise the same FAD from two routers rather than one?

## Reference

- [RFC 9350 §1, §4, §5.1, §5.3, §14.1, §15.1, §15.5, §17](https://www.rfc-editor.org/rfc/rfc9350.html#section-5.3): IGP Flexible Algorithm, P. Psenak and others, February 2023; the bandwidth and delay mismatch, why definitions must agree, stopping participation, the scope of a definition, how many algorithms, hijacking by priority
- [RFC 8402 §3.1.1](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.1): Segment Routing Architecture, July 2018; the algorithm identifier in a Prefix-SID
- [RFC 8667 §2.1](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1): ignoring a Prefix-SID whose algorithm the sender doesn't list
- FRR 10.4.1 source, read but not run for these points: [isisd/isis_flex_algo.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_flex_algo.c) (the data plane condition), [lib/flex_algo.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/lib/flex_algo.c) (what "equal to local" compares)
- [RFC 9350 §3–4](https://www.rfc-editor.org/rfc/rfc9350.html#section-3): what a Flex-Algo is and the 128–255 range (Part 1)
- [RFC 9350 §5.1, §5.3](https://www.rfc-editor.org/rfc/rfc9350.html#section-5.1): the FAD sub-TLV fields and the election by priority and system ID (Part 2)
- [RFC 9350 §11, §14.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-11): participation through the SR-Algorithm sub-TLV, per-algorithm prefix SIDs (Parts 2–3)
- [RFC 8667 §2.1, §3.2](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1): the Prefix-SID Algorithm field and the SR-Algorithm sub-TLV (Parts 2–3)
- [RFC 9350 §13, §14.1, §15.4, §15.5](https://www.rfc-editor.org/rfc/rfc9350.html#section-14.1): per-algorithm SPF, installing under the algorithm's Prefix-SID, dropping when there is no path, LFA within the algorithm, changing a FAD, and how many algorithms to expect (Going deeper)
- [FRR isisd documentation, Flex-Algo](https://docs.frrouting.org/en/latest/isisd.html): `flex-algo`, `advertise-definition`, `priority`, `segment-routing prefix … algorithm` and the show commands
- [FRR 10.4 isis_flex_algo.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_flex_algo.c): the Level 1 election and the supported metric types (Implementation notes)
- [IANA: IGP Algorithm Types](https://www.iana.org/assignments/igp-parameters/igp-parameters.xhtml#igp-algorithm-types): 0 and 1 assigned by standards action, 128–255 for Flex-Algorithms
- [RFC 5304](https://www.rfc-editor.org/rfc/rfc5304.html) and [RFC 5310](https://www.rfc-editor.org/rfc/rfc5310.html): IS-IS authentication, named in RFC 9350 §17
- [Nokia SR Linux: Flex-Algo for IS-IS](https://documentation.nokia.com/srlinux/26-3/books/segment-routing/flex-algorithm-isis.html): SR Linux definitions, bindings and delay (Implementation notes)
- [Cisco: Understand and troubleshoot Flexible Algorithm](https://www.cisco.com/c/en/us/support/docs/ip/integrated-intermediate-system-to-intermediate-system-is-is/224805-understand-and-troubleshoot-flexible.html): IOS-XR commands in the vendor tabs

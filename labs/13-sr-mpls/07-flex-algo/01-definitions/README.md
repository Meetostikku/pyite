# Flex-Algo definitions, participation and per-algorithm SIDs

## Scenario

This is the Segment Routing (SR) core from the traffic-engineering labs, except that the north
link `r2–r3` is now a long-haul circuit with 15 ms of delay each way. Its Intermediate System to
Intermediate System (IS-IS) metric is low, so everything takes it. Gold (`h3`) is a trading feed
that wants low delay. In this series you give IS-IS a second way to compute paths, a **Flexible
Algorithm** (Flex-Algo), and put Gold on it. This lab builds the algorithm and a second Segment
Identifier (SID) per loopback.

| Node | Loopback | Algorithm 0 SID | Algorithm 128 SID | Role |
|---|---|---|---|---|
| r1 | 10.255.0.1 | 16001 | 16101 | Provider Edge (PE), headend; `eth1` north, `eth2` south |
| r2 | 10.255.0.2 | 16002 | 16102 | north, `eth2` to r3 (long haul, 15 ms) |
| r3 | 10.255.0.3 | 16003 | 16103 | north, `eth1` to r2 (long haul, 15 ms) |
| r4 | 10.255.0.4 | 16004 | 16104 | south |
| r6 | 10.255.0.6 | 16006 | 16106 | south |
| r5 | 10.255.0.5 | 16005 | 16105 | PE, tailend; Bulk `h2` 192.168.2.0/24, Gold `h3` 192.168.3.0/24 |

North links have metric 10, south links 20, in one IS-IS Level 1 area. The Segment Routing Global
Block (SRGB) is 16000–23999. Border Gateway Protocol (BGP) runs r1–r5; r5 tags Gold with color 100.

## Before you start

- `srmpls-reading-policies-and-flex-algo`: Flexible Algorithm Definitions, election, participation, and per-algorithm Prefix-SIDs.
- `srmpls-segment-routing-prefix-node-sids`: how a prefix SID becomes the same label on every hop.
- `srmpls-traffic-engineering-color-steering`: BGP color and SR policies.

## Concepts for this lab

**Why one shortest path is not enough.** Plain IS-IS runs a single Shortest Path First (SPF) computation (Algorithm `0`) using one Interior Gateway Protocol (IGP) metric. Every router agrees on the same shortest path, which is why a single Node Segment Identifier (Node-SID, `16005`) forwards packets to `r5` across the entire domain. The drawback is that bulk file transfers and latency-sensitive trading feeds share the exact same links — here the north plane (`cost 30`, `15 ms` each way across `r2–r3`), while the low-delay south plane (`cost 60`) sits idle. Explicit Segment Routing Traffic Engineering (SR-TE) policies fix this per `(headend, endpoint)` pair, but in a 500-PE network that requires up to `250,000` policies that must be updated whenever the topology changes.

**Flexible Algorithm (Flex-Algo, Request for Comments, RFC 9350).** Flex-Algo lets IS-IS compute *additional* shortest-path trees inside the same Link-State Database (LSDB), each governed by a **Flexible Algorithm Definition (FAD)**. Think of a sat-nav planning "shortest distance" and "avoid highways" on the same road map: one link-state map, multiple trees. Algorithm numbers `0–127` are reserved for IETF-standardized algorithms (`0` = default SPF, `1` = Strict-SPF); Flex-Algo uses **`128–255`** (RFC 9350 §4).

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

**FAD advertisement (RFC 9350 §5.1).** A FAD travels as sub-TLV 26 inside the IS-IS Router Capability Type-Length-Value (TLV) 242 and carries four fixed fields plus optional constraint sub-TLVs:

- **`Flex-Algorithm` (`128`):** the algorithm number being defined.
- **`Metric-Type`:** which link metric SPF minimizes (`0` = IGP metric, `1` = Minimum Unidirectional Link Delay, `2` = Traffic Engineering Default Metric).
- **`Calc-Type` (`0` = SPF):** the path calculation algorithm.
- **`Priority` (`0–255`):** tie-breaker used to elect one winning FAD across the area.

**Deterministic FAD election (RFC 9350 §5.3).** Every router computing algorithm `128` must use the *identical* definition, otherwise neighboring hops could compute conflicting trees and form forwarding loops. Whenever one or more routers advertise a FAD for `128`, every router independently elects the same winner by **highest Priority**, breaking ties by **highest System ID**. For example, if `r1` (`0000.0000.0001`, priority `200`) and `r2` (`0000.0000.0002`, priority `100`) both advertise FAD `128`, `r1` wins everywhere (`200 > 100`); if both used priority `200`, `r2` would win (`0000.0000.0002 > 0000.0000.0001`). Operators therefore advertise a FAD from one or two chosen routers and let all other routers follow the winner automatically.

**Participation via the SR-Algorithm sub-TLV (RFC 9350 §11; RFC 8667 §3.2).** Receiving a FAD is not enough to forward algorithm `128` traffic. Each router that joins algorithm `128` advertises `128` inside its IS-IS **SR-Algorithm** sub-TLV (Type 19 in TLV 242). Routers that omit `128` — or cannot support the winning FAD's metric or calculation type — are excluded from the algorithm `128` SPF graph so no neighbor ever sends `161xx` labels toward a router that cannot forward them.

**Per-algorithm Prefix-SIDs (RFC 9350 §14.1; RFC 8667 §2.1).** A single loopback (`10.255.0.5/32`) advertises a separate Prefix-SID sub-TLV (Type 3 in Extended Internet Protocol, IP, Reachability TLV 135) for each algorithm, distinguished by its `Algorithm` byte: index `5` (`16005`) for Algorithm `0` and index `105` (`16105`) for Algorithm `128`. Both labels come from the same SRGB (`16000–23999`), so a single Multiprotocol Label Switching (MPLS) label encodes *both* the destination (`r5`) *and* which SPF tree every hop must follow.

**What it looks like in `show` output.** In `show isis flex-algo 128`, check **`Source`** (winning originator System ID), **`Priority`**, **`Equal to local`**, **`Local state: enabled`**, **`Calculation type: spf`**, and **`Metric type: igp`**. In `show isis database detail`, verify `128: Flex-Algo` under `SR Algorithm`, the `Flex-Algo Definition: 128` block, and both `Algorithm: 0` and `Algorithm: 128` Prefix-SIDs on `r5.00-00`. In `show mpls table`, `r5` now has two separate `SR (IS-IS)` labels (`16005` and `16105`). See `srmpls-reading-policies-and-flex-algo` for the full comparison with SR-TE.

## Part 1 — Why one shortest path is not enough

**The problem.** Every IS-IS router runs the same Shortest Path First (SPF) computation on the same
map and metric. That's why a prefix SID works: every router agrees how to reach r5, so 16005 means
the same everywhere. But the network then has one idea of "best" for every packet.

**Predict.** Gold's path is north or south? What round-trip time will you see? Run **Ping Gold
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

An SR policy (the traffic-engineering labs) fixes this per headend and endpoint. With 500 PEs
that's up to 250,000 policies.

**The gist of Flex-Algo** (Request for Comments (RFC) 9350). Let the Interior Gateway Protocol
(IGP) compute *several* shortest-path trees, each with its own rule, a **Flexible Algorithm
Definition** (FAD). Like a sat-nav planning "fastest" or "avoid tolls": same roads, a different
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
  - text: "Algorithm 0 minimises the IGP metric, and north costs 30 against south's 60; delay isn't part of the computation"
    correct: true
    why: "Every router runs the same SPF on the same metric, so every packet to r5 goes north, whatever its needs."
  - text: "The south plane is down"
    why: "It's up, just never the shortest by metric."
  - text: "Gold traffic is load-balanced and half of it goes south"
    why: "ECMP only splits traffic over equal-cost paths; 30 and 60 aren't equal."
```

## Part 2 — The definition and who takes part

A FAD is small. It travels inside the IS-IS Router Capability Type-Length-Value (TLV) as the FAD
sub-TLV (RFC 9350 §5.1):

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
      - {path: [r1, r2, r3, r5], label: "FAD 128, prio 200", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, FAD: "algo 128", Metric-Type: "0 (IGP)", Calc-Type: "0 (SPF)", Priority: "200", SR-Algorithm: "0, 128"}, tag: [FAD, Priority]}
      - {path: [r1, r4, r6], label: "FAD 128, prio 200", color: "#1c7ed6", pdu: {proto: IS-IS L2 LSP, LSP ID: r1.00-00, FAD: "algo 128", Metric-Type: "0 (IGP)", Calc-Type: "0 (SPF)", Priority: "200", SR-Algorithm: "0, 128"}, tag: [FAD, Priority]}
  - caption: Every router holds one FAD for 128, r1's, so they all elect it. The other routers advertise no definition of their own; they only add 128 to their SR-Algorithm sub-TLV to say "I take part", and flood that.
    send:
      - {from: r6, to: r4, label: "SR-Algorithm: 0, 128", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r6.00-00, SR-Algorithm: "0, 128", FAD: none}, new: [SR-Algorithm], tag: [SR-Algorithm]}
      - {from: r3, to: r2, label: "SR-Algorithm: 0, 128", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r3.00-00, SR-Algorithm: "0, 128", FAD: none}, new: [SR-Algorithm], tag: [SR-Algorithm]}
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

Repeat that block on r3, r4, r5 and r6. Then ask r6 which definition it runs. Each router waits a moment before it sends its new link-state packet, so if r6 still shows `Source: Not found`, or fewer than six routers list `Flex-Algo 128` below, wait half a minute and ask again (it took up to about 45 s in our run):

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

Reading `show isis flex-algo 128` on `r6` confirms the election result field by field: **`Source: 0000.0000.0001`** is the winning FAD originator (`r1`), **`Priority: 200`** is its election priority, **`Equal to local: yes`** means `r6`'s local definition matches the winner, **`Local state: enabled`** confirms `r6` supports and runs the winning FAD, and **`Calculation type: spf` / `Metric type: igp`** show the active rule.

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

r1 put both the FAD and `128` in its SR-Algorithm list into its link-state packet; the others added only `128` to their list. Each router then ran the election and found one candidate, `r1`. Had `r6`'s own definition differed (**Equal to local: no**), it would still run `r1`'s winning definition.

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
    why: "It is removed from the graph, not penalised."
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
unlabelled, still follows algorithm 0. RFC 9350 §14.1 says a Flex-Algo path "MUST be installed in
the MPLS forwarding plane using the MPLS label that corresponds to the Prefix-SID that was
advertised for that Flex-algorithm". So traffic uses algorithm 128 only when something pushes a
`161xx` label: a policy, a BGP color, or a static push.

**One SPF per algorithm.** Every participating router runs a separate SPF for each algorithm it
joins, over the LSDB pruned for that algorithm (§13). Six routers and two algorithms is trivial;
a large network with many algorithms and fast reroute per algorithm multiplies the work, and
§15.5 expects only "a limited subset" of the 128 possible algorithms to be deployed.

**No path, no entry.** If the pruned topology has no path to `r5`, there is no `16105` entry, and
traffic already carrying `16105` is dropped (§14.1) rather than leaking onto algorithm 0. Fast
reroute inside an algorithm must obey the same constraints and use only that algorithm's SIDs.

**Changing a live definition.** Editing the winning FAD (a new constraint, a new metric type) makes
every router recompute algorithm 128 at once. RFC 9350 §15.4 warns that this can briefly disrupt
traffic on that algorithm, like any network-wide reconvergence.

</details>

## Implementation notes

<details class="deeper"><summary>Going deeper: FRR 10.4 and Flex-Algo</summary>

- **Level 1 only.** FRR 10.4 elects the FAD from the Level 1 database only (`isis_flex_algo.c`),
  so in a `level-2-only` area no definition is ever elected and algorithm 128 never runs. That's
  why this series runs Level 1, unlike the earlier SR labs. Changing `is-type` on a running
  router with `flex-algo` configured also restarted `isisd` in our tests, so set it first.
- **Metric types.** FRR advertises a FAD with `metric-type delay` or `te`, but won't take part in
  one: only the IGP metric is computed. The next lab lets you see that.
- **Nokia SR Linux** supports Flex-Algo for SR-MPLS with the delay metric
  (`flexible-algorithm-definitions` and `segment-routing flexible-algorithm-binding`), using
  measured link delay. This lab uses FRR, so it reaches "low latency" by excluding the slow link.

</details>

## Verify

```console
labctl check srmpls-flex-algo-definitions
```

## Security lens

- The highest-priority FAD wins everywhere: one router advertising a wrong definition at priority
  255 rewrites every router's algorithm 128 paths.
- Notice it: `show isis flex-algo 128` shows a **Source** you didn't expect, or **Equal to local: no**.
- Stop it: advertise the definition from two chosen routers at the top priority, and protect IS-IS
  with authentication so outsiders can't inject a link-state packet.

## Further consideration

1. If r3 took part in algorithm 128 but had no algorithm 128 SID for its loopback, what could
   other routers still do through r3, and what couldn't they reach?
2. Why might an operator advertise the same FAD from two routers rather than one?

## Reference

- [RFC 9350 §3–4](https://www.rfc-editor.org/rfc/rfc9350#section-3): what a Flex-Algo is and the 128–255 range (Part 1)
- [RFC 9350 §5.1, §5.3](https://www.rfc-editor.org/rfc/rfc9350#section-5.1): the FAD sub-TLV fields and the election by priority and system ID (Part 2)
- [RFC 9350 §11, §14.1](https://www.rfc-editor.org/rfc/rfc9350#section-11): participation through the SR-Algorithm sub-TLV, per-algorithm prefix SIDs (Parts 2–3)
- [RFC 8667 §2.1, §3.2](https://www.rfc-editor.org/rfc/rfc8667#section-2.1): the Prefix-SID Algorithm field and the SR-Algorithm sub-TLV (Parts 2–3)
- [RFC 9350 §13, §14.1, §15.4, §15.5](https://www.rfc-editor.org/rfc/rfc9350#section-14.1): per-algorithm SPF, installing under the algorithm's Prefix-SID, dropping when there is no path, LFA within the algorithm, changing a FAD, and how many algorithms to expect (Going deeper)
- [FRR isisd documentation, Flex-Algo](https://docs.frrouting.org/en/latest/isisd.html): `flex-algo`, `advertise-definition`, `priority`, `segment-routing prefix … algorithm` and the show commands
- [FRR 10.4 isis_flex_algo.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_flex_algo.c): the Level 1 election and the supported metric types (Implementation notes)
- [Nokia SR Linux: Flex-Algo for IS-IS](https://documentation.nokia.com/srlinux/26-3/books/segment-routing/flex-algorithm-isis.html): SR Linux definitions, bindings and delay (Implementation notes)
- [Cisco: Understand and troubleshoot Flexible Algorithm](https://www.cisco.com/c/en/us/support/docs/ip/integrated-intermediate-system-to-intermediate-system-is-is/224805-understand-and-troubleshoot-flexible.html): IOS-XR commands in the vendor tabs

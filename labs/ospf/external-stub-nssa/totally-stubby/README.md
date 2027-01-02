# Stub and Totally Stubby areas

## Introduction

**External routes in brief.** Open Shortest Path First (OSPF) floods every route it learns from
outside, through an Autonomous System Boundary Router (ASBR), to every normal area as an external
Link-State Advertisement (LSA). The first lab of this series, `ospf-external-stub-nssa-asbr-external`,
follows two of them, and `ospf-adjacencies-hellos` tells OSPF's story.

**The problem: a branch that only has one way out.** A small area with a single exit gains nothing
from a list of every outside route: all of them leave through the same Area Border Router (ABR). A
**stub area** keeps external LSAs out and gives the area's routers a default route instead. A
**totally stubby** area also drops the summaries of other areas' prefixes.

**Where it came from.** The stub area grew out of OSPF's first real deployment at BARRNet, the
regional network for Northern California. Some of its routers had too little memory to hold all
of its external routes, and that experience led OSPF version 2 to add stub areas in 1991 (Request
for Comments (RFC) 1246 §6.2.2).

**Where this lab fits.** This is the second of three labs in the external routes, stub and
Not-So-Stubby Area (NSSA) series. It keeps the external routes from `asbr-external` and shields Area 1
from them. The last lab of the series, `nssa`, lets a shielded area bring in outside routes of its own.

## Before you start

<!-- only: srl -->
- `ospf-external-stub-nssa-asbr-external`: how an Autonomous System Boundary Router (ASBR) advertises outside routes in Type 5 AS-External Link-State Advertisements (LSAs), and how an Area Border Router (ABR) adds a Type 4 ASBR-Summary LSA that says how far away the ASBR is.
<!-- /only -->
<!-- only: frr -->
- `ospf-external-stub-nssa-asbr-external-frr`: how an Autonomous System Boundary Router (ASBR) advertises outside routes in Type 5 AS-External Link-State Advertisements (LSAs), and how an Area Border Router (ABR) adds a Type 4 ASBR-Summary LSA that says how far away the ASBR is.
<!-- /only -->

## Scenario

<!-- only: srl -->
In the last lab `r3` redistributed two external routes as Type 5 LSAs. They flooded all the way into Area 1, along with Type 3 and Type 4 summaries. `r1` now holds **12 LSAs**, yet it has only **one** exit to the rest of the network: the Area Border Router (ABR) `r2`. In this lab you convert Area 1 on Nokia SR Linux into a **Totally Stubby area**. `r1`'s Link-State Database (LSDB) shrinks to 3 LSAs and a single `0.0.0.0/0` default route.
<!-- /only -->
<!-- only: frr -->
In the last lab `r3` redistributed two external routes as Type 5 LSAs. They flooded all the way into Area 1, along with Type 3 and Type 4 summaries. `r1` now holds a dozen LSAs, yet it has only **one** exit to the rest of the network: the Area Border Router (ABR) `r2`. In this lab you convert Area 1 into a **Totally Stubby area**. `r1`'s Link-State Database (LSDB) shrinks to 3 LSAs and a single `0.0.0.0/0` default route.
<!-- /only -->

| Node | Platform | Role | Area 1 Config |
|------|----------|------|---------------|
<!-- only: srl -->
| `r1` | SR Linux | Area 1 internal router | `area 0.0.0.1 stub` |
| `r2` | SR Linux | ABR (Area 1 ↔ Area 0) | `area 0.0.0.1 stub summaries false` |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRRouting (FRR) | Area 1 internal router | `area 0.0.0.1 stub` |
| `r2` | FRR | ABR (Area 1 ↔ Area 0) | `area 0.0.0.1 stub no-summary` |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In `ospf-external-stub-nssa-asbr-external` you saw Type 4 and Type 5 LSAs flood into every normal area. For the full comparison of area types, read `ospf-reading-areas-external-and-stubs`. This lab adds three things: **stub** and **totally stubby** areas, the **`E`-bit** in the Hello options, and the default route the ABR injects.
<!-- /only -->
<!-- only: frr -->
In `ospf-external-stub-nssa-asbr-external-frr` you saw Type 4 and Type 5 LSAs flood into every normal area. For the full comparison of area types, read `ospf-reading-areas-external-and-stubs`. This lab adds three things: **stub** and **totally stubby** areas, the **`E`-bit** in the Hello options, and the default route the ABR injects.
<!-- /only -->

### Stub vs Totally Stubby areas (RFC 2328 §3.6)

**The problem.** Area 1 has one way out, through `r2`. Yet `r1` stores every external route and every inter-area summary. That costs memory. And every external change elsewhere reaches `r1`, though its answer never changes: "go via `r2`".

**The gist.** Think of a cul-de-sac with one exit road. You don't need a map of every city in the country. One sign saying *"All other destinations → Main Highway"* is enough. Open Shortest Path First (OSPF) offers two levels of this filtering for such single-exit areas.

Request for Comments (RFC) 2328 §3.6 defines the stub area. §12.4.3.1 lets an ABR send only some, or none, of its summaries into a stub area "under configuration control". Implementations call the none-at-all choice **totally stubby**; the RFC gives it no name. The two levels:

- **Stub area.** The ABR blocks Type 4 and Type 5 LSAs from entering the area. In their place it injects one default route: a **`0.0.0.0/0` Type 3 Summary-LSA**. Two rules come with it: no ASBR may sit inside a stub area, and Area `0.0.0.0` itself can never be a stub ([RFC 2328 Appendix C.2](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-C)).
<!-- only: srl -->
- **Totally stubby area.** The ABR also blocks the Type 3 inter-area summaries. Only the intra-area Type 1 and Type 2 LSAs are left, plus the single `0.0.0.0/0` Type 3 default. On SR Linux you set it on the ABR with `summaries false`; FRRouting (FRR) calls it `area <id> stub no-summary`.
<!-- /only -->
<!-- only: frr -->
- **Totally stubby area.** The ABR also blocks the Type 3 inter-area summaries. Only the intra-area Type 1 and Type 2 LSAs are left, plus the single `0.0.0.0/0` Type 3 default. You set it on the ABR only, with `area <id> stub no-summary`. Nokia calls it `summaries false` (in the vendor tabs).
<!-- /only -->

**An example.** An enterprise has 500 redistributed external routes and 80 inter-area prefixes. They feed a single-exit branch area with 2 routers:

| The branch as a | LSAs it holds | What they are |
|---|---|---|
| normal area | `582+` | 2 Router-LSAs, 80 Type 3, the Type 4s and 500 Type 5; every change to an external route reaches it |
| stub area | `83` | 2 Router-LSAs, 80 Type 3 and 1 default |
| totally stubby area | **`3`** | 2 Router-LSAs and the `0.0.0.0/0` default |

Step through that branch area as it goes from normal to stub to totally stubby:

<!-- only: srl -->
```show
title: Each step of stubbiness removes LSA types at the ABR
text: "The same steps in this lab's Area 1, counted in r1's database (r2 is the ABR). Normal at the start, stub on r1 and r2, then summaries false on r2."
simplifies: "A small lab instead of the example's 500 externals: only the counts per LSA type, not each LSA."
scene:
  type: table
  from: "ospf-external-stub-nssa-totally-stubby, r1's database at each step (throwaway run, Dec 21)"
tables:
  "r1's LSDB, Area 1":
    columns: [LSA type, normal, stub, totally stubby]
    rows:
      - [Type 1 (routers), "2", "", ""]
      - [Type 3 (inter-area), "7", "", ""]
      - [Type 4 (way to the ASBR), "1", "", ""]
      - [Type 5 (external), "2", "", ""]
      - [Type 3 default, "0", "", ""]
      - [all LSAs, "12", "", ""]
simulate:
  - caption: "As a normal area, r1 holds r1's and r2's Router-LSAs, r2's 7 summaries for the rest of the network, the Type 4 for r3 the ASBR, and r3's 2 external routes: 12 LSAs."
    mark: {"r1's LSDB, Area 1": {Type 4 (way to the ASBR): {normal: warn}, Type 5 (external): {normal: warn}}}
  - caption: "Stub on both r1 and r2 (they must agree, or the adjacency drops). The Type 4 and both Type 5s are gone, and r2 adds one Type 3 default, 0.0.0.0/0: 10 LSAs."
    tables: {"r1's LSDB, Area 1": {set: [[Type 1 (routers), "2", "2", ""], [Type 3 (inter-area), "7", "7", ""], [Type 4 (way to the ASBR), "1", "0", ""], [Type 5 (external), "2", "0", ""], [Type 3 default, "0", "1", ""], [all LSAs, "12", "10", ""]]}}
    mark: {"r1's LSDB, Area 1": {Type 3 default: {stub: ok}}}
  - caption: "summaries false on r2 alone makes it totally stubby: the 7 inter-area summaries go too. r1 keeps the two Router-LSAs and the default, 3 LSAs in all."
    tables: {"r1's LSDB, Area 1": {set: [[Type 1 (routers), "2", "2", "2"], [Type 3 (inter-area), "7", "7", "0"], [Type 4 (way to the ASBR), "1", "0", "0"], [Type 5 (external), "2", "0", "0"], [Type 3 default, "0", "1", "1"], [all LSAs, "12", "10", "3"]]}}
    mark: {"r1's LSDB, Area 1": {all LSAs: {totally stubby: ok}}}
  - caption: "r1's routing table follows: 9 OSPF routes (7 inter-area, 2 external) became 8 as stub (the default instead of the 2 externals), and now a single 0.0.0.0/0, metric 11 via r2 (10.0.1.1). Everything outside Area 1 now leaves by the default."
```
<!-- /only -->
<!-- only: frr -->
```show
title: Each step of stubbiness removes LSA types at the ABR
text: The enterprise example above, a two-router branch area behind one ABR.
simplifies: The text's example counts, not this lab's; LSAs are drawn as one frame per type.
stage:
  nodes:
    core: {at: [40, 130], label: "Area 0 · ASBRs"}
    abr: {at: [300, 130], label: ABR}
    br1: {at: [560, 60], label: branch router}
    br2: {at: [560, 200], label: branch router}
  links: [core-abr, abr-br1, abr-br2, br1-br2]
tables:
  "Branch area LSDB":
    columns: [LSA type, normal, stub, totally stubby]
    rows:
      - [Type 1 (routers), "2", "-", "-"]
      - [Type 3 (inter-area), "80", "-", "-"]
      - [Type 4 (ASBR summary), "a few", "-", "-"]
      - [Type 5 (external), "500", "-", "-"]
      - [Type 3 default, "0", "-", "-"]
simulate:
  - caption: As a normal area, the ABR passes in 80 Type 3 summaries, the Type 4 signposts and all 500 Type 5 externals. Every external flap reaches the branch, though it can only ever leave via the ABR.
    send: [{path: [core, abr, br1], label: "Types 3, 4, 5", pdu: {proto: OSPF LS Update, LSAs: "Type 3 ×80, Type 4, Type 5 ×500", Into: normal branch area}, tag: [LSAs], color: "#1c7ed6"}]
  - caption: As a stub area, the ABR blocks Types 4 and 5 and injects one Type 3 default route, 0.0.0.0/0. External flaps no longer reach the branch.
    send: [{from: abr, to: br1, label: "Type 3 · 0.0.0.0/0", pdu: {proto: OSPF LS Update, LSA: Summary-LSA 0.0.0.0, Mask: 0.0.0.0, Adv Router: the ABR}, tag: [LSA, Mask], color: "#2b8a3e"}]
    ports: {abr:br1: {text: no 4 or 5, tone: info}, abr:br2: {text: no 4 or 5, tone: info}}
    tables: {"Branch area LSDB": {set: [[Type 1 (routers), "2", "2", "-"], [Type 3 (inter-area), "80", "80", "-"], [Type 4 (ASBR summary), "a few", "0", "-"], [Type 5 (external), "500", "0", "-"], [Type 3 default, "0", "1", "-"]]}}
  - caption: As a totally stubby area, the ABR also stops the 80 inter-area summaries. The branch keeps its own two Router-LSAs and the default, three LSAs in all.
    ports: {abr:br1: {text: default only, tone: ok}, abr:br2: {text: default only, tone: ok}}
    tables: {"Branch area LSDB": {set: [[Type 1 (routers), "2", "2", "2"], [Type 3 (inter-area), "80", "80", "0"], [Type 4 (ASBR summary), "a few", "0", "0"], [Type 5 (external), "500", "0", "0"], [Type 3 default, "0", "1", "1"]]}}
  - caption: A branch router's packet with any destination outside the area follows the default route to the ABR, which holds the full table and forwards it on.
    send: [{path: [br2, abr, core], label: "dst 203.0.113.9", color: "#e8590c"}]
```
<!-- /only -->

### The default route and its cost

<!-- only: srl -->
The default that the ABR injects is an ordinary Type 3 Summary-LSA. Its Link State ID is `0.0.0.0` (RFC 2328 calls it DefaultDestination), and so is its mask. Its metric is a per-area setting called **StubDefaultCost** (RFC 2328 Appendix C.2). FRR defaults it to `1` (`area <id> default-cost`). SR Linux's `area stub default-metric` defaults to `1` too, and that is what `r2` advertises here. `r1` adds its own cost to `r2` (`10`), which is why its default route shows metric `11`.
<!-- /only -->
<!-- only: frr -->
The default that the ABR injects is an ordinary Type 3 Summary-LSA. Its Link State ID is `0.0.0.0` (RFC 2328 calls it DefaultDestination), and so is its mask. Its metric is a per-area setting called **StubDefaultCost** (RFC 2328 Appendix C.2). FRR sets it to `1` unless you change it with `area <id> default-cost`. `r1` adds its own cost to `r2` (`10`), which is why its default route shows metric `11`.
<!-- /only -->

On the wire the default is small: the standard 20-byte LSA header, a 4-byte network mask and a 4-byte metric word, 28 bytes in all. The header fields are the ones every LSA has. What makes this summary "the default", rather than a route to some network, is that both the Link State ID and the mask are `0.0.0.0`:

```figure
type: header
title: The default Summary-LSA that r2 originates into Area 1
note: "Layout from RFC 2328 §A.4.1 (LSA header) and §A.4.4 (Summary-LSA)."
fields:
  - {name: LS Age, bits: 16, about: "seconds since origination; starts near 0 right after the conversion"}
  - {name: Options, bits: 8, about: "E-bit clear: originated into a stub area"}
  - {name: LS Type, bits: 8, value: 3, about: "3 Summary-LSA (network); 4 would be an ASBR summary"}
  - {name: Link State ID, bits: 32, value: 0.0.0.0, highlight: true, about: "DefaultDestination"}
  - {name: Advertising Router, bits: 32, value: 10.255.0.2, about: "r2, the ABR"}
  - {name: LS Sequence Number, bits: 32}
  - {name: LS Checksum, bits: 16}
  - {name: Length, bits: 16, value: 28, about: "bytes, header included"}
  - {name: Network Mask, bits: 32, value: 0.0.0.0, highlight: true}
  - {name: "0", bits: 8, value: 0, about: "unused, sent as zero"}
  - {name: Metric, bits: 24, value: 1, about: "StubDefaultCost"}
```

<!-- only: srl -->
Two details follow from that layout. First, the metric is 24 bits, in the same units as interface costs. `r1` adds its own cost to `r2` to it, exactly as for any other Type 3. Second, because the LSA is a Type 3, a totally stubby area does not mean "no Type 3 at all". `summaries false` stops every Type 3 *except* this one (RFC 2328 §12.4.3.1).
<!-- /only -->
<!-- only: frr -->
Two details follow from that layout. First, the metric is 24 bits, in the same units as interface costs. `r1` adds its own cost to `r2` to it, exactly as for any other Type 3. Second, because the LSA is a Type 3, a totally stubby area does not mean "no Type 3 at all". `no-summary` stops every Type 3 *except* this one (RFC 2328 §12.4.3.1).
<!-- /only -->

**With two ABRs**, each originates its own default. Every router in the area picks the one with the lower total cost. Giving one ABR a higher StubDefaultCost makes it the backup exit. What the area gives up is a choice per destination. With only defaults, a router can't see that one ABR is closer to some networks than the other, so part of the traffic takes the longer way out. RFC 2328 §12.4.3.1 names that trade-off: sub-optimal inter-area routing that still works.

<!-- only: srl -->
### Why the `E`-bit must match on every router, while `summaries false` is ABR-only
<!-- /only -->
<!-- only: frr -->
### Why the `E`-bit must match on every router, while `no-summary` is ABR-only
<!-- /only -->

**The rule.** Every OSPF Hello packet carries an 8-bit **Options** field (RFC 2328 Appendix A.2). One of its bits is the **`E`-bit** (External Routing Capability, `0x02`). Routers in a normal area send `E=1`; routers in a stub area send `E=0`. A router drops any Hello whose `E`-bit disagrees with its own area type, before the neighbor even reaches `Init` (RFC 2328 §10.5: "a mismatch causes processing to stop and the packet to be dropped"). RFC 2328 §3.6 says this guarantees no confusion in the flooding of AS-external LSAs.

<!-- only: srl -->
**Why only the ABR needs `summaries false`.** Stub and totally stubby areas send the exact same `E=0` in their Hellos. So an internal router like `r1` needs only `stub`. Only the ABR (`r2`) needs `summaries false` (FRR: `no-summary`), because only the ABR decides which Type 3 Summary-LSAs to originate into the area.
<!-- /only -->
<!-- only: frr -->
**Why only the ABR needs `no-summary`.** Stub and totally stubby areas send the exact same `E=0` in their Hellos. So an internal router like `r1` needs only `stub`. Only the ABR (`r2`) needs `no-summary`, because only the ABR decides which Type 3 Summary-LSAs to originate into the area.
<!-- /only -->

**What the check is for.** It makes sure a stub area is configured consistently: a router set up wrongly is refused as a neighbor, so the administrator can find it, and traffic goes around it in the meantime ([RFC 1247 Appendix F.1.1](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.1.1)).

<details class="deeper"><summary>Going deeper: everywhere the E-bit is checked</summary>

The `E`-bit sits in the Options byte, which OSPF carries in three places, and stub areas are enforced at each:

| Where | Rule | Source |
|-------|------|--------|
| Hello | A Hello whose `E`-bit disagrees with the receiving interface's area is dropped. | RFC 2328 §10.5 |
| Database Description (DD) packet | A neighbor in a stub area that lists a Type 5 in its DD packets triggers the SeqNumberMismatch event, and the database exchange restarts. | RFC 2328 §10.6 |
| LSA header | LSAs originated into a stub area carry `E=0`; a Type 5 is never flooded into one. | RFC 2328 §3.6, §13 |

The first check is the one you will meet in practice: a half-configured stub area shows no neighbor at all, because the Hellos are dropped before the neighbor is even created. FRR does log a warning for each dropped Hello, showing both Options bytes (`[Hello:RECV]: my options: …, his options: …`, from `ospfd/ospf_packet.c`).

RFC 2328 §3.6 adds two restrictions on stub areas: virtual links cannot be configured through them, and AS boundary routers cannot be placed inside them (Appendix C.2 adds that the backbone cannot be a stub). The next lab's Not-So-Stubby Area (NSSA) lifts the second restriction: it may hold an ASBR.

**Where the check comes from.** Stub areas and the Hello's Options field arrived together, in OSPF version 2 in 1991. The field was added so that a stub area is configured consistently ([RFC 1247 Appendix F.1.1](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.1.1)).

</details>

## Make Area 1 totally stubby

<!-- only: srl -->
Count the entries in `r1`'s LSDB right now: **12 LSAs** (2 Type 1, 1 Type 4, 7 Type 3, 2 Type 5). Yet `r1` has only **one** exit, `r2`. In a real company with thousands of external routes, flooding them all into single-homed branch areas wastes memory and Central Processing Unit (CPU) cycles for no benefit.
<!-- /only -->
<!-- only: frr -->
Count the entries in `r1`'s LSDB right now (`show ip ospf database`). There are 12 LSAs: 2 Router, 7 Summary (Type 3), 1 ASBR-Summary (Type 4) and 2 AS-External (Type 5). Yet `r1` has only **one** exit, `r2`. In a real company with thousands of external routes, flooding them all into single-homed branch areas wastes memory and Central Processing Unit (CPU) cycles for no benefit.
<!-- /only -->

**Predict.** The scenario said three LSAs will be left for Area 1 in `r1`'s LSDB. Which three, and which router originates each one? And what happens to the `r1–r2` adjacency in the time between committing `stub` on `r1` and committing it on `r2`?

<!-- only: srl -->
**Task 1.** Convert Area `0.0.0.1` into a **Totally Stubby area** by setting `stub` on `r1` and `stub summaries false` on ABR `r2`:
<!-- /only -->
<!-- only: frr -->
**Task 1.** Convert Area `0.0.0.1` into a **Totally Stubby area** by setting `stub` on `r1` and `stub no-summary` on ABR `r2`:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.1 stub
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
router ospf
 area 0.0.0.1 stub
exit
end
```
<!-- /only -->

<!-- only: srl -->
```on:r2
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.1 stub summaries false
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
router ospf
 area 0.0.0.1 stub no-summary
exit
end
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    router ospf 1
     area 1 stub no-summary
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: |
    /configure router "Base" ospf 0 area 0.0.0.1 stub summaries false
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

<!-- only: srl -->
Inspect `r1`'s shrunken LSDB and route table, and open **Capture** on `r1:e1-2` (**OSPF** preset) to confirm `External Routing: Not capable (0)` in the Hello Options:
<!-- /only -->
<!-- only: frr -->
Inspect `r1`'s shrunken LSDB and route table, and open **Capture** on `r1:eth2` (**OSPF** preset) to confirm `External Routing: Not capable (0)` in the Hello Options:
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default protocols ospf database
show network-instance default route-table ipv4-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf database
show ip route ospf
```
<!-- /only -->

<!-- only: srl -->
`r1`'s LSDB dropped from **12 LSAs down to 3**:
<!-- /only -->
<!-- only: frr -->
Area 1 now counts **3 LSAs** in `r1`'s LSDB (2 Router + the `0.0.0.0` summary). The old Type 3 and Type 4 entries still show for a moment at Age `3600` (MaxAge) while they are flushed:
<!-- /only -->

<!-- only: srl -->
```text
|    Type      Area Id   Link State Id   Adv Rtr Id    Sequence    Age   Cksum  |
+===============================================================================+
| router-lsa   0.0.0.1   10.255.0.1      10.255.0.1   0x8000000f   12    0x3513 |
| router-lsa   0.0.0.1   10.255.0.2      10.255.0.2   0x80000007   13    0xa949 |
| summary-     0.0.0.1   0.0.0.0         10.255.0.2   0x80000003   7     0x2927 |
| ip-network-lsa                                                                |
```
<!-- /only -->
<!-- only: frr -->
```text
       OSPF Router with ID (10.255.0.1)

                Router Link States (Area 0.0.0.1 [Stub])

Link ID         ADV Router      Age  Seq#       CkSum  Link count
10.255.0.1     10.255.0.1        15 0x80000006 0xda7c 4
10.255.0.2     10.255.0.2        16 0x80000004 0xaf46 2

                Summary Link States (Area 0.0.0.1 [Stub])

Link ID         ADV Router      Age  Seq#       CkSum  Route
0.0.0.0        10.255.0.2        16 0x80000001 0x2d25 0.0.0.0/0
10.0.2.0       10.255.0.2      3600 0x80000001 0xca71 10.0.2.0/31
10.0.3.0       10.255.0.2      3600 0x80000001 0x240d 10.0.3.0/31
10.0.4.0       10.255.0.2      3600 0x80000001 0x7da8 10.0.4.0/31
10.255.0.2     10.255.0.2      3600 0x80000001 0x6ed6 10.255.0.2/32
10.255.0.3     10.255.0.2      3600 0x80000001 0xc871 10.255.0.3/32
10.255.0.4     10.255.0.2      3600 0x80000001 0x230c 10.255.0.4/32
10.255.0.5     10.255.0.2      3600 0x80000001 0x7da6 10.255.0.5/32

                ASBR-Summary Link States (Area 0.0.0.1 [Stub])

Link ID         ADV Router      Age  Seq#       CkSum
10.255.0.3     10.255.0.2      3600 0x80000001 0xba7e

                AS External Link States

Link ID         ADV Router      Age  Seq#       CkSum  Route
198.51.100.0   10.255.0.3        31 0x80000001 0x1a9b E1 198.51.100.0/24 [0x0]
203.0.113.0    10.255.0.3        31 0x80000001 0x3323 E2 203.0.113.0/24 [0x0]
```
<!-- /only -->

<!-- only: srl -->
**How to read it.** In `show network-instance default protocols ospf database` on `r1`, look for the `summary-ip-network-lsa` with `Link State Id 0.0.0.0` and `Adv Rtr Id 10.255.0.2`. That is the ABR's automatic default route; its `Age` starts near `0` right after the conversion. Only two `router-lsa` entries plus that single `0.0.0.0` summary, and no `as-external-lsa` or `summary-asbr-lsa` entries: that confirms Area 1 is totally stubby.
<!-- /only -->
<!-- only: frr -->
**How to read it.** In `show ip ospf database` on `r1`, every area heading gains a `[Stub]` tag (`Router Link States (Area 0.0.0.1 [Stub])`). Under `Summary Link States`, look for the line with `Link ID 0.0.0.0`, `ADV Router 10.255.0.2` and `Route 0.0.0.0/0`. That is the ABR's automatic default route; its `Age` starts near `0` right after the conversion. Lines with `Age 3600` are old LSAs being flushed (MaxAge); ignore them.

Two Router-LSAs plus that single `0.0.0.0` summary, with no live `ASBR-Summary` entries, confirm that Area 1 is totally stubby. The `AS External Link States` section is AS-wide rather than per area. So the two old Type 5 LSAs linger there until they age out. `show ip route ospf` proves that `r1` no longer uses them.
<!-- /only -->

### What happened

<!-- only: srl -->
Clearing the `E`-bit on both `r1` and `r2` rebuilt their adjacency in stub mode. Because `r2` had `summaries false`, it suppressed every Type 3, 4 and 5 LSA. It injected only `0.0.0.0/0`, which `r1` installs at metric `11`. `r1`'s LSDB stays tiny and immune to external churn.
<!-- /only -->
<!-- only: frr -->
Clearing the `E`-bit on both `r1` and `r2` rebuilt their adjacency in stub mode. Because `r2` had `no-summary`, it suppressed every Type 3, 4 and 5 LSA. It injected only `0.0.0.0/0`, which `r1` installs at metric `11`. `r1`'s LSDB stays tiny and immune to external churn. The two Type 5 LSAs that `r1` learned before the change stay in its AS-wide table until they age out. But `r2` no longer floods them, and `r1` ignores them: its route table holds only the default.
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  A0["Area 0<br/>(Types 3, 4, 5)"] --> ABR["r2 ABR<br/>(stub, summaries false)"]
  ABR -- "Blocks Types 3, 4, 5<br/>Injects 0.0.0.0/0 only" --> R1["r1 (Area 1)<br/>3 LSAs total"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  A0["Area 0<br/>(Types 3, 4, 5)"] --> ABR["r2 ABR<br/>(stub no-summary)"]
  ABR -- "Blocks Types 3, 4, 5<br/>Injects 0.0.0.0/0 only" --> R1["r1 (Area 1)<br/>3 LSAs total"]
```
<!-- /only -->

Step through the end state, once both sides are stub:

<!-- only: srl -->
```show
title: "Converting Area 1 into a Totally Stubby area (E-bit = 0)"
text: "After Task 1, Live mode on r1:e1-2 shows Hellos with the E-bit clear. Simulate steps through the matching Hellos and r2 swapping Area 1's Type 3, 4 and 5 LSAs for one default route."
live: {link: "r1:e1-2", filter: "proto 89", match: "Hello", label: "Stub Hello (E=0)", color: "#1c7ed6"}
tables:
  "r1: LSDB":
    columns: [LSA type, count]
    rows:
      - [Type 1 Router, "2"]
      - [Type 3 Summary, "7"]
      - [Type 4 ASBR-Summary, "1"]
      - [Type 5 External, "2"]
simulate:
  - caption: "Both r1 and r2 now treat Area 1 as stub, so both send Hellos with the E-bit clear (External Routing: Not capable). The bit matches on both sides, so the adjacency comes back to Full."
    send:
      - {from: r1, to: r2, label: "Hello (Options E=0, Stub)", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Options E-bit: 0 (stub), Hello/Dead: 10/40 s}, tag: [Options E-bit]}
      - {from: r2, to: r1, label: "Hello (Options E=0, Stub)", color: "#1c7ed6", at: 0.6, pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.1, Options E-bit: 0 (stub), Hello/Dead: 10/40 s}, tag: [Options E-bit]}
  - caption: "As the stub ABR, r2 no longer floods Type 4 or Type 5 LSAs into Area 1. With summaries false it drops the inter-area Type 3s too, and originates just one Type 3 for the default route, 0.0.0.0/0."
    send:
      - {from: r2, to: r1, label: "Type 3 Default 0.0.0.0/0 only", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 0.0.0.0, Mask: 0.0.0.0, Adv Router: 10.255.0.2}, tag: [LSA, Mask]}
    tables: {"r1: LSDB": {set: [[Type 3 Summary, "1 (default)"], [Type 4 ASBR-Summary, "0"], [Type 5 External, "0"]]}}
  - caption: "r1's database is down from 12 LSAs to 3. Everything outside Area 1 now follows 0.0.0.0/0 via r2, its only exit anyway, at metric 11. An external route flapping elsewhere no longer reaches r1 at all."
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Converting Area 1 into a Totally Stubby area (E-bit = 0)"
text: "After Task 1, Live mode on r1:eth2 shows Hellos with the E-bit clear. Simulate steps through the matching Hellos and r2 swapping Area 1's Type 3, 4 and 5 LSAs for one default route."
live: {link: "r1:eth2", filter: "proto 89", match: "Hello", label: "Stub Hello (E=0)", color: "#1c7ed6"}
tables:
  "r1: LSDB":
    columns: [LSA type, count]
    rows:
      - [Type 1 Router, "2"]
      - [Type 3 Summary, "7"]
      - [Type 4 ASBR-Summary, "1"]
      - [Type 5 External, "2"]
simulate:
  - caption: "Both r1 and r2 now treat Area 1 as stub, so both send Hellos with the E-bit clear (External Routing: Not capable). The bit matches on both sides, so the adjacency comes back to Full."
    send:
      - {from: r1, to: r2, label: "Hello (Options E=0, Stub)", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Options E-bit: 0 (stub), Hello/Dead: 10/40 s}, tag: [Options E-bit]}
      - {from: r2, to: r1, label: "Hello (Options E=0, Stub)", color: "#1c7ed6", at: 0.6, pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.1, Options E-bit: 0 (stub), Hello/Dead: 10/40 s}, tag: [Options E-bit]}
  - caption: "As the stub ABR, r2 no longer floods Type 4 or Type 5 LSAs into Area 1. With no-summary it drops the inter-area Type 3s too, and originates just one Type 3 for the default route, 0.0.0.0/0."
    send:
      - {from: r2, to: r1, label: "Type 3 Default 0.0.0.0/0 only", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 0.0.0.0, Mask: 0.0.0.0, Adv Router: 10.255.0.2}, tag: [LSA, Mask]}
    tables: {"r1: LSDB": {set: [[Type 3 Summary, "1 (default)"], [Type 4 ASBR-Summary, "0"], [Type 5 External, "2 (aging out, unused)"]]}}
  - caption: "Area 1 in r1's database is down to 3 LSAs. The two old Type 5s sit in its AS-wide table until they age out, but r1 no longer uses them. Everything outside Area 1 now follows 0.0.0.0/0 via r2, its only exit anyway, at metric 11. An external route flapping elsewhere no longer reaches r1 at all."
```
<!-- /only -->

Step through the order of Task 1 as it played out on the wire:

<!-- only: srl -->
```show
title: Stub on r1 first, then on r2
text: Watch the E-bit in the r1–r2 Hellos while only one side is stub.
simplifies: Hellos every 10 seconds are compressed into single steps; the database exchange after the fix is one step.
start:
  ports:
    r1:e1-2: {text: Full, tone: ok}
    r2:e1-1: {text: Full, tone: ok}
simulate:
  - caption: You commit stub on r1. Its Hellos now carry E=0, while r2, still normal, sends E=1.
    send:
      - {from: r1, to: r2, label: "Hello · E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Options E-bit: 0 (stub)}, tag: [Options E-bit], new: [Options E-bit], color: "#1c7ed6", drop: "E-bit mismatch"}
      - {from: r2, to: r1, label: "Hello · E=1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.1, Options E-bit: 1 (normal)}, tag: [Options E-bit], color: "#1c7ed6", drop: "E-bit mismatch", at: 0.4}
  - caption: Each side drops the other's Hellos. After the 40-second dead interval the adjacency is gone and r1 has no routes beyond r2.
    ports: {r1:e1-2: {text: Down, tone: bad}, r2:e1-1: {text: Down, tone: bad}}
  - caption: You commit stub summaries false on r2. Both now send E=0, the Hellos are accepted and the pair goes Full again.
    send:
      - {from: r2, to: r1, label: "Hello · E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.1, Options E-bit: 0 (stub)}, tag: [Options E-bit], new: [Options E-bit], color: "#1c7ed6"}
      - {from: r1, to: r2, label: "Hello · E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Options E-bit: 0 (stub)}, tag: [Options E-bit], color: "#1c7ed6", at: 0.4}
    ports: {r1:e1-2: {text: Full · stub, tone: ok}, r2:e1-1: {text: Full · stub, tone: ok}}
  - caption: r2 sends only the Type 3 default into Area 1. h1's traffic with destination h2 follows 0.0.0.0/0 towards r2, which has the specific routes.
    send:
      - {from: r2, to: r1, label: "Type 3 · 0.0.0.0/0", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 0.0.0.0, Mask: 0.0.0.0, Adv Router: 10.255.0.2}, tag: [LSA, Mask], color: "#2b8a3e"}
      - {path: [h1, r1, r2, r3], label: "dst 192.168.2.10", color: "#e8590c", at: 0.6}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Stub on r1 first, then on r2
text: Watch the E-bit in the r1–r2 Hellos while only one side is stub.
simplifies: Hellos every 10 seconds are compressed into single steps; the database exchange after the fix is one step.
start:
  ports:
    r1:eth2: {text: Full, tone: ok}
    r2:eth1: {text: Full, tone: ok}
simulate:
  - caption: You commit stub on r1. Its Hellos now carry E=0, while r2, still normal, sends E=1.
    send:
      - {from: r1, to: r2, label: "Hello · E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Options E-bit: 0 (stub)}, tag: [Options E-bit], new: [Options E-bit], color: "#1c7ed6", drop: "E-bit mismatch"}
      - {from: r2, to: r1, label: "Hello · E=1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.1, Options E-bit: 1 (normal)}, tag: [Options E-bit], color: "#1c7ed6", drop: "E-bit mismatch", at: 0.4}
  - caption: Each side drops the other's Hellos. After the 40-second dead interval the adjacency is gone and r1 has no routes beyond r2.
    ports: {r1:eth2: {text: Down, tone: bad}, r2:eth1: {text: Down, tone: bad}}
  - caption: You commit stub no-summary on r2. Both now send E=0, the Hellos are accepted and the pair goes Full again.
    send:
      - {from: r2, to: r1, label: "Hello · E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.1, Options E-bit: 0 (stub)}, tag: [Options E-bit], new: [Options E-bit], color: "#1c7ed6"}
      - {from: r1, to: r2, label: "Hello · E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Options E-bit: 0 (stub)}, tag: [Options E-bit], color: "#1c7ed6", at: 0.4}
    ports: {r1:eth2: {text: Full · stub, tone: ok}, r2:eth1: {text: Full · stub, tone: ok}}
  - caption: r2 sends only the Type 3 default into Area 1. h1's traffic with destination h2 follows 0.0.0.0/0 towards r2, which has the specific routes.
    send:
      - {from: r2, to: r1, label: "Type 3 · 0.0.0.0/0", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 0.0.0.0, Mask: 0.0.0.0, Adv Router: 10.255.0.2}, tag: [LSA, Mask], color: "#2b8a3e"}
      - {path: [h1, r1, r2, r3], label: "dst 192.168.2.10", color: "#e8590c", at: 0.6}
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Only `r2` was given `summaries false`. Why didn't `r1` need it too?"
choices:
  - text: "r1 inherits it from r2 through the Hello Options"
    why: "Hellos carry only E=0 for both stub and totally stubby; there is no bit that says 'no summaries'."
  - text: "Only the ABR originates Type 3 summaries, so only the ABR decides whether to send them"
    correct: true
    why: "r1 is an internal router; it never originates Type 3s into Area 1. Blocking them is the ABR's choice alone."
  - text: "SR Linux ignores summaries false on internal routers"
    why: "This is the same on every vendor: the setting means something only on the router that originates summaries."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Only `r2` was given `no-summary`. Why didn't `r1` need it too?"
choices:
  - text: "r1 inherits it from r2 through the Hello Options"
    why: "Hellos carry only E=0 for both stub and totally stubby; there is no bit that says 'no summaries'."
  - text: "Only the ABR originates Type 3 summaries, so only the ABR decides whether to send them"
    correct: true
    why: "r1 is an internal router; it never originates Type 3s into Area 1. Blocking them is the ABR's choice alone."
  - text: "FRR ignores no-summary on internal routers by mistake"
    why: "This is the same on every vendor: the setting means something only on the router that originates summaries."
```
<!-- /only -->

```quiz
question: "During Task 1, `r1` was stub and `r2` was still normal. What did `r1`'s neighbor table show for `r2`?"
choices:
  - text: "Full, but without external routes"
    why: "They never stay Full: each drops the other's Hellos because the E-bit differs, and the dead interval removes the neighbor."
  - text: "Nothing: r2 dropped out after the dead interval"
    correct: true
    why: "A Hello whose E-bit disagrees with the area type is dropped before Init, so the existing adjacency times out."
  - text: "ExStart, because the databases differ"
    why: "Mismatched area types stop the Hellos, so the pair never reach the database exchange."
```

```quiz
question: "`r1` keeps three LSAs. How does it still reach `203.0.113.0/24`, an external route?"
choices:
  - text: "It doesn't; totally stubby areas can't reach external networks"
    why: "They reach everything; they just don't store the details. The default route covers it."
  - text: "Via the Type 3 default from r2; r2 holds the Type 5 and forwards the traffic on"
    correct: true
    why: "Any destination r1 has no specific route for matches 0.0.0.0/0 and goes to the single exit, r2, which has the full table."
  - text: "r2 tunnels the Type 5 to r1 inside the default LSA"
    why: "The default is a plain Type 3 with prefix 0.0.0.0/0; it carries no external routes."
```

## Summary

- An area with a single exit gains nothing from knowing every outside route, because the answer is always the same
  Area Border Router (ABR).
- A stub area blocks Type 4 and Type 5 LSAs. In their place the ABR sends one default route, 0.0.0.0/0, as a Type 3
  Summary-LSA.
- A totally stubby area blocks the other Type 3 summaries as well, and keeps only that default.
- Every router in the area must be set to stub, because the E-bit in the Hellos has to match. Only the ABR decides
  whether to send summaries.
- If one side is stub and the other isn't, each drops the other's Hellos, and the adjacency is gone after the dead
  interval.
- With two ABRs, each router takes the default with the lower total cost. Part of the traffic may then take a longer way
  out.
<!-- only: srl -->
- You made Area 1 totally stubby. r1's database fell from 12 LSAs to 3, and its routes to the rest of the network became
  one default at metric 11.
<!-- /only -->
<!-- only: frr -->
- You made Area 1 totally stubby. Area 1 now counts 3 LSAs in r1's database, and r1's routes to the rest of the network
  became one default at metric 11.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Stub area | An area that blocks Type 4 and Type 5 LSAs and gets a default route instead | Stub vs Totally Stubby areas (RFC 2328 §3.6) |
| Totally stubby area | A stub area whose ABR also blocks every Type 3 summary except the default | Stub vs Totally Stubby areas (RFC 2328 §3.6) |
| Default Summary-LSA | The Type 3 LSA for 0.0.0.0/0 that the ABR sends into the area | The default route and its cost |
| DefaultDestination | The RFC's name for the Link State ID 0.0.0.0 | The default route and its cost |
| StubDefaultCost | The metric the ABR gives its default route; 1 unless changed | The default route and its cost |
<!-- only: srl -->
| Options field | Eight bits in every Hello that state what a router supports or expects | Why the E-bit must match on every router, while summaries false is ABR-only |
| E-bit | The Options bit for external routing: 1 in a normal area, 0 in a stub area | Why the E-bit must match on every router, while summaries false is ABR-only |
<!-- /only -->
<!-- only: frr -->
| Options field | Eight bits in every Hello that state what a router supports or expects | Why the E-bit must match on every router, while no-summary is ABR-only |
| E-bit | The Options bit for external routing: 1 in a normal area, 0 in a stub area | Why the E-bit must match on every router, while no-summary is ABR-only |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-external-stub-nssa-totally-stubby
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-external-stub-nssa-totally-stubby-frr
```
<!-- /only -->

## Security lens

- Converting branch areas to stub or totally stubby limits the blast radius. An external route-flooding attack in Area 0 can't exhaust branch router memory or trigger Shortest Path First (SPF) storms on `r1`. And a compromised router inside Area 1 can't inject Type 5 external routes into Area 0.
<!-- only: srl -->
- Notice it: `show network-instance default protocols ospf database` on `r1` should show zero Type 4/5 LSAs and only a single `0.0.0.0` summary.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show ip ospf database` on `r1` should show only Router LSAs and a single `0.0.0.0` summary in Area 1, and `show ip route ospf` should show no `E1`/`E2` routes.
<!-- /only -->
- Stop it: combine Totally Stubby areas at single-exit edges with OSPF authentication and passive host-facing interfaces.

## Further consideration

<!-- only: srl -->
1. Why must *every* router in a Stub area agree on the `E`-bit in Hellos, whereas only the ABR needs `summaries false` (`no-summary`) to make the area Totally Stubby?
<!-- /only -->
<!-- only: frr -->
1. Why must *every* router in a Stub area agree on the `E`-bit in Hellos, whereas only the ABR needs `no-summary` to make the area Totally Stubby?
<!-- /only -->
2. If a branch area has **two** ABRs to Area 0, when does a Totally Stubby area cause suboptimal exit selection compared to a normal Stub area?

## Reference

- [RFC 2328 §A.2, §A.4.1, §A.4.4](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): the Options field, the LSA header and the Summary-LSA layout, including the default (DefaultDestination, mask 0.0.0.0)
- [RFC 2328 §3.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-3): Stub areas (`E`-bit clearing and default summary injection)
- [RFC 2328 §C.2](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-C): ExternalRoutingCapability (the backbone cannot be a stub; no virtual links through stubs) and StubDefaultCost
- [RFC 2328 §12.4.3.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): Originating summary-LSAs into stub areas, StubDefaultCost
- [RFC 2328 §10.5–§10.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): Hello and DD checks on the `E`-bit
- [FRR `ospfd/ospf_packet.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_packet.c): `flog_warn` on an E-bit mismatch in a received Hello
- [FRR `ospfd/ospfd.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospfd.c): StubDefaultCost defaults to 1
<!-- only: srl -->
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): `area stub default-metric` default `1`
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): `area stub` and `summaries false`
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `area stub` and `area stub no-summary`
<!-- /only -->
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc1247.html), RFC 1247, July 1991: stub areas and the Options field in the Hello (Appendix F.1.1) (Going deeper: everywhere the E-bit is checked)
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, July 1991: BARRNet's first deployment led OSPF version 2 to add stub areas, for routers with insufficient memory (§6.2.2) (Introduction)

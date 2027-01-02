# ASBR redistribution, Type 4/5 LSAs, and E1 vs E2 metrics

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol for the inside of
one network: each router floods a description of its own links, and every router computes its
routes from the map they all share. The module's first lab, `ospf-adjacencies-hellos`, tells OSPF's
story, and the multi-area labs split that map into areas.

**The problem: routes from outside.** A network also needs routes it didn't learn from OSPF: static
routes, a connection to a provider, routes from another routing protocol. An Autonomous System
Boundary Router (ASBR) brings them in, a process called redistribution, and OSPF floods each one to
every normal area as an external Link-State Advertisement (LSA).

**Where it came from.** External routes were a large part of OSPF from the first networks that ran
it. In 1991 John Moy, who wrote the OSPF specification, expected external LSAs to make up most of a
router's database (Request for Comments (RFC) 1245 §3.3). BARRNet, the regional network for
Northern California, imported 1,816 of them, mostly routes of the national NSFNet backbone (RFC 1246
§6.2). The reading `ospf-reading-areas-external-and-stubs` tells what that cost, and how it led to
stub areas.

**Where this lab fits.** This is the first of three labs in the external routes, stub and
Not-So-Stubby Area (NSSA) series. It redistributes two static routes and follows them across the
areas. The next labs, `totally-stubby` and `nssa`, keep those external routes out of areas that
don't need them.

## Before you start

<!-- only: srl -->
- `ospf-multi-area-virtual-links`: what an Area Border Router (ABR) does, why each area has its own Link-State Database (LSDB), and how a Type 3 Summary-LSA carries a prefix and its cost into the next area, on SR Linux and FRRouting (FRR).
<!-- /only -->
<!-- only: frr -->
- `ospf-multi-area-virtual-links-frr`: what an Area Border Router (ABR) does, why each area has its own Link-State Database (LSDB), and how a Type 3 Summary-LSA carries a prefix and its cost into the next area.
<!-- /only -->

## Scenario

<!-- only: srl -->
Five routers span three normal Open Shortest Path First (OSPF) areas, and all adjacencies are `Full`:
<!-- /only -->
<!-- only: frr -->
Five routers, all running FRRouting (FRR), span three normal Open Shortest Path First (OSPF) areas, and all adjacencies are `Full`:
<!-- /only -->

<!-- only: srl -->
- Area 1: `r1–r2`, Nokia SR Linux.
<!-- /only -->
<!-- only: frr -->
- Area 1: `r1–r2`.
<!-- /only -->
- Area 0, the backbone: `r2–r3–r4`.
<!-- only: srl -->
- Area 2: `r4–r5`, FRR.
<!-- /only -->
<!-- only: frr -->
- Area 2: `r4–r5`.
<!-- /only -->

In Area 0, `r3` holds two static routes to networks outside OSPF: `203.0.113.0/24` and `198.51.100.0/24`. OSPF doesn't know about them yet. In this lab you redistribute them on `r3`, which makes `r3` an Autonomous System Boundary Router (ASBR). Then you inspect the Type 4 and Type 5 Link-State Advertisements (LSAs) this creates. Finally you compare how routers count the cost of an External Type 1 (E1) and an External Type 2 (E2) route.

| Node | Platform | Role | Loopback (Router ID) | Area(s) |
|------|----------|------|----------------------|---------|
<!-- only: srl -->
| `r1` | SR Linux | Area 1 internal | `10.255.0.1/32` | Area 1 |
| `r2` | SR Linux | ABR | `10.255.0.2/32` | Area 1 ↔ Area 0 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Area 1 internal | `10.255.0.1/32` | Area 1 |
| `r2` | FRR | ABR | `10.255.0.2/32` | Area 1 ↔ Area 0 |
<!-- /only -->
| `r3` | FRR | Area 0 ASBR | `10.255.0.3/32` | Area 0 (`203.0.113.0/24`, `198.51.100.0/24`) |
| `r4` | FRR | ABR | `10.255.0.4/32` | Area 0 ↔ Area 2 |
| `r5` | FRR | Area 2 internal | `10.255.0.5/32` | Area 2 |

## Concepts for this lab

For the full background on external routes, Type 4, 5 and 7 LSAs, and stub and Not-So-Stubby Area (NSSA) areas, read `ospf-reading-areas-external-and-stubs`. Everything this lab needs is taught here.

### ASBRs and Type 5 AS-External LSAs

**The problem.** OSPF only knows the routes its own routers advertise. Real networks also need routes learned *outside* OSPF: static routes, Border Gateway Protocol (BGP) prefixes, a partner's subnets.

**The answer.** A router copies those routes into OSPF. This is called **redistribution**, and it is opt-in. Until you configure `redistribute static`, `r3`'s two static routes stay in its own routing table. No other router hears of them.

A router that redistributes becomes an **ASBR**. It says so by setting the **`E`-bit** (`0x2`) in its Type 1 Router-LSA. That bit is how every router in Area 0 learns that `r3` is an ASBR. It sits next to two bits from earlier labs: the `B`-bit (`0x1`, "I am an ABR") and the `V`-bit (`0x4`, "I end a virtual link"). Two other OSPF fields are also called `E`: one in the Type 5 LSA (below) and one in the Hello options (next lab).

For each redistributed prefix, FRR originates one **Type 5 AS-External LSA** (Request for Comments (RFC) 2328 §12.4.4). With no route-map it uses metric `20` and type E2 (`DEFAULT_DEFAULT_METRIC` and `DEFAULT_METRIC_TYPE` in FRR's `ospf_lsa.h`). This lab's route-map sets metric `50` and picks the type per prefix.

**How far a Type 5 travels.** A Type 3 Summary-LSA stays inside one area, and each ABR originates its own. A Type 5 is different: it floods **unchanged** across every normal area of the autonomous system (AS). Everywhere it goes, it keeps `Advertising Router = 10.255.0.3` (`r3`).

That creates a puzzle for `r1` (Area 1) and `r5` (Area 2). They hear *"10.255.0.3 knows `203.0.113.0/24`"*. But `r3`'s Type 1 Router-LSA never left Area 0, so they have no idea where `10.255.0.3` is.

### Type 4 ASBR-Summary LSAs: a signpost to the ASBR

Each ABR (`r2` and `r4`) solves the puzzle with a **Type 4 ASBR-Summary LSA** (RFC 2328 §12.4.3). It sends it into its non-backbone area. The Type 4 is a signpost: *"I can reach ASBR `10.255.0.3` at cost `10`."*

`r5` then adds two costs to find the ASBR:

| Part of the path | Where `r5` learns it | Cost |
|---|---|---|
| `r5` to ABR `r4` | its own Area 2 map | `10` |
| `r4` to ASBR `r3` | `r4`'s Type 4 | `10` |
| **`r5` to ASBR `r3`** | the sum: the internal cost | **`20`** |

Step through `r5` working out where `10.255.0.3` is:

```show
title: A Type 5 names the ASBR; a Type 4 says how far it is
text: r5 in Area 2 receives r3's external LSA but has never seen r3's Router-LSA.
simplifies: One external LSA stands in for both; the Area 2 Shortest Path First (SPF) run that prices r4 is shown as its result.
tables:
  "r5: reaching ASBR 10.255.0.3":
    columns: [part, cost]
    rows: []
simulate:
  - caption: r3 sets the E-bit in its Router-LSA and floods a Type 5 for 203.0.113.0/24 with Advertising Router 10.255.0.3. That Router-LSA stays in Area 0.
    send: [{from: r3, to: r4, label: "Type 5 · Adv 10.255.0.3", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: AS-External 203.0.113.0, Adv Router: 10.255.0.3, Mask: 255.255.255.0, Metric type: E2, Metric: 50, Fwd Address: 0.0.0.0}, tag: [LSA, Adv Router], color: "#1c7ed6"}]
  - caption: r4 floods the Type 5 into Area 2 unchanged; its scope is the whole AS. r5 now holds an LSA naming a router it can't find in its Area 2 map.
    send: [{from: r4, to: r5, label: "Type 5 · Adv 10.255.0.3", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, LSA: AS-External 203.0.113.0, Adv Router: 10.255.0.3, Metric type: E2, Metric: 50}, tag: [Router ID, Adv Router], color: "#1c7ed6"}]
    ports: {r5:eth1: {text: "where is r3?", tone: warn}}
  - caption: r4, as ABR, also originates a Type 4 ASBR-Summary into Area 2, "I reach ASBR 10.255.0.3 at cost 10".
    send: [{from: r4, to: r5, label: "Type 4 · r3 at 10", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Area: 0.0.0.2, LSA: ASBR-Summary 10.255.0.3, Adv Router: 10.255.0.4, Metric: 10}, tag: [LSA, Metric], color: "#2b8a3e"}]
    tables: {"r5: reaching ASBR 10.255.0.3": {set: [[r4's Type 4 metric, "10"]]}}
  - caption: r5's own SPF says r4 is 10 away, so r5 reaches the ASBR at 10 + 10 = 20 via r4, and can now use r3's external routes.
    ports: {r5:eth1: {text: ASBR at 20, tone: ok}}
    tables: {"r5: reaching ASBR 10.255.0.3": {set: [[r5's cost to r4, "10"], [total internal cost, "20"]]}}
```

```mermaid
flowchart LR
  R3["r3 (ASBR, Area 0)"] -- "Type 5 (unchanged, Adv=r3)" --> R4["r4 (ABR)"]
  R4 -- "Type 5 (Adv=r3) + Type 4 (r3, cost 10)" --> R5["r5 (Area 2)"]
```

Here is what a Type 5 carries after the standard LSA header:

```figure
type: header
title: Type 5 AS-External LSA body, after the 20-byte LSA header
note: "Layout from RFC 2328 Appendix A.4.5."
fields:
  - {name: Network Mask, bits: 32, about: "Mask of the external destination"}
  - {name: E, bits: 1, highlight: true, about: "External metric type: 1 means E2 (cost outside OSPF only), 0 means E1"}
  - {name: TOS, bits: 7, value: 0, about: "Type of Service the following metric applies to; 0 in practice"}
  - {name: Metric, bits: 24, about: "Cost of the route as seen from the ASBR"}
  - {name: Forwarding Address, short: Forward Addr, bits: 32, highlight: true, about: "Where to send traffic; 0.0.0.0 means via the ASBR itself"}
  - {name: External Route Tag, short: Route Tag, bits: 32, about: "Free tag for policy; OSPF ignores it"}
```

### E1 vs E2: how the external cost is counted (RFC 2328 §16.4)

**The question.** Two ASBRs offer the same outside prefix. Which one should a router use? It depends on whether the distance *inside* OSPF matters. The ASBR decides, per route, by choosing the metric type:

- **E2, the default.** Routers compare **only the external metric**. The internal OSPF cost to the ASBR is kept, but only to break a tie between two E2 routes with the same external metric. In the Type 5 itself, this is its `E`-bit set to `1`.
- **E1.** Routers add the internal cost to the external metric: `total = cost_to_ASBR + ext_metric`. In the Type 5, the `E`-bit is `0`.

**E1 always beats E2**, whatever the numbers. The full order OSPF prefers is: intra-area routes (`O`), then inter-area routes (`O IA`), then E1, then E2.

**Why have two types?** RFC 2328 §2.3 says Type 1 metrics use the same units as OSPF interface cost, while Type 2 metrics are an order of magnitude larger, and any Type 2 metric counts as greater than the cost of any path inside the AS. Using Type 2 assumes that routing between autonomous systems is the major cost of a packet, so the distance inside yours can be ignored. It also avoids converting outside costs into OSPF costs ([RFC 2328 §2.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-2)).

With E2, every router picks the same exit: the one with the lowest external metric. With E1, each router picks the exit nearest to itself.

**An example.** `ASBR-A` is at internal cost `10` and advertises a prefix with external metric `50`. `ASBR-B` is at internal cost `40` and advertises the same prefix with external metric `49`.

- Under **E2**, `ASBR-B` wins (`49 < 50`), even though it is four times farther away inside OSPF.
- Under **E1**, `ASBR-A` totals `10 + 50 = 60` and `ASBR-B` totals `40 + 49 = 89`. Routers pick the closer exit, `ASBR-A`.

Step through that example, first as E2 and then as E1:

```show
title: E2 picks the smaller external metric; E1 picks the closer exit
text: r1 can leave via asbra (internal cost 10, external metric 50) or asbrb (internal cost 40, external metric 49).
simplifies: The example from the text, not this lab's topology; one prefix, advertised by both ASBRs.
stage:
  nodes:
    r1: {at: [40, 130], label: deciding}
    asbra: {at: [300, 30], label: "ASBR-A · ext 50"}
    asbrb: {at: [300, 230], label: "ASBR-B · ext 49"}
    isp: {at: [560, 130], label: outside OSPF}
  links: [{r1-asbra: cost 10}, {r1-asbrb: cost 40}, asbra-isp, asbrb-isp]
tables:
  "r1's choice":
    columns: [metric type, via ASBR-A, via ASBR-B, winner]
    rows: []
simulate:
  - caption: As E2, only the external metric counts. 49 beats 50, so r1 picks ASBR-B, four times farther away inside OSPF. The internal costs would only break a tie.
    tables: {"r1's choice": {set: [[E2, "50", "49", ASBR-B]]}}
    send: [{path: [r1, asbrb, isp], label: "E2 · via ASBR-B", color: "#e8590c"}]
  - caption: As E1, r1 adds its internal cost to each ASBR. ASBR-A totals 10 + 50 = 60 and ASBR-B totals 40 + 49 = 89, so r1 picks the closer exit, ASBR-A.
    tables: {"r1's choice": {set: [[E1, "60", "89", ASBR-A]]}}
    send: [{path: [r1, asbra, isp], label: "E1 · via ASBR-A", color: "#e8590c"}]
  - caption: If the same prefix came in as E1 via one ASBR and E2 via the other, the E1 route would win whatever the numbers, because E1 is always preferred to E2.
```

### Two more Type 5 fields: Forwarding Address and Route Tag

**Forwarding Address (FA).** It tells routers where to send the traffic:

- `0.0.0.0` means "send it to the ASBR itself", the `Advertising Router`.
- A non-zero address (you will see one in the NSSA lab) means "send it straight to this address". Routers must find that address through an OSPF intra-area or inter-area route. If they can't, they ignore the external route (RFC 2328 §16.4).

Why would an ASBR point traffic past itself? To save a hop on a shared Ethernet segment. Say `ASBR-A` learns an external route from a next-hop router on the same OSPF-enabled broadcast Local Area Network (LAN). `ASBR-A` sets the FA to that next hop's Internet Protocol (IP) address. Other OSPF routers on the LAN then forward straight to the next hop, instead of hair-pinning through `ASBR-A` (RFC 2328 §12.4.4).

Step through the hair-pin and how the Forwarding Address removes it:

```show
title: A Forwarding Address skips the ASBR hop
text: r1, ASBR-A and the external next hop nh all sit on one OSPF-enabled LAN. ASBR-A learned the external route via nh.
simplifies: One LAN and one external prefix; nh is a router that doesn't run OSPF.
stage:
  nodes:
    sw: {at: [300, 130], kind: switch, label: shared LAN}
    r1: {at: [40, 130], label: OSPF router}
    asbra: {at: [300, 0], label: ASBR-A}
    nh: {at: [560, 130], label: "next hop · 10.0.9.9"}
    ext: {at: [820, 130], label: external net}
  links: [r1-sw, asbra-sw, nh-sw, nh-ext]
simulate:
  - caption: With Forwarding Address 0.0.0.0, r1 forwards external traffic via the ASBR itself. ASBR-A then forwards it back across the same LAN with nh as next hop, a wasted hop.
    send: [{path: [r1, sw, asbra, sw, nh, ext], label: "FA 0.0.0.0", color: "#e8590c"}]
  - caption: ASBR-A instead sets the Forwarding Address to nh's address, 10.0.9.9, which sits on an OSPF-enabled LAN. r1 looks up 10.0.9.9 through OSPF and finds it directly attached.
    ports: {nh:sw: {text: FA 10.0.9.9, tone: ok}}
  - caption: r1 now forwards the traffic with nh as its next hop. ASBR-A only advertises the route; it no longer carries the traffic.
    send: [{path: [r1, sw, nh, ext], label: "FA 10.0.9.9", color: "#e8590c"}]
```

**External Route Tag.** A 32-bit label that OSPF itself ignores and carries unchanged in the Type 5. Other ASBRs can match on it to recognize and filter redistributed prefixes, for example to stop a route going BGP to OSPF and back into BGP in a loop.

**Leave the Forwarding Address at zero whenever possible.** Looking up a real address makes every route calculation more expensive ([RFC 1247 Appendix F.1.3](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.1.3)).

<details class="deeper"><summary>Going deeper: both fields have a history</summary>

**Both fields have a history.** The first version of OSPF had no Forwarding Address, so traffic for an outside router on a shared LAN took an extra hop through the ASBR. Version 2 added the field in 1991 ([RFC 1247 Appendix F.1.3](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.1.3)).

The tag was in use by then too. A science network run by the National Aeronautics and Space Administration put the number of the autonomous system a route was learned from in it, so that a router on the far side could decide which routes to pass on ([RFC 1246 §6.1.1](https://www.rfc-editor.org/rfc/rfc1246.html#section-6.1.1)).

</details>

## Redistribute r3's static routes as E1 and E2

Here is a real Type 4 and Type 5 pair from `r5`'s database once `r3` redistributes its static routes:

```text
# Type 4 ASBR-Summary (originated by ABR r4 into Area 2):
  Link State ID: 10.255.0.3 | Advertising Router: 10.255.0.4 | Metric: 10

# Type 5 AS-External (originated by ASBR r3, flooded unchanged):
  Link State ID: 198.51.100.0 | Advertising Router: 10.255.0.3 | Metric Type: 1 | Metric: 50 | FA: 0.0.0.0
```

**Predict.** `r1` and `r5` are each at internal OSPF cost `20` from `r3`. When `r3` redistributes `203.0.113.0/24` as **E2 metric 50** and `198.51.100.0/24` as **E1 metric 50**, what total metrics will `r1` and `r5` compute for each prefix?

**Task 1.** On `r3`, redistribute `203.0.113.0/24` as **E2** (`metric 50`) and `198.51.100.0/24` as **E1** (`metric 50`) using a route-map:

```on:r3
configure terminal
ip prefix-list EXT_E2 seq 10 permit 203.0.113.0/24
ip prefix-list EXT_E1 seq 10 permit 198.51.100.0/24
!
route-map REDIST_STATIC permit 10
 match ip address prefix-list EXT_E2
 set metric-type type-2
 set metric 50
exit
route-map REDIST_STATIC permit 20
 match ip address prefix-list EXT_E1
 set metric-type type-1
 set metric 50
exit
router ospf
 redistribute static route-map REDIST_STATIC
exit
end
```

<!-- only: srl -->
Inspect the Type 4 and Type 5 LSAs and computed metrics on `r1` (SR Linux) and `r5` (FRR):
<!-- /only -->
<!-- only: frr -->
Inspect the Type 4 and Type 5 LSAs and computed metrics on `r1` and `r5`:
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default protocols ospf database
show network-instance default route-table ipv4-unicast prefix 203.0.113.0/24
show network-instance default route-table ipv4-unicast prefix 198.51.100.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf database
show ip route 203.0.113.0/24
show ip route 198.51.100.0/24
```
<!-- /only -->

```on:r5
show ip ospf database asbr-summary
show ip ospf database external
show ip ospf route
```

```vendors
ios-xe:
  cmd: show ip ospf database external
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
sros:
  cmd: show router ospf database type external
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Look at `r5`'s OSPF routing table:

```text
============ OSPF router routing table =============
R    10.255.0.3         IA [20] area: 0.0.0.2, ASBR
                           via 10.0.4.0, eth1

============ OSPF external routing table ===========
N E1 198.51.100.0/24       [70] tag: 0
                           via 10.0.4.0, eth1
N E2 203.0.113.0/24        [20/50] tag: 0
                           via 10.0.4.0, eth1
```

**How to read it.** The `OSPF router routing table` section lists `R 10.255.0.3 IA [20] ... ASBR`. That is the inter-area internal cost, `20`, to reach ASBR `r3`, learned from the Type 4. Under `OSPF external routing table`:

- `N E1` shows one combined total, `[70]` (`20 + 50`).
- `N E2` shows `[internal/external]` = `[20/50]`. You see both the tie-breaking internal cost and the external metric, alongside `tag: 0`.

<!-- only: srl -->
On SR Linux, `show network-instance default route-table ipv4-unicast prefix <prefix>` shows `Pref 150` (`external-preference`) and the winning metric.

Step through the lookups `r5` makes, from the two Type 5s to the routes it installs:

```show
title: From an external LSA to a route, one lookup at a time
text: r5 (Area 2) after Task 1. The arrows are the lookups r5 makes in its own database.
simplifies: Only the LSAs and routes for r3's two external prefixes; r4's Router-LSA and the Area 2 SPF run that prices r4 at 10 are left out.
scene:
  type: table
  from: "ospf-external-stub-nssa-asbr-external, r5 after Task 1 (README output)"
  refs: {"r5: external routes (Type 5)": {ASBR: "r5: way to the ASBR (Type 4)"}}
tables:
  "r5: external routes (Type 5)":
    columns: [prefix, ASBR, metric type, metric]
    rows:
      - [198.51.100.0/24, 10.255.0.3, E1, "50"]
      - [203.0.113.0/24, 10.255.0.3, E2, "50"]
  "r5: way to the ASBR (Type 4)":
    columns: [ASBR, sent by ABR, cost from the ABR]
    rows:
      - [10.255.0.3, 10.255.0.4 (r4), "10"]
  "r5: routing table":
    columns: [route, cost, next hop]
    rows: []
simulate:
  - caption: "Both external LSAs name 10.255.0.3, the ASBR r3, as the router that advertises them. r5 has never seen r3's own Router-LSA, which stays in Area 0, so it can't price that router by itself."
    mark: {"r5: external routes (Type 5)": {198.51.100.0/24: {ASBR: warn}, 203.0.113.0/24: {ASBR: warn}}}
  - caption: "The Type 4 from r4, the ABR, is the signpost: ASBR 10.255.0.3 is 10 away from r4. r5 follows the arrow from each external LSA to it."
    mark: {"r5: way to the ASBR (Type 4)": {10.255.0.3: ok}}
  - caption: "r5's own map prices r4 at 10, so the ASBR is 10 + 10 = 20 away, through r4 at 10.0.4.0. show ip ospf route lists it as R 10.255.0.3 IA [20], ASBR."
    tables: {"r5: routing table": {set: [[ASBR 10.255.0.3, "20 (inter-area)", 10.0.4.0 (r4)]]}}
    mark: {"r5: routing table": {ASBR 10.255.0.3: ok}}
  - caption: "E1 adds the inside cost: 20 to the ASBR plus the external 50 is 70, printed as N E1 198.51.100.0/24 [70]."
    tables: {"r5: routing table": {set: [[198.51.100.0/24, "70 (E1: 20 + 50)", 10.0.4.0 (r4)]]}}
    mark: {"r5: routing table": {198.51.100.0/24: ok}}
  - caption: "E2 compares only the external 50. FRR prints both numbers, [20/50]: the 20 inside only breaks a tie between two E2 routes."
    tables: {"r5: routing table": {set: [[203.0.113.0/24, "20/50 (E2)", 10.0.4.0 (r4)]]}}
    mark: {"r5: routing table": {203.0.113.0/24: ok}}
```
<!-- /only -->
<!-- only: frr -->
In `show ip route <prefix>`, both kinds appear as `Known via "ospf", distance 110`. FRR keeps one administrative distance for every OSPF route unless you set `distance ospf external`. Inside OSPF itself, it orders E1 ahead of E2.
<!-- /only -->

### What happened

`r3` flooded both Type 5 LSAs (`FA: 0.0.0.0`) unchanged across all three areas. ABRs `r2` and `r4` each originated a Type 4 ASBR-Summary LSA pointing to `10.255.0.3`. `r1` and `r5` found `10.255.0.3` at internal cost `20`, so they computed:

| Router | E1 `198.51.100.0/24` | E2 `203.0.113.0/24` |
|---|---|---|
| `r1`, `r5` (cost `20` to `r3`) | **`70`** (`50 + 20`) | **`50`** |
| `r2` (cost `10`, one hop closer) | `60` | `50` |


Step through how both external routes reached `r1` and `r5`, and how each added up its metric:

<!-- only: srl -->
```show
title: "AS-wide Type 5 flooding and per-area Type 4 ASBR-Summary origination"
text: "Live mode captures LS Updates on r2:e1-2 during Task 1. Simulate steps through r3's two Type 5 LSAs crossing all three areas, the Type 4 LSAs the ABRs add, and the sums r1 and r5 work out."
live: {link: "r2:e1-2", filter: "proto 89", match: "LS Update", label: "Type 5 LSU", color: "#2b8a3e"}
tables:
  "r1 and r5: external routes":
    columns: [prefix, type, metric]
    rows:
      - [198.51.100.0/24, E1, "–"]
      - [203.0.113.0/24, E2, "–"]
simulate:
  - caption: "r3 redistributes its two static routes and becomes an ASBR. It floods two Type 5 AS-External LSAs into Area 0: 203.0.113.0/24 as E2 and 198.51.100.0/24 as E1, both metric 50, Advertising Router 10.255.0.3, Forwarding Address 0.0.0.0."
    send:
      - {from: r3, to: r2, label: "Type 5 (E1/E2, Adv=r3, FA=0.0.0.0)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSAs: "203.0.113.0 E2 50, 198.51.100.0 E1 50", Adv Router: 10.255.0.3, Fwd Address: 0.0.0.0}, tag: [Adv Router, Fwd Address]}
      - {from: r3, to: r4, label: "Type 5 (E1/E2, Adv=r3, FA=0.0.0.0)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSAs: "203.0.113.0 E2 50, 198.51.100.0 E1 50", Adv Router: 10.255.0.3, Fwd Address: 0.0.0.0}, tag: [Adv Router, Fwd Address]}
  - caption: "Type 5 LSAs flood AS-wide, so ABRs r2 and r4 pass them into Areas 1 and 2 unchanged, still naming r3. r3's Router-LSA stays in Area 0, so each ABR adds a Type 4 ASBR-Summary: 'I reach ASBR 10.255.0.3 at cost 10'."
    send:
      - {from: r2, to: r1, label: "Type 5 (unchanged) + Type 4 (r3)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSAs: "Type 5 ×2 (Adv 10.255.0.3), Type 4", ASBR-Summary: 10.255.0.3 at 10, Adv Router: 10.255.0.2}, tag: [LSAs, ASBR-Summary]}
      - {from: r4, to: r5, label: "Type 5 (unchanged) + Type 4 (r3)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Area: 0.0.0.2, LSAs: "Type 5 ×2 (Adv 10.255.0.3), Type 4", ASBR-Summary: 10.255.0.3 at 10, Adv Router: 10.255.0.4}, tag: [LSAs, ASBR-Summary]}
  - caption: "r1 and r5 each reach their ABR at cost 10, plus the Type 4's 10, so ASBR r3 is 20 away. E1 adds that to the external metric: 20 + 50 = 70. E2 uses the external metric alone, 50, and keeps the 20 only to break ties."
    tables: {"r1 and r5: external routes": {set: [[198.51.100.0/24, E1, "70"], [203.0.113.0/24, E2, "50 (internal 20)"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "AS-wide Type 5 flooding and per-area Type 4 ASBR-Summary origination"
text: "Live mode captures LS Updates on r2:eth2 during Task 1. Simulate steps through r3's two Type 5 LSAs crossing all three areas, the Type 4 LSAs the ABRs add, and the sums r1 and r5 work out."
live: {link: "r2:eth2", filter: "proto 89", match: "LS Update", label: "Type 5 LSU", color: "#2b8a3e"}
tables:
  "r1 and r5: external routes":
    columns: [prefix, type, metric]
    rows:
      - [198.51.100.0/24, E1, "–"]
      - [203.0.113.0/24, E2, "–"]
simulate:
  - caption: "r3 redistributes its two static routes and becomes an ASBR. It floods two Type 5 AS-External LSAs into Area 0: 203.0.113.0/24 as E2 and 198.51.100.0/24 as E1, both metric 50, Advertising Router 10.255.0.3, Forwarding Address 0.0.0.0."
    send:
      - {from: r3, to: r2, label: "Type 5 (E1/E2, Adv=r3, FA=0.0.0.0)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSAs: "203.0.113.0 E2 50, 198.51.100.0 E1 50", Adv Router: 10.255.0.3, Fwd Address: 0.0.0.0}, tag: [Adv Router, Fwd Address]}
      - {from: r3, to: r4, label: "Type 5 (E1/E2, Adv=r3, FA=0.0.0.0)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSAs: "203.0.113.0 E2 50, 198.51.100.0 E1 50", Adv Router: 10.255.0.3, Fwd Address: 0.0.0.0}, tag: [Adv Router, Fwd Address]}
  - caption: "Type 5 LSAs flood AS-wide, so ABRs r2 and r4 pass them into Areas 1 and 2 unchanged, still naming r3. r3's Router-LSA stays in Area 0, so each ABR adds a Type 4 ASBR-Summary: 'I reach ASBR 10.255.0.3 at cost 10'."
    send:
      - {from: r2, to: r1, label: "Type 5 (unchanged) + Type 4 (r3)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSAs: "Type 5 ×2 (Adv 10.255.0.3), Type 4", ASBR-Summary: 10.255.0.3 at 10, Adv Router: 10.255.0.2}, tag: [LSAs, ASBR-Summary]}
      - {from: r4, to: r5, label: "Type 5 (unchanged) + Type 4 (r3)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Area: 0.0.0.2, LSAs: "Type 5 ×2 (Adv 10.255.0.3), Type 4", ASBR-Summary: 10.255.0.3 at 10, Adv Router: 10.255.0.4}, tag: [LSAs, ASBR-Summary]}
  - caption: "r1 and r5 each reach their ABR at cost 10, plus the Type 4's 10, so ASBR r3 is 20 away. E1 adds that to the external metric: 20 + 50 = 70. E2 uses the external metric alone, 50, and keeps the 20 only to break ties."
    tables: {"r1 and r5: external routes": {set: [[198.51.100.0/24, E1, "70"], [203.0.113.0/24, E2, "50 (internal 20)"]]}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: Type 4 and Type 5 byte layouts</summary>

Both are small fixed-size LSAs. How many a network can carry depends on its routers' memory and processors.

| LSA | Link State ID | Body after the 20-byte header | Total |
|-----|---------------|-------------------------------|-------|
| Type 4 ASBR-Summary | the ASBR's Router ID (`10.255.0.3`) | Network Mask (4 bytes, always `0.0.0.0`), 1 zero byte, 24-bit metric (4 bytes) | 28 bytes |
| Type 5 AS-External | the external network (`203.0.113.0`) | Network Mask (4), E-bit + 7-bit Type of Service (TOS) + 24-bit metric (4), Forwarding Address (4), External Route Tag (4) | 36 bytes |

TOS is a per-service metric field from early OSPF; this lab leaves it at `0`.

Every Type 5 is stored once per router in the whole AS, not once per area, and its originator refreshes it every 30 minutes (LSRefreshTime). So 10,000 redistributed BGP prefixes mean 360 kilobytes of raw LSA bytes on every router in every normal area (36 × 10,000), plus a refresh flood of 10,000 LSAs every half hour. How much memory and processor time that really costs depends on the platform and the implementation's per-LSA overhead.

Because the Link State ID is only the network address, two prefixes with the same address and different masks (`10.1.0.0/16` and `10.1.0.0/24`) would collide. RFC 2328 Appendix E solves this by setting host bits in the Link State ID of one of them (`10.1.0.255` for the `/24`); you may see such odd IDs in a large external database.

</details>

<details class="deeper"><summary>Going deeper: how a router computes an external route (RFC 2328 §16.4)</summary>

After the intra-area and inter-area routes are known, each router walks every Type 5 LSA in its database:

1. Skip it if its metric is LSInfinity (`0xFFFFFF`) or its age is MaxAge, or if this router originated it.
2. Find the ASBR: look up the Advertising Router in the router routing table (from a Router-LSA in a shared area, or a Type 4). No entry means the LSA is ignored, which is exactly why Area 2 needs `r4`'s Type 4.
3. If the Forwarding Address is non-zero, look it up instead; it must match an intra-area or inter-area route, or the LSA is ignored. Call the cost to the ASBR or Forwarding Address `X` and the LSA's metric `Y`.
4. E1 costs `X + Y`. E2 costs `Y`, with `X` kept as a tie-breaker.
5. Compare with any route already found: intra-area and inter-area routes always win; then E1 beats E2; then the lower cost; for E2 with equal `Y`, the lower `X`. Still equal means equal-cost paths, both installed.

When several paths lead to the same ASBR, §16.4.1 prefers paths through non-backbone areas over Area 0. RFC 1583, the older OSPF version, didn't, and mixing the two rules in one network can create loops, so `compatible rfc1583` must be set the same on every router. FRR leaves it off by default.

</details>

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: SR Linux vs FRR external route preference</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: external route preference across implementations</summary>
<!-- /only -->

<!-- only: srl -->
SR Linux 25.10 installs OSPF Type 5/7 external routes at `external-preference` **`150`** (versus `10` for internal OSPF). FRR 10.4 assigns administrative distance **`110`** to all OSPF routes and orders them inside OSPF by path type: intra-area (`O`), then inter-area (`O IA`), then type 1 externals, then type 2 externals.
<!-- /only -->
<!-- only: frr -->
FRR 10.4 assigns administrative distance **`110`** to all OSPF routes and orders them inside OSPF by path type (RFC 2328 §11): intra-area (`O`), then inter-area (`O IA`), then type 1 externals, then type 2 externals.
<!-- /only -->

<!-- only: srl -->
NSSA routes (`N1`, `N2`, next lab) share the tiers of `E1` and `E2`: an `N1` and an `E1` for the same prefix are compared by cost, and RFC 3101 §2.5 breaks an exact tie. `distance ospf external <n>` under `router ospf` gives externals their own distance.
<!-- /only -->
<!-- only: frr -->
NSSA routes (`N1`, `N2`, next lab) share the tiers of `E1` and `E2`: an `N1` and an `E1` for the same prefix are compared by cost, and RFC 3101 §2.5 breaks an exact tie. `distance ospf external <n>` under `router ospf` can give externals their own distance. Other implementations set it apart by default (Nokia uses preference `10` for internal OSPF and `150` for externals), which matters when the same prefix also arrives by another protocol.
<!-- /only -->

</details>

```quiz
question: "`r5` shows E2 `203.0.113.0/24` as `[20/50]`. What does each number mean?"
choices:
  - text: "20 is the internal cost to ASBR r3, kept as a tie-breaker; 50 is the external metric used to compare routes"
    correct: true
    why: "An E2 route is compared on its external metric alone; the internal cost only decides between two E2 routes with the same external metric."
  - text: "20 is the external metric and 50 the internal cost"
    why: "It's the other way round: r5 is 20 away from r3 inside OSPF, and r3 set metric 50 at redistribution."
  - text: "The route costs 70 in total, shown in two parts"
    why: "That's how E1 works. An E2 route's cost is just 50; the 20 is never added."
```

```quiz
question: "`r2` is one hop (cost 10) from `r3`. What does it compute for E1 `198.51.100.0/24`, metric 50?"
choices:
  - text: "50, the same as everyone"
    why: "That would be E2. E1 adds each router's own internal cost to the ASBR."
  - text: "60"
    correct: true
    why: "E1 total = internal cost to the ASBR (10) + external metric (50). r1 and r5, at 20, compute 70."
  - text: "70, the same as r1 and r5"
    why: "E1 depends on where you stand. r2 is closer to r3 than r1 or r5, so its total is lower."
```

```quiz
question: "Why does ABR `r4` originate a Type 4 ASBR-Summary into Area 2, but not into Area 0?"
choices:
  - text: "Routers in Area 0 already have r3's Router-LSA, so they know where the ASBR is"
    correct: true
    why: "r3 is in Area 0. Only areas that can't see its Router-LSA need a Type 4 signpost to it."
  - text: "Area 0 doesn't accept Type 4 LSAs"
    why: "Area 0 does carry Type 4s when the ASBR sits in another area. Here it doesn't need one."
  - text: "Only r2 is allowed to send Type 4s into Area 0"
    why: "Any ABR may. Neither does here, because the ASBR is in Area 0 itself."
```

## Summary

- OSPF learns outside routes only when a router redistributes them. That router becomes an Autonomous System Boundary
  Router (ASBR) and says so with the E-bit in its Router-LSA.
- Each outside prefix travels in one Type 5 LSA, which floods unchanged through every normal area.
- Routers in other areas can't see the ASBR's own Router-LSA, so each ABR adds a Type 4 LSA: its cost to reach the ASBR.
- An E2 route is compared on the external metric alone, with the internal cost only as a tie-breaker. An E1 route adds
  the internal cost to the external metric.
- OSPF checks the route type before any metric: intra-area, then inter-area, then E1, then E2.
- A Forwarding Address of 0.0.0.0 sends traffic to the ASBR. Any other address must be reachable through an OSPF
  internal route, or the external route is ignored.
- You redistributed two static routes on r3. From r1 and r5, both at cost 20 from r3, the E1 route cost 70 and the E2
  route cost 50.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Redistribution | Copying routes learned outside OSPF into OSPF; it is opt-in | ASBRs and Type 5 AS-External LSAs |
| ASBR | A router that redistributes outside routes into OSPF | ASBRs and Type 5 AS-External LSAs |
| E-bit (Router-LSA) | The flag by which a router says that it is an ASBR | ASBRs and Type 5 AS-External LSAs |
| AS-External LSA (Type 5) | One outside prefix, flooded unchanged through every normal area | ASBRs and Type 5 AS-External LSAs |
| ASBR-Summary LSA (Type 4) | An ABR's statement of its cost to reach an ASBR | Type 4 ASBR-Summary LSAs: a signpost to the ASBR |
| Internal cost | The OSPF cost from a router to the ASBR | Type 4 ASBR-Summary LSAs: a signpost to the ASBR |
| E1 | A route whose total is the internal cost plus the external metric | E1 vs E2: how the external cost is counted (RFC 2328 §16.4) |
| E2 | The default type: only the external metric counts, and the internal cost breaks ties | E1 vs E2: how the external cost is counted (RFC 2328 §16.4) |
| Forwarding Address | Where to send traffic for the route; 0.0.0.0 means the ASBR itself | Two more Type 5 fields: Forwarding Address and Route Tag |
| External Route Tag | A 32-bit label that OSPF carries unchanged and other ASBRs can filter on | Two more Type 5 fields: Forwarding Address and Route Tag |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-external-stub-nssa-asbr-external
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-external-stub-nssa-asbr-external-frr
```
<!-- /only -->

## Security lens

- Unfiltered redistribution (`redistribute bgp` or `redistribute static` without a route-map) can inject thousands of external routes as Type 5 LSAs across the entire OSPF domain, exhausting router memory and causing global flapping.
- Because Type 5 LSAs flood unchanged across every normal area, a rogue ASBR in one corner can inject more-specific prefixes to hijack traffic domain-wide.
<!-- only: srl -->
- Notice it: `show ip ospf database external` (FRR) or `show network-instance default protocols ospf database` (SR Linux) shows every external prefix and its `Advertising Router`.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show ip ospf database external` shows every external prefix and its `Advertising Router`.
<!-- /only -->
- Stop it: always attach a strict prefix-list or route-map to `redistribute`. Use a database overflow limit where the implementation has one (RFC 1765; FRR 10.4 has none, so the route-map is your filter). Shield edge areas by making them stub areas or NSSAs (the next two labs).

## Further consideration

1. Even if an E1 route has total metric `500` and an E2 route has metric `10`, RFC 2328 §16.4 picks E1 unconditionally. What routing inconsistency would arise if routers compared E1 and E2 metrics directly?
2. Why might a network avoid OSPF redistribution altogether, keeping OSPF for infrastructure routes and carrying every external prefix in BGP? Think about what a Type 5 costs every router in every normal area.

## Reference

- [RFC 2328 §12.4.3–§12.4.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): Type 4 ASBR-Summary LSAs, Type 5 AS-External LSAs, and Forwarding Address
<!-- only: frr -->
- [Nokia SR Linux 25.10 YANG, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): external-preference defaults to 150, preference to 10
<!-- /only -->
- [FRRouting 10.4 Zebra documentation](https://docs.frrouting.org/en/stable-10.4/zebra.html): the administrative distance table (OSPF 110)
- [RFC 2328 §2.3 and §16.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): the two external metric types (§2.3), external route calculation and E1 vs E2 precedence (§16.4)
- [RFC 2328 Appendix A.4.5 and Appendix E](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): AS-External LSA format and Link State ID choice
- [RFC 3101 §2.5](https://www.rfc-editor.org/rfc/rfc3101.html#section-2.5): NSSA and external route tie-breaking
- [FRR `ospfd/ospf_lsa.h`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_lsa.h): default external metric 20, type 2
<!-- only: srl -->
- [Nokia SR Linux 25.10 YANG, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): `external-preference` defaults to 150, preference to 10; the external-db-overflow container
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): external-preference and OSPF database inspection
<!-- /only -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `redistribute`, `route-map` and `distance ospf`
- [RFC 2328 §11 and §16.4.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): path-type order and RFC 1583 compatibility
- [RFC 1765](https://www.rfc-editor.org/rfc/rfc1765.html): OSPF database overflow
- [FRR `ospfd/ospf_vty.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_vty.c): distance ospf, `compatible rfc1583` (no database-overflow command in 10.4)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2328.html), RFC 2328, April 1998: what Type 2 metrics assume (§2.3)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc1247.html), RFC 1247, July 1991: why the Forwarding Address was added, and why zero is preferred (Appendix F.1.3) (Going deeper: both fields have a history)
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, July 1991: how a United States space-science network used the external route tag (§6.1) (Going deeper: both fields have a history); BARRNet, the NSFNet regional network in Northern California, with 1,816 imported externals, mostly NSFNet routes (§6.2, §6.2.1) (Introduction)
- J. Moy, ["OSPF Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1245.html), RFC 1245, July 1991: most LSAs in the database expected to be external (§3.3) (Introduction)


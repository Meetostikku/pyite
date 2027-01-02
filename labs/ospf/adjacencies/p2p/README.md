# Point-to-point network type on transit links

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: each router
floods a description of its own links, and every router computes its routes from the map they all
share. The first lab of this series, `ospf-adjacencies-hellos`, tells OSPF's story, and
`ospf-adjacencies-dr-bdr` shows how a shared Local Area Network (LAN) elects a Designated Router
(DR) to speak for it.

**The problem: an election nobody needs.** Many links join just two routers: a cable between two
boxes, or a provider circuit. On such a link there is nobody to speak for, yet if OSPF treats it as a
shared network it still waits for an election and describes the link as a LAN of its own. The
**point-to-point** network type tells OSPF that only one neighbor can ever be on the other end.

**Where the two kinds of network are described.** John Moy's 1991 analysis of OSPF sets them side by side: routers joined by serial lines, and routers on multi-access networks such as Ethernet (Request for Comments (RFC) 1245, [§2.0](https://www.rfc-editor.org/rfc/rfc1245.html#section-2.0)).

**Where this lab fits.** This is the third of four labs in the adjacency series. It keeps the LAN from
`dr-bdr` and adds a direct cable between `r1` and `r2`. The last lab of the series, `mtu-exstart`,
finds a neighbor stuck before `Full`.

## Before you start

<!-- only: srl -->
- `ospf-adjacencies-dr-bdr`: why a broadcast network elects a Designated Router (DR) and a Backup Designated Router (BDR), how long the Wait Timer holds the election back, and the neighbor states from 2-Way to Full.
<!-- /only -->
<!-- only: frr -->
- `ospf-adjacencies-dr-bdr-frr`: why a broadcast network elects a Designated Router (DR) and a Backup Designated Router (BDR), how long the Wait Timer holds the election back, and the neighbor states from 2-Way to Full.
<!-- /only -->

## Scenario

<!-- only: srl -->
All four routers are now running Open Shortest Path First version 2 (OSPFv2) on the shared Area 0 Ethernet Local Area Network (LAN). `r1` (Nokia SR Linux) and `r2` (FRRouting (FRR)) also have a direct `/31` Ethernet cable (`10.0.1.0/31`) between them that is not yet in OSPF. In this lab you enable OSPF on that direct link as **point-to-point**, so both routers skip the DR election. Then you discover a surprise waiting in the next state.
<!-- /only -->
<!-- only: frr -->
All four routers are now running Open Shortest Path First version 2 (OSPFv2) on the shared Area 0 Ethernet Local Area Network (LAN). `r1` and `r2` (both FRRouting (FRR)) also have a direct `/31` Ethernet cable (`10.0.1.0/31`) between them that is not yet in OSPF. In this lab you enable OSPF on that direct link as **point-to-point**, so both routers skip the DR election. Then you discover a surprise waiting in the next state.
<!-- /only -->

| Node | Platform | Loopback (Router ID) | Direct P2P Interface |
|------|----------|----------------------|----------------------|
<!-- only: srl -->
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `e1-2` `10.0.1.0/31` → r2 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `eth2` `10.0.1.0/31` → r2 |
<!-- /only -->
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `eth2` `10.0.1.1/31` → r1 |
<!-- only: srl -->

```play
say: All four routers now run OSPF on the shared LAN. But r1 and r2 also have a direct cable between them, 10.0.1.0/31,
  that isn't in OSPF yet. This lesson puts that cable into OSPF as a point-to-point link, so the two routers skip
  the whole DR election. It explains what that changes, on the wire and in the map, and then it shows a surprise
  waiting in the next state.
focus:
- r1
- r2
view: topology
```
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
In `ospf-adjacencies-dr-bdr` you watched four routers elect a DR and BDR on the shared LAN. For the full overview of OSPF network types, read `ospf-reading-adjacencies-and-network-types`. This lab adds the **`point-to-point`** network type. It explains how that type changes the adjacency bring-up and how the link is drawn in the Link-State Advertisements (LSAs), and why every dedicated two-router transit link should use it.
<!-- /only -->
<!-- only: frr -->
In `ospf-adjacencies-dr-bdr-frr` you watched four routers elect a DR and BDR on the shared LAN. For the full overview of OSPF network types, read `ospf-reading-adjacencies-and-network-types`. This lab adds the **`point-to-point`** network type. It explains how that type changes the adjacency bring-up and how the link is drawn in the Link-State Advertisements (LSAs), and why every dedicated two-router transit link should use it.
<!-- /only -->

### Broadcast vs point-to-point on Ethernet

OSPF assumes an Ethernet interface could have many routers on it. So Ethernet interfaces default to network type **`broadcast`**, even when a cable connects just two routers on a `/31` subnet (Request for Comments (RFC) 3021). Leaving a two-router link as `broadcast` has three concrete costs:

- **Wait Timer delay:** when the first router comes up alone on a broadcast segment, it sits in `Waiting` for `40` seconds (`RouterDeadInterval`, RFC 2328 §9 and §9.1) before electing itself DR.
- **Extra LSA overhead:** the DR must originate a Type 2 Network-LSA for a segment with only two endpoints. That bloats the Link-State Database (LSDB) and adds an extra vertex, a pseudonode that stands for the link itself, to the Shortest Path First (SPF) calculation.
- **Network-mask strictness:** broadcast links reject Hellos whose Network Mask does not match (RFC 2328 §10.5). Point-to-point links skip the mask check.

Setting **`point-to-point`** on both ends tells OSPF there are only two routers on the wire. Both sides then:

- set `DR = 0.0.0.0` and `BDR = 0.0.0.0`, and skip the 40-second Wait Timer;
- still send their OSPF packets to multicast **`224.0.0.5` (AllSPFRouters)** (RFC 2328 §8.1). Only retransmissions go unicast to the neighbor (§13.6);
- move straight from `2-Way` to `ExStart`.

The interface itself skips the `Waiting`, `DR`, `Backup` and `DROther` states. It goes from `Down` straight to `Point-to-point` (RFC 2328 §9.3).

The map changes too. A point-to-point link needs no Type 2 Network-LSA at all. Instead, each router describes the link with two entries in its own Type 1 Router-LSA (RFC 2328 §12.4.1.1):

- a **Type 1 (point-to-point)** link. Its Link ID is the neighbor's Router ID, and its Link Data is the local interface Internet Protocol (IP) address;
- a **Type 3 (stub network)** link, carrying the interface's IP subnet and mask.

<details class="deeper"><summary>Going deeper: the four link types in a Router-LSA, worked for r1–r2</summary>

A Router-LSA (RFC 2328 §12.4.1, Appendix A.4.2) is a list of links. Each entry is 12 bytes: Link ID
(32 bits), Link Data (32 bits), Type (8 bits), number of extra type-of-service metrics (8 bits, 0 in this lab) and
Metric (16 bits). What Link ID and Link Data mean depends on the type:

| Type | Describes | Link ID | Link Data |
|---|---|---|---|
| 1 | point-to-point link to a router | neighbor's Router ID | own interface address (or ifIndex if unnumbered) |
| 2 | transit network (a LAN with a DR) | DR's interface address | own interface address |
| 3 | stub network (a subnet with no neighbors) | network address | subnet mask |
| 4 | virtual link | neighbor's Router ID | own interface address |

RFC 2328 §12.4.1.1 adds the type 1 entry only "if the neighboring router is fully adjacent", and the
type 3 entry as long as the interface is in state Point-to-Point, whatever the neighbor's state. So
right after Task 1, with the adjacency stuck in `ExStart`, `show ip ospf database router 10.255.0.1`
<!-- only: srl -->
on `r2` shows only the stub: `Net: 10.0.1.0`, `Network Mask: 255.255.255.254`, metric 16 (`r2`'s own
says the same with metric 10).
<!-- /only -->
<!-- only: frr -->
on `r2` shows only the stub: `Net: 10.0.1.0`, `Network Mask: 255.255.255.254`.
<!-- /only -->

<!-- only: srl -->
To see the rest we briefly set `r2`'s `eth2` maximum transmission unit (MTU) to 1400, the fix the
next lab teaches, and the adjacency went `Full/-`. Then `r1`'s Router-LSA described the cable with two
entries: type 1 (`another Router (point-to-point)`), Link ID `10.255.0.2`, Link Data `10.0.1.0`;
and type 3, Link ID `10.0.1.0`, Link Data `255.255.255.254`. `r2` mirrored them with `10.255.0.1`
and `10.0.1.1`.
<!-- /only -->
<!-- only: frr -->
To see the rest we
briefly set `r2`'s `eth2` maximum transmission unit (MTU) to 1400, the fix the next lab teaches, and
the adjacency went `Full/-`. Then `r1`'s Router-LSA described the cable with two entries: type 1
(`another Router (point-to-point)`), Link ID `10.255.0.2`, Link Data `10.0.1.0`; and type 3, Link
ID `10.0.1.0`, Link Data `255.255.255.254`. `r2` mirrored them with `10.255.0.1` and `10.0.1.1`.
<!-- /only -->

<!-- only: srl -->
SPF uses the type 1 entries to join the two routers (each must list the other) and
the type 3 entries to reach the `/31` itself.
<!-- /only -->
<!-- only: frr -->
SPF uses the type 1 entries to join the two routers (each must list the other) and the type 3
entries to reach the `/31` itself.
<!-- /only -->

Left as `broadcast`, the same cable would appear as one type 2 entry in each router (Link ID = the
DR's address on the `/31`), plus a Network-LSA from the DR listing both routers. Three LSAs and an
extra vertex instead of two LSAs, for exactly the same reachability.

</details>

<!-- only: srl -->
```play
say: OSPF assumes any Ethernet interface could have many routers on it, so Ethernet defaults to the broadcast
  network type, even on a cable with exactly two routers. That has three costs. A router that comes up
  alone sits listening, in the Waiting state, for 40 seconds before it elects itself DR. The DR originates a Network-LSA for
  a segment with only two ends, which adds an extra vertex to every shortest path calculation. And broadcast
  links reject a Hello whose network mask doesn't match. Set point-to-point on both ends, and OSPF knows
  there are only two routers on the wire. The DR and BDR are both 0.0.0.0, there's no Wait Timer, and
  the neighbor goes straight from two-way to exchange start (ExStart). Packets still go to 224.0.0.5; only retransmissions
  are sent unicast.
show: Broadcast versus point-to-point on r1–r2
card: [0, ~, 1, 2, ~, 3, ~, ~]
mark: [null, null, null, null, null, null, 0.0.0.0, null]
```

<!-- /only -->
```mermaid
flowchart LR
  subgraph Broadcast["Broadcast (3 vertices)"]
    direction LR
    B1["Router A"] --- N["Network-LSA<br/>(DR pseudonode)"] --- B2["Router B"]
  end
  subgraph P2P["Point-to-point (2 vertices)"]
    direction LR
    P1["Router A"] --- P2["Router B"]
  end
```
<!-- only: srl -->

```play
say: 'The map changes too. As a broadcast link, the cable becomes three vertices: router, the DR''s network vertex,
  router. As point-to-point it is just two: router to router. There''s no Network-LSA at all. Instead, each router
  describes the link in its own Router-LSA with two entries: a point-to-point link whose ID is the neighbor''s Router
  ID, and a stub network entry carrying the subnet.'
zoom: prev
mark: [null, Broadcast (3 vertices), Point-to-point (2 vertices), ~, null]
wait: 2
```
<!-- /only -->

Compare the same `r1`–`r2` /31 link as broadcast and as point-to-point:

<!-- only: srl -->
```play
show: next
focus:
- r1
- r2
say: Here is the same r1 to r2 cable both ways, counted in the database. As broadcast it takes two Router-LSAs
  and a Network-LSA, three vertices for SPF. As point-to-point it takes the two Router-LSAs only, and two vertices.
card: [2, 2, 4]
```

```show
title: Broadcast versus point-to-point on r1–r2
text: Same cable, same 10 s / 40 s timers. Watch the election and the LSAs each type produces.
simplifies: Hellos and waits are compressed into single steps; the MTU check at ExStart is assumed to pass.
tables:
  "LSAs describing r1–r2":
    columns: [network type, LSAs, SPF vertices]
    rows: []
simulate:
  - caption: As broadcast, r1 and r2 exchange Hellos and sit in Waiting for 40 seconds in case more routers appear on a link that can never have more.
    send:
      - {from: r1, to: r2, label: Hello, pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Mask: 255.255.255.254, Hello/Dead: 10/40 s, DR: 0.0.0.0, Neighbors: none}, tag: [DR], color: "#1c7ed6"}
      - {from: r2, to: r1, label: Hello, pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Mask: 255.255.255.254, Hello/Dead: 10/40 s, DR: 0.0.0.0, Neighbors: 10.255.0.1}, tag: [Neighbors], color: "#1c7ed6", at: 0.3}
    ports: {r1:e1-2: {text: Waiting 40 s, tone: warn}, r2:eth2: {text: Waiting 40 s, tone: warn}}
  - caption: Then r2 becomes DR and originates a Network-LSA, so SPF sees three vertices, r1, a pseudonode for the link and r2.
    ports: {r1:e1-2: {text: BDR, tone: info}, r2:eth2: {text: DR, tone: ok}}
    tables: {"LSAs describing r1–r2": {set: [[broadcast, "2 Router + 1 Network", "3"]]}}
  - caption: As point-to-point, both set DR and BDR to 0.0.0.0 and go from 2-Way straight to ExStart, with no wait.
    send:
      - {from: r1, to: r2, label: "Hello · DR 0.0.0.0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Hello/Dead: 10/40 s, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: 10.255.0.2}, tag: [DR, BDR], color: "#1c7ed6"}
      - {from: r2, to: r1, label: "Hello · seen r1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: 10.255.0.1}, tag: [Neighbors], color: "#1c7ed6", at: 0.3}
    ports: {r1:e1-2: {text: ExStart, tone: ok}, r2:eth2: {text: ExStart, tone: ok}}
  - caption: Each lists the link in its own Router-LSA, a point-to-point entry naming the other's Router ID plus a stub for 10.0.1.0/31. No Network-LSA, two vertices.
    tables: {"LSAs describing r1–r2": {set: [[point-to-point, "2 Router only", "2"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Broadcast versus point-to-point on r1–r2
text: Same cable, same 10 s / 40 s timers. Watch the election and the LSAs each type produces.
simplifies: Hellos and waits are compressed into single steps; the MTU check at ExStart is assumed to pass.
tables:
  "LSAs describing r1–r2":
    columns: [network type, LSAs, SPF vertices]
    rows: []
simulate:
  - caption: As broadcast, r1 and r2 exchange Hellos and sit in Waiting for 40 seconds in case more routers appear on a link that can never have more.
    send:
      - {from: r1, to: r2, label: Hello, pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Mask: 255.255.255.254, Hello/Dead: 10/40 s, DR: 0.0.0.0, Neighbors: none}, tag: [DR], color: "#1c7ed6"}
      - {from: r2, to: r1, label: Hello, pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Mask: 255.255.255.254, Hello/Dead: 10/40 s, DR: 0.0.0.0, Neighbors: 10.255.0.1}, tag: [Neighbors], color: "#1c7ed6", at: 0.3}
    ports: {r1:eth2: {text: Waiting 40 s, tone: warn}, r2:eth2: {text: Waiting 40 s, tone: warn}}
  - caption: Then r2 becomes DR and originates a Network-LSA, so SPF sees three vertices, r1, a pseudonode for the link and r2.
    ports: {r1:eth2: {text: BDR, tone: info}, r2:eth2: {text: DR, tone: ok}}
    tables: {"LSAs describing r1–r2": {set: [[broadcast, "2 Router + 1 Network", "3"]]}}
  - caption: As point-to-point, both set DR and BDR to 0.0.0.0 and go from 2-Way straight to ExStart, with no wait.
    send:
      - {from: r1, to: r2, label: "Hello · DR 0.0.0.0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Hello/Dead: 10/40 s, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: 10.255.0.2}, tag: [DR, BDR], color: "#1c7ed6"}
      - {from: r2, to: r1, label: "Hello · seen r1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: 10.255.0.1}, tag: [Neighbors], color: "#1c7ed6", at: 0.3}
    ports: {r1:eth2: {text: ExStart, tone: ok}, r2:eth2: {text: ExStart, tone: ok}}
  - caption: Each lists the link in its own Router-LSA, a point-to-point entry naming the other's Router ID plus a stub for 10.0.1.0/31. No Network-LSA, two vertices.
    tables: {"LSAs describing r1–r2": {set: [[point-to-point, "2 Router only", "2"]]}}
```
<!-- /only -->

**The two types match two kinds of network.** Routers joined by a serial line always become adjacent. Routers on a multi-access network such as Ethernet elect a DR, and become adjacent to it and its backup ([RFC 1245 §2.0](https://www.rfc-editor.org/rfc/rfc1245.html#section-2.0)). A serial line has exactly two ends, so there is nothing to elect. A cable between two Ethernet ports behaves like that serial line, but OSPF sees only an Ethernet port, so you have to tell it.

### Why both ends must match

<!-- only: srl -->
Be careful to configure **both** ends as `point-to-point`. The network type isn't a field in the Hello. `broadcast` and `point-to-point` also share the default `10 s` Hello and `40 s` Dead timers in FRR and SR Linux ([FRR docs](https://docs.frrouting.org/en/stable-10.4/ospfd.html), srl_nokia-ospf.yang). So a mismatched pair still hears each other's Hellos. What happens next depends on the two implementations, and we tried both mismatches on this cable. We matched the Maximum Transmission Unit (MTU) on both ends first, so the next lab's problem didn't get in the way:
<!-- /only -->
<!-- only: frr -->
Be careful to configure **both** ends as `point-to-point`. The network type isn't a field in the Hello. `broadcast` and `point-to-point` also share the default `10 s` Hello and `40 s` Dead timers in FRR and SR Linux ([FRR docs](https://docs.frrouting.org/en/stable-10.4/ospfd.html), srl_nokia-ospf.yang). So a mismatched pair still exchanges Hellos.
<!-- /only -->

<!-- only: srl -->
- **`r1` broadcast, `r2` point-to-point.** After 90 seconds `r1` had run its election and chosen `r2` as DR (`dr-id 10.255.0.2`: equal priorities, higher Router ID). It sat in `two-way` with `r2`, counting `bad-nbr-states 40`. `r2` sat in `ExStart/-`, resending its Database Description (DD) packet. `r2` never acts as DR, because a point-to-point interface doesn't elect one.
- **`r1` point-to-point, `r2` broadcast.** After 70 seconds `r2` had elected itself DR and showed `r1` only as `Init/DROther`. `r1` listed no neighbor on `ethernet-1/2.0` at all.
<!-- /only -->
<!-- only: frr -->
Between two FRR routers it goes further. We matched the Maximum Transmission Unit (MTU) on both ends, so the next lab's problem didn't get in the way. Then we set `r1`'s `eth2` back to `broadcast`. 75 seconds later both sides were **`Full`**: `r1` showed `r2` as `Full/DR`, and `r2` showed `r1` as `Full/-`.
<!-- /only -->

<!-- only: srl -->
Either way no adjacency formed, and `r2` reached `10.255.0.1` only across the LAN.
<!-- /only -->
<!-- only: frr -->
Yet the two routers describe incompatible graphs in the LSDB. `r1`, the broadcast side, ran its election after the Wait Timer and chose `r2` as DR (equal priorities, higher Router ID). So its Router-LSA lists a **Type 2 (transit network)** link to `Designated Router address: 10.0.1.1`. But `r2` is point-to-point and never acts as DR, so no Network-LSA for `10.0.1.1` exists at all. `r2`'s Router-LSA lists a **Type 1 (point-to-point)** link to `10.255.0.1` instead.
<!-- /only -->

<!-- only: srl -->
Other implementations can get further. If a mismatched pair does reach `Full`, the two routers describe incompatible graphs. The broadcast side advertises a **Type 2 (transit network)** link to the DR's Network-LSA. The point-to-point side advertises a **Type 1 (point-to-point)** link straight to the other router. SPF's two-way check (RFC 2328 §16.1, step 2(b): the vertex's LSA must link back) fails in both directions. So SPF uses **no** path across the link, while each router still reaches the link's own subnet through its stub or transit entry. Stuck or silently unused, the cure is the same: both ends the same type.
<!-- /only -->
<!-- only: frr -->
SPF's two-way check (RFC 2328 §16.1, step 2(b): the vertex's LSA must exist and link back) fails in both directions. `r1`'s transit link leads to a Network-LSA nobody originated, and `r2`'s point-to-point link finds no point-to-point link back in `r1`'s LSA.
<!-- /only -->

<!-- only: srl -->
```play
focus: []
say: 'Both ends must match. The network type isn''t a field in the Hello, and broadcast and point-to-point
  share the same 10 and 40 second timers, so a mismatched pair still hears each other. We tried both mismatches
  on this cable. With r1 broadcast and r2 point-to-point, r1 chose r2 as DR and sat in two-way, while
  r2 sat in exchange start, resending its Database Description packet. With r1 point-to-point and r2 broadcast,
  r2 elected itself DR and showed r1 only in Init, while r1 listed no neighbor at all. Either way, no
  adjacency formed. The cure is always the same: both ends the same type.'
show: next
view: card
card: [0, ~, ~, 1, 2]
```
<!-- /only -->
<!-- only: frr -->
Measured: `r2`'s route to `10.255.0.1` and `r1`'s to `10.255.0.2` both went only across the LAN (`via eth1`), never across the `Full` cable. SPF silently uses **no** path across the link. Each router still reaches the link's own subnet through its stub or transit entry. (In the SR Linux version of this lab, the same mismatch against SR Linux never got past `two-way` and `ExStart`. Implementations differ, but neither outcome uses the link.)
<!-- /only -->

<!-- only: srl -->
```show
title: Mismatched network types on r1–r2
text: Same 10 s / 40 s timers, so each side hears the other's Hellos; the network types decide what happens next.
simplifies: Results of our two runs on this cable, with the MTU matched first; other implementations can get further.
tables:
  "What each router showed":
    columns: [r1, r2, "r1's view of r2", "r2's view of r1", adjacency]
    rows: []
simulate:
  - caption: "r1 broadcast, r2 point-to-point. After 90 s r1 had elected r2 DR and sat in two-way with it. r2 sat in ExStart, resending its Database Description packet."
    tables: {"What each router showed": {set: [[broadcast, point-to-point, "two-way, r2 DR", "ExStart/-", none]]}}
  - caption: "r1 point-to-point, r2 broadcast. After 70 s r2 had elected itself DR and showed r1 only in Init. r1 listed no neighbor at all."
    tables: {"What each router showed": {set: [[point-to-point, broadcast, no entry, "Init/DROther", none]]}}
```

<!-- /only -->
<!-- only: frr -->
```show
title: Mismatched network types on r1–r2
text: Same 10 s / 40 s timers, so each side hears the other's Hellos; the network types decide what happens next.
simplifies: Results of our run on this cable, with the MTU matched first and r1's eth2 set back to broadcast.
tables:
  "What each router showed":
    columns: [r1, r2, "r1's view of r2", "r2's view of r1", routes across the cable]
    rows: []
simulate:
  - caption: "After 75 s both sides were Full: r1 showed r2 as Full/DR, r2 showed r1 as Full/-."
    tables: {"What each router showed": {set: [[broadcast, point-to-point, Full/DR, Full/-, "?"]]}}
  - caption: "r1's Router-LSA has a transit link to a DR whose Network-LSA nobody originates; r2's has a point-to-point link that r1's LSA never links back. SPF's two-way check fails both ways, so each router reaches the other only across the LAN."
    tables: {"What each router showed": {set: [[broadcast, point-to-point, Full/DR, Full/-, "none: via eth1"]]}}
```
<!-- /only -->

### Reading `show ip ospf neighbor` and `interface` on point-to-point links

<!-- only: srl -->
On a point-to-point link, FRR `show ip ospf neighbor` prints **`-`** for the DR/BDR role (for example `ExStart/-` or `Full/-`). `RXmtL` / `RqstL` / `DBsmL` report how many LSAs sit on the retransmission, request, and database-summary lists. In `show ip ospf interface eth2`, look for `Network Type POINTOPOINT`, `State Point-To-Point`, and `No backup designated router`.

On SR Linux, `show network-instance default protocols ospf neighbor` prints the state in lowercase (`exstart`, `full`). `show network-instance default protocols ospf interface` shows `PToP` in the `Oper` column (the `detail` view for `ethernet-1/2.0` prints `Oper State : point-to-point` and `IF Type : point-to-point`).

| Where to look | On a point-to-point link |
|---|---|
| FRR `show ip ospf neighbor` | `ExStart/-`, `Full/-` |
| FRR `show ip ospf interface eth2` | `Network Type POINTOPOINT`, `State Point-To-Point` |
| SR Linux `show network-instance default protocols ospf interface` | `PToP` in the `Oper` column |
<!-- /only -->
<!-- only: frr -->
On a point-to-point link, FRR `show ip ospf neighbor` prints **`-`** for the DR/BDR role (for example `ExStart/-` or `Full/-`). `RXmtL` / `RqstL` / `DBsmL` report how many LSAs sit on the retransmission, request, and database-summary lists. In `show ip ospf interface eth2`, look for `Network Type POINTOPOINT`, `State Point-To-Point`, and `No backup designated router`. On a `broadcast` link the same command would instead show `Network Type BROADCAST` and name a `Designated Router (ID)`. So these three lines are the quickest way to confirm both ends really changed type.
<!-- /only -->

<details class="deeper"><summary>Going deeper: point-to-point over Ethernet, and when it goes wrong</summary>

RFC 2328's point-to-point network type was written for serial lines, where only two routers can
exist. Running it over Ethernet is an assumption you make on the routers' behalf: the protocol
never checks it.

Hellos still go to a multicast address, so if a third OSPF router is ever plugged
into the same segment (a switch inserted for a migration, a mis-patched port), the interface hears
more than the one neighbor it was configured for. The RFC identifies a neighbor on a point-to-point
interface by its Router ID, not its source address (§10.5), and this lab did not test what each
implementation does with a third one. Use `point-to-point` only on links that are physically two-ended,
like the `/31` cable here.

The `/31` itself (RFC 3021) has no network or broadcast address: both of its two addresses are
hosts, `10.0.1.0` on `r1` and `10.0.1.1` on `r2`. OSPF doesn't care, because on a point-to-point
link the Network Mask in the Hello isn't checked. Unnumbered links go further and borrow the
loopback address; the Router-LSA then puts the interface index in Link Data instead of an address.

</details>

<!-- only: srl -->
```play
say: On a point-to-point link, FRR prints a dash for the role, like ExStart/- or Full/-. Its interface
  output says Network Type POINTOPOINT and State Point-To-Point. SR Linux shows PToP in the Oper column.
zoom: prev
mark:
- - ExStart/-
  - Full/-
- - Network Type POINTOPOINT
  - State Point-To-Point
- PToP
```

<!-- /only -->
## Turning the r1–r2 cable into a point-to-point link

The `/31` cable between `r1` and `r2` is not in OSPF yet. Here you add it as `point-to-point` on both ends, then time how fast the adjacency starts and see where it stops.

**Predict.** Concepts says that with `point-to-point` on both ends there is no election and no Wait Timer. So will `r1–r2` reach `Full` within a Hello interval or two? If not, in which state would you expect it to stop, and which check from the neighbor state machine could stop it there?

<!-- only: srl -->
```play
say: 'So with point-to-point on both ends, no election and no Wait Timer: will r1 and r2 reach Full within
  a Hello interval or two? And if not, where would they stop, and which check could stop them there? Pause
  and decide.'
show: "Point-to-point bring-up on r1–r2 (10.0.1.0/31)"
card: 0
think: 4
wait: 1
```
<!-- /only -->
<!-- only: frr -->
**Task 1.** Enable OSPFv2 Area `0.0.0.0` with network type **`point-to-point`** on both ends of `r1–r2` (`r1 eth2` and `r2 eth2`):
<!-- /only -->

<!-- only: srl -->
**Task 1.** Enable OSPFv2 Area `0.0.0.0` with network type **`point-to-point`** on both ends of `r1–r2` (`r1 ethernet-1/2.0` and `r2 eth2`):

```on:r1
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/2.0 interface-type point-to-point
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
interface eth2
 ip ospf area 0.0.0.0
 ip ospf network point-to-point
exit
end
```
<!-- /only -->

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     ip ospf 1 area 0
     ip ospf network point-to-point
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
junos:
  cmd: set protocols ospf area 0.0.0.0 interface ge-0/0/1.0 interface-type p2p
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/interface-edit-protocols-ospf.html
sros:
  cmd: /configure router "Base" ospf 0 area 0.0.0.0 interface "to-r2" interface-type point-to-point
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r2
configure terminal
interface eth2
 ip ospf area 0.0.0.0
 ip ospf network point-to-point
exit
end
```

<!-- only: srl -->
```play
solve: 1
check: true
focus:
- r1
- r2
say: 'Task 1. We put both ends of the cable into area 0 as point-to-point: ethernet-1/2.0 on r1, and eth2
  on r2. The solution is being applied on both routers now, and the checks confirm the network type at
  each end.'
zoom: prev
wait: 12
```

<!-- /only -->
Wait 10–15 seconds and check the new adjacency on `r1` and `r2`:

<!-- only: srl -->
```play
say: 'On r1, the SR Linux neighbor table lists r2 on ethernet-1/2.0. Look at the state: exstart.'
focus:
- r1
run: next
highlight:
- exstart
mark:
- - ethernet-1/2.0
  - exstart
- exstart
wait: 4
```

```on:r1
show network-instance default protocols ospf neighbor
```

```play
say: 'On r2 it''s the same: r1, at 10.0.1.0, in ExStart/-. The interface output shows the point-to-point type, and
  no backup designated router. The link skipped the election as designed, and then it stuck.'
focus:
- r2
run: next
highlight:
- ExStart/-
- Point-To-Point
- No backup designated router
mark:
- - 10.0.1.0
  - ExStart/-
- - POINTOPOINT
  - Point-To-Point
  - No backup designated router
- ExStart/-
wait: 5
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf neighbor
show ip ospf interface eth2
```
<!-- /only -->

```on:r2
show ip ospf neighbor
show ip ospf interface eth2
```

<!-- only: srl -->
Something is wrong: `r1–r2` (`10.0.1.0/31`) did **not** reach `Full` — both routers are stuck in **`exstart`** / **`ExStart/-`**!
<!-- /only -->
<!-- only: frr -->
Something is wrong: `r1–r2` (`10.0.1.0/31`) did **not** reach `Full` — both routers are stuck in **`ExStart/-`**!
<!-- /only -->

<!-- only: srl -->
```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1        1 ExStart/-       13.061s           37.130s 10.0.1.0        eth2:10.0.1.1                        0     0     0
```

A capture on `r2`'s `eth2` (filter `proto 89`) shows how fast it got there. `r1` committed first and sent Hellos with no neighbor listed. `r2`'s commit followed a second later:
<!-- /only -->
<!-- only: frr -->
A capture on `r2`'s `eth2` (filter `proto 89`) across both commits:
<!-- /only -->

| Time | From | Packet |
|---|---|---|
<!-- only: srl -->
| 14.0776 | `r2` | Hello, no neighbors listed |
| 14.0794 | `r1` | Hello, `Neighbor List: 10.255.0.2` |
| 14.0807 | `r2` | Database Description, `Init, More, Master`, `MTU: 1500` |
| 19.0808 | `r2` | the same Database Description again |
| 24.0814 | `r2` | and again |
| 24.0840 | `r1` | Database Description, `Init, More, Master`, `MTU: 1400` |
<!-- /only -->
<!-- only: frr -->
| 17.413 | `r1` | Hello, no neighbors listed |
| 17.733 | `r2` | Hello, no neighbors listed |
| 27.414 | `r1` | Hello, `Neighbor List` with `10.255.0.2` |
| 27.415 | `r2` | Database Description, `Init, More, Master`, `MTU: 1500` |
| 27.743 | `r2` | Hello, `Neighbor List` with `10.255.0.1` |
| 27.744 | `r1` | Database Description, `Init, More, Master`, `MTU: 1400` |
<!-- /only -->

<!-- only: srl -->
Three milliseconds from `r2`'s first Hello to its first Database Description: no Wait Timer, no election. Every packet went to `224.0.0.5`, and neither Hello carried a DR or BDR. `r2` resends its DD packet every 5 seconds, its `Retransmit 5` interval (`show ip ospf interface eth2`), because `r1` never answers it. And `r1`'s own DD packet says `MTU: 1400`: the IP MTU of `r1`'s `ethernet-1/2.0`, against `r2`'s 1500.
<!-- /only -->
<!-- only: frr -->
The first two Hellos crossed before either router had heard the other. So it took the next round, one Hello interval later, for each to see itself listed. Then each sent its first Database Description less than a millisecond after the other's Hello: no Wait Timer, no election, 10 seconds in all instead of 40 or more. Every packet went to `224.0.0.5`. The two MTU values, 1400 and 1500, are the next lab's problem.
<!-- /only -->

<!-- only: srl -->
```play
say: 'A capture on r2''s eth2 showed how fast it got there. r2''s first Hello listed no neighbors. Two milliseconds
  later r1''s Hello listed r2''s Router ID. One more millisecond, and r2 sent its first Database Description packet:
  three milliseconds from Hello to exchange start, with no Wait Timer and no election. Then r2 resent the same packet
  every 5 seconds, its retransmit interval, because r1 never answered. And when r1''s own Database Description packet
  showed up, it said MTU 1400, against r2''s 1500.'
zoom: prev
mark:
- null
- - '14.0776'
  - Hello, no neighbors listed
- - '14.0794'
  - 'Neighbor List: 10.255.0.2'
- - '14.0807'
  - 'MTU: 1500'
- - '19.0808'
  - '24.0814'
  - the same Database Description again
  - and again
- - '24.0840'
  - 'MTU: 1400'
  - 'MTU: 1500'
```
<!-- /only -->
<!-- only: frr -->
```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1        1 ExStart/-       5.754s            34.245s 10.0.1.0        eth2:10.0.1.1                        0     0     0
```
<!-- /only -->

### What happened

<!-- only: srl -->
Setting `point-to-point` worked as designed. `r2` reports `State Point-To-Point`, `No backup designated router`, and `-` for the neighbor role. Both routers skipped the Wait Timer and passed `2-Way` immediately. They stopped at the next gate in the neighbor state machine: **`ExStart`**, where OSPF checks the **Interface MTU**. You will diagnose and fix that in the next lab.
<!-- /only -->
<!-- only: frr -->
Setting `point-to-point` worked as designed. Both ends report `Network Type POINTOPOINT`, `State Point-To-Point`, `No backup designated router`, and `-` for the neighbor role. Both routers skipped the Wait Timer and passed `2-Way` immediately. They stopped at the next gate in the neighbor state machine: **`ExStart`**, where OSPF checks the **Interface MTU**. You will diagnose and fix that in the next lab.
<!-- /only -->

Step through the bring-up you just ran on `r1`–`r2`, and where it stopped:

<!-- only: srl -->
```play
show: next
focus:
- r1
- r2
say: So point-to-point worked exactly as designed. r1's first Hello named no DR and no BDR, because on a
  point-to-point link there is nobody to elect. r2's answer listed r1, and with no Wait Timer both went straight
  from two-way to exchange start. There they swapped empty Database Description packets, and r1's said MTU 1400
  against r2's 1500. They stopped at that gate, where OSPF checks the interface MTU, and the next lesson fixes it.
card: [0, 1, 2, 3]
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Point-to-point bring-up on r1–r2 (10.0.1.0/31)"
text: "Live mode on r1:eth2 shows the real Hellos and DB Description packets. Simulate steps through the point-to-point handshake: no DR election, no Wait Timer, straight to ExStart."
live: {link: "r1:eth2", filter: "proto 89", match: "Hello|DB Description", label: "OSPF P2P", color: "#1c7ed6"}
start:
  ports:
    r1:eth2: {text: "r2: Down", tone: muted}
    r2:eth2: {text: "r1: Down", tone: muted}
simulate:
  - caption: "r1's Hello on eth2 goes to destination address 224.0.0.5 with DR and BDR both 0.0.0.0: on a point-to-point link there is nobody to elect. It lists no neighbors yet, so r2 puts r1 in Init."
    send:
      - {from: r1, to: r2, label: "Hello (DR=0.0.0.0)", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Dst address: 224.0.0.5, Hello/Dead: 10/40 s, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: none}, tag: [DR, Neighbors]}
    ports: {r2:eth2: {text: "r1: Init", tone: info}}
  - caption: "r2's Hello lists 10.255.0.1, so r1 sees two-way talk. On a point-to-point link the two routers always form an adjacency, and there is no 40-second Wait Timer, so both go straight from 2-Way to ExStart."
    send:
      - {from: r2, to: r1, label: "Hello (nbr=[r1])", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Dst address: 224.0.0.5, Hello/Dead: 10/40 s, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: 10.255.0.1}, new: [Neighbors], tag: [Neighbors]}
    ports: {r1:eth2: {text: "r2: ExStart", tone: warn}, r2:eth2: {text: "r1: ExStart", tone: warn}}
  - caption: "Both send an empty DB Description with I, M and MS set to agree who leads the database swap. Look at the Interface MTU field: r1 says 1400, r2 says 1500. Neither side moves on to Exchange; the next lab finds out why."
    send:
      - {from: r1, to: r2, label: "DB Desc (MTU 1400)", color: "#2b8a3e", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Dst address: 224.0.0.5, Flags: I|M|MS, MTU: 1400}, tag: [Flags, MTU]}
      - {from: r2, to: r1, label: "DB Desc (MTU 1500)", color: "#2b8a3e", at: 0.4, pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Dst address: 224.0.0.5, Flags: I|M|MS, MTU: 1500}, tag: [Flags, MTU]}
```
<!-- /only -->

<!-- only: srl -->
```show
title: "Point-to-point bring-up on r1–r2 (10.0.1.0/31)"
text: "Live mode on r1:e1-2 shows the real Hellos and DB Description packets. Simulate steps through the point-to-point handshake: no DR election, no Wait Timer, straight to ExStart."
live: {link: "r1:e1-2", filter: "proto 89", match: "Hello|DB Description", label: "OSPF P2P", color: "#1c7ed6"}
start:
  ports:
    r1:e1-2: {text: "r2: Down", tone: muted}
    r2:eth2: {text: "r1: Down", tone: muted}
simulate:
  - caption: "r1's Hello on e1-2 goes to destination address 224.0.0.5 with DR and BDR both 0.0.0.0: on a point-to-point link there is nobody to elect. It lists no neighbors yet, so r2 puts r1 in Init."
    send:
      - {from: r1, to: r2, label: "Hello (DR=0.0.0.0)", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Dst address: 224.0.0.5, Hello/Dead: 10/40 s, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: none}, tag: [DR, Neighbors]}
    ports: {r2:eth2: {text: "r1: Init", tone: info}}
  - caption: "r2's Hello lists 10.255.0.1, so r1 sees two-way talk. On a point-to-point link the two routers always form an adjacency, and there is no 40-second Wait Timer, so both go straight from 2-Way to ExStart."
    send:
      - {from: r2, to: r1, label: "Hello (nbr=[r1])", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Dst address: 224.0.0.5, Hello/Dead: 10/40 s, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: 10.255.0.1}, new: [Neighbors], tag: [Neighbors]}
    ports: {r1:e1-2: {text: "r2: ExStart", tone: warn}, r2:eth2: {text: "r1: ExStart", tone: warn}}
  - caption: "Both send an empty DB Description with I, M and MS set to agree who leads the database swap. Look at the Interface MTU field: r1 says 1400, r2 says 1500. Neither side moves on to Exchange; the next lab finds out why."
    send:
      - {from: r1, to: r2, label: "DB Desc (MTU 1400)", color: "#2b8a3e", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Dst address: 224.0.0.5, Flags: I|M|MS, MTU: 1400}, tag: [Flags, MTU], bad: [MTU]}
      - {from: r2, to: r1, label: "DB Desc (MTU 1500)", color: "#2b8a3e", at: 0.4, pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Dst address: 224.0.0.5, Flags: I|M|MS, MTU: 1500}, tag: [Flags, MTU], bad: [MTU]}
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "What changes on `r1`–`r2` when both ends use `point-to-point` instead of `broadcast`?"
choices:
  - text: "Hellos go unicast to the neighbor's address"
    why: "On a point-to-point network OSPF still sends its packets with destination address `224.0.0.5` (AllSPFRouters)."
  - text: "There's no DR or BDR election and no 40-second Wait Timer"
    correct: true
    why: "With only two routers on the link there's nothing to elect, so both set DR and BDR to `0.0.0.0` and go straight from `2-Way` to `ExStart`."
  - text: "The Hello and Dead timers drop to 1 s and 4 s"
    why: "Both network types default to 10 s Hello and 40 s Dead on Ethernet. Only the election goes away."
  - text: "The DR originates a smaller Network-LSA for the link"
    why: "There is no DR, so there's no Network-LSA at all. Each router lists the link in its own Router-LSA instead."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "What changes on `r1`–`r2` when both ends use `point-to-point` instead of `broadcast`?"
choices:
  - text: "Hellos go unicast to the neighbor's address"
    why: "On a point-to-point network OSPF still sends its packets to the multicast address `224.0.0.5` (AllSPFRouters)."
  - text: "There's no DR or BDR election and no 40-second Wait Timer"
    correct: true
    why: "With only two routers on the link there's nothing to elect, so both set DR and BDR to `0.0.0.0` and go straight from `2-Way` to `ExStart`."
  - text: "The Hello and Dead timers drop to 1 s and 4 s"
    why: "Both network types default to 10 s Hello and 40 s Dead on Ethernet. Only the election goes away."
  - text: "The DR originates a smaller Network-LSA for the link"
    why: "There is no DR, so there's no Network-LSA at all. Each router lists the link in its own Router-LSA instead."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Suppose only `r2 eth2` were `point-to-point` and `r1` stayed `broadcast`. What would you see?"
choices:
  - text: "Hellos are dropped because the network types differ"
    why: "The network type isn't a Hello field. The timers match (10 s / 40 s on both), so the Hellos pass the check."
  - text: "They stay in `2-Way`, waiting for a DR"
    why: "The point-to-point side doesn't wait for a DR, and the broadcast side elects one after its Wait Timer, so the adjacency does form."
  - text: "`Full` on both, but no routes through the link"
    correct: true
    why: "The routers describe the link differently in their Router-LSAs (a transit network on one side, a point-to-point link on the other), so SPF's two-way check finds no matching pair and skips the link."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Suppose only `r2 eth2` were `point-to-point` and `r1` stayed `broadcast`. What would you see?"
choices:
  - text: "Hellos are dropped because the network types differ"
    why: "The network type isn't a Hello field. The timers match (10 s / 40 s on both), so the Hellos pass the check."
  - text: "They stay in `2-Way`, waiting for a DR"
    why: "`r1`, the broadcast side, does stop in `2-Way`, but it isn't waiting: it has already elected `r2`. And `r2`, the point-to-point side, holds no election and goes on to `ExStart`."
  - text: "No working path across the link: in this lab the adjacency stalls, and even where an implementation reaches `Full`, SPF can't use the link"
    correct: true
    why: "We measured it here: r1 stayed in two-way and r2 in ExStart. Had they reached Full, the Router-LSAs would describe the link differently (a transit network on one side, a point-to-point link on the other) and SPF's two-way check would skip it."
```

```quiz
question: "After Task 1, `r2` shows `r1` as `ExStart/-`. What does the `-` tell you?"
choices:
  - text: "The neighbor has no DR or BDR role, because the link is point-to-point"
    correct: true
    why: "FRR prints the neighbor's role after the slash. Point-to-point links elect no DR, so the role is `-`."
  - text: "The neighbor is down"
    why: "A down neighbor would drop out of the table. ExStart means the Hellos work and the database exchange has begun."
  - text: "The neighbor has priority 0"
    why: "Priority 0 on a broadcast link would show `DROther`. On point-to-point, priority isn't used at all."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "After Task 1, `r1` and `r2` sit in `ExStart/-`. What does the `-` tell you?"
choices:
  - text: "The neighbor has no DR or BDR role, because the link is point-to-point"
    correct: true
    why: "FRR prints the neighbor's role after the slash. Point-to-point links elect no DR, so the role is `-`."
  - text: "The neighbor is down"
    why: "A down neighbor would drop out of the table. ExStart means the Hellos work and the database exchange has begun."
  - text: "The neighbor has priority 0"
    why: "Priority 0 on a broadcast link would show `DROther`. On point-to-point, priority isn't used at all."
```
<!-- /only -->

## Summary

- OSPF treats every Ethernet interface as broadcast, even when a cable joins just two routers. That costs a DR
  election, a 40-second wait and an extra Network-LSA.
- With point-to-point on both ends there is no DR, no BDR and no Wait Timer. The neighbors go straight from 2-Way to
  ExStart.
- Hellos still go to the multicast address 224.0.0.5. Only retransmissions go directly to the neighbor.
- Each router describes the link with two entries in its own Router-LSA: a type 1 entry that names the neighbor and a
  type 3 entry for the subnet.
<!-- only: srl -->
- The Hello doesn't carry the network type, so a mismatch isn't refused at the Hello check. In this lab's tests no adjacency
  formed; where a mismatched pair does reach Full, SPF still uses no path across the link.
<!-- /only -->
<!-- only: frr -->
- The Hello doesn't carry the network type, so a mismatch isn't refused at the Hello check. Two FRR routers with different
  types reached Full, yet SPF used no path across the link.
<!-- /only -->
- The cure for a mismatch is the same type on both ends.
- You set point-to-point on both ends of the r1–r2 cable. The pair skipped the election and the wait, then stopped in
  ExStart, where OSPF checks the Interface MTU.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Network type | The interface setting that tells OSPF whether to expect many routers or just two | Broadcast vs point-to-point on Ethernet |
| Broadcast | The default type on Ethernet: elect a DR, and wait before doing so | Broadcast vs point-to-point on Ethernet |
| Point-to-point | The type for a link with exactly two routers: no election and no wait | Broadcast vs point-to-point on Ethernet |
| Wait Timer | The 40 seconds a broadcast interface listens before it elects itself DR | Broadcast vs point-to-point on Ethernet |
| Pseudonode | The extra vertex that stands for a broadcast link in the SPF calculation | Broadcast vs point-to-point on Ethernet |
| Point-to-point link entry (type 1) | A Router-LSA entry whose Link ID is the neighbor's Router ID | Broadcast vs point-to-point on Ethernet |
| Stub network entry (type 3) | A Router-LSA entry that carries the interface's subnet and mask | Broadcast vs point-to-point on Ethernet |
| Transit network entry (type 2) | A Router-LSA entry that points to the DR's Network-LSA | Why both ends must match |
| Two-way check | SPF's rule that the LSA at the other end must link back, or the link isn't used | Why both ends must match |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-adjacencies-p2p
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-adjacencies-p2p-frr
```
<!-- /only -->

## Security lens

- Point-to-point links shrink the attack surface compared to shared LANs because there is no switch fabric for a third host to plug into, and no DR election to hijack.
<!-- only: srl -->
- However, a misconfigured or tampered network type (one side `point-to-point`, the other `broadcast`) quietly takes the link out of service. In this lab the adjacency stalls. On implementations that do reach `Full`, monitoring sees a healthy adjacency while SPF installs no routes across the link.
- Notice it: `show ip ospf interface eth2` (FRR) or `show network-instance default protocols ospf interface detail` (SR Linux) shows the active network type; compare both ends.
<!-- /only -->
<!-- only: frr -->
- However, a misconfigured or tampered network type (one side `point-to-point`, the other `broadcast`) creates a silent black hole. Monitoring sees `Full` adjacencies while SPF installs no routes across the link.
- Notice it: `show ip ospf interface eth2` shows the active `Network Type`; compare both ends.
<!-- /only -->
- Stop it: enforce identical `point-to-point` configuration on both ends via automation/templates and authenticate OSPF packets even on dedicated transit cables.
<!-- only: srl -->

```play
say: 'Point-to-point links also shrink the attack surface: there''s no switch for a third host to plug into, and
  no election to hijack.'
focus:
- r1
- r2
show: Broadcast versus point-to-point on r1–r2
view: card
card: {still: 4}
mark: point-to-point
```

```play
say: 'But a mismatched network type quietly takes the link out of service, so enforce the same
  type at both ends with templates, and compare both ends when in doubt.'
focus: []
show: Mismatched network types on r1–r2
view: card
card: {still: 2}
mark: none
```

```play
say: 'Point-to-point on every two-router link: no election, no Wait Timer, no Network-LSA. The next lesson fixes
  that MTU. Now reset the lab and try it yourself with the workbook.'
focus:
- r1
- r2
show: Broadcast versus point-to-point on r1–r2
view: card
card: {still: 4}
mark: [[point-to-point, 2 Router only], ~, ~]
```
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. Some implementations let a `broadcast`/`point-to-point` mismatch reach `Full`. Explain at the Link-State Advertisement (LSA) level why neither router would install routes across the link even then.
<!-- /only -->
<!-- only: frr -->
1. Because `broadcast` and `point-to-point` share default `10 s / 40 s` timers, a mismatched pair still reaches `Full`. Explain at the Link-State Advertisement (LSA) level why neither router installs routes across the link.
<!-- /only -->
2. When a `/31` Ethernet transit link is left as `broadcast` instead of `point-to-point`, what concrete costs does it add to the Link-State Database (LSDB) and to failover time?

## Reference

- [RFC 2328 §8.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-8): Multicast `224.0.0.5` on point-to-point links
- [RFC 2328 §9 to §9.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-9): the Wait Timer (§9), interface states (§9.1), and the interface state machine (§9.3): point-to-point interfaces skip Waiting and the election
- [RFC 2328 §12.4.1.1 and Appendix A.4.2](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): Router-LSA link types and the entries for point-to-point links
- [RFC 2328 §16.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): SPF's two-way check
<!-- only: srl -->
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): the bring-up capture, the Router-LSAs in ExStart and in Full (with r2's MTU briefly set to 1400), and both network-type mismatches
<!-- /only -->
<!-- only: frr -->
- Live output from this lab (FRR 10.4.1): the bring-up capture, the Router-LSAs in ExStart and in Full (with r2's MTU briefly set to 1400), and the broadcast/point-to-point mismatch at Full with no route across the link
<!-- /only -->
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021.html): 31-bit prefixes on point-to-point links
<!-- only: srl -->
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `interface-type point-to-point`
<!-- /only -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): FRR `ip ospf network point-to-point` and the default Hello (10 s) and dead interval (40 s)
- [RFC 2328 §10.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): neighbors on point-to-point interfaces are identified by Router ID; the Hello checks
- Nokia SR Linux 25.10 YANG [srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): defaults for hello-interval 10 s and dead-interval 40 s
- J. Moy, ["OSPF Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1245.html), RFC 1245, July 1991: adjacencies on serial lines and on multi-access networks (§2.0) (Introduction)

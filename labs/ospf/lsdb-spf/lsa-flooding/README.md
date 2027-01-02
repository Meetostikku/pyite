# LSA headers, Router/Network LSAs, and reliable flooding

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol. Each router
describes its own links in a Link-State Advertisement (LSA), floods it to every other router, and
computes its routes from the collection, the Link-State Database (LSDB). The module's first lab,
`ospf-adjacencies-hellos`, tells OSPF's story.

**The problem: every router needs the same map.** Routes only agree if every router computes them
from identical maps. So each LSA has to reach every router, a newer copy has to replace an older one
everywhere, and a copy that circles the network must not be flooded forever. OSPF does this over
plain Internet Protocol (IP), with no Transmission Control Protocol (TCP) to deliver it, so it brings its own version
numbers, acknowledgments and retransmissions.

**Where it came from.** The first link-state routing protocol ran on the Advanced Research Projects
Agency Network (ARPANET), and its flooding is the starting point for OSPF's (Request for Comments
(RFC) 2328 §1.3). On October 27, 1980, failing hardware there put three copies of one update into the
network whose 6-bit sequence numbers each counted as newer than another. The network kept flooding
them until every switch was patched, which took hours (RFC 789). OSPF's LSA header, the first thing this lab takes apart, is built so that of any two
copies one is clearly the newer. The reading `ospf-reading-lsas-lsdb-and-spf` tells that outage in
full.

**Where this lab fits.** This is the first of three labs in the LSDB and Shortest Path First (SPF)
series. It reads the database and watches one change flood around a diamond of four routers. The next
labs, `spf-costs` and `ecmp`, turn the same database into routes.

## Before you start

<!-- only: srl -->
- `ospf-adjacencies-mtu-exstart`: Open Shortest Path First (OSPF) neighbor states (`Down → Full`), Designated Router (DR) and Backup Designated Router (BDR) election, and point-to-point links on SR Linux and FRRouting.
<!-- /only -->
<!-- only: frr -->
- `ospf-adjacencies-mtu-exstart-frr`: Open Shortest Path First (OSPF) neighbor states (`Down → Full`), Designated Router (DR) and Backup Designated Router (BDR) election, and point-to-point links.
<!-- /only -->

## Scenario

<!-- only: srl -->
Four routers form an Area 0 diamond. `r1` and `r3` run Nokia SR Linux; `r2` and `r4` run FRRouting (FRR). Every OSPF version 2 (OSPFv2) adjacency is already `Full`. Three links are point-to-point `/31` links. The fourth, `r3–r4` (`10.0.4.0/30`), stays `broadcast`, with `r3` as its DR. That mix means Area 0 carries both **Type 1 Router** and **Type 2 Network** advertisements. In this lab you take apart the synchronized Link-State Database (LSDB), then watch reliable flooding carry a new prefix around the diamond.
<!-- /only -->
<!-- only: frr -->
Four FRRouting (FRR) routers form an Area 0 diamond. Every OSPF version 2 (OSPFv2) adjacency is already `Full`. Three links are point-to-point `/31` links. The fourth, `r3–r4` (`10.0.4.0/30`), stays `broadcast`, with `r3` as its DR. That mix means Area 0 carries both **Type 1 Router** and **Type 2 Network** advertisements. In this lab you take apart the synchronized Link-State Database (LSDB), then watch reliable flooding carry a new prefix around the diamond.
<!-- /only -->

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
<!-- only: srl -->
| `r1` | SR Linux | West edge | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | West edge | `10.255.0.1/32` (`lo`) | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3 |
<!-- /only -->
| `r2` | FRR | North transit | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
<!-- only: srl -->
| `r3` | SR Linux | South transit (DR on r3–r4) | `10.255.0.3/32` (`system0`) | `e1-1` `10.0.2.1/31` → r1, `e1-2` `10.0.4.1/30` → r4 (broadcast) |
<!-- /only -->
<!-- only: frr -->
| `r3` | FRR | South transit (DR on r3–r4) | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.1/30` → r4 (broadcast) |
<!-- /only -->
| `r4` | FRR | East edge (BDR on r3–r4) | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.2/30` → r3 (broadcast) |

## Concepts for this lab

Everything you need for this lab is taught here. For the full background on advertisement headers, freshness, flooding and Dijkstra's Shortest Path First (SPF) algorithm, read `ospf-reading-lsas-lsdb-and-spf`.

### The 20-byte LSA header and freshness rules

Distance-vector protocols trade secondhand routing rumors ("I can reach X in 3 hops"). Link-state routing flips that. Every router writes a short fact sheet about **only its own local links**: a **Link-State Advertisement (LSA)**. It floods that sheet, unchanged, to every router in the area. So every router holds the exact same LSDB.

Every LSA begins with a **20-byte header** (Request for Comments (RFC) 2328 §12.1). Three of its fields say **which** LSA it is: **`LS Type`**, **`Link State ID`** and **`Advertising Router`**. Three others decide **which copy is newest** when two copies arrive (RFC 2328 §12.1.6, §13.1):

```figure
type: header
title: OSPFv2 LSA header
note: "Layout from RFC 2328 Appendix A.4.1."
fields:
  - {name: LS Age, bits: 16, about: "Seconds since the LSA was originated"}
  - {name: "DN", bits: 1, about: "Down bit: loop prevention for VPN routes"}
  - {name: "O", bits: 1, about: "Opaque LSAs supported"}
  - {name: "DC", bits: 1, about: "Demand circuits supported"}
  - {name: "L", bits: 1, about: "Used only in Hello and DD packets (RFC 5613); never set in an LSA"}
  - {name: "N/P", bits: 1, about: "NSSA: this LSA is a Type 7 to translate"}
  - {name: "MC", bits: 1, about: "Multicast extensions supported"}
  - {name: "E", bits: 1, about: "External routing capable"}
  - {name: "MT", bits: 1, about: "Multi-topology routing supported"}
  - {name: LS Type, bits: 8, value: 1, about: "LSA format: 1 Router, 2 Network, 3 Summary, 4 ASBR-Summary, 5 External, 7 NSSA"}
  - {name: Link State ID, bits: 32, value: "10.255.0.4", about: "What the LSA describes; for a Router-LSA, the Router ID"}
  - {name: Advertising Router, short: Adv. Router, bits: 32, value: "10.255.0.4", about: "Router ID of the router that originated the LSA"}
  - {name: LS Sequence Number, short: LS Seq, bits: 32, value: "0x80000009", highlight: true, about: "Version number; the higher one is newer"}
  - {name: LS Checksum, bits: 16, about: "Fletcher checksum of the LSA except LS Age"}
  - {name: Length, bits: 16, about: "LSA length in bytes, including this header"}
```

- **LS Sequence Number** is the version number, and the higher one wins. It is a signed 32-bit number that starts at `0x80000001` and can climb to `0x7fffffff`. It goes up by `1` on every topology change and on the 30-minute refresh (`LSRefreshTime = 1800 s`).
- **LS Checksum** breaks a tie in sequence numbers. It is a 16-bit Fletcher checksum over the whole LSA except `LS Age`, which is left out because it ticks up every second.
- **LS Age** counts seconds, from `0` up to `MaxAge` (`3600 s`), on every router. If sequence number and checksum match, a copy at `MaxAge` wins over one that isn't (RFC 2328 §13.1). That is how the originator flushes (withdraws) its LSA early across the area (RFC 2328 §14.1). Otherwise two such copies count as the same, unless their ages differ by more than `MaxAgeDiff` (`900 s`); then the younger copy wins.

For example, a router holds `Router-LSA 10.255.0.4` with `Seq 0x80000008, Age 120 s`. A copy arrives with `Seq 0x80000009, Age 1 s`. The higher sequence number wins at once. Milliseconds later, a second copy with `Seq 0x80000009, Age 2 s` arrives from the other side of a ring. Sequence number and checksum match, and the ages differ by only `1 s`, far under `900 s`. So the router treats it as a duplicate.

Step through that example on this lab's diamond, from `r1`'s point of view:

<!-- only: srl -->
```show
title: r1 decides which copy of r4's Router-LSA is newest
text: Two copies of the same LSA reach r1 by two paths, milliseconds apart.
simplifies: Only r1's decisions are shown; acknowledgments and r2's and r3's own decisions come in the flooding card below.
tables:
  "r1: Router-LSA 10.255.0.4":
    columns: [copy, sequence, LS Age, decision]
    rows:
      - [held, "0x80000008", "120", "-"]
simulate:
  - caption: r1 holds r4's Router-LSA with sequence 0x80000008, 120 seconds old. The key (Type 1, Link State ID 10.255.0.4, Advertising Router 10.255.0.4) says which LSA it is.
  - caption: A copy with sequence 0x80000009 and age 1 arrives via r2 on r1's e1-1. The sequence number is compared first, and it is higher, so this copy is newer. r1 replaces its copy at once.
    send: [{path: [r4, r2, r1], label: "LSU r4 0x…09 age 1", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009", LS Age: 1}, tag: [Seq, LS Age]}]
    tables: {"r1: Router-LSA 10.255.0.4": {set: [[held, "0x80000009", "1", "newer: installed"]]}}
  - caption: The copy that went the other way round, via r3, arrives on e1-2 with the same sequence and checksum and age 2. The ages differ by 1 second, far under MaxAgeDiff (900 seconds), so it is a duplicate. r1 doesn't install it or flood it again.
    send: [{path: [r4, r3, r1], label: "LSU r4 0x…09 age 2", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009", LS Age: 2}, tag: [Seq, LS Age]}]
    ports: {r1:e1-2: {text: duplicate, tone: muted}}
    tables: {"r1: Router-LSA 10.255.0.4": {set: [[via r3, "0x80000009", "2", "duplicate: ignored"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: r1 decides which copy of r4's Router-LSA is newest
text: Two copies of the same LSA reach r1 by two paths, milliseconds apart.
simplifies: Only r1's decisions are shown; acknowledgments and r2's and r3's own decisions come in the flooding card below.
tables:
  "r1: Router-LSA 10.255.0.4":
    columns: [copy, sequence, LS Age, decision]
    rows:
      - [held, "0x80000008", "120", "-"]
simulate:
  - caption: r1 holds r4's Router-LSA with sequence 0x80000008, 120 seconds old. The key (Type 1, Link State ID 10.255.0.4, Advertising Router 10.255.0.4) says which LSA it is.
  - caption: A copy with sequence 0x80000009 and age 1 arrives via r2 on r1's eth1. The sequence number is compared first, and it is higher, so this copy is newer. r1 replaces its copy at once.
    send: [{path: [r4, r2, r1], label: "LSU r4 0x…09 age 1", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009", LS Age: 1}, tag: [Seq, LS Age]}]
    tables: {"r1: Router-LSA 10.255.0.4": {set: [[held, "0x80000009", "1", "newer: installed"]]}}
  - caption: The copy that went the other way round, via r3, arrives on eth2 with the same sequence and checksum and age 2. The ages differ by 1 second, far under MaxAgeDiff (900 seconds), so it is a duplicate. r1 doesn't install it or flood it again.
    send: [{path: [r4, r3, r1], label: "LSU r4 0x…09 age 2", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009", LS Age: 2}, tag: [Seq, LS Age]}]
    ports: {r1:eth2: {text: duplicate, tone: muted}}
    tables: {"r1: Router-LSA 10.255.0.4": {set: [[via r3, "0x80000009", "2", "duplicate: ignored"]]}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: how the numbers got this way</summary>

**How the numbers got this way.** OSPF version 1 used a "lollipop" sequence space, a straight run of numbers leading into a circle. Version 2, in 1991, replaced it with the plain straight line OSPF uses now ([RFC 1247 Appendix F.2.1](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.2.1)). A line comes to an end, so the same change added a way to flush an LSA early, by sending it out at the maximum age, and then start again from the first number.

</details>

### Type 1 Router-LSAs and Type 2 Network-LSAs

Two LSA types are enough to draw the whole map of a single area:

- **Type 1 Router-LSA (RFC 2328 §12.4.1):** every router originates one about itself. Its `Link State ID` and `Advertising Router` are both the router's Router ID. Inside, each link is a record with its own link type (numbered separately from LSA types, RFC 2328 §A.4.2). A numbered point-to-point link appears as **two** records. One is a Type 1 point-to-point link naming the neighbor's Router ID. The other is a Type 3 stub link carrying the `/31` Internet Protocol (IP) subnet. Loopbacks and passive host Local Area Networks (LANs) also appear as Type 3 stub links.
- **Type 2 Network-LSA (RFC 2328 §12.4.2):** only the **DR** of a broadcast LAN originates one. Here that is `r3`, with `Link State ID = 10.0.4.1`. It lists the Router IDs of all `Full` attached routers. Its cost back out to every attached router is always **`0`**.

Step through how the five LSAs in this lab's area get into `r1`'s database:

<!-- only: srl -->
```show
title: Five LSAs describe the whole diamond
text: Four Router-LSAs, one per router, and one Network-LSA for the r3–r4 broadcast segment.
simplifies: Each LSA is shown arriving once, in a tidy order; in the lab they were exchanged when the adjacencies formed, and every router ends up with the same five.
start:
  ports:
    r3:e1-2: {text: DR, tone: ok}
    r4:eth2: {text: BDR, tone: info}
tables:
  "r1's LSDB, Area 0":
    columns: [Link State ID, LSA type, says]
    rows:
      - [10.255.0.1, "Type 1", "p2p r2, p2p r3, stubs"]
simulate:
  - caption: r1's own Router-LSA lists a point-to-point link to each neighbor's Router ID, plus a stub for each /31 and its loopback 10.255.0.1/32.
  - caption: r2's Router-LSA arrives on r1's e1-1. It has two point-to-point links (r1 and r4) and their stubs.
    send: [{from: r2, to: r1, label: "Type 1 · 10.255.0.2", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, Links: "p2p r1, p2p r4, stubs"}, tag: [LSA, Links], color: "#1c7ed6"}]
    tables: {"r1's LSDB, Area 0": {set: [[10.255.0.2, "Type 1", "p2p r1, p2p r4, stubs"]]}}
  - caption: r3's Router-LSA arrives on e1-2. Toward r4 it lists a transit link to the LAN's DR address 10.0.4.1, not a point-to-point link, because r3–r4 is broadcast.
    send: [{from: r3, to: r1, label: "Type 1 · 10.255.0.3", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: Router-LSA 10.255.0.3, Links: "p2p r1, transit 10.0.4.1, stubs"}, tag: [LSA, Links], color: "#1c7ed6"}]
    tables: {"r1's LSDB, Area 0": {set: [[10.255.0.3, "Type 1", "p2p r1, transit 10.0.4.1"]]}}
  - caption: r4's Router-LSA reaches r1 via r2. It too lists a transit link to 10.0.4.1, plus a point-to-point link to r2.
    send: [{path: [r4, r2, r1], label: "Type 1 · 10.255.0.4", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Links: "p2p r2, transit 10.0.4.1, stubs"}, tag: [LSA, Links], color: "#1c7ed6"}]
    tables: {"r1's LSDB, Area 0": {set: [[10.255.0.4, "Type 1", "p2p r2, transit 10.0.4.1"]]}}
  - caption: r3 is DR on the r3–r4 segment, so it alone originates a Type 2 Network-LSA with Link State ID 10.0.4.1, listing r3 and r4. Its edges out to r3 and r4 cost 0. That makes five LSAs, the same on every router.
    send: [{from: r3, to: r1, label: "Type 2 · 10.0.4.1", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: Network-LSA 10.0.4.1, Adv Router: 10.255.0.3, Mask: 255.255.255.252, Attached: "10.255.0.3, 10.255.0.4"}, tag: [LSA, Attached], color: "#2b8a3e"}]
    tables: {"r1's LSDB, Area 0": {set: [[10.0.4.1, "Type 2", "attached: r3, r4"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Five LSAs describe the whole diamond
text: Four Router-LSAs, one per router, and one Network-LSA for the r3–r4 broadcast segment.
simplifies: Each LSA is shown arriving once, in a tidy order; in the lab they were exchanged when the adjacencies formed, and every router ends up with the same five.
start:
  ports:
    r3:eth2: {text: DR, tone: ok}
    r4:eth2: {text: BDR, tone: info}
tables:
  "r1's LSDB, Area 0":
    columns: [Link State ID, LSA type, says]
    rows:
      - [10.255.0.1, "Type 1", "p2p r2, p2p r3, stubs"]
simulate:
  - caption: r1's own Router-LSA lists a point-to-point link to each neighbor's Router ID, plus a stub for each /31 and its loopback 10.255.0.1/32.
  - caption: r2's Router-LSA arrives on r1's eth1. It has two point-to-point links (r1 and r4) and their stubs.
    send: [{from: r2, to: r1, label: "Type 1 · 10.255.0.2", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2, Links: "p2p r1, p2p r4, stubs"}, tag: [LSA, Links], color: "#1c7ed6"}]
    tables: {"r1's LSDB, Area 0": {set: [[10.255.0.2, "Type 1", "p2p r1, p2p r4, stubs"]]}}
  - caption: r3's Router-LSA arrives on eth2. Toward r4 it lists a transit link to the LAN's DR address 10.0.4.1, not a point-to-point link, because r3–r4 is broadcast.
    send: [{from: r3, to: r1, label: "Type 1 · 10.255.0.3", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: Router-LSA 10.255.0.3, Links: "p2p r1, transit 10.0.4.1, stubs"}, tag: [LSA, Links], color: "#1c7ed6"}]
    tables: {"r1's LSDB, Area 0": {set: [[10.255.0.3, "Type 1", "p2p r1, transit 10.0.4.1"]]}}
  - caption: r4's Router-LSA reaches r1 via r2. It too lists a transit link to 10.0.4.1, plus a point-to-point link to r2.
    send: [{path: [r4, r2, r1], label: "Type 1 · 10.255.0.4", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Links: "p2p r2, transit 10.0.4.1, stubs"}, tag: [LSA, Links], color: "#1c7ed6"}]
    tables: {"r1's LSDB, Area 0": {set: [[10.255.0.4, "Type 1", "p2p r2, transit 10.0.4.1"]]}}
  - caption: r3 is DR on the r3–r4 segment, so it alone originates a Type 2 Network-LSA with Link State ID 10.0.4.1, listing r3 and r4. Its edges out to r3 and r4 cost 0. That makes five LSAs, the same on every router.
    send: [{from: r3, to: r1, label: "Type 2 · 10.0.4.1", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: Network-LSA 10.0.4.1, Adv Router: 10.255.0.3, Mask: 255.255.255.252, Attached: "10.255.0.3, 10.255.0.4"}, tag: [LSA, Attached], color: "#2b8a3e"}]
    tables: {"r1's LSDB, Area 0": {set: [[10.0.4.1, "Type 2", "attached: r3, r4"]]}}
```
<!-- /only -->

<details class="deeper"><summary>Going deeper: r4's Router-LSA, entry by entry</summary>

<!-- only: srl -->
`r4` has three interfaces in Area 0, and they produce four link entries today (RFC 2328 §12.4.1):
<!-- /only -->
<!-- only: frr -->
`r4` has three interfaces in Area 0, and they produce four link entries today (RFC 2328 §12.4.1), in the order FRR writes them (`show ip ospf database router 10.255.0.4`, and a capture of the LSA):
<!-- /only -->

| Entry | Type | Link ID | Link Data | From |
|---|---|---|---|---|
<!-- only: srl -->
| 1 | 1, point-to-point | `10.255.0.2` (r2's Router ID) | `10.0.3.1` (r4's address) | `eth1` |
| 2 | 3, stub | `10.0.3.0` | `255.255.255.254` | `eth1`'s `/31` |
| 3 | 2, transit | `10.0.4.1` (the DR's address) | `10.0.4.2` (r4's address) | `eth2`, broadcast |
| 4 | 3, stub | `10.255.0.4` | `255.255.255.255` | `lo` |
<!-- /only -->
<!-- only: frr -->
| 1 | 3, stub | `10.255.0.4` | `255.255.255.255` | `lo` |
| 2 | 1, point-to-point | `10.255.0.2` (r2's Router ID) | `10.0.3.1` (r4's address) | `eth1` |
| 3 | 3, stub | `10.0.3.0` | `255.255.255.254` | `eth1`'s `/31` |
| 4 | 2, transit | `10.0.4.1` (the DR's address) | `10.0.4.2` (r4's address) | `eth2`, broadcast |
<!-- /only -->

Notice what is *not* there: no stub for `10.0.4.0/30`. A broadcast segment with a DR is described
once, by the Network-LSA (its mask is in there), so the routers on it list only a transit link.
Four entries give a length of 24 + 4 × 12 = **72 bytes**. Task 1 adds a fifth entry, a stub for
<!-- only: srl -->
`10.255.104.4/32`, so the new copy is 84 bytes.
<!-- /only -->
<!-- only: frr -->
`10.255.104.4/32`, at the end of the list, so the new copy is 84 bytes.
<!-- /only -->

</details>

### Reliable hop-by-hop flooding without TCP

OSPF runs directly over IP, as protocol 89. There is no Transmission Control Protocol (TCP) underneath to resend lost packets. So **RFC 2328 §13** builds reliability and loop prevention into flooding itself:

1. **Re-originate:** when a router adds or removes a prefix, it writes a new copy of its LSA. The sequence number goes up by 1, `LS Age` goes back to `0`, and the checksum is recomputed. The router sends the copy in a **Link State Update (LSU)** out every `Full` interface. Two timers rate-limit flooding (RFC 2328 Appendix B):
   - Re-originations of one LSA are spaced at least MinLSInterval (`5 s`) apart.
   - A new copy of the same LSA arriving within MinLSArrival (`1 s`) is dropped.
2. **Acknowledge hop by hop:** each neighbor installs the newer LSA and floods it out all its other `Full` interfaces. Shortly after, it returns a **delayed Link State Acknowledgment (LSAck)** (RFC 2328 §13.5).
<!-- only: srl -->
   - **How long it waits.** The RFC only requires the delay to be shorter than RxmtInterval; FRR defaults to `1 s` ([FRR source OSPF_ACK_DELAY_DEFAULT](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h)), and this lab's capture shows about 1 second on SR Linux. The wait lets one packet acknowledge several updates.
<!-- /only -->
<!-- only: frr -->
   - **How long it waits.** The RFC only requires the delay to be shorter than RxmtInterval; FRR defaults to `1 s` ([FRR source OSPF_ACK_DELAY_DEFAULT](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h)), as the capture in Task 1 shows. The wait lets one packet acknowledge several updates.
<!-- /only -->
   - **If the LSAck is lost.** Until the LSAck arrives, the sender keeps the LSA on that neighbor's retransmission list and resends it every `5 s` (`RxmtInterval`).
3. **Stop loops on rings:** when the same LSA arrives over a second path, it has an **equal** sequence number and checksum. The router does **not** flood it again. It sends a direct acknowledgment, unless the duplicate already counted as an implied acknowledgment (RFC 2328 §13.5).

```mermaid
sequenceDiagram
  participant S as Originator (r4)
  participant N as North (r2)
  participant W as West (r1)
  S->>N: LSU (Seq+1, Age 0)
  N->>W: LSU (Seq+1, Age 1)
  N->>S: LSAck (~1 s delayed)
  Note over W: Same Seq+1 arrives from r3 -> dup, do not re-flood
  W->>N: LSAck (~1 s delayed)
```

Step through one flood with its acknowledgments, including a lost one:

<!-- only: srl -->
```show
title: Retransmission lists keep flooding reliable
text: r4 floods its new Router-LSA; each sender keeps it on a neighbor's retransmission list until an LSAck arrives.
simplifies: Slowed down; the real flood takes milliseconds, the delayed LSAck about 1 second and a retransmission 5 seconds. r3 and r4 are DR and BDR on their segment, but every update here is shown as one frame.
simulate:
  - caption: r4 re-originates its Router-LSA with sequence 0x80000009 and LS Age 0, and sends an LSU out both Full interfaces. It puts the LSA on r2's and r3's retransmission lists.
    send:
      - {from: r4, to: r2, label: "LSU r4 0x…09", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009"}, tag: [LSA, Seq]}
      - {from: r4, to: r3, label: "LSU r4 0x…09", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009"}, tag: [LSA, Seq]}
    ports:
      r4:eth1: {text: awaiting ack, tone: warn}
      r4:eth2: {text: awaiting ack, tone: warn}
  - caption: r2 and r3 install the newer copy and flood it out every other Full interface, never back out the ingress interface. Both copies head for r1.
    send:
      - {from: r2, to: r1, label: "LSU r4 0x…09", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009"}, tag: [LSA, Seq]}
      - {from: r3, to: r1, label: "LSU r4 0x…09", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009"}, tag: [LSA, Seq], at: 0.2}
    ports:
      r2:eth1: {text: awaiting ack, tone: warn}
      r3:e1-1: {text: awaiting ack, tone: warn}
  - caption: About a second later the delayed LSAcks go out. r2 acknowledges r4 and r1 acknowledges r2 and r3. r3's LSAck, with r4 as its destination, is lost on the segment.
    send:
      - {from: r2, to: r4, label: LSAck, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.2, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Acks], color: "#2b8a3e"}
      - {from: r1, to: r2, label: LSAck, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.1, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Acks], color: "#2b8a3e"}
      - {from: r1, to: r3, label: LSAck, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.1, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Acks], color: "#2b8a3e"}
      - {from: r3, to: r4, label: LSAck, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.3, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Acks], color: "#2b8a3e", drop: lost}
    ports: {r4:eth1: null, r2:eth1: null, r3:e1-1: null}
  - caption: After RxmtInterval (5 seconds) r4 still has the LSA on r3's list, so it sends the LSU again. r3 already holds this copy, so it answers at once with a direct LSAck and r4's list empties.
    send:
      - {from: r4, to: r3, label: "LSU (retransmit)", color: "#1c7ed6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Seq]}
      - {from: r3, to: r4, label: LSAck (direct), pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.3, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009", Kind: direct (duplicate seen)}, tag: [Kind], color: "#2b8a3e", at: 0.8}
    ports: {r4:eth2: null}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Retransmission lists keep flooding reliable
text: r4 floods its new Router-LSA; each sender keeps it on a neighbor's retransmission list until an LSAck arrives.
simplifies: Slowed down; the real flood takes milliseconds, the delayed LSAck about 1 second and a retransmission 5 seconds. r3 and r4 are DR and BDR on their segment, but every update here is shown as one frame.
simulate:
  - caption: r4 re-originates its Router-LSA with sequence 0x80000009 and LS Age 0, and sends an LSU out both Full interfaces. It puts the LSA on r2's and r3's retransmission lists.
    send:
      - {from: r4, to: r2, label: "LSU r4 0x…09", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009"}, tag: [LSA, Seq]}
      - {from: r4, to: r3, label: "LSU r4 0x…09", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009"}, tag: [LSA, Seq]}
    ports:
      r4:eth1: {text: awaiting ack, tone: warn}
      r4:eth2: {text: awaiting ack, tone: warn}
  - caption: r2 and r3 install the newer copy and flood it out every other Full interface, never back out the ingress interface. Both copies head for r1.
    send:
      - {from: r2, to: r1, label: "LSU r4 0x…09", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009"}, tag: [LSA, Seq]}
      - {from: r3, to: r1, label: "LSU r4 0x…09", color: "#1c7ed6", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, Adv Router: 10.255.0.4, Seq: "0x80000009"}, tag: [LSA, Seq], at: 0.2}
    ports:
      r2:eth1: {text: awaiting ack, tone: warn}
      r3:eth1: {text: awaiting ack, tone: warn}
  - caption: About a second later the delayed LSAcks go out. r2 acknowledges r4 and r1 acknowledges r2 and r3. r3's LSAck, with r4 as its destination, is lost on the segment.
    send:
      - {from: r2, to: r4, label: LSAck, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.2, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Acks], color: "#2b8a3e"}
      - {from: r1, to: r2, label: LSAck, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.1, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Acks], color: "#2b8a3e"}
      - {from: r1, to: r3, label: LSAck, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.1, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Acks], color: "#2b8a3e"}
      - {from: r3, to: r4, label: LSAck, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.3, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Acks], color: "#2b8a3e", drop: lost}
    ports: {r4:eth1: null, r2:eth1: null, r3:eth1: null}
  - caption: After RxmtInterval (5 seconds) r4 still has the LSA on r3's list, so it sends the LSU again. r3 already holds this copy, so it answers at once with a direct LSAck and r4's list empties.
    send:
      - {from: r4, to: r3, label: "LSU (retransmit)", color: "#1c7ed6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009"}, tag: [Seq]}
      - {from: r3, to: r4, label: LSAck (direct), pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.3, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009", Kind: direct (duplicate seen)}, tag: [Kind], color: "#2b8a3e", at: 0.8}
    ports: {r4:eth2: null}
```
<!-- /only -->

<!-- only: srl -->
### Reading `show ... ospf database` output
<!-- /only -->
<!-- only: frr -->
### Reading `show ip ospf database` output
<!-- /only -->

<!-- only: srl -->
Both SR Linux and FRR print one summary line per LSA, made from its header. The column names differ:
<!-- /only -->
<!-- only: frr -->
FRR prints one header summary line per LSA, grouped under a heading per LSA type (`Router Link States (Area 0.0.0.0)`, `Net Link States (Area 0.0.0.0)`). Each line is the LSA header from the figure above:
<!-- /only -->

<!-- only: srl -->
| LSA header field | SR Linux column | FRR column |
|---|---|---|
| `LS Type` | `Type` (`router-lsa`, `network-lsa`) | a heading per type (`Router Link States`, `Net Link States`) |
| `Link State ID` | `Link State Id` | `Link ID` |
| `Advertising Router` | `Adv Rtr Id` | `ADV Router` |
| `LS Sequence Number` | `Sequence` | `Seq#` |
| `LS Age` (seconds since origination) | `Age` | `Age` |
| `LS Checksum` | `Cksum` | `CkSum` |
| number of link records in a Router-LSA | — | `Link count` |
<!-- /only -->
<!-- only: frr -->
- `Link ID`: the `Link State ID` (for a Router-LSA, the originator's Router ID; for a Network-LSA, the DR's interface address).
- `ADV Router`: the `Advertising Router`.
- `Age`: `LS Age` in seconds since origination or the last refresh.
- `Seq#` and `CkSum`: the `LS Sequence Number` and `LS Checksum`, the two fields that decide which copy is newest.
- `Link count`: the number of link records inside a Router-LSA.
<!-- /only -->

<!-- only: srl -->
Matching sequence numbers and checksums across `r1` and `r4` prove their LSDBs are identical.

Step through both views in a real run, before and after Task 1 adds a loopback on `r4`:

```show
title: Reading the database summary on FRR and SR Linux
text: "r2 (FRR) and r1 (SR Linux), before and 8 s after Task 1 gives r4 the extra loopback 10.255.104.4/32."
simplifies: "FRR's title lines and SR Linux's empty AS and link-local tables are left out."
scene: {type: terminal, host: "r2 (FRR), then r1 (SR Linux)", prompt: "#", from: "ospf-lsdb-spf-lsa-flooding, r2 and r1 before and after Task 1 (throwaway run, Dec 21)"}
simulate:
  - caption: "FRR on r2, before Task 1: one heading per LSA type. Each row is an LSA header: Link ID, ADV Router, Age, Seq#, CkSum. Router-LSAs add a Link count: r4's has 4 links, sequence 0x80000007."
    run:
      cmd: show ip ospf database
      out: |2
                        Router Link States (Area 0.0.0.0)
        Link ID         ADV Router      Age  Seq#       CkSum  Link count
        10.255.0.1     10.255.0.1        44 0x80000008 0x1455 5
        10.255.0.2     10.255.0.2        44 0x80000005 0x2c52 5
        10.255.0.3     10.255.0.3        11 0x80000008 0xb2d3 4
        10.255.0.4     10.255.0.4        10 0x80000007 0x9101 4
                        Net Link States (Area 0.0.0.0)
        10.0.4.1       10.255.0.3        11 0x80000001 0x55d0
      hl: {"0x80000007 0x9101 4": warn, "Net Link States": info}
  - caption: "The one Network-LSA is named by the DR's interface address, 10.0.4.1, and advertised by r3, the DR on the r3–r4 LAN."
    run:
      cmd: ""
      out: |2
                        Net Link States (Area 0.0.0.0)
        Link ID         ADV Router      Age  Seq#       CkSum
        10.0.4.1       10.255.0.3        11 0x80000001 0x55d0
      hl: {"10.0.4.1       10.255.0.3": info}
  - caption: "Task 1 adds a loopback on r4. r4 floods a new copy: sequence 0x80000008, a new checksum, a fifth link. Age 11: it is new."
    run:
      cmd: show ip ospf database
      out: |2
        Link ID         ADV Router      Age  Seq#       CkSum  Link count
        10.255.0.4     10.255.0.4        11 0x80000008 0xbb4f 5
      hl: {"0x80000008 0xbb4f 5": ok}
  - caption: "SR Linux on r1 prints the same headers as one table, with the type as a column. r4's row has the same sequence and checksum as on r2: the two databases hold the same copy."
    run:
      cmd: show network-instance default protocols ospf database
      out: |
        |    Type       Area Id   Link State Id   Adv Rtr Id    Sequence    Age   Cksum  |
        | network-lsa   0.0.0.0   10.0.4.1        10.255.0.3   0x80000001   32    0x55d0 |
        | router-lsa    0.0.0.0   10.255.0.1      10.255.0.1   0x80000008   66    0x1455 |
        | router-lsa    0.0.0.0   10.255.0.2      10.255.0.2   0x80000005   67    0x2c52 |
        | router-lsa    0.0.0.0   10.255.0.3      10.255.0.3   0x80000008   32    0xb2d3 |
        | router-lsa    0.0.0.0   10.255.0.4      10.255.0.4   0x80000008   15    0xbb4f |
      hl: {"0x80000008   15    0xbb4f": ok}
  - caption: "No link count on SR Linux. The detail on FRR shows it: 5 links, and Length 84 (72 before), 12 bytes more for the new stub link."
    run:
      cmd: show ip ospf database router 10.255.0.4
      out: |2
          LS Seq Number: 80000008
          Checksum: 0xbb4f
          Length: 84
           Number of Links: 5
      hl: {"Length: 84": info, "Number of Links: 5": ok}
```
<!-- /only -->
<!-- only: frr -->
Matching `Seq#` and `CkSum` on every line across `r1` and `r4` prove their LSDBs are identical (only `Age` may differ by a second or two).
<!-- /only -->

## LSAs and reliable flooding

Think of building a subway map: every station posts its own list of direct connections, everyone copies all lists into the same LSDB, and each router plots its own shortest route.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: the 20-byte LSA header layout and inspecting LSA bodies on SR Linux vs FRR</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: the 20-byte LSA header layout and inspecting LSA bodies in FRR</summary>
<!-- /only -->

```text
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|            LS age             |    Options    |    LS type    |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                        Link State ID                          |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                     Advertising Router                        |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                     LS sequence number                        |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|         LS checksum           |             length            |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
```

Sequence numbers run linearly from `0x80000001` through `0x7fffffff`. Because `LS Age` ticks up every second, it is excluded from the Fletcher-16 checksum.

<!-- only: srl -->
**SR Linux vs FRR inspection:** FRR `show ip ospf database router` and `network` print decoded LSA bodies directly. SR Linux `show ... ospf database` prints header summaries only; inspect decoded links and raw hex bytes with `info from state network-instance default protocols ospf instance main area 0.0.0.0 lsdb`.
<!-- /only -->
<!-- only: frr -->
**Inspecting LSAs in FRR:** `show ip ospf database` prints one header summary line per LSA; `show ip ospf database router` and `show ip ospf database network` decode the bodies (each link, its type and metric). Add `self-originate` to see only the LSAs this router wrote, or `json` for machine-readable output.
<!-- /only -->

</details>

<!-- only: srl -->
First look at the synchronized database on `r1` and `r4`: five LSAs, four Router-LSAs and one Network-LSA. Note `r4`'s current `Sequence`. Then open **Capture** on `r1:e1-1` with the **OSPF** preset:
<!-- /only -->
<!-- only: frr -->
First look at the synchronized database on `r1` and `r4`: five LSAs, four Router-LSAs and one Network-LSA. Note `r4`'s current `Seq#`. Then open **Capture** on `r1:eth1` with the **OSPF** preset:
<!-- /only -->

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

```vendors
ios-xe:
  cmd: show ip ospf database
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
sros:
  cmd: show router ospf database
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r4
show ip ospf database
show ip ospf database network
```

**Predict.** When you add `10.255.104.4/32` to `r4`'s loopback, the capture will show one `LS Update` arriving and one `LS Acknowledge` leaving. Which of the two packets is bigger, and why?

**Task 1.** On `r4`, add a second stub prefix, `10.255.104.4/32`, to `lo`. The loopback is already passive in Area 0, so this makes `r4` re-originate its Router-LSA and flood it:

```on:r4
configure terminal
interface lo
 ip address 10.255.104.4/32
exit
end
```

<!-- only: srl -->
Inspect the capture on `r1:e1-1` (or replay it in **Flows → History**) and verify `r1`'s LSDB and route table:
<!-- /only -->
<!-- only: frr -->
Inspect the capture on `r1:eth1` (or replay it in **Flows → History**) and verify `r1`'s LSDB and route table:
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default protocols ospf database type router-lsa
info from state network-instance default protocols ospf instance main area 0.0.0.0 lsdb lsa-types lsa-type router-lsa lsas lsa 10.255.0.4 link-state-id 10.255.0.4
show network-instance default route-table ipv4-unicast prefix 10.255.104.4/32
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show ip ospf database router 10.255.0.4
show ip route 10.255.104.4/32
```
<!-- /only -->

<!-- only: srl -->
In **Capture** on `r1:e1-1`, notice `r1`'s delayed `LS Acknowledge` arriving about a second after the `LS Update` (0.95 s in this sample; 0.76–1.05 s across 13 floods we captured):
<!-- /only -->
<!-- only: frr -->
In **Capture** on `r1:eth1`, notice `r1`'s delayed `LS Acknowledge` leaving about one second after the `LS Update` (here from `tcpdump -ni eth1 -ttt proto 89` in `r1`'s shell; `-ttt` prints the gap since the previous packet):
<!-- /only -->

<!-- only: srl -->
```text
    1 0.000000000     10.0.1.1 → 224.0.0.5    OSPF 146 LS Update
    2 0.951297849     10.0.1.0 → 224.0.0.5    OSPF 78 LS Acknowledge
```
<!-- /only -->
<!-- only: frr -->
```text
 00:00:00.000000 IP 10.0.1.1 > 224.0.0.5: OSPFv2, LS-Update, length 112
 00:00:01.004642 IP 10.0.1.0 > 224.0.0.5: OSPFv2, LS-Ack, length 44
```

`r4`'s Router-LSA on `r1` now carries five links and a sequence number one higher than before (`80000006` → `80000007` in this run):

```text
  LS Type: router-LSA
  Link State ID: 10.255.0.4 
  Advertising Router: 10.255.0.4
  LS Seq Number: 80000007
  Checksum: 0xbd4e
  Length: 84

   Number of Links: 5
...
    Link connected to: Stub Network
     (Link ID) Net: 10.255.104.4
     (Link Data) Network Mask: 255.255.255.255
      Number of TOS metrics: 0
       TOS 0 Metric: 0
```
<!-- /only -->

### What happened

<!-- only: srl -->
The capture's frame sizes are the LSA layout made visible. The `LS Update` is 146 bytes: 14 of
Ethernet, 20 of IPv4, the 24-byte OSPF header, a 4-byte count of LSAs (one), leaving **84 bytes**,
exactly the five-entry Router-LSA. The `LS Acknowledge` is 78 bytes: 58 bytes of the same headers
plus one **20-byte LSA header**. An acknowledgment carries only the header, because the key
(type, Link State ID, Advertising Router) plus sequence, checksum and age identify the instance
exactly.
<!-- /only -->
<!-- only: frr -->
The capture's lengths are the LSA layout made visible. `tcpdump` prints the OSPF length. The
`LS-Update` is 112 bytes: the 24-byte OSPF header, a 4-byte count of LSAs (one), leaving **84
bytes**, exactly the five-entry Router-LSA. The `LS-Ack` is 44 bytes: the same 24-byte header plus
one **20-byte LSA header**. An acknowledgment carries only the header, because the key (type, Link
State ID, Advertising Router) plus sequence, checksum and age identify the instance exactly.
<!-- /only -->

<!-- only: srl -->
`r1` (SR Linux) and `r4` (FRR) are two independent implementations. Yet they held the exact same 5 LSAs, with identical sequence numbers and checksums. Adding `10.255.104.4/32` put a new Type 3 stub link into `r4`'s Type 1 Router-LSA. `r4` raised the `LS Sequence Number` by 1, reset `LS Age` to `0`, and flooded the update around both halves of the diamond. `r1` installed the newer LSA and sent a delayed LSAck about a second later (RFC 2328 §13.5). It ignored the duplicate from `r3`, and ran SPF to install `10.255.104.4/32`.
<!-- /only -->
<!-- only: frr -->
`r1` and `r4` held the exact same 5 LSAs with identical sequence numbers and checksums: that is what a synchronized LSDB means. Adding `10.255.104.4/32` put a new Type 3 stub link into `r4`'s Type 1 Router-LSA. `r4` raised the `LS Sequence Number` by 1, reset `LS Age` to `0`, and flooded the update around both halves of the diamond. `r1` installed the newer LSA and sent a delayed LSAck about a second later (RFC 2328 §13.5). It ignored the duplicate from `r3`, and ran SPF to install `10.255.104.4/32`.
<!-- /only -->

Step through the flood you just triggered, as the capture saw it:

<!-- only: srl -->
```show
title: "Reliable flooding of r4's updated Router-LSA around the diamond"
text: "Live mode on r1:e1-1 shows the real LS Update and LS Acknowledge. Simulate steps through r4's new Router-LSA reaching r1 by both halves of the diamond, and the delayed acknowledgments."
live: {link: "r1:e1-1", filter: "proto 89", match: "LS Update|LS Acknowledge", label: "LSU / LSAck", color: "#2b8a3e"}
simulate:
  - caption: "You add 10.255.104.4/32 to r4's loopback, a new stub link in r4's Router-LSA. r4 re-originates it with the next sequence number (0x80000009 in this example; yours is one more than the Sequence you noted) and LS Age 0 and floods it out eth1 and eth2. It keeps the LSA on r2's and r3's retransmission lists until each one acknowledges it."
    send:
      - {from: r4, to: r2, label: "LSU (r4 Seq+1, Age 0)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 0}, tag: [Seq, LS Age]}
      - {from: r4, to: r3, label: "LSU (r4 Seq+1, Age 0)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 0}, tag: [Seq, LS Age]}
    ports: {r4:eth1: {text: "rxmt: r2", tone: warn}, r4:eth2: {text: "rxmt: r3", tone: warn}}
  - caption: "r2 and r3 see a higher sequence number than the copy they hold, so they install it and flood it on, out every interface except the ingress one. r2's copy reaches r1 first, on e1-1. r1 installs it and runs SPF to add 10.255.104.4/32."
    send:
      - {from: r2, to: r1, label: "LSU (r4 Seq+1)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 1}, tag: [Seq, LS Age]}
  - caption: "r3's copy arrives on e1-2 a moment later. r1 already holds sequence 0x80000009, so it's a duplicate: r1 doesn't install it again or run SPF again. r1 had flooded its own new copy towards r3 too; the two copies cross, and each counts as the other side's acknowledgment."
    send:
      - {from: r3, to: r1, label: "LSU (r4 Seq+1, dup)", color: "#868e96", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 1}, tag: [Seq, LS Age]}
      - {from: r1, to: r3, label: "LSU (r4 Seq+1)", color: "#868e96", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 2}, tag: [Seq, LS Age]}
  - caption: "About a second later the delayed acknowledgments go out, so one LS Ack could cover a whole burst of LSAs. r2 and r3 acknowledge r4, and r4 clears both retransmission lists. r1 acknowledges r2, the 0.95 s gap you saw in the capture."
    send:
      - {from: r2, to: r4, label: "LSAck (delayed ~1 s)", color: "#1c7ed6", pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.2, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009", Kind: delayed}, tag: [Acks, Kind]}
      - {from: r3, to: r4, label: "LSAck (delayed ~1 s)", color: "#1c7ed6", pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.3, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009", Kind: delayed}, tag: [Acks, Kind]}
      - {from: r1, to: r2, label: "LSAck (delayed ~1 s)", color: "#1c7ed6", pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.1, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009", Kind: delayed}, tag: [Acks, Kind]}
    ports: {r4:eth1: null, r4:eth2: null}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Reliable flooding of r4's updated Router-LSA around the diamond"
text: "Live mode on r1:eth1 shows the real LS Update and LS Acknowledge. Simulate steps through r4's new Router-LSA reaching r1 by both halves of the diamond, and the delayed acknowledgments."
live: {link: "r1:eth1", filter: "proto 89", match: "LS Update|LS Acknowledge", label: "LSU / LSAck", color: "#2b8a3e"}
simulate:
  - caption: "You add 10.255.104.4/32 to r4's loopback, a new stub link in r4's Router-LSA. r4 re-originates it with the next sequence number (0x80000009 in this example; yours is one more than the Seq# you noted) and LS Age 0 and floods it out eth1 and eth2. It keeps the LSA on r2's and r3's retransmission lists until each one acknowledges it."
    send:
      - {from: r4, to: r2, label: "LSU (r4 Seq+1, Age 0)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 0}, tag: [Seq, LS Age]}
      - {from: r4, to: r3, label: "LSU (r4 Seq+1, Age 0)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 0}, tag: [Seq, LS Age]}
    ports: {r4:eth1: {text: "rxmt: r2", tone: warn}, r4:eth2: {text: "rxmt: r3", tone: warn}}
  - caption: "r2 and r3 see a higher sequence number than the copy they hold, so they install it and flood it on, out every interface except the ingress one. r2's copy reaches r1 first, on eth1. r1 installs it and runs SPF to add 10.255.104.4/32."
    send:
      - {from: r2, to: r1, label: "LSU (r4 Seq+1)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 1}, tag: [Seq, LS Age]}
  - caption: "r3's copy arrives on eth2 a moment later. r1 already holds sequence 0x80000009, so it's a duplicate: r1 doesn't install it again or run SPF again. r1 had flooded its own new copy towards r3 too; the two copies cross, and each counts as the other side's acknowledgment."
    send:
      - {from: r3, to: r1, label: "LSU (r4 Seq+1, dup)", color: "#868e96", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 1}, tag: [Seq, LS Age]}
      - {from: r1, to: r3, label: "LSU (r4 Seq+1)", color: "#868e96", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, LSA: Router-LSA 10.255.0.4, Seq: "0x80000009", LS Age: 2}, tag: [Seq, LS Age]}
  - caption: "About a second later the delayed acknowledgments go out, so one LS Ack could cover a whole burst of LSAs. r2 and r3 acknowledge r4, and r4 clears both retransmission lists. r1 acknowledges r2, the 1.004 s gap you saw in the capture."
    send:
      - {from: r2, to: r4, label: "LSAck (delayed ~1 s)", color: "#1c7ed6", pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.2, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009", Kind: delayed}, tag: [Acks, Kind]}
      - {from: r3, to: r4, label: "LSAck (delayed ~1 s)", color: "#1c7ed6", pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.3, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009", Kind: delayed}, tag: [Acks, Kind]}
      - {from: r1, to: r2, label: "LSAck (delayed ~1 s)", color: "#1c7ed6", pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.1, Acks: Router-LSA 10.255.0.4, Seq: "0x80000009", Kind: delayed}, tag: [Acks, Kind]}
    ports: {r4:eth1: null, r4:eth2: null}
```
<!-- /only -->

<!-- only: srl -->
> **Think about it:** If `r4` added and removed a prefix 10 times in 2 seconds, why wouldn't it flood 10 separate Router-LSAs immediately? Check `MinLSInterval` (`5 s`) and `MinLSArrival` (`1 s`) in RFC 2328 Appendix B (we tune modern throttling in `ospf-convergence-throttling`).
<!-- /only -->
<!-- only: frr -->
> **Think about it:** If `r4` added and removed a prefix 10 times in 2 seconds, why wouldn't it flood 10 separate Router-LSAs immediately? Check `MinLSInterval` (`5 s`) and `MinLSArrival` (`1 s`) in RFC 2328 Appendix B (we tune modern throttling in `ospf-convergence-throttling-frr`).
<!-- /only -->

```quiz
question: "After you added `10.255.104.4/32` to `r4`'s loopback, which header fields of `r4`'s Router-LSA changed?"
choices:
  - text: "LS Sequence Number up by 1, LS Age back to 0, and a new checksum"
    correct: true
    why: "A new version of the same LSA gets the next sequence number and starts its age again, and the body changed, so the checksum changes too."
  - text: "The Link State ID, because there is a new prefix"
    why: "The Link State ID of a Router-LSA is always the Router ID, 10.255.0.4. The new prefix is a new stub link inside the body."
  - text: "Nothing in the header; only a new LSA for the prefix appeared"
    why: "OSPFv2 carries a router's stub prefixes inside its own Router-LSA, so the existing LSA is re-originated rather than a new one added."
```

<!-- only: srl -->
```quiz
question: "`r1` gets the `LS Update` on `e1-1` but sends its `LS Acknowledge` about a second later. Why the wait?"
choices:
  - text: "r1 is running SPF first, and acknowledges once routes are installed"
    why: "Acknowledgment doesn't wait for SPF. The delay is a deliberate timer."
  - text: "A delayed LSAck lets one packet acknowledge several LSAs"
    correct: true
    why: "The router holds acknowledgments for a short interval, about a second here, so a burst of LSAs costs one LSAck, not one each (RFC 2328 §13.5)."
  - text: "r1 waits for the duplicate via r3 so it can acknowledge both together"
    why: "The duplicate needs no acknowledgment of its own unless it was unexpected. The delay is the standard delayed-ack timer."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "`r1` gets the `LS Update` on `eth1` but sends its `LS Acknowledge` about a second later. Why the wait?"
choices:
  - text: "r1 is running SPF first, and acknowledges once routes are installed"
    why: "Acknowledgment doesn't wait for SPF. The delay is a deliberate timer."
  - text: "A delayed LSAck lets one packet acknowledge several LSAs"
    correct: true
    why: "The router holds acknowledgments for a short interval, about a second here, so a burst of LSAs costs one LSAck, not one each (RFC 2328 §13.5)."
  - text: "r1 waits for the duplicate via r3 so it can acknowledge both together"
    why: "The duplicate needs no acknowledgment of its own unless it was unexpected. The delay is the standard delayed-ack timer."
```
<!-- /only -->

```quiz
question: "If `r3–r4` were point-to-point like the other links, how many LSAs would the Area 0 database hold?"
choices:
  - text: "5, the same as now"
    why: "One of today's five is the Type 2 Network-LSA for the broadcast segment. Without a broadcast segment there is no DR to originate it."
  - text: "4, one Router-LSA per router"
    correct: true
    why: "Point-to-point links need no DR and no Network-LSA, so only the four Router-LSAs remain."
  - text: "8, because each point-to-point link adds an LSA"
    why: "Links are records inside a Router-LSA, not LSAs of their own."
```

<details class="deeper"><summary>Going deeper: the three packets that move LSAs</summary>

| Packet | Body (RFC 2328 Appendix A.3.4–A.3.6) | Used when |
|---|---|---|
| Link State Request (type 3) | repeated 12-byte entries: LS type (32 bits), Link State ID, Advertising Router | in Exchange and `Loading`, for LSAs found missing or older during the database exchange (RFC 2328 §10.9) |
| Link State Update (type 4) | number of LSAs (32 bits), then complete LSAs | flooding, retransmission, and answering requests |
| Link State Acknowledgment (type 5) | repeated 20-byte LSA headers | delayed (about 1 s, batched) or direct (immediately, for duplicates and MaxAge LSAs nobody holds) |

A request names an LSA but not a version: the answer is whatever copy the neighbor holds. An
acknowledgment names an exact version, so a stale ack can never clear a newer LSA from a
retransmission list.

<!-- only: srl -->
Both implementations here batch: FRR's delayed-acknowledgment timer is 1 second by default, and SR
Linux sent its acknowledgment 0.95 s after the update in the capture above (0.76–1.05 s in our repeated runs). On a LAN, a DROther sends its acknowledgments with destination address
<!-- /only -->
<!-- only: frr -->
FRR batches: its delayed-acknowledgment timer is 1 second by default, which is the 1.004 s gap in
the capture above. On a LAN, a DROther sends its acknowledgments with destination address
<!-- /only -->
`224.0.0.6`; the DR and BDR send theirs to `224.0.0.5` (RFC 2328 §13.5).

</details>

## Summary

- Every router describes only its own links, in Link-State Advertisements (LSAs), and floods them unchanged. All
  routers in an area therefore hold the same Link-State Database (LSDB).
- Three header fields say which LSA it is: type, Link State ID and Advertising Router. Three others say which copy
  is newer: sequence number first, then checksum, then age.
- A router that changes its LSA raises the sequence number by one, sets the age back to 0 and recomputes the checksum.
- One Router-LSA per router, plus one Network-LSA from the Designated Router of each broadcast segment, is enough to
  draw the map of one area.
- OSPF has no TCP underneath. It resends an LSA every 5 seconds until the neighbor acknowledges it, and it does not
  flood a duplicate again, so a ring causes no loop.
- You matched sequence numbers and checksums on r1 and r4 to prove that two routers held the same LSDB.
- You added one loopback on r4 and saw an 84-byte Router-LSA arrive at r1. The acknowledgment, about a second later,
  carried only the 20-byte header.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link-State Advertisement (LSA) | A router's short fact sheet about its own local links | The 20-byte LSA header and freshness rules |
| Link-State Database (LSDB) | The collection of LSAs, identical on every router in the area | The 20-byte LSA header and freshness rules |
| LS sequence number | An LSA's version number; the higher one wins | The 20-byte LSA header and freshness rules |
| LS age | Seconds since the LSA was originated, up to MaxAge | The 20-byte LSA header and freshness rules |
| MaxAge | 3,600 seconds; an LSA sent out at this age is being flushed | The 20-byte LSA header and freshness rules |
| Router-LSA (Type 1) | The LSA every router originates about itself, with one record per link | Type 1 Router-LSAs and Type 2 Network-LSAs |
| Network-LSA (Type 2) | The LSA only the DR of a broadcast LAN originates, listing the attached routers | Type 1 Router-LSAs and Type 2 Network-LSAs |
| Link State Update (LSU) | The packet that carries complete LSAs | Reliable hop-by-hop flooding without TCP |
| Link State Acknowledgment (LSAck) | The packet that confirms LSAs by returning their headers | Reliable hop-by-hop flooding without TCP |
| Retransmission list | The LSAs a router keeps resending to a neighbor until they are acknowledged | Reliable hop-by-hop flooding without TCP |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-lsdb-spf-lsa-flooding
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-lsdb-spf-lsa-flooding-frr
```
<!-- /only -->

## Security lens

- Any router in the area can flood a forged copy of a neighbor's LSA. A higher sequence number overwrites the neighbor's routes; `LS Age = 3600` (`MaxAge`) flushes them early. The real owner "fights back" when it receives a newer copy of its own LSA (RFC 2328 §13.4): it re-originates with a higher sequence number still, so a fight shows up as one LSA whose sequence number keeps jumping. Researchers have shown attacks that evade this fight-back and persist ([Nakibly et al., NDSS 2012](https://www.ndss-symposium.org/ndss2012/ndss-2012-programme/persistent-ospf-attacks/)), so a quiet sequence number is not proof of a clean LSDB.
- A compromised router can also flood thousands of fake LSAs. They exhaust LSDB memory and trigger nonstop SPF runs across the entire area.
<!-- only: srl -->
- Notice it: `show network-instance default protocols ospf database` or `show ip ospf database` shows unexpected `Advertising Router` entries or rapidly climbing sequence numbers.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show ip ospf database` shows unexpected `Advertising Router` entries or rapidly climbing sequence numbers.
<!-- /only -->
- Stop it: enforce cryptographic OSPF authentication on every link, enable LSDB overflow limits where the implementation offers them (RFC 1765), and segment large networks into multiple areas.

## Further consideration

1. Even if you block `10.255.104.4/32` from `r2`'s local Routing Information Base (RIB), why must `r2` still store and flood `r4`'s unchanged Type 1 Router-LSA — and what happens to packets `r1` sends through `r2`?
2. What does RFC 2328 §12.1.6 require before an LSA's sequence number wraps from `0x7fffffff` back to `0x80000001`, and why must it be flushed with `MaxAge` first?

## Reference

- [RFC 2328 §12.1 & §12.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-12): LSA header fields, freshness comparison (§12.1.6), Type 1 Router-LSAs (§12.4.1), and Type 2 Network-LSAs (§12.4.2)
- [RFC 2328 §13](https://www.rfc-editor.org/rfc/rfc2328.html#section-13): Reliable flooding, duplicate handling, and delayed LS Acknowledgments (§13.5)
- [RFC 2328 §13.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-13): receiving a newer copy of a self-originated LSA (fight-back)
- [RFC 2328 Appendix A.3.4–A.3.6, A.4.2](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): LS Request, LS Update, LS Ack and Router-LSA formats
- [RFC 1765](https://www.rfc-editor.org/rfc/rfc1765.html): OSPF database overflow (LSDB limits)
- [FRRouting source, lib/libospf.h](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h): default delayed-acknowledgment interval (1 s), `MinLSInterval`, `MinLSArrival`
- G. Nakibly et al., ["Persistent OSPF Attacks"](https://www.ndss-symposium.org/ndss2012/ndss-2012-programme/persistent-ospf-attacks/), NDSS 2012: attacks that evade fight-back
- [RFC 2328 §14.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-14): Premature aging (`MaxAge = 3600 s`)
<!-- only: srl -->
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `lsdb` state paths
<!-- /only -->
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): FRR `show ip ospf database`
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc1247.html), RFC 1247, July 1991: the change from a lollipop-shaped to a linear sequence space, and premature aging (Appendix F.2.1) (Going deeper: how the numbers got this way)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2328.html), RFC 2328, 1998: the ARPANET protocol as the first link-state protocol and the starting point for all others (§1.3) (Introduction)
- Eric C. Rosen, ["Vulnerabilities of Network Control Protocols: An Example"](https://www.rfc-editor.org/rfc/rfc789.html), RFC 789, 1981: the October 27, 1980 ARPANET outage, the 6-bit sequence numbers, three copies of one update each newer than another, the patch and its hours over the jammed network (Introduction)

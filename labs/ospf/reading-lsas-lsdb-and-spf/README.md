# LSAs, reliable flooding and Dijkstra's SPF

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: each router
describes its own links, floods that description to every other router, and computes its routes
from the map they all share. The `ospf-primer` lesson tells OSPF's full story.

Once Open Shortest Path First (OSPF) neighbors reach `Full`, the real work begins. Every router builds an identical map of the area. Then each one runs Shortest Path First (SPF) to turn that map into routes.

This lesson opens up the Link-State Advertisement (LSA) header. It shows how Type 1 and Type 2 LSAs describe links and subnets, and how flooding stays reliable without the Transmission Control Protocol (TCP). Then it walks through Dijkstra's algorithm by hand.

**Where it came from.** Flooding a map and computing routes from it is older than OSPF: the ARPANET,
whose routing was the first link-state protocol, did it first. A 1980 failure there shaped OSPF's
sequence numbers, and the Part on the LSA header starts with that story. The shortest-path
algorithm is older still, published by Edsger Dijkstra in 1959. Later Parts give the history of each
rule in a "Going deeper" box.

**Where this lesson fits.** This is the second reading of the OSPF module, after
`ospf-reading-adjacencies-and-network-types`, and it goes with the `ospf-lsdb-spf-lsa-flooding`,
`ospf-lsdb-spf-spf-costs` and `ospf-lsdb-spf-ecmp` labs. The next reading,
`ospf-reading-areas-external-and-stubs`, splits the map into areas.

## Before you start

This lesson assumes the OSPF primer (what an area is, and what a link's cost is) and the earlier reading on adjacencies and network types. You should know:

- **The neighbor states.** Two routers swap their databases in Exchange and Loading, and reach Full when the databases match.
- **The Router ID,** the 32-bit number that names a router. It is written like an Internet Protocol version 4 (IPv4) address, for example 10.255.0.4.
- **The Designated Router (DR),** the router elected to speak for a shared network, and its Backup DR. A router on that network that is neither is a DROther.

You should also be able to read an IPv4 prefix and its mask.

## The Link-State Database: facts, not rumors

Older distance-vector protocols like the Routing Information Protocol (RIP) work by rumor. Each router tells its neighbors *"I can reach subnet X in 3 hops"*, without explaining *how*. If a link fails, rumors can bounce in circles until the hop counts hit infinity, which RIP sets at 16 ([RFC 1058 §2.2](https://www.rfc-editor.org/rfc/rfc1058.html#section-2.2)).

OSPF takes the opposite approach. Every router writes a short fact sheet that describes **only its own directly attached links and subnets**. That fact sheet is an **LSA**. The router floods it, unchanged, to every router in the area. So every router stores exactly the same set of LSAs, in its **Link-State Database (LSDB)**.

Think of building a subway map. Every station posts its own list of direct tunnels. Everyone copies every station's sheet into one binder. Then each station plots its own shortest route from the binder.

Compare a rumor and a fact sheet when a link fails:

```play
show: next
say: >-
  Older distance-vector protocols, like the Routing Information Protocol, or RIP, work by rumor. Each router
  tells its neighbors that it can reach a subnet in 3 hops, without explaining how. If a link fails, rumors
  can bounce in circles until the hop counts hit infinity. Here, the link between r2 and r4 fails. With RIP,
  r2 only tells r1 a conclusion: I can't reach 10.4.0.0/24 any more, and it gives no reason. r1 has to trust
  r2's opinion, and wait for another rumor. OSPF takes the opposite approach. Every router writes a short fact
  sheet that describes only its own directly attached links and subnets, and that fact sheet is a link-state
  advertisement, an LSA. So r2 floods a new copy of its own Router-LSA, which says nothing about 10.4.0.0/24
  at all, and just lists r2's links, now without r4. That is the actual change. r1 floods the same LSA on,
  unchanged, and r3 passes it on in turn. So every router stores exactly the same set of LSAs, in its
  Link-State Database, or LSDB. And each one works out for itself that 10.4.0.0/24 is still reachable, by way
  of r3. Think of building a subway map. Every station posts its own list of direct tunnels, everyone copies
  every station's sheet into one binder, and then each station plots its own shortest route from the binder.
card: [0, ~, ~, 1, 2, ~, ~, ~, 3, ~, 4, ~, ~, ~, ~]
mark: [(none), ~, ~, down, 10.4.0.0/24, [RIP, "10.4/24 unreachable", "only r2's opinion"], (none), ~, ~, [OSPF, "r2's links: r1", "the actual change"], (none), [west, north, south, "east · 10.4.0.0/24"], [south, "east · 10.4.0.0/24"], (none), [west, north, south, "east · 10.4.0.0/24"]]
```

```show
title: Rumors versus fact sheets
text: The r2–r4 link fails. A distance-vector router passes on a conclusion; an OSPF router passes on the facts.
simplifies: Four routers and one subnet behind r4; RIP's periodic updates and OSPF's acknowledgments are left out.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 230], label: south}
    r4: {at: [460, 130], label: "east · 10.4.0.0/24"}
  links: [r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "What r1 learns":
    columns: [protocol, message, r1 knows]
    rows: []
simulate:
  - caption: The r2–r4 link fails.
    links: {r2:r4: down}
    ports: {r2:r4: {text: down, tone: bad}}
  - caption: With a distance-vector protocol like the Routing Information Protocol (RIP), r2 only tells r1 a conclusion, "I can't reach 10.4.0.0/24 any more", with no reason. r1 has to trust it and wait for another rumor.
    send: [{from: r2, to: r1, label: "RIP · 10.4/24 unreachable", pdu: {proto: RIP Response, Route: 10.4.0.0/24, Metric: 16 (unreachable), Reason: none given}, tag: [Metric], color: "#c92a2a"}]
    tables: {"What r1 learns": {set: [[RIP, "10.4/24 unreachable", "only r2's opinion"]]}}
  - caption: With OSPF, r2 floods a new copy of its own Router-LSA. It doesn't say anything about 10.4.0.0/24; it just lists r2's links, now without r4.
    send: [{from: r2, to: r1, label: "LSA r2 · links: r1", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r2, Adv Router: r2, Links: "p2p r1, stubs"}, tag: [LSA, Links], color: "#1c7ed6"}]
    tables: {"What r1 learns": {set: [[OSPF, "r2's links: r1", "the actual change"]]}}
  - caption: r1 floods the same LSA on, unchanged, and r3 passes it on in turn. Every router now holds identical facts and works out for itself that 10.4.0.0/24 is still reachable via r3.
    send:
      - {path: [r1, r3, r4], label: "LSA r2 (unchanged)", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r2, Adv Router: r2, Links: "p2p r1, stubs"}, tag: [Adv Router], color: "#1c7ed6"}
```

```quiz
question: "When r2 loses its link to r4, what does r2's new LSA contain?"
choices:
  - text: "A list of the subnets r2 can no longer reach"
    why: "That would be a conclusion, which is how distance-vector protocols work. An LSA only describes r2's own links."
  - text: "r2's remaining links and subnets, without the r4 link"
    correct: true
    why: "Each router describes only what is directly attached to it. Everyone else recomputes reachability from the updated facts."
  - text: "A copy of r2's new routing table"
    why: "OSPF never floods routing tables. Each router computes its own table from the LSDB."
```

## The 20-byte LSA header and freshness rules

Picture a notice board where every station pins up its own timetable, and copies are passed from
station to station. Each copy carries a version number, so a station that already holds a newer copy
throws an older one away. That only works if, of any two version numbers, one is clearly the newer.

On October 27, 1980, that rule broke on the ARPANET, whose routing was the first link-state protocol.
Its packet switches, called Interface Message Processors (IMPs), flooded routing updates, each with a
6-bit sequence number that wrapped around after 63.

Two IMPs, numbers 50 and 29, were failing and dropping bits. Three copies of one update from IMP 50 ended up in the network, identical except for
their sequence numbers: 44, 40 and 8, most likely one update resent from damaged memory with bits lost.
Under the ARPANET's comparison rule, 44 counted as newer than 40, 40 as newer than 8, and 8 as newer
than 44. So every IMP kept accepting and reflooding all three, around and around, until its buffers
and processor were full of them. The network was unusable for several hours.

```play
show: next
say: >-
  Picture a notice board where every station pins up its own timetable, and copies are passed from station
  to station. Each copy carries a version number, so a station that already holds a newer copy throws an
  older one away. That only works if, of any two version numbers, one is clearly the newer. On October 27,
  1980, that rule broke on the ARPANET, whose routing was the first link-state protocol. Its packet
  switches, called Interface Message Processors, or IMPs, flooded routing updates, each with a 6-bit
  sequence number that wrapped around after 63. Two IMPs, numbers 50 and 29, were failing and dropping
  bits. Three copies of one update from IMP 50 ended up in the network, identical except for their sequence
  numbers: 44, 40 and 8. Under the ARPANET's comparison rule, 44 counted as newer than 40, 40 as newer than
  8, and 8 as newer than 44. So every IMP kept accepting and reflooding all three, around and around, until
  its buffers and processor were full of them. The network was unusable for several hours.
card: [{still: 0}, ~, ~, ~, ~, 1, ~, ~, 2, 3]
mark: [(none), ~, ~, (none), [IMP A, IMP B], ["IMPs 50 and 29", failing], ["44", "40", "8"], ["newer than 40", "newer than 8", "newer than 44"], [IMP A, IMP B, buffers full], [IMP A, unusable for hours]]
```

```show
title: Three copies, each one "newer" than another
text: Step through the October 1980 ARPANET outage, when one routing update's sequence number lost bits.
simplifies: Two IMPs stand for the rest of the ARPANET, and the damaged resends are shown as one step; RFC 789 gives the full diagnosis.
stage:
  nodes:
    i1: {at: [40, 130], label: "IMPs 50 and 29"}
    i2: {at: [320, 30], label: IMP A}
    i3: {at: [320, 230], label: IMP B}
  links: [i1-i2, i1-i3, i2-i3]
tables:
  "Copies of IMP 50's update":
    columns: [sequence, in binary, counts as]
    rows:
      - ["44", "101100", "newer than 40"]
      - ["40", "101000", "newer than 8"]
      - ["8", "001000", "newer than 44"]
simulate:
  - caption: IMPs 50 and 29 are failing and dropping bits. An update from IMP 50, sequence 44, is resent from damaged memory, once as 40 and once as 8.
    ports: {i1:i2: {text: failing, tone: bad}, i1:i3: {text: failing, tone: bad}}
    send:
      - {from: i1, to: i2, label: "seq 44", color: "#1c7ed6"}
      - {from: i1, to: i3, label: "seq 40", color: "#e8590c", at: 1}
      - {from: i1, to: i2, label: "seq 8", color: "#c92a2a", at: 2}
  - caption: Each copy counts as newer than another, so each IMP accepts every copy that arrives and floods it on, around and around, until buffers and processors are full of them.
    send:
      - {from: i2, to: i3, label: "seq 8, 40, 44 …", color: "#868e96"}
      - {from: i3, to: i2, label: "seq 44, 8, 40 …", color: "#868e96", at: 1.5}
    ports: {i2:i3: {text: buffers full, tone: bad}, i3:i2: {text: buffers full, tone: bad}}
  - caption: The network was unusable for several hours. It came back when every IMP was patched to ignore IMP 50's updates.
    ports: {i1:i2: {text: ignored, tone: muted}, i1:i3: {text: ignored, tone: muted}, i2:i3: {text: unusable for hours, tone: bad}}
```

The engineers got the network back by patching every IMP to ignore IMP 50's updates (the box "how LS Age, the checksum and
the sequence space behave over time" below tells the rest of the story). RFC 2328 points to this outage when it explains how OSPF guards against the
same confusion.

**OSPF removes the ambiguity with a 32-bit
sequence number compared as a straight line (it never wraps around), a checksum on every LSA, and an age
that works like a time-to-live and retires any copy that circulates too long.** Those are three of the
header fields below.

```play
zoom: next
say: >-
  The engineers got it back by patching every IMP to ignore IMP 50's updates. That took hours, because the
  patch had to travel over the jammed network itself. Eric Rosen of Bolt Beranek and Newman wrote it up as
  RFC 789, and the OSPF specification points to his account when it explains how OSPF guards against the
  same confusion. OSPF makes the question, which copy is newer, impossible to get wrong. Its sequence number
  has 32 bits and only counts up: it never wraps around in a circle. Every LSA carries a checksum, so a copy damaged on the
  wire or in memory is caught. And every LSA has an age, which retires any copy that circulates too long.
  Those are three of the header fields coming up next.
mark: [(none), ~, ~, "one copy is always the newest", "a sequence number that only counts up", "a checksum on every LSA", "an age that retires a copy that circulates too long", ["a sequence number that only counts up", "a checksum on every LSA", "an age that retires a copy that circulates too long"]]
```

```mermaid
flowchart LR
  S["a sequence number that only counts up"] --> N["one copy is always the newest"]
  C["a checksum on every LSA"] --> N
  A["an age that retires a copy that circulates too long"] --> N
```

```quiz
question: "Why does OSPF's sequence number count up in a straight line, instead of wrapping around in a circle as the ARPANET's 6-bit one did?"
choices:
  - text: "So that of any two copies of an LSA, one is always clearly the newer"
    correct: true
    why: "A wrapping counter let three copies each look newer than another, which kept the 1980 ARPANET flooding the same update over and over."
  - text: "So that LSAs are smaller on the wire"
    why: "A 32-bit field is larger than the ARPANET's 6 bits. The point is a clear order, not size."
  - text: "So that routers can skip the checksum"
    why: "OSPF keeps the checksum as well. It and the age field cover the cases a sequence number can't."
```

Every LSA in OSPF version 2 (OSPFv2) starts with the same **20-byte header** (Request for Comments (RFC) 2328 §12.1). The Options bits and LS types for external routes, Not-So-Stubby Areas and opaque LSAs belong to later lessons; here you only need types 1 and 2.

Three of its fields together name the LSA, like a unique key. Three others decide which copy is newest.

```play
zoom: next
say: >-
  Every LSA in OSPF version 2 starts with the same 20-byte header. Here it is for r4's Router-LSA. LS Age
  counts the seconds since the LSA was originated, 29 here. The options are capability bits, and here only
  the E bit is set: external routing capable. LS Type says which LSA format follows, and 1 is a Router-LSA.
  Link State ID says what the LSA describes, and for a Router-LSA, that's the Router ID, 10.255.0.4. The
  Advertising Router is the Router ID of the router that originated the LSA, r4 again. Together, LS Type,
  Link State ID and Advertising Router name the LSA, like a unique key: two copies with the same three
  describe the same database entry. The LS Sequence Number is a version number, and the higher one is newer.
  The LS Checksum is a Fletcher checksum over the whole LSA except LS Age. And Length is the LSA's length in
  bytes, this header included, 72 here. Sequence number, checksum and age are the three fields that decide
  which copy is newest.
mark: [(none), ~, LS Age, E, LS Type, Link State ID, Advertising Router, [LS Type, Link State ID, Advertising Router], LS Sequence Number, LS Checksum, Length, [LS Sequence Number, LS Checksum, LS Age]]
```

```figure
type: header
title: OSPFv2 LSA header, for the Router-LSA of r4
note: "Layout from RFC 2328 Appendix A.4.1."
fields:
  - {name: LS Age, bits: 16, value: 29, about: "Seconds since the LSA was originated"}
  - {name: "DN", bits: 1, value: 0, about: "Down bit: loop prevention for VPN routes"}
  - {name: "O", bits: 1, value: 0, about: "Opaque LSAs supported"}
  - {name: "DC", bits: 1, value: 0, about: "Demand circuits supported"}
  - {name: "L", bits: 1, value: 0, about: "Used only in Hello and Database Description packets (RFC 5613); never set in an LSA"}
  - {name: "N/P", bits: 1, value: 0, about: "NSSA: this LSA is a Type 7 to translate"}
  - {name: "MC", bits: 1, value: 0, about: "Multicast extensions supported"}
  - {name: "E", bits: 1, value: 1, about: "External routing capable"}
  - {name: "MT", bits: 1, value: 0, about: "Multi-topology routing supported"}
  - {name: LS Type, bits: 8, value: 1, about: "LSA format: 1 Router, 2 Network, 3 Summary, 4 ASBR-Summary, 5 External, 7 NSSA"}
  - {name: Link State ID, bits: 32, value: "10.255.0.4", about: "What the LSA describes; for a Router-LSA, the Router ID"}
  - {name: Advertising Router, short: Adv. Router, bits: 32, value: "10.255.0.4", about: "Router ID of the router that originated the LSA"}
  - {name: LS Sequence Number, short: LS Seq, bits: 32, value: "0x80000009", highlight: true, about: "Version number; the higher one is newer"}
  - {name: LS Checksum, bits: 16, value: "0x1256", about: "Fletcher checksum of the LSA except LS Age"}
  - {name: Length, bits: 16, value: 72, about: "LSA length in bytes, including this header"}
```

| Field | Size | Worked example | Role |
|---|---|---|---|
| **LS Age** | 16 bits | `29` s | Seconds since origination; ticks up every second on every router up to `MaxAge` (`3600` s) |
| **Options** | 8 bits | `0x02` (`E`) | Area capabilities (`E`-bit external, `N/P`-bit Not-So-Stubby Area (NSSA), `DC`-bit demand circuit, `O`-bit opaque) |
| **LS Type** | 8 bits | `1` (Router) | Identifies the LSA format (`1` Router, `2` Network, `3` Summary, `4` Autonomous System Boundary Router (ASBR)-Summary, `5` External, `7` NSSA) |
| **Link State ID** | 32 bits | `10.255.0.4` | Identifies the object described (Router ID for Type 1, Designated Router (DR) interface Internet Protocol (IP) address for Type 2, network address for Type 3/5) |
| **Advertising Router** | 32 bits | `10.255.0.4` | The Router ID of the router that originated this LSA |
| **LS Sequence Number** | 32 bits | `0x80000009` | Monotonically increasing version number from `0x80000001` through `0x7fffffff` (signed 32-bit space) |
| **LS Checksum** | 16 bits | `0x1256` | Fletcher-16 checksum over the entire LSA **except** `LS Age` (because `LS Age` changes every second) |
| **Length** | 16 bits | `72` | Total LSA length in bytes, including this 20-byte header |

Two LSAs describe the **same** database entry when their triple `(LS Type, Link State ID, Advertising Router)` matches. When a router receives a copy of an LSA it already holds, it compares freshness in strict order (RFC 2328 §13.1):

1. **Higher LS Sequence Number wins.** Every topology change or 30-minute refresh (`LSRefreshTime = 1800` s) increments the sequence number by 1 and resets `LS Age` to `0`.
2. **Higher LS Checksum wins** if sequence numbers tie (RFC 2328 §13.1).
3. **`LS Age = MaxAge (3600 s)` wins** over a non-MaxAge copy, because setting `LS Age = 3600` is how OSPF **prematurely flushes** (withdraws) a dead LSA from every router in the area (RFC 2328 §14.1).
4. **Difference in LS Age > `MaxAgeDiff` (`900` s):** the younger copy wins; otherwise the two copies are treated as identical.

```play
zoom: next
say: >-
  When a router receives a copy of an LSA it already holds, it compares freshness in a strict order. First,
  the higher LS Sequence Number wins. Every topology change, and every 30-minute refresh, LSRefreshTime, 1800
  seconds, adds 1 to the sequence number and resets LS Age to 0. If the sequence numbers tie, the
  higher checksum wins. Next, a copy whose LS Age is MaxAge, 3600 seconds, wins over one that isn't. Setting LS Age to 3600
  is how OSPF flushes a dead LSA early from every router in the area. Last, if the two ages differ by more
  than MaxAgeDiff, 900 seconds, the younger copy wins. Otherwise the two copies are treated as identical.
mark: [(none), [1, "LS Sequence Number (+1 per change or 1800 s refresh)", the higher sequence number], ~, [2, LS Checksum, the higher checksum], [3, "LS Age = MaxAge (3600 s)", the MaxAge copy], ~, [4, "LS Age differs by more than MaxAgeDiff (900 s)", the younger copy], ~]
```

| Order | Compare | Which copy wins |
|---|---|---|
| 1 | LS Sequence Number (+1 per change or 1800 s refresh) | the higher sequence number |
| 2 | LS Checksum | the higher checksum |
| 3 | LS Age = MaxAge (3600 s) | the MaxAge copy |
| 4 | LS Age differs by more than MaxAgeDiff (900 s) | the younger copy |

<details class="deeper"><summary>Going deeper: how LS Age, the checksum and the sequence space behave over time</summary>

**Age moves in two ways.** While an LSA sits in a database, every router adds 1 to LS Age each
second. When a router floods it, it also adds **InfTransDelay** (the interface's transmit delay, 1
second by default) so the age accounts for time on the wire (RFC 2328 §13.3).

An LSA's age therefore tells you roughly how long ago its owner last refreshed it: a healthy LSDB shows ages between 0 and
1800 seconds, because every owner re-originates its LSAs every LSRefreshTime (30 minutes). An age
creeping past 1800 means the owner is gone or not refreshing.

**The checksum is checked, not just carried.** The Fletcher checksum (the one ISO connectionless datagrams use, RFC 2328 §12.1.7) is verified when an LSA arrives and re-verified every CheckAge (5 minutes) while it sits in
memory, so a router with corrupted memory finds its own bad copy (RFC 2328 §12.1.7, Appendix B).
Excluding LS Age is what lets the value stay constant as the LSA ages.

**The sequence space is linear, not circular.** It starts at 0x80000001 and ends at 0x7FFFFFFF.
To go past the end, the owner first flushes the LSA by flooding it at MaxAge, waits until every
neighbor has acknowledged the flush, then re-originates it at 0x80000001 (§12.1.6). At one change
every 5 seconds that takes centuries, so in practice you only see it in test labs that force it.

**Premature aging** is how an owner withdraws an LSA it no longer needs: a Network-LSA when the
router stops being DR (§13.4), or an external LSA whose route is gone (§14.1). It floods the LSA with LS Age 3600 and the
same sequence number; rule 3 above guarantees that copy wins everywhere.

**The 1980 ARPANET outage.** The patch that made every IMP ignore IMP 50's updates took hours, because it had to travel over the jammed network itself. Eric Rosen of Bolt Beranek and Newman wrote the outage up as [RFC 789](https://www.rfc-editor.org/rfc/rfc789.html). The routing code had worked as designed, he concluded: a hardware fault had made a high-priority process run wild and starve everything else.

**From a lollipop to a line.** OSPF's own numbering took two tries. Version 1 used a "lollipop" sequence space, a straight run of numbers that leads into a circle. Version 2, in 1991, replaced it with a plain straight line, compared as signed 32-bit integers, and RFC 1247 lists the change among the problems corrected in version 2. The same change added premature aging ([RFC 1247 Appendix F.2.1](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.2.1)).

</details>

Step through the freshness rules, including how a router withdraws an LSA early:

```play
show: next
say: >-
  Here r1 holds r4's Router-LSA with a sequence number ending in 5, and an age of 120 seconds. A copy
  arrives on its way from r4 through r2, with a sequence number ending in 6, one higher, and an age of 1
  second. The sequence number is compared first, and the higher one is newer, so r1 replaces its copy. Then a
  delayed copy shows up, with a sequence number ending in 5 and an age of 2 seconds. It's younger, but its
  sequence number is lower, so it's older. r1 keeps its copy and doesn't flood the stale one. Now r4 shuts
  down its OSPF process cleanly, and to withdraw its LSA at once, rather than letting it age out over an
  hour, it floods its current copy with LS Age set to MaxAge, 3600 seconds. The sequence and checksum are the
  same, but a MaxAge copy beats a non-MaxAge one, so r1 installs it. r1 floods it on, and removes the LSA
  from its database once every neighbor has acknowledged it.
card: [0, 1, ~, 2, ~, ~, 3, ~, 4]
mark: [["0x80000005", "120", held], "0x80000006", ["0x80000006", "1", higher sequence], older sequence, ~, ["0x80000006", "1", higher sequence], "3600", ["0x80000006", "3600", MaxAge copy wins], (none)]
```

```show
title: Which copy wins, and flushing with MaxAge
text: r1 compares incoming copies of r4's Router-LSA against the one it holds.
simplifies: Three routers in a line and one LSA. A real flush is acknowledged hop by hop like any other LSA.
stage:
  nodes:
    r4: {at: [40, 120], label: originator}
    r2: {at: [300, 120]}
    r1: {at: [560, 120]}
  links: [r4-r2, r2-r1]
tables:
  "r1's copy of r4's Router-LSA":
    columns: [sequence, LS Age, why kept]
    rows:
      - ["0x80000005", "120", held]
simulate:
  - caption: A copy arrives with sequence 0x80000006 and age 1. The sequence number is compared first, and the higher one is newer, so r1 replaces its copy.
    send: [{path: [r4, r2, r1], label: "LSU r4 seq 0x…06", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r4, Seq: "0x80000006", LS Age: 1}, tag: [Seq, LS Age], color: "#1c7ed6"}]
    tables: {"r1's copy of r4's Router-LSA": {set: [["0x80000006", "1", higher sequence]], del: ["0x80000005"]}}
  - caption: A delayed copy with sequence 0x80000005 and age 2 shows up. It is younger, but its sequence number is lower, so it is older. r1 keeps its copy and doesn't flood the stale one.
    send: [{from: r2, to: r1, label: "LSU r4 seq 0x…05", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r4, Seq: "0x80000005", LS Age: 2}, tag: [Seq, LS Age], color: "#1c7ed6", drop: "older sequence"}]
  - caption: r4 shuts down its OSPF process cleanly. To withdraw its LSA at once rather than letting it age out over an hour, it floods its current copy with LS Age set to MaxAge, 3600.
    send: [{path: [r4, r2, r1], label: "LSU r4 age 3600", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r4, Seq: "0x80000006", LS Age: 3600 (MaxAge)}, tag: [LS Age], new: [LS Age], color: "#c92a2a"}]
    tables: {"r1's copy of r4's Router-LSA": {set: [["0x80000006", "3600", MaxAge copy wins]]}}
  - caption: Same sequence and checksum, but a MaxAge copy beats a non-MaxAge one. r1 installs it, floods it on, and removes the LSA from its database once every neighbor has acknowledged it.
    tables: {"r1's copy of r4's Router-LSA": {del: ["0x80000006"]}}
```

A straight line has one drawback: it ends. That is why OSPF also has premature aging, the flush at MaxAge, which lets an owner start again from the beginning. The box "how LS Age, the checksum and the sequence space behave over time" above tells how OSPF arrived at this numbering.

```quiz
question: "`r1` holds two copies of `r4`'s Router-LSA. Copy A has sequence `0x80000006` and age 1500 s; copy B has sequence `0x80000005` and age 3 s. Which is newer?"
choices:
  - text: "Copy A"
    correct: true
    why: "The sequence number is compared first, and the higher one wins. Age only matters when sequence and checksum tie."
  - text: "Copy B, because it's younger"
    why: "Younger isn't newer here: age is one of the last tie-breakers, and the sequence numbers already differ."
  - text: "Whichever has the higher checksum"
    why: "The checksum is the second test, used only when the sequence numbers are equal."
```

## Building an intra-area map: Type 1 and Type 2 LSAs

Inside a single area, just two LSA types build the entire topology graph:

- **Type 1 Router-LSA (RFC 2328 §12.4.1):** originated by **every** router in the area. Its Link State ID and Advertising Router are both the router's own Router ID. Flags in it mark special roles: `B` for an Area Border Router (ABR), `E` for an ASBR, `V` for a virtual-link endpoint. Its body lists every active interface in the area, using four link types:
  - **Link Type 1 (Point-to-Point):** names the neighbor's Router ID, with the outgoing interface metric.
  - **Link Type 2 (Transit Network):** points to the DR's interface IP address on a broadcast Local Area Network (LAN), with the outgoing metric to enter the LAN.
  - **Link Type 3 (Stub Network):** carries an IP prefix and mask with no OSPF neighbor behind it. Examples: a loopback (`10.255.0.4/32`), a passive host LAN (`192.168.1.0/24`), or the `/31` subnet of a numbered point-to-point link. That is why one numbered point-to-point link produces **two** entries in the Router-LSA: a Type 1 link to the neighbor's Router ID, and a Type 3 stub link for the `/31` prefix itself.
  - **Link Type 4 (Virtual Link):** names the remote ABR's Router ID across a transit area.
- **Type 2 Network-LSA (RFC 2328 §12.4.2):** originated **only by the DR** of a broadcast LAN.
  - Its Link State ID is the DR's interface IP address on that LAN. It carries the LAN's subnet mask and the Router IDs of every attached router that is `Full` with the DR, the DR included.
  - It carries **no metric**. So in SPF, the edges leaving a Network-LSA to each attached router always cost **`0`**.

```play
zoom: next
say: >-
  Inside a single area, just two LSA types build the entire topology graph. The first is the Type 1
  Router-LSA, and every router in the area originates one. Its Link State ID and its Advertising Router are
  both the router's own Router ID. Flags in it mark special roles: B for an Area Border Router, E for an
  Autonomous System Boundary Router, and V for a virtual-link endpoint. Its body lists every active interface
  in the area, using four link types. A point-to-point link names the neighbor's Router ID. A transit network
  link points to the DR's interface IP address on a broadcast LAN. A stub network link carries an IP prefix
  and mask with no OSPF neighbor behind it, such as a loopback, a passive host LAN, or the /31 subnet of a
  numbered point-to-point link. And a virtual link names the remote ABR's Router ID across a transit area.
mark: [(none), (none), ["Link State ID, Advertising Router", "the router's own Router ID"], [Flags, "B: ABR, E: ASBR, V: virtual-link endpoint"], (none), ["Link type 1, Point-to-Point", "the neighbor's Router ID"], ["Link type 2, Transit Network", "the DR's interface IP address on the LAN"], ["Link type 3, Stub Network", "an IP prefix and mask, no OSPF neighbor behind it"], ["Link type 4, Virtual Link", "the remote ABR's Router ID"]]
```

| Router-LSA entry | What it holds |
|---|---|
| Link State ID, Advertising Router | the router's own Router ID |
| Flags | B: ABR, E: ASBR, V: virtual-link endpoint |
| Link type 1, Point-to-Point | the neighbor's Router ID |
| Link type 2, Transit Network | the DR's interface IP address on the LAN |
| Link type 3, Stub Network | an IP prefix and mask, no OSPF neighbor behind it |
| Link type 4, Virtual Link | the remote ABR's Router ID |

Why zero? Suppose `r3` and `r4` sit on a broadcast LAN with interface cost `15`. In the graph, `r3` has a cost-`15` edge into the Type 2 Network-LSA vertex, and the Network-LSA has a cost-`0` edge out to `r4`. Total cost `r3 → r4` is `15 + 0 = 15`, not `30`.

<details class="deeper"><summary>Going deeper: the bytes inside a Router-LSA and a Network-LSA</summary>

**Router-LSA** (RFC 2328 Appendix A.4.2), after the 20-byte header:

| Field | Size | Meaning |
|---|---|---|
| flags | 8 bits | five zero bits, then V (virtual-link endpoint), E (ASBR), B (ABR) |
| (zero) | 8 bits | reserved |
| # links | 16 bits | how many link entries follow |
| each link | 12 bytes | Link ID (4), Link Data (4), Type (1), number of type-of-service metrics (1, always 0), Metric (2) |

One link entry, `r4`'s loopback as a stub network:

```figure
type: header
title: "One Router-LSA link entry: r4's loopback 10.255.0.4/32 as a stub"
note: "Layout from RFC 2328 Appendix A.4.2."
fields:
  - {name: Link ID, bits: 32, value: "10.255.0.4", highlight: true, about: "For a stub: the network's IP address. For point-to-point: the neighbor's Router ID. For transit: the DR's interface address"}
  - {name: Link Data, bits: 32, value: "255.255.255.255", about: "For a stub: the network mask. For point-to-point and transit: this router's own interface address"}
  - {name: Type, bits: 8, value: 3, about: "1 point-to-point, 2 transit, 3 stub, 4 virtual link"}
  - {name: "# TOS", short: "#TOS", bits: 8, value: 0, about: "Number of extra type-of-service metrics: 0"}
  - {name: Metric, bits: 16, about: "The cost of using this link, 1 to 65,535"}
```

The meaning of Link ID and Link Data changes with Type, which is why FRR's `show ip ospf database
router` labels them per type: "(Link ID) Net" and "(Link Data) Network Mask" for a stub
(`link_id_desc` and `link_data_desc` in `ospfd/ospf_vty.c`).

So a Router-LSA is 24 + 12 × (number of links) bytes. The header figure above, `r4`'s Router-LSA at
72 bytes, carries (72 − 24) ÷ 12 = **4 links**: for example its loopback stub, a transit link to the
LAN, and a point-to-point link plus the stub for its `/31`. Count the entries in the lab's LSDB
output and the arithmetic should always agree with the Length field.

**Network-LSA** (Appendix A.4.3): after the header, a 4-byte Network Mask and then 4 bytes per
attached router (its Router ID). A LAN with four `Full` routers gives 20 + 4 + 16 = 40 bytes. There
is no metric field at all, which is where the cost-0 edge out of the LAN comes from.

The metric in a Router-LSA link is 16 bits (1–65,535). Summary and external LSAs, which you'll meet
with areas, use a 24-bit metric, so inter-area and external costs can exceed 65,535.

</details>

```quiz
question: "`r3` and `r4` share a broadcast LAN with interface cost `15`. What cost does SPF count for `r3` to reach `r4` across it?"
choices:
  - text: "`30`"
    why: "That counts the LAN twice. The edge leaving the Network-LSA costs `0`, so only `r3`'s own outgoing cost counts."
  - text: "`15`"
    correct: true
    why: "`r3` pays `15` to enter the LAN's Network-LSA vertex, and the Network-LSA's edges out to the attached routers cost `0`."
  - text: "`0`"
    why: "The Network-LSA's edge out is free, but `r3` still pays its own outgoing interface cost of `15` to enter the LAN."
```

Step through how Type 1 and Type 2 LSAs draw a point-to-point link and a LAN:

```play
show: next
say: >-
  Now watch Type 1 and Type 2 LSAs draw a graph. r1 and r3 share a point-to-point /31, and r3 and r4 share a
  broadcast LAN, where r4 is the DR. r1's Router-LSA goes out to r3, and it lists that one /31 link twice, as
  two separate entries. A point-to-point link names r3's Router ID, and becomes a graph edge from r1 to r3,
  cost 15. A stub link carries the /31 prefix itself, so one numbered point-to-point link makes two entries.
  r3's Router-LSA lists its side of the /31 the same way, plus a transit link that points at the LAN's DR
  interface address, with r3's outgoing cost, 15. The second type is the Type 2 Network-LSA, and only the DR
  of a broadcast LAN originates one, so here r4, the DR, floods it for the LAN. Its Link State ID is the DR's
  interface IP address on that LAN, and it carries the LAN's subnet mask and the Router IDs of every router
  that is Full with the DR, the DR included: here r3 and r4. It carries no metric at all, so in SPF, the
  edges leaving the LAN vertex to each attached router always cost 0. Why zero? From r3 to r4 across the
  LAN is 15 to enter the LAN vertex, plus 0 to leave it: 15 in total, not 30.
card: [0, ~, 1, ~, ~, 2, 3, ~, ~, 4, ~]
mark: [(none), ["RID 10.255.0.1", "RID 10.255.0.3", "LAN · Network-LSA", "RID 10.255.0.4 · DR"], "RID 10.255.0.1", ["r1 → r3", "r1 Router-LSA (p2p)"], ["r1 stub /31", "r1 Router-LSA (stub)"], ["r3 → r1", "r3 Router-LSA (p2p)", "r3 → LAN", "r3 Router-LSA (transit)"], "RID 10.255.0.4 · DR", ["LAN → r3, r4", "0", "r4 Network-LSA"], ["0", "LAN → r3, r4"], "cost 0 out", ["r3 → LAN", "r3 Router-LSA (transit)", "cost 0 out"]]
```

```show
title: Router-LSAs and a Network-LSA build the graph
text: r1 and r3 share a point-to-point /31; r3 and r4 share a broadcast LAN where r4 is DR.
simplifies: Only the LSAs and the graph edges they create; costs are the lab's example values and loopbacks are left out.
stage:
  nodes:
    r1: {at: [40, 40], label: "RID 10.255.0.1"}
    r3: {at: [420, 40], label: "RID 10.255.0.3"}
    sw: {at: [420, 260], kind: switch, label: "LAN · Network-LSA"}
    r4: {at: [40, 260], label: "RID 10.255.0.4 · DR"}
  links: [{r1-r3: "/31 · 15"}, {r3-sw: "15"}, {sw-r4: "15"}]
tables:
  "Edges in the SPF graph":
    columns: [edge, cost, described by]
    rows: []
simulate:
  - caption: r1's Router-LSA lists the /31 link twice. A point-to-point link names r3's Router ID, which becomes a graph edge, and a stub link carries the /31 prefix itself.
    send: [{from: r1, to: r3, label: "Type 1 · r1", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, LSA: Router-LSA 10.255.0.1, Links: "p2p 10.255.0.3, stub /31"}, tag: [LSA, Links], color: "#1c7ed6"}]
    tables: {"Edges in the SPF graph": {set: [["r1 → r3", "15", "r1 Router-LSA (p2p)"], ["r1 stub /31", "15", "r1 Router-LSA (stub)"]]}}
  - caption: r3's Router-LSA lists its side of the /31 the same way, plus a transit link pointing at the LAN's DR interface address, with r3's outgoing cost 15.
    send: [{from: r3, to: r1, label: "Type 1 · r3", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, LSA: Router-LSA 10.255.0.3, Links: "p2p 10.255.0.1, stub /31, transit"}, tag: [LSA, Links], color: "#1c7ed6"}]
    tables: {"Edges in the SPF graph": {set: [["r3 → r1", "15", "r3 Router-LSA (p2p)"], ["r3 → LAN", "15", "r3 Router-LSA (transit)"]]}}
  - caption: r4, the DR, also originates a Type 2 Network-LSA for the LAN, listing every Full router on it, r3 and r4. It carries no cost, so the edges leaving the LAN vertex cost 0.
    send: [{path: [r4, sw, r3], label: "Type 2 · LAN", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, LSA: Network-LSA (DR's LAN address), Adv Router: 10.255.0.4, Attached: "10.255.0.3, 10.255.0.4"}, tag: [LSA, Attached], color: "#2b8a3e"}]
    tables: {"Edges in the SPF graph": {set: [["LAN → r3, r4", "0", "r4 Network-LSA"]]}}
  - caption: From r3 to r4 across the LAN is 15 to enter the LAN vertex plus 0 to leave it, 15 in total, not 30.
    ports: {sw:r4: {text: cost 0 out, tone: ok}}
```

## Reliable flooding without TCP

Because OSPF runs directly over IP protocol 89, **RFC 2328 §13** builds hop-by-hop reliability into flooding itself:

1. **Originate and send.** A router adds a loopback or loses a link. It builds a new LSA (`Seq + 1`, `Age = 0`) and installs it in its own LSDB.
   - It wraps the LSA in a **Link State Update (LSU)** and sends it out every interface in that area that has a `Full` neighbor, or one still syncing in Exchange or Loading (§13.3).
   - On point-to-point links that goes to `224.0.0.5`; a DROther on a LAN sends to `224.0.0.6`, the AllDRouters address that the DR and Backup DR listen on.
2. **Flood onward and acknowledge.** Each neighbor compares the incoming LSA with its LSDB. If it is newer, the neighbor installs it and queues it for flooding on all its *other* interfaces, normally not back out the one it arrived on (a DR may, §13).
   - It also schedules a **delayed Link State Acknowledgment (LSAck)**, so one packet can acknowledge several LSAs. RFC 2328 §13.5 only asks that the delay be shorter than `RxmtInterval`; FRR waits `1` second by default.
3. **Retransmit if lost.** Until an LSAck comes back, the sender keeps the LSA on that neighbor's **Link State Retransmission List**. It resends it every `RxmtInterval` (`5` seconds by default).
4. **Stop loops on rings.** In a diamond or ring, a router receives the same LSA over two paths, milliseconds apart. The second copy has an **equal** sequence number, so the router **does not flood it again**. It sends a direct acknowledgment if one is needed. So flooding ends cleanly after one pass.

```play
zoom: next
say: >-
  OSPF runs directly over IP, as protocol 89, with no TCP underneath, so RFC 2328 builds hop-by-hop
  reliability into flooding itself. Say r4 adds a loopback. It builds a new LSA, with the sequence number
  plus 1 and an age of 0, and installs it in its own LSDB. Then it wraps the LSA in a Link State Update, an
  LSU, and sends it out every interface with a neighbor in Exchange or higher, here to r2 and r3. Each neighbor compares the
  incoming LSA with its LSDB. If it's newer, the neighbor installs it and floods it on all its other
  interfaces, not back to the neighbor it came from: r2 sends it to r1, and r1 floods it on to r3. In a ring
  like this one, a router receives the same LSA over two paths, milliseconds apart. The second copy has an
  equal sequence number, so the router doesn't flood it again, and each copy counts as an implied
  acknowledgment. So flooding ends cleanly after one pass. Every neighbor also schedules a delayed Link State
  Acknowledgment, an LSAck, so one packet can acknowledge several LSAs. RFC 2328 only asks that the delay be
  shorter than RxmtInterval, and FRR waits 1 second by default.
mark: [(none), "r4 (originator)", ~, "LSU (r4 Seq+1, Age 0)", (none), ["LSU (r4 Seq+1)", "LSU (r4 Seq+1, flooded on)"], ["LSU (r4 Seq+1, flooded on)", "LSU (r4 Seq+1, duplicate)"], ["Equal Seq -> do not re-flood,", each copy is an implied ack], ~, "LSAck (delayed ~1 s)", ~]
```

```mermaid
sequenceDiagram
  participant R4 as r4 (originator)
  participant R2 as r2 (north)
  participant R3 as r3 (south)
  participant R1 as r1 (west)
  R4->>R2: LSU (r4 Seq+1, Age 0)
  R4->>R3: LSU (r4 Seq+1, Age 0)
  R2->>R1: LSU (r4 Seq+1)
  R1->>R3: LSU (r4 Seq+1, flooded on)
  R3->>R1: LSU (r4 Seq+1, duplicate)
  Note over R1,R3: Equal Seq -> do not re-flood,<br/>each copy is an implied ack
  R2->>R4: LSAck (delayed ~1 s)
  R3->>R4: LSAck (delayed ~1 s)
  R1->>R2: LSAck (delayed ~1 s)
```

```play
show: next
say: >-
  Now step through it, with each router's copy of r4's Router-LSA in the table. r4 gets a new loopback, so
  its Router-LSA must change: r4 builds a new copy with the next sequence number, one higher, and LS Age 0,
  and installs it in its own LSDB before telling anyone. r4 wraps the LSA in an LSU and sends it out every
  interface with a neighbor in Exchange or higher, and r2 and r3 each find the copy newer, and install it. Until each neighbor
  acknowledges it, r4 keeps the LSA on that neighbor's retransmission list. Each one floods it on, not back
  to the neighbor it came from. r2's copy reaches r1 first, so r1 installs it and floods it on toward r3, just as
  r3's own copy reaches r1. The two copies that crossed on the r1 to r3 link are duplicates, with the same
  sequence number r1 and r3 already hold, so neither router installs or floods them. Each was waiting for the
  other to acknowledge this LSA, so the duplicate counts as an implied acknowledgment, and both clear that
  entry without sending an LSAck. About a second later, the delayed LSAcks go out, because waiting lets one
  LSAck cover several LSAs. r2 and r3 each acknowledge r4, and r1 acknowledges r2, but r3's LSAck is lost on
  the link. So r4 still has the LSA on r3's retransmission list. After RxmtInterval, 5 seconds by default, r4
  sends the LSU again, and for r3 this copy is a duplicate it wasn't waiting on, so r3 answers at once with a
  direct LSAck. Now r4's list is empty, every router holds the same copy of r4's LSA, and no router is
  waiting for an acknowledgment. Each one schedules an SPF run, and recomputes its routes with itself as the
  root.
card: [0, 1, 2, ~, 3, ~, 4, ~, 5, ~, ~, 6, 7, ~]
mark: [(none), [r4, "0x8000000A", originated], [r2, r3, "installed from r4"], awaiting ack, (none), [r1, "installed from r2"], [r1, r3, duplicate ignored], ~, (none), lost, awaiting ack, [r3, "duplicate: direct ack"], same everywhere, ~]
```

```show
title: One changed LSA floods across the area
text: Step through r4's new Router-LSA reaching every router, the duplicates that end the flood, and one lost acknowledgment.
simplifies: One area of point-to-point links and one LSA per packet, slowed down. The real flood takes milliseconds, the delayed acknowledgment about 1 second and a retransmission 5 seconds. Hellos and the SPF run itself are not shown.
stage:
  nodes:
    r1: {at: [40, 100], label: west}
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 170], label: south}
    r4: {at: [460, 100], label: east}
  links: [{r1-r2: cost 10}, {r1-r3: cost 10}, {r2-r4: cost 10}, {r3-r4: cost 10}]
tables:
  "Each router's copy of r4's Router-LSA":
    columns: [router, LS sequence, last event]
    rows:
      - [r1, "0x80000009", "-"]
      - [r2, "0x80000009", "-"]
      - [r3, "0x80000009", "-"]
      - [r4, "0x80000009", "-"]
simulate:
  - caption: r4 gets a new loopback, so its Router-LSA must change. r4 builds a new copy with LS Sequence Number 0x8000000A and LS Age 0, and installs it in its own LSDB before telling anyone.
    tables: {"Each router's copy of r4's Router-LSA": {set: [[r4, "0x8000000A", originated]]}}
  - caption: r4 wraps the LSA in a Link State Update (LSU) and sends it out every interface with a neighbor in Exchange or later; here both neighbors are Full. Until each neighbor acknowledges it, r4 keeps the LSA on that neighbor's retransmission list.
    send:
      - {from: r4, to: r2, label: "LSU r4 0x…0A", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r4, Seq: "0x8000000A", LS Age: 0}, tag: [LSA, Seq], color: "#1c7ed6"}
      - {from: r4, to: r3, color: "#1c7ed6"}
    ports:
      r4:r2: {text: awaiting ack, tone: warn}
      r4:r3: {text: awaiting ack, tone: warn}
    tables: {"Each router's copy of r4's Router-LSA": {set: [[r2, "0x8000000A", "installed from r4"], [r3, "0x8000000A", "installed from r4"]]}}
  - caption: r2 and r3 each install the newer copy and flood it out every other interface, not back to the neighbor it came from. r2's copy reaches r1 first, so r1 installs it and floods it out its interface facing r3, just as r3's own copy reaches r1.
    send:
      - {from: r2, to: r1, label: LSU, pdu: {proto: OSPF LS Update, Sent by: r2, LSA: Router-LSA of r4, Seq: "0x8000000A"}, tag: [Seq], color: "#1c7ed6"}
      - {from: r3, to: r1, pdu: {proto: OSPF LS Update, Sent by: r3, LSA: Router-LSA of r4, Seq: "0x8000000A"}, color: "#1c7ed6", at: 1}
      - {from: r1, to: r3, label: LSU (flooded on), pdu: {proto: OSPF LS Update, Sent by: r1, LSA: Router-LSA of r4, Seq: "0x8000000A"}, tag: [Seq], color: "#1c7ed6", at: 1}
    ports:
      r2:r1: {text: awaiting ack, tone: warn}
      r3:r1: {text: awaiting ack, tone: warn}
      r1:r3: {text: awaiting ack, tone: warn}
    tables: {"Each router's copy of r4's Router-LSA": {set: [[r1, "0x8000000A", "installed from r2"]]}}
  - caption: The two copies that crossed on the r1–r3 link are duplicates, with the same sequence number r1 and r3 already hold. Neither router installs or floods a duplicate. Each was waiting for the other to acknowledge this LSA, so the duplicate counts as an implied acknowledgment and both clear that entry without sending an LSAck.
    ports: {r1:r3: null, r3:r1: null}
    tables: {"Each router's copy of r4's Router-LSA": {set: [[r1, "0x8000000A", "duplicate ignored"], [r3, "0x8000000A", "duplicate ignored"]]}}
  - caption: About a second later the delayed Link State Acknowledgments (LSAcks) go out; waiting lets one LSAck cover several LSAs. r2 and r3 each acknowledge r4, and r1 acknowledges r2. r3's LSAck is lost on the link.
    send:
      - {from: r2, to: r4, label: LSAck, pdu: {proto: OSPF LS Ack, Sent by: r2, Acks: Router-LSA of r4, Seq: "0x8000000A", Kind: delayed}, tag: [Kind], color: "#2b8a3e"}
      - {from: r1, to: r2, label: LSAck, pdu: {proto: OSPF LS Ack, Sent by: r1, Acks: Router-LSA of r4, Seq: "0x8000000A", Kind: delayed}, tag: [Kind], color: "#2b8a3e", at: 1}
      - {from: r3, to: r4, label: LSAck, pdu: {proto: OSPF LS Ack, Sent by: r3, Acks: Router-LSA of r4, Seq: "0x8000000A", Kind: delayed}, tag: [Kind], color: "#2b8a3e", drop: lost, at: 1}
    ports: {r4:r2: null, r2:r1: null}
  - caption: r4 still has the LSA on r3's retransmission list, so after RxmtInterval (5 seconds) it sends the LSU again. For r3 this copy is a duplicate it was not waiting on, so r3 answers at once with a direct LSAck, and r4's list is empty.
    send:
      - {from: r4, to: r3, label: LSU (retransmit), pdu: {proto: OSPF LS Update, Sent by: r4, LSA: Router-LSA of r4, Seq: "0x8000000A", Kind: retransmission}, tag: [Kind], color: "#1c7ed6"}
      - {from: r3, to: r4, label: LSAck (direct), pdu: {proto: OSPF LS Ack, Sent by: r3, Acks: Router-LSA of r4, Seq: "0x8000000A", Kind: direct}, tag: [Kind], color: "#2b8a3e", at: 1.7}
    ports: {r4:r3: null}
    tables: {"Each router's copy of r4's Router-LSA": {set: [[r3, "0x8000000A", "duplicate: direct ack"]]}}
  - caption: Every router now holds the same copy of r4's LSA, sequence 0x8000000A, and no router is waiting for an acknowledgment. Each one schedules an SPF run and recomputes its routes with itself as the root.
    tables: {"Each router's copy of r4's Router-LSA": {set: [[r1, "0x8000000A", same everywhere], [r2, "0x8000000A", same everywhere], [r3, "0x8000000A", same everywhere], [r4, "0x8000000A", same everywhere]]}}
```

<details class="deeper"><summary>Going deeper: flooding scope and the receive procedure (RFC 2328 §13)</summary>

Every LSA type has a **flooding scope**, the part of the network it is allowed to reach:

| Scope | LSA types | Example |
|---|---|---|
| link-local | 9 (opaque) | graceful-restart notices, in the convergence labs |
| area | 1, 2, 3, 4, 7, 10 (opaque) | Router-LSAs never leave their area |
| autonomous system | 5, 11 (opaque) | external routes reach every normal area |

When an LS Update arrives, the receiver runs each LSA through §13 in order:

1. Verify the checksum and type.
2. Drop a type 5 that arrived in a stub area.
3. If the LSA is at MaxAge, the router holds no copy of it, and no neighbor is in Exchange or Loading,
   just acknowledge it.
4. Otherwise compare it with the database copy using the freshness rules:
   - **Newer:** if the database copy was installed more than MinLSArrival (1 second) ago, install the new
     one, flood it, acknowledge it and schedule SPF.
   - **The same instance:** treat it as a duplicate (implied or direct ack).
   - **Older:** in most cases, send the newer database copy back to the sender. That is how a neighbor holding stale
     data gets corrected.

One special case: a router that receives a **newer copy of its own LSA** (from before a reboot, say)
doesn't install it. It re-originates the LSA with a sequence number one higher than the received
one, or flushes it if it no longer wants it (§13.4). That's why a router that restarts quickly
shows sequence numbers that jump, not restart at 0x80000001.

**Answering old copies.** Until 1997, a router that received an old copy of an LSA simply threw it away, so a restarted owner's fresh LSA was discarded. RFC 2178 changed that: in most cases the router now answers by sending back its own newer copy ([RFC 2178 Appendix G.4](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.4)).

</details>

An interface that flaps up and down could flood the network with new LSAs. RFC 2328 Appendix B defines two guard timers against that:

- **`MinLSInterval` (`5` s):** the shortest wait before a router re-originates the same LSA.
- **`MinLSArrival` (`1` s):** the shortest gap before a router accepts another copy of the same LSA.

Implementations add their own configurable throttle timers on top, covered in the convergence labs.

Sending the newer copy back to a router that offers an old one also repairs LSAs stuck at MaxAge, on a slow link or because of a software bug. A restarted owner begins again at the lowest sequence number, so its fresh LSA looks older than the leftover. The leftover comes back to the owner, which picks the next higher number and floods again ([RFC 2178 Appendix G.4](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.4)).

```quiz
question: "In the flood above, `r1` receives `r4`'s new LSA via `r2` and then the same copy via `r3`. What does `r1` do with the second copy?"
choices:
  - text: "Installs it again and floods it out every interface"
    why: "Re-flooding equal copies would make flooding loop around the ring forever. An equal sequence number means a duplicate."
  - text: "Treats it as a duplicate: no install, no re-flood"
    correct: true
    why: "Same sequence number as the copy it holds, so it's not newer. If r1 was waiting for r3 to acknowledge this LSA, the duplicate also counts as an implied acknowledgment."
  - text: "Sends an LS Request to `r3` for the full LSA"
    why: "LS Requests are only used during database exchange (Loading). In flooding, the LSU already carries the full LSA."
```

```quiz
question: "`r3`'s LSAck for `r4`'s LSA is lost on the link. What happens next?"
choices:
  - text: "`r4` assumes `r3` has it, since `r3` is `Full`"
    why: "OSPF never assumes. Until an acknowledgment arrives, the LSA stays on r4's retransmission list for r3."
  - text: "`r4` resends the LSU to `r3` after `RxmtInterval` (5 s)"
    correct: true
    why: "r4 retransmits until it hears an acknowledgment. r3 sees a duplicate it wasn't waiting on and answers with a direct LSAck."
  - text: "`r3` floods the LSA back to `r4` to prove it has it"
    why: "On a point-to-point link a router doesn't flood an LSA back out the interface it arrived on. Proof comes as an LSAck, not an LSU."
```

## Interface cost and reference bandwidth

"Shortest" in OSPF means the **lowest total outgoing cost** along a path. By default, a router computes each interface's cost from its link speed:

`Cost = Reference Bandwidth / Interface Bandwidth`, as a whole number (with a minimum cost of `1`).

RFC 2328 doesn't define this formula at all. It only says each interface has a configurable cost. The reference-bandwidth idea came from vendors.

Cisco's Internetwork Operating System (IOS) still defaults it to `100` Mbps (Cisco's OSPF command reference for `auto-cost`, under Reference). On modern networks, that squeezes 100 Mbps, 1 Gbps, 10 Gbps and 100 Gbps links all down to cost **`1`**. A slow link looks the same as a 100-gigabit trunk. So some implementations raised the default, but **to different numbers, in different units**:

- **FRRouting (FRR) 10.4** defaults to **`100,000` Mbps (100 Gbps)**: a 10 Gbps link costs `10`. FRR rounds to the nearest whole number, not down. An interface whose speed the kernel can't report is treated as 10 Gbps. (FRR's own documentation still says 100 Mbps, and a source comment says kbps. But the code divides 100,000 by the interface speed in Mbps.)
- **Nokia SR Linux 25.10** defaults to **`400,000,000` kbps (400 Gbps)**: a 25 Gbps link costs `16`.

```play
zoom: next
say: >-
  Shortest, in OSPF, means the lowest total outgoing cost along a path. By default, a router computes each
  interface's cost from its link speed: the reference bandwidth divided by the interface bandwidth, as a
  whole number, with a minimum cost of 1. RFC 2328 doesn't define this formula at all. It only says each
  interface has a configurable cost, and the reference-bandwidth idea came from vendors. Cisco IOS still
  defaults it to 100 megabits per second, so on modern networks, 100 megabit, 1 gigabit, 10 gigabit and 100
  gigabit links all squeeze down to cost 1. A slow link looks the same as a 100-gigabit trunk. So vendors
  raised the default, but to different numbers, in different units. FRR 10.4 defaults to 100,000 megabits
  per second, 100 gigabits, so a 10 gigabit link costs 10. Nokia SR Linux defaults to 400 million
  kilobits per second, 400 gigabits, so a 25 gigabit link costs 16. Because every router computes its own
  outgoing costs independently, mixing vendor defaults without standardizing the reference bandwidth creates
  unintended asymmetric routing.
mark: [(none), (none), ~, ~, [Cisco IOS, 100 Mbps, "100 Mbps, 1 Gbps, 10 Gbps and 100 Gbps links all cost 1"], ~, (none), [FRR 10.4, "100,000 Mbps (100 Gbps)", a 10 Gbps link costs 10], [Nokia SR Linux 25.10, "400,000,000 kbps (400 Gbps)", a 25 Gbps link costs 16], (none)]
```

| Implementation | Default reference bandwidth | Cost = Reference Bandwidth / Interface Bandwidth |
|---|---|---|
| Cisco IOS | 100 Mbps | 100 Mbps, 1 Gbps, 10 Gbps and 100 Gbps links all cost 1 |
| FRR 10.4 | 100,000 Mbps (100 Gbps) | a 10 Gbps link costs 10 |
| Nokia SR Linux 25.10 | 400,000,000 kbps (400 Gbps) | a 25 Gbps link costs 16 |

Because every router computes its own outgoing interface costs independently, mixing vendor defaults without standardizing `reference-bandwidth` (or setting explicit link costs) creates unintended asymmetric routing.

Step through mixed reference bandwidths making one link cost differently in each direction:

```play
show: next
say: >-
  Here, one 25 gigabit link joins r1, running SR Linux, and r2, running FRR, and each end computes its own
  outgoing cost. r1 has a reference of 400 gigabits, so its outgoing cost on the link is 400 divided by 25,
  16. r2 has a reference of 100 gigabits, so its outgoing cost is 100 divided by 25, 4. Each router uses its
  own outgoing cost, so traffic from r1 to r4 avoids the cost of 16 and goes by way of r3, while traffic from
  r4 back to r1 uses the cost of 4, through r2. The same cable looks expensive leaving r1 and cheap leaving
  r2, so traffic leaves by one path and comes back by another. Setting the same reference bandwidth on every
  router fixes it.
card: [0, 1, 2, 3, ~, ~]
mark: [["SR Linux · ref 400 Gbps", "FRR · ref 100 Gbps", 25 Gbps], ["r1 → r2", "400 ÷ 25", "16", out cost 16], ["r2 → r1", "100 ÷ 25", "4", out cost 4], ["16", "4", out cost 16, out cost 4], ~, (none)]
```

```show
title: Two vendors, two defaults, two different costs
text: One 25 gigabit per second (Gbps) link between FRR r2 and SR Linux r1; each end computes its own outgoing cost.
simplifies: Only the costs of this one link are shown; the other links stay at cost 10.
stage:
  nodes:
    r1: {at: [40, 130], label: "SR Linux · ref 400 Gbps"}
    r2: {at: [300, 30], label: "FRR · ref 100 Gbps"}
    r3: {at: [300, 230]}
    r4: {at: [560, 130]}
  links: [{r1-r2: 25 Gbps}, {r1-r3: "10"}, {r2-r4: "10"}, {r3-r4: "10"}]
tables:
  "Cost of the r1–r2 link":
    columns: [direction, computed as, cost]
    rows: []
simulate:
  - caption: r1 runs SR Linux, with a reference of 400 Gbps. Its outgoing cost on the link is 400 ÷ 25 = 16.
    ports: {r1:r2: {text: out cost 16, tone: info}}
    tables: {"Cost of the r1–r2 link": {set: [["r1 → r2", "400 ÷ 25", "16"]]}}
  - caption: r2 runs FRR, with a reference of 100 Gbps. Its outgoing cost is 100 ÷ 25 = 4.
    ports: {r2:r1: {text: out cost 4, tone: info}}
    tables: {"Cost of the r1–r2 link": {set: [["r2 → r1", "100 ÷ 25", "4"]]}}
  - caption: Each router uses its own outgoing cost, so the same cable looks expensive leaving r1 and cheap leaving r2. Traffic can leave by one path and come back by another. Setting the same reference bandwidth on every router fixes it.
    send:
      - {path: [r1, r3, r4], label: "r1 → r4 avoids 16", color: "#e8590c", speed: 1400}
      - {path: [r4, r2, r1], label: "r4 → r1 uses cost 4", color: "#c2255c", at: 1.4, speed: 1400}
```

OSPF itself doesn't care what the number means. An administrator can assign the metric to stand for any mix of network characteristics, such as delay, bandwidth or dollar cost ([RFC 1245 §2.0](https://www.rfc-editor.org/rfc/rfc1245.html#section-2.0)). Dividing a reference bandwidth by the link speed is a convention that implementations apply to fill in a default. If a fast link is also an expensive one, nothing stops you from giving it a high cost.

<details class="deeper"><summary>Going deeper: where the idea of a free-form cost comes from</summary>

**What a cost stands for.** The idea that an administrator can assign the metric to stand for any mix of network characteristics is in John Moy's 1991 analysis of OSPF ([RFC 1245 §2.0](https://www.rfc-editor.org/rfc/rfc1245.html#section-2.0)).

</details>

```quiz
question: "FRR uses a 100 Gbps reference and SR Linux 400 Gbps. What does each compute as its outgoing cost on a 10 Gbps link they share?"
choices:
  - text: "Both 10, because the link speed is the same"
    why: "The speed is the same, but each router divides its own reference bandwidth by it, so the answers differ."
  - text: "FRR 10, SR Linux 40"
    correct: true
    why: "100 ÷ 10 = 10 and 400 ÷ 10 = 40. Each end of the link uses its own number, so the costs are asymmetric."
  - text: "They negotiate and agree on the lower one"
    why: "OSPF never negotiates cost. Each router sets its own outgoing cost independently."
```

## Dijkstra's two-phase SPF algorithm and Equal-Cost Multi-Path (ECMP)

Every router runs Dijkstra's SPF algorithm on its own (RFC 2328 §16.1), with **itself as the root** at cost `0`. It works in two phases:

1. **Phase 1: build the shortest-path tree (routers and transit networks only).**
   - Put yourself in the **SPF tree** at cost `0`.
   - Look at every link of the vertex you just added: point-to-point and transit links in a Router-LSA, or the attached routers in a Network-LSA. Check that the far vertex **points back** to you (the two-way check). This check reads LSAs; it is separate from the 2-Way neighbor state.
   - Add each far vertex to the **Candidate List**, or lower its cost there, with `total_cost = current_cost + outgoing_metric`. It inherits the first hop of the path that reached it.
   - If a candidate is reached at an **equal** best cost through a second next hop, **keep both next hops**. This is ECMP.
   - Pop the lowest-cost vertex from the Candidate List, move it into the SPF tree, and repeat until the Candidate List is empty.
2. **Phase 2 — Attach Stub networks:**
   - For every router in the SPF tree, read its Type 3 Stub links (loopbacks, host LANs, `/31` subnets). Install each prefix at `router_cost + stub_metric`, using that router's next hop(s).

Consider a diamond where `r1` reaches `r2` (cost `10`), `r2` reaches `r4` (cost `20`), `r1` reaches `r3` (cost `15`), and `r3–r4` share a broadcast LAN (cost `15`, Type 2 Network-LSA `Net`):

```play
zoom: next
say: >-
  Every router runs Dijkstra's SPF algorithm on its own, with itself as the root, at cost 0. It works in
  two phases. Phase 1 builds the shortest-path tree, of routers and transit networks only. Phase 2 then
  attaches the stub networks. Take this diamond, with r1 as the root. r1 reaches r2 at cost 10, and r2
  reaches r4 at cost 20. r1 reaches r3 at cost 15, and r3 and r4 share a broadcast LAN: 15 into the LAN's
  Type 2 Network-LSA vertex, Net, and 0 out of it.
mark: ["r1 (root)", (none), ~, ~, "r1 (root)", ["10", "20"], ["15", "Net (Type 2)", "0"]]
```

```mermaid
flowchart LR
  R1["r1 (root)"] -- "10" --- R2["r2"]
  R2 -- "20" --- R4["r4"]
  R1 -- "15" --- R3["r3"]
  R3 -- "15" --- N["Net (Type 2)"]
  N -- "0" --- R4
```

| Step | Popped vertex | Cost | Next hop(s) from `r1` | Newly relaxed candidates |
|---|---|---|---|---|
| 1 | `r1` | `0` | self | `(r2, 10, via r2)`, `(r3, 15, via r3)` |
| 2 | `r2` | `10` | `r2` | `(r4, 10+20=30, via r2)` |
| 3 | `r3` | `15` | `r3` | `(Net, 15+15=30, via r3)` |
| 4 | `Net` (Type 2) | `30` | `r3` | `(r4, 30+0=30, via r3)` — ties `r4` at `30`! |
| 5 | `r4` | **`30`** | **`r2` and `r3`** | — |

Step through the same table on the diamond:

```play
show: next
say: >-
  Here is r1's run. r1 puts itself in the SPF tree at cost 0. Then it looks at every link of the vertex it
  just added, checks that the far end points back to it, and puts each far vertex on the candidate list with
  its total cost: here r2 at 10, and r3 at 15. Next, it moves the cheapest candidate into the tree, and
  that's r2, at 10. r2's link adds r4 at 10 plus 20, 30, by way of r2. Then r3, at 15, joins the tree, and
  its transit link adds the LAN vertex, Net, at 15 plus 15, 30, by way of r3. Net joins the tree at 30. Its
  edge out to r4 costs 0, so r4 is reached at 30 plus 0, 30, by way of r3. That ties the 30 by way of r2, so
  r4 keeps both next hops: this is Equal-Cost Multi-Path, or ECMP. Traffic for r4 can use both paths,
  through r2, and through r3 and the LAN. r4, the last candidate, joins the tree at cost 30, with two next
  hops. In Phase 2, r1 attaches each router's stub links at that router's cost plus the stub's metric, so r4's
  loopback, with cost 0, attaches at 30, with both next hops.
card: [0, ~, 1, 2, ~, 3, 4, ~, ~, 5, ~, ~]
mark: [(none), [r1, self], [r2, "10", r3, "15"], [r2, "10"], [r4, "30", "10"], [r3, "15", net, "30"], net, [r4, "r2, r3"], "r2, r3", "r2, r3", [r4, "r2, r3", next hop], ~]
```

```show
title: r1 runs Dijkstra on the diamond
text: Each step pops the cheapest candidate into the tree and relaxes its links.
simplifies: Phase 1 only, with the costs from the table above; Phase 2 then attaches r4's loopback at cost 30.
stage:
  nodes:
    r1: {at: [40, 130], label: root}
    r2: {at: [320, 30]}
    r3: {at: [240, 230]}
    net: {at: [460, 230], kind: switch, label: "Net (Type 2)"}
    r4: {at: [640, 130]}
  links: [{r1-r2: "10"}, {r2-r4: "20"}, {r1-r3: "15"}, {r3-net: "15"}, {net-r4: "0"}]
tables:
  "r1's SPF":
    columns: [vertex, cost, next hops, status]
    rows:
      - [r1, "0", self, tree]
simulate:
  - caption: r1 sits in the tree at cost 0. Its links put r2 (10) and r3 (15) on the candidate list.
    tables: {"r1's SPF": {set: [[r2, "10", r2, candidate], [r3, "15", r3, candidate]]}}
  - caption: The cheapest candidate is r2 at 10, so it joins the tree. Its link adds r4 at 10 + 20 = 30 via r2.
    tables: {"r1's SPF": {set: [[r2, "10", r2, tree], [r4, "30", r2, candidate]]}}
  - caption: r3 at 15 joins the tree. Its transit link adds the LAN vertex Net at 15 + 15 = 30 via r3.
    tables: {"r1's SPF": {set: [[r3, "15", r3, tree], [net, "30", r3, candidate]]}}
  - caption: Net joins at 30. Its edge out to r4 costs 0, so r4 is reached at 30 + 0 = 30 via r3. That ties the 30 via r2, so r4 keeps both next hops.
    tables: {"r1's SPF": {set: [[net, "30", r3, tree], [r4, "30", "r2, r3", candidate]]}}
  - caption: r4 joins the tree at cost 30 with two next hops, Equal-Cost Multi-Path (ECMP). Traffic for r4 can use both paths.
    tables: {"r1's SPF": {set: [[r4, "30", "r2, r3", tree]]}}
    ports:
      r1:r2: {text: next hop, tone: ok}
      r1:r3: {text: next hop, tone: ok}
    send:
      - {path: [r1, r2, r4], label: flow A, color: "#e8590c"}
      - {path: [r1, r3, net, r4], label: flow B, color: "#e8590c", at: 1}
```

<details class="deeper"><summary>Going deeper: where next hops come from, and what SPF skips</summary>

SPF computes a **next hop** for every vertex, not just a cost (RFC 2328 §16.1.1):

- A vertex reached directly from the root over a point-to-point link gets the neighbor's interface
  address as next hop (taken from the neighbor's own Router-LSA link back to the root).
- A router reached across a LAN the root is attached to gets that router's address on the LAN.
- Any vertex further away simply **inherits** its parent's next hops. That's why ECMP appears where
  two equal paths split at the root and is copied down to everything behind the tie.

Some changes don't need the whole graph rebuilt. RFC 2328 §16.5 and §16.6 allow an **incremental** update
when only a summary (type 3/4) or external (type 5) LSA changes: those are leaves hung off the tree,
so the router just recomputes that one route.

Taking that shortcut is optional, and FRR 10.4's `ospfd`
takes it only for external LSAs: a changed type 5 or type 7 LSA goes to `ospf_ase_incremental_update()`,
while a changed type 3 or type 4 LSA schedules a full SPF run (`SPF_FLAG_SUMMARY_LSA_INSTALL` in
`ospf_lsa.c`).

An LSA merely refreshed with identical contents triggers no recalculation at all: RFC 2328
§13.2 asks for one only when the contents differ, and `ospfd` checks exactly that
(`ospf_lsa_different()`). Changes to Router- or Network-LSAs always need the full Phase 1 run.

Ties between different kinds of route don't arise inside SPF: the shortest-path tree only holds
intra-area paths. The order intra-area → inter-area → external route preference is applied later,
when routes are built from the tree and the summary and external LSAs (§16.2–16.4).

</details>

In Phase 2, `r4`'s stub loopback (`cost 0`) attaches at cost `30` with **both** next hops (`r2` and `r3`).

Whether a router actually installs both in its **Forwarding Information Base (FIB)** is a local setting:

- FRR installs as many equal-cost paths as it was built for: `64` in the container build these labs use, `16` in a default source build.
- SR Linux defaults to `max-ecmp-paths 1`, and installs only one path until you raise the limit.

```play
zoom: next
say: >-
  Whether a router actually installs both next hops in its Forwarding Information Base, or FIB, is a local
  setting. FRR installs as many equal-cost paths as it was built for: 64 in the container build these labs
  use, and 16 in a default source build. SR Linux defaults to max ECMP paths 1, and installs only one path
  until you raise the limit. Changing that limit is purely local, and floods no LSAs.
mark: [(none), ["FRR, container build these labs use", "64", "FRR, default source build", "16"], ["SR Linux", "1 (max-ecmp-paths 1)"], (none)]
```

| Router | Equal-cost paths it installs by default |
|---|---|
| FRR, container build these labs use | 64 |
| FRR, default source build | 16 |
| SR Linux | 1 (max-ecmp-paths 1) |

Changing `max-ecmp-paths` is purely local and floods no LSAs.

Now run SPF yourself on a bigger area. This card computes each step with the rules above, so you can
change the costs and watch the tree move. Two rules from RFC 2328 §16.1 show up here that the diamond
didn't need:

- When two candidates cost the same, a **network vertex goes first** ("in order to necessarily find
  all equal-cost paths", step 3).
- A candidate reached at a **higher** cost than it already has is simply left alone (step 2d).

Try it: step through, then click the `r4–r5` link and fail it, or set `r1–r2` to `30`. Then compare
the table of what changed.

```show
title: "Try it: r1's SPF, then change a cost"
text: Step through r1's Dijkstra run, then click a link to change its cost or fail it and run SPF again.
engine: spf
simplifies: Phase 1 only (routers and one transit network, no stub prefixes); every link passes the two-way check, and a failed link is down in both directions.
spf: {root: r1, protocol: ospf}
stage:
  nodes:
    r1: {at: [40, 140], label: root}
    r2: [230, 40]
    r3: [230, 240]
    r4: [440, 40]
    lan: {at: [440, 240], kind: switch}
    r5: [650, 40]
    r6: [650, 240]
  links: [{r1-r2: 10}, {r1-r3: 10}, {r2-r3: 20}, {r2-r4: 10}, {r3-lan: 10}, {r6-lan: 10}, {r4-r5: 10}, {r6-r5: 10}]
```

The numbers on links to `lan` are each router's own output cost into the LAN; the way out of the LAN
to any router attached to it costs `0`, because a Network-LSA carries no metric (RFC 2328 Appendix
A.4.3). That's why `r6` ends up at `10 + 10 + 0 = 20` from `r1`.

Dijkstra's algorithm builds paths in order of increasing length, which is why a router can call a vertex finished the moment it is picked: nothing found later can be shorter. The method still works when a road's length depends on the direction you travel. OSPF needs exactly that, since each end of a link sets its own cost ([Dijkstra, 1959](https://ir.cwi.nl/pub/9256/9256D.pdf)).

<details class="deeper"><summary>Going deeper: Dijkstra's paper</summary>

**Dijkstra's paper.** Edsger Dijkstra published the algorithm in 1959, in a paper of three pages, while at the Mathematical Center in Amsterdam ([Dijkstra, 1959](https://ir.cwi.nl/pub/9256/9256D.pdf)).

</details>

```quiz
question: "In the diamond above, why does `r1` end up with two next hops for `r4`'s loopback?"
choices:
  - text: "Both paths cost exactly `30`, so SPF keeps both first hops"
    correct: true
    why: "When a vertex is reached at an equal best cost through a second next hop, SPF keeps both: that's ECMP. The loopback stub then inherits both."
  - text: "`r2` and `r3` each advertise `r4`'s loopback in their own LSAs"
    why: "Only `r4` advertises its loopback, as a stub link in its own Router-LSA. The two next hops come from the two equal paths to `r4`."
  - text: "The path through `r2` is kept as a backup"
    why: "Plain SPF keeps no backup path. Both next hops are used together because their costs tie."
  - text: "SR Linux always installs two paths"
    why: "It's the reverse: SR Linux defaults to `max-ecmp-paths 1`. SPF finds both paths either way; how many get installed is a local limit."
```

## What goes wrong and how you see it

- **Asymmetric routing from mismatched reference bandwidth:** one vendor's default gives cost `16` and another's gives `10`, so traffic goes one way and comes back another. Check the outgoing metrics in each router's OSPF interface table and Router-LSA.
- **A link missing its other half in the LSDB:** a link is listed in `r1`'s Router-LSA but not in `r2`'s. Or one side lists a Transit Network while the other lists Point-to-Point. Phase 1's two-way check silently skips the edge. Both routers show `Full`, yet no routes cross the link.
- **A missing ECMP next hop on one router:** one vendor installs two next hops and the other installs only one. The LSDB and the SPF cost match, so look at the local multipath limits (`max-ecmp-paths` / `maximum-paths`), not the LSDB.
- **Stale LSAs:** a router crashes without flushing its LSAs. Its neighbors hold them until `LS Age` reaches `MaxAge` (`3600` s). But Phase 1 stops routing through the dead router as soon as its neighbors drop it from their own Router-LSAs.

```play
zoom: next
say: >-
  Here's what goes wrong, and how you see it. Mismatched reference bandwidths give asymmetric routing:
  traffic goes one way and comes back another. Check the outgoing metrics in each router's OSPF interface
  table and its Router-LSA. Next, a link can be missing its other half in the LSDB: listed in r1's
  Router-LSA but not in r2's, or Transit Network on one side and Point-to-Point on the other. Phase 1's
  two-way check silently skips the edge, so both routers show Full, yet no routes cross the link. If one
  router is missing an ECMP next hop, the LSDB and the SPF cost match, so look at the local multipath limits,
  not the LSDB. And when a router crashes without flushing its LSAs, its neighbors hold them until LS Age
  reaches MaxAge, 3600 seconds. But Phase 1 stops routing through the dead router as soon as its neighbors
  drop it from their own Router-LSAs.
mark: [(none), [Asymmetric routing from mismatched reference bandwidth, "outgoing metrics in each router's OSPF interface table and Router-LSA"], ~, [A link missing its other half in the LSDB, "both routers show Full, yet no routes cross the link"], ~, [A missing ECMP next hop on one router, "local multipath limits (max-ecmp-paths / maximum-paths), not the LSDB"], [Stale LSAs after a crash, "held until LS Age reaches MaxAge (3600 s); SPF stops using the router sooner"], ~]
```

| Fault | What you see, and where to look |
|---|---|
| Asymmetric routing from mismatched reference bandwidth | outgoing metrics in each router's OSPF interface table and Router-LSA |
| A link missing its other half in the LSDB | both routers show Full, yet no routes cross the link |
| A missing ECMP next hop on one router | local multipath limits (max-ecmp-paths / maximum-paths), not the LSDB |
| Stale LSAs after a crash | held until LS Age reaches MaxAge (3600 s); SPF stops using the router sooner |

Step through a link that both ends see as Full but SPF refuses to use:

```play
show: next
say: >-
  Here, r1 calls its link to r2 point-to-point, while r2 calls it a transit network. Their Hellos match, both
  with 10 and 40 seconds, so r1 and r2 reach Full and swap LSAs. r1's Router-LSA lists a point-to-point
  link to r2's Router ID. r2's Router-LSA lists a transit link to a LAN, and no Network-LSA for that LAN ever
  appears. In Phase 1, r1's SPF finds that r2 doesn't point back at r1, so the two-way check silently skips
  the edge. Both routers still show Full, yet no routes cross the link.
card: [0, 1, 2, 3, 4, ~]
mark: [[point-to-point, broadcast], Full, [r1 Router-LSA, p2p link to r2], [r2 Router-LSA, transit to a LAN], no two-way, no two-way]
```

```show
title: The two-way check drops a one-sided link
text: r1 calls the link to r2 point-to-point; r2 calls it a transit network.
simplifies: Only the r1–r2 link and the LSA entries that describe it; the rest of the area is unchanged.
stage:
  nodes:
    r1: {at: [40, 130], label: point-to-point}
    r2: {at: [300, 130], label: broadcast}
    r3: {at: [560, 130]}
  links: [r1-r2, r2-r3]
tables:
  "Does each end point back?":
    columns: [LSA, describes r1–r2 as]
    rows: []
simulate:
  - caption: Hellos match (both use 10 and 40 seconds), so r1 and r2 reach Full and swap LSAs.
    ports: {r1:r2: {text: Full, tone: ok}, r2:r1: {text: Full, tone: ok}}
  - caption: r1's Router-LSA lists a point-to-point link to Router ID r2.
    send: [{from: r1, to: r2, label: "Type 1 · p2p r2", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r1, Link type: 1 point-to-point, Link ID: r2's Router ID}, tag: [Link type], color: "#1c7ed6"}]
    tables: {"Does each end point back?": {set: [[r1 Router-LSA, "p2p link to r2"]]}}
  - caption: r2's Router-LSA lists a transit link to a LAN, and no Network-LSA for that LAN ever appears.
    send: [{from: r2, to: r1, label: "Type 1 · transit", pdu: {proto: OSPF LS Update, LSA: Router-LSA of r2, Link type: 2 transit, Link ID: DR address of a LAN}, tag: [Link type], color: "#1c7ed6"}]
    tables: {"Does each end point back?": {set: [[r2 Router-LSA, "transit to a LAN"]]}}
  - caption: In Phase 1, r1's SPF finds that r2 doesn't point back at r1, so it skips the edge. Both still show Full, yet no routes cross the link.
    links: {r1:r2: blocked}
    ports: {r1:r2: {text: no two-way, tone: bad}, r2:r1: {text: no two-way, tone: bad}}
```

```quiz
question: "A router crashes without flushing its LSAs. How long do the other routers keep routing through it?"
choices:
  - text: "Up to an hour, until its LSAs reach MaxAge"
    why: "The stale LSAs do linger until MaxAge, but SPF stops using the router much sooner, once its neighbors drop it from their own Router-LSAs."
  - text: "Only until its neighbors declare it dead and drop it from their Router-LSAs"
    correct: true
    why: "SPF's two-way check needs the neighbors to point back at the dead router. Once they stop, no path runs through it."
  - text: "Forever, until someone clears the LSDB by hand"
    why: "OSPF cleans up on its own: neighbors notice within the dead interval and old LSAs age out at MaxAge."
```

## Seen in a running lab

`ospf-lsdb-spf-lsa-flooding` shows the database this lesson describes on real routers.

**One Router-LSA in full.** `r4`'s own LSA from an FRR router's database: the header fields from
the figure above and one entry per link, whose count matches the Length field:

```play
zoom: next
say: >-
  Here is a real Router-LSA: r4's own, as r2 stores it in the LSA flooding lab, after Task 1 added
  10.255.104.4/32. The header comes first. Who made it: Advertising Router 10.255.0.4, r4 itself. Which copy
  it is: the LS Seq Number line. And its Length, 84 bytes. Keep 84 in mind. Five links follow, and 84 bytes is
  the 20-byte header, 4 bytes of flags and link count, and 5 links of 12 bytes each.
mark: [(none), (none), "Advertising Router: 10.255.0.4", "LS Seq Number: 80000008", "Length: 84", ~, ["Number of Links: 5", "Length: 84"]]
```

```text
r2# show ip ospf database router 10.255.0.4
...
  LS age: 30
  Options: 0x2  : *|-|-|-|-|-|E|-
  LS Flags: 0x6
  Flags: 0x0
  LS Type: router-LSA
  Link State ID: 10.255.0.4
  Advertising Router: 10.255.0.4
  LS Seq Number: 80000008
  Checksum: 0xbb4f
  Length: 84

   Number of Links: 5
```

```play
zoom: next
say: >-
  The first link is a stub: r4's loopback, network 10.255.0.4 and mask 255.255.255.255, at cost 0. Next, a
  point-to-point link names the neighbor by Router ID, r2, 10.255.0.2. Its Link Data is r4's own address on
  that link, 10.0.3.1, and its cost is 10.
mark: [["Net: 10.255.0.4", "Network Mask: 255.255.255.255", "TOS 0 Metric: 0"], ["another Router (point-to-point)", "Neighboring Router ID: 10.255.0.2"], ["Router Interface address: 10.0.3.1", "TOS 0 Metric: 10"]]
```

```text
    Link connected to: Stub Network
     (Link ID) Net: 10.255.0.4
     (Link Data) Network Mask: 255.255.255.255
      Number of TOS metrics: 0
       TOS 0 Metric: 0

    Link connected to: another Router (point-to-point)
     (Link ID) Neighboring Router ID: 10.255.0.2
     (Link Data) Router Interface address: 10.0.3.1
      Number of TOS metrics: 0
       TOS 0 Metric: 10
```

```play
zoom: next
say: >-
  The /31 on that cable comes as a separate stub: network 10.0.3.0, mask 255.255.255.254. A transit link
  points at the r3 to r4 LAN by its DR's address, 10.0.4.1, with r4's own address on the LAN, 10.0.4.2, as
  Link Data. And the last stub is the 10.255.104.4/32 that Task 1 added. That's five links, so 84 bytes.
mark: [["Net: 10.0.3.0", "Network Mask: 255.255.255.254"], ["a Transit Network", "Designated Router address: 10.0.4.1", "Router Interface address: 10.0.4.2"], "Net: 10.255.104.4", (none)]
```

```text
    Link connected to: Stub Network
     (Link ID) Net: 10.0.3.0
     (Link Data) Network Mask: 255.255.255.254
      Number of TOS metrics: 0
       TOS 0 Metric: 10

    Link connected to: a Transit Network
     (Link ID) Designated Router address: 10.0.4.1
     (Link Data) Router Interface address: 10.0.4.2
      Number of TOS metrics: 0
       TOS 0 Metric: 10

    Link connected to: Stub Network
     (Link ID) Net: 10.255.104.4
     (Link Data) Network Mask: 255.255.255.255
      Number of TOS metrics: 0
       TOS 0 Metric: 0
```

This is r4's LSA as r2 stores it, after Task 1 of that lab added `10.255.104.4/32`.

- **The header** is the 20-byte LSA header: age in seconds, the `E` option bit (this area accepts
  external routes), type, Link State ID and Advertising Router (both r4's Router ID for a
  Router-LSA), sequence number and checksum.
- **`Length: 84`** is the 20-byte header, 4 bytes of flags and link count, and 5 links of 12 bytes each.
- **The five links** show every kind a Router-LSA carries. There are stubs for the loopbacks and for
  the `/31` to r2 (Link ID is the network, Link Data its mask). There is a point-to-point link to r2's
  Router ID (Link Data is r4's own interface address). And there is a transit link to the r3–r4 LAN,
  named by the DR's address `10.0.4.1`.

The `/30` of that LAN has no stub entry: the Network-LSA below carries its mask.

Step through the same output a few lines at a time:

```show
title: Reading r4's Router-LSA, header first
text: r4's Router-LSA as r2 stores it, after Task 1 of ospf-lsdb-spf-lsa-flooding added 10.255.104.4/32.
simplifies: The flag lines, and FRR's line under each link that counts its TOS metrics (0), are left out.
scene: {type: terminal, host: "r2 (FRR 10.4.1)", prompt: "r2#", from: "ospf-lsdb-spf-lsa-flooding after Task 1, r2's database (throwaway run, Dec 21)"}
simulate:
  - caption: "The header first: who made it (Advertising Router 10.255.0.4, r4 itself), which copy it is (sequence 80000008) and its Length, 84 bytes. Keep 84 in mind."
    run:
      cmd: show ip ospf database router 10.255.0.4
      out: |2
          LS age: 30
          Options: 0x2  : *|-|-|-|-|-|E|-
          LS Type: router-LSA
          Link State ID: 10.255.0.4
          Advertising Router: 10.255.0.4
          LS Seq Number: 80000008
          Checksum: 0xbb4f
          Length: 84
      hl: {"LS Seq Number: 80000008": info, "Length: 84": warn}
  - caption: "Five links follow. 84 bytes is the 20-byte header, 4 bytes of flags and link count, and 5 links of 12 bytes each. The first is a stub: r4's loopback, network and mask, cost 0."
    run:
      cmd: ""
      out: |2
           Number of Links: 5
        
            Link connected to: Stub Network
             (Link ID) Net: 10.255.0.4
             (Link Data) Network Mask: 255.255.255.255
               TOS 0 Metric: 0
      hl: {"Number of Links: 5": warn, "Net: 10.255.0.4": info}
  - caption: "A point-to-point link names the neighbor by Router ID, r2, with r4's own address on it as Link Data. The /31 on that cable comes as a separate stub, network and mask."
    run:
      cmd: ""
      out: |2
            Link connected to: another Router (point-to-point)
             (Link ID) Neighboring Router ID: 10.255.0.2
             (Link Data) Router Interface address: 10.0.3.1
               TOS 0 Metric: 10
        
            Link connected to: Stub Network
             (Link ID) Net: 10.0.3.0
             (Link Data) Network Mask: 255.255.255.254
               TOS 0 Metric: 10
      hl: {"another Router (point-to-point)": ok, "Neighboring Router ID: 10.255.0.2": ok}
  - caption: "A transit link points at the r3–r4 LAN by its DR's address, 10.0.4.1. And the last stub is the 10.255.104.4/32 that Task 1 added: five links, so 84 bytes."
    run:
      cmd: ""
      out: |2
            Link connected to: a Transit Network
             (Link ID) Designated Router address: 10.0.4.1
             (Link Data) Router Interface address: 10.0.4.2
               TOS 0 Metric: 10
        
            Link connected to: Stub Network
             (Link ID) Net: 10.255.104.4
             (Link Data) Network Mask: 255.255.255.255
               TOS 0 Metric: 0
      hl: {"a Transit Network": info, "Designated Router address: 10.0.4.1": info, "Net: 10.255.104.4": warn}
```

**The LAN's Network-LSA.** The DR's LSA listing every attached router, and no metric:

```play
zoom: next
say: >-
  Next, the LAN's Network-LSA. r3 is the DR on the r3 to r4 LAN, so it originates this LSA, Advertising
  Router 10.255.0.3, and names it after its own interface address on the LAN, 10.0.4.1. The body is just the
  mask, /30, and the Router IDs of every router Full with the DR, r3 itself included. That's 20 header bytes,
  4 for the mask, and 4 per attached router: 32 in all. There is no metric field, so SPF counts the hop from
  the LAN back to each router as cost 0.
mark: [(none), ["Advertising Router: 10.255.0.3", "Link State ID: 10.0.4.1 (address of Designated Router)"], ["Network Mask: /30", "Attached Router: 10.255.0.3", "Attached Router: 10.255.0.4"], "Length: 32", (none)]
```

```text
r2# show ip ospf database network
...
  LS age: 32
  Options: 0x2  : *|-|-|-|-|-|E|-
  LS Flags: 0x6
  LS Type: network-LSA
  Link State ID: 10.0.4.1 (address of Designated Router)
  Advertising Router: 10.255.0.3
  LS Seq Number: 80000001
  Checksum: 0x55d0
  Length: 32

  Network Mask: /30
        Attached Router: 10.255.0.3

        Attached Router: 10.255.0.4
```

r3 is the DR on the r3–r4 LAN, so it originates this LSA (`Advertising Router: 10.255.0.3`) and names
it after its own interface address on the LAN, `10.0.4.1`.

The body is just the mask and the Router
IDs of every router `Full` with the DR, r3 itself included: 20 header bytes, 4 for the mask, 4 per
attached router, 32 in all. There is no metric field; SPF counts the hop from the LAN back to each
router as cost 0.

**SPF's result.** The routes FRR router `r4` computed in `ospf-lsdb-spf-ecmp`, with costs and
equal-cost next hops:

```play
zoom: next
say: >-
  And here is SPF's result: the routes FRR router r4 computed in the ECMP lab, with costs and equal-cost
  next hops. N marks an intra-area network route, and the number in brackets is the total SPF cost from r4.
  The series' previous step set per-link costs, so r4's eth1 costs 20 and eth2 15, and they aren't all 10.
mark: [(none), (none), ["10.0.3.0/31           [20]", "10.0.4.0/30           [15]"]]
```

```text
r4# show ip ospf route
============ OSPF network routing table ============
N    10.0.1.0/31           [30] area: 0.0.0.0
                           via 10.0.3.0, eth1
N    10.0.2.0/31           [30] area: 0.0.0.0
                           via 10.0.4.1, eth2
N    10.0.3.0/31           [20] area: 0.0.0.0
                           directly attached to eth1
N    10.0.4.0/30           [15] area: 0.0.0.0
                           directly attached to eth2
```

```play
zoom: next
say: >-
  The rest of the table holds the loopbacks. 10.255.0.1/32, r1's loopback, costs 30 both ways round the
  diamond, so SPF keeps both next hops: r2, at 10.0.3.0 on eth1, and r3, at 10.0.4.1 on eth2. The router and
  external tables are empty, because this single-area lab has no ABR or ASBR.
mark: [(none), ["10.255.0.1/32         [30]", "via 10.0.3.0, eth1\n                           via 10.0.4.1, eth2"], ["OSPF router routing table", "OSPF external routing table"]]
```

```text
N    10.255.0.1/32         [30] area: 0.0.0.0
                           via 10.0.3.0, eth1
                           via 10.0.4.1, eth2
N    10.255.0.2/32         [20] area: 0.0.0.0
                           via 10.0.3.0, eth1
N    10.255.0.3/32         [15] area: 0.0.0.0
                           via 10.0.4.1, eth2
N    10.255.0.4/32         [0] area: 0.0.0.0
                           directly attached to lo
...
============ OSPF router routing table =============

============ OSPF external routing table ===========
```

`N` marks an intra-area network route; the number in brackets is the total SPF cost from r4. The
series' previous step set per-link costs (r4's `eth1` costs 20, `eth2` 15), so they are not all 10. `10.255.0.1/32`, r1's loopback, costs 30 both ways round the diamond, so SPF keeps both
next hops: r2 (`10.0.3.0` on `eth1`) and r3 (`10.0.4.1` on `eth2`). The router and external tables
are empty because this single-area lab has no ABR or ASBR.

## Summary

- An OSPF router floods facts about its own links, not conclusions about routes. Every router in the area stores the
  same LSAs and works out its own paths.
- LS Type, Link State ID and Advertising Router together name an LSA. The sequence number, then the checksum, then the
  age decide which of two copies is newer.
- An owner refreshes its LSAs every 30 minutes. It withdraws one early by flooding it with an age of 3,600 seconds.
- Every router originates a Type 1 Router-LSA for its links. The DR of a broadcast LAN adds a Type 2 Network-LSA, which
  carries no metric, so leaving the LAN costs 0.
- Flooding is reliable without TCP: a router resends an LSA every 5 seconds until the neighbor acknowledges it, and it
  does not flood a duplicate again.
- Cost is set separately at each end of a link. Vendors use different default reference bandwidths, which can make
  routing asymmetric.
- SPF first builds a tree of routers and transit networks, then attaches the stub prefixes. When two paths tie, it
  keeps both next hops.
- SPF uses a link only if both ends describe it to each other, so a neighbor can be Full while no route crosses the link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link-State Advertisement (LSA) | A router's fact sheet about its own directly attached links and subnets | The Link-State Database: facts, not rumors |
| Link-State Database (LSDB) | The set of LSAs a router stores, the same on every router in the area | The Link-State Database: facts, not rumors |
| LS sequence number | An LSA's version number; the higher one is newer | The 20-byte LSA header and freshness rules |
| MaxAge | An LS age of 3,600 seconds; a copy at this age is being flushed | The 20-byte LSA header and freshness rules |
| Router-LSA (Type 1) | The LSA every router originates to list its links in an area | Building an intra-area map: Type 1 and Type 2 LSAs |
| Network-LSA (Type 2) | The LSA the DR originates for a broadcast LAN, listing the attached routers | Building an intra-area map: Type 1 and Type 2 LSAs |
| Stub network link | A Router-LSA entry with a prefix and mask and no OSPF neighbor behind it | Building an intra-area map: Type 1 and Type 2 LSAs |
| Retransmission list | The LSAs a router keeps resending to a neighbor until they are acknowledged | Reliable flooding without TCP |
| Reference bandwidth | The number divided by the link speed to get a default cost | Interface cost and reference bandwidth |
| Candidate list | The vertices SPF has reached but not yet moved into the tree | Dijkstra's two-phase SPF algorithm and Equal-Cost Multi-Path (ECMP) |
| Two-way check | SPF's test that the far end of a link points back | Dijkstra's two-phase SPF algorithm and Equal-Cost Multi-Path (ECMP) |
| Equal-Cost Multi-Path (ECMP) | Keeping several next hops because their paths tie on cost | Dijkstra's two-phase SPF algorithm and Equal-Cost Multi-Path (ECMP) |

## Check your understanding

1. Router `r1` holds `r4`'s Type 1 Router-LSA with `Seq = 0x80000005`, `Age = 120 s`. A new copy arrives with `Seq = 0x80000006`, `Age = 1 s`. What does `r1` do?

   <details class="deeper"><summary>Answer</summary>

   Because `0x80000006 > 0x80000005`, `r1` replaces its copy in the LSDB, floods the new LSA out all other `Full` interfaces in the area, sends an LSAck back to the sender, and schedules an SPF run.

   </details>

2. Why is `LS Age` excluded from the 16-bit Fletcher checksum in the LSA header?

   <details class="deeper"><summary>Answer</summary>

   Every router increments `LS Age` by 1 every second while holding the LSA. If `LS Age` were included in the checksum, every router would have to recompute the checksum every second and copies on different routers would disagree.

   </details>

3. On a numbered `/31` point-to-point link between `r1` and `r2`, why does `r1`'s Type 1 Router-LSA contain **two** link entries for that single interface?

   <details class="deeper"><summary>Answer</summary>

   One Type 1 Point-to-Point link names the neighbor's Router ID (`r2`), so Phase 1 of SPF can build the router-to-router graph. A second, Type 3 Stub Network link advertises the `/31` IP subnet itself, so Phase 2 can install the subnet route.

   </details>

4. You raise `max-ecmp-paths` from `1` to `2` on an SR Linux router. How many new LSAs does it flood to its neighbors?

   <details class="deeper"><summary>Answer</summary>

   Zero. How many ECMP paths go into the FIB is a purely local decision; the router's links and costs have not changed.

   </details>

## Where you'll see this

- `ospf-lsdb-spf-lsa-flooding`: inspecting synchronized Router and Network LSAs across SR Linux and FRR and watching delayed LSAcks during flooding.
- `ospf-lsdb-spf-spf-costs`: aligning reference bandwidth across vendors and verifying Dijkstra's two-phase SPF table by hand.
- `ospf-lsdb-spf-ecmp`: comparing FRR and SR Linux ECMP defaults and enabling symmetric multipath forwarding.
- `ospf-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- C. Hedrick, ["Routing Information Protocol"](https://www.rfc-editor.org/rfc/rfc1058.html), RFC 1058, 1988: counting to infinity and RIP's infinity of 16 (§2.2).
- [FRR 10.4 `ospfd/ospf_vty.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_vty.c): `link_id_desc` and `link_data_desc`, the per-type labels for Router-LSA links.
- Eric C. Rosen, ["Vulnerabilities of Network Control Protocols: An Example"](https://www.rfc-editor.org/rfc/rfc789.html), RFC 789, 1981: the October 27, 1980 ARPANET outage, the 6-bit sequence numbers and the LATER rule, IMPs 50 and 29, the updates numbered 8, 40 and 44 and their binary forms, resends from tabled information, the patch to ignore IMP 50 and its hours over the jammed network, the run-away high-priority process (pages 4–14)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2328.html), RFC 2328, 1998: the ARPANET protocol as the first link-state protocol and the LSA checksum among the later fault-tolerance changes (§1.3); LS age used like a TTL to remove looping LSAs, citing Rosen's paper (Appendix G.1, [Ref26]); the linear sequence space (§12.1.6)
- [RFC 2328](https://www.rfc-editor.org/rfc/rfc2328.html): flooding to neighbors in Exchange or higher and the AllSPFRouters/AllDRouters destinations (§13.3), LSA age, checksum and sequence space (§12.1.6, §12.1.7, §13.1), flooding and receive procedure (§13, §13.3–§13.5), premature aging (§14.1), SPF and next hops (§16.1, §16.1.1), incremental updates (§16.5, §16.6), when an installed LSA needs a recalculation (§13.2), Router- and Network-LSA formats (Appendix A.4.2, A.4.3), constants (Appendix B), interface cost (Appendix C.3).
- [FRR 10.4 source, `lib/libospf.h`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h): `OSPF_ACK_DELAY_DEFAULT 1` (seconds) and the default reference bandwidth.
- [FRR installation guide, `--enable-multipath`](https://docs.frrouting.org/en/latest/installation.html) and [FRR `alpine/APKBUILD.in`](https://github.com/FRRouting/frr/blob/stable/10.4/alpine/APKBUILD.in): ECMP width fixed at build time (16 by default, 64 in the container build)
- [Cisco IOS IP Routing: OSPF Command Reference, `auto-cost`](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-a1.html): reference bandwidth default 100 Mbps.
- [FRR 10.4 source, `ospfd/ospf_lsa.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_lsa.c): `ospf_summary_lsa_install()` schedules a full SPF, `ospf_external_lsa_install()` calls `ospf_ase_incremental_update()`, and `ospf_lsa_install()` sets `rt_recalc` only when `ospf_lsa_different()` finds a change.
- [FRR 10.4 source, `ospfd/ospf_interface.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_interface.c): default interface speed (10000 Mbps) and rounding in `ospf_if_get_output_cost()`.
- [Nokia SR Linux 25.10 YANG, `srl_nokia-ospf.yang`](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): `reference-bandwidth` default `400000000` kbps, `max-ecmp-paths` default `1`.
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc1247.html), RFC 1247, July 1991: the change from a lollipop-shaped to a linear sequence space, and premature aging (Appendix F.2.1)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2178.html), RFC 2178, July 1997: why a router now floods back its newer copy (Appendix G.4)
- J. Moy, ["OSPF Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1245.html), RFC 1245, July 1991: the metric as any combination of delay, bandwidth or dollar cost (§2.0)
- E. W. Dijkstra, ["A Note on Two Problems in Connexion with Graphs"](https://ir.cwi.nl/pub/9256/9256D.pdf), Numerische Mathematik 1, pp. 269–271, 1959: paths built in order of increasing length, and lengths that depend on direction (Problem 2, Remark 1)

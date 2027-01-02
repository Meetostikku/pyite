# Hello packets and the neighbor state machine

## Introduction

**What OSPF is.** Open Shortest Path First (OSPF) is the routing protocol that the routers inside one
network use to work out their routes among themselves, and to work them out again when something
breaks. It is an Interior Gateway Protocol (IGP) built on link-state technology: each router
describes its own links, floods that description to every other router, and computes its own
shortest paths from the map they all share (Request for Comments (RFC) 2328 §1).

**Where it came from.** The first link-state routing protocol ran on the Advanced Research Projects Agency Network
(ARPANET), the early
packet-switching network, and became the starting point for all the others (RFC 2328 §1.3). The
Internet Engineering Task Force (IETF) published OSPF's first version as RFC 1131 in October 1989.
A year later Ohio's regional university network switched to it from the Routing Information Protocol
(RIP): adjacencies came back in about 2 seconds after a circuit flapped, where RIP had taken 3 to 6
minutes to move routes (RFC 1246 §6.3). In 1992 the internet's standards leaders recommended OSPF as
the common, non-proprietary routing protocol every vendor should offer (RFC 1371 §1, §7.1). OSPF
version 2, the one in this lab, is RFC 2328 from 1998. The `ospf-primer` lesson tells the whole story.

**Where it's used today.** OSPF runs inside one network, under one administration (RFC 2328 §1).
Data centers routed all the way down to the racks commonly use an IGP such as OSPF as their main
routing protocol (RFC 7938 §4.3). Many sites of a provider's Virtual Private Network (VPN) are
expected to run OSPF inside, and can run it on the link to the provider too (RFC 4577 §1), as the
`mpls-l3vpn-pe-ce-ospf` lab does. In provider backbones it carries traffic-engineering and
Segment Routing information for Multiprotocol Label Switching (MPLS) (RFC 3630, RFC 8665).

**The problem this lab is about: meeting the neighbors.** Before two routers can share a map, they
have to find each other and agree that they belong together. OSPF does that with the **Hello**
packet. It is strict on purpose: if two routers disagree on certain settings, they never become
neighbors at all, and nothing in the network tells you why.

**Where this lab fits.** This is the first hands-on OSPF lab, and the first of four in the adjacency
series. It brings two routers from no neighbor at all to `Full`. The next labs build on the same Local Area Network (LAN):
`dr-bdr` adds two routers and elects a Designated Router, `p2p` turns a cable into a point-to-point
link, and `mtu-exstart` finds a neighbor stuck halfway. The reading
`ospf-reading-adjacencies-and-network-types` covers the same ground in more depth.

## Before you start

<!-- only: srl -->
- `routing-static`: Internet Protocol version 4 (IPv4) addresses, subnets and masks, what a loopback interface is, and how to read a routing table on SR Linux and FRR.
<!-- /only -->
<!-- only: frr -->
- `routing-static-frr`: Internet Protocol version 4 (IPv4) addresses, subnets and masks, what a loopback interface is, and how to read a routing table on FRR.
<!-- /only -->
- The Open Shortest Path First (OSPF) primer: what an area is (this lab uses only Area 0). An **adjacency** is the relationship between two neighbors that have agreed to keep the same map of the network. This lab shows how one forms.

## Scenario

<!-- only: srl -->
Four routers share one Area 0 Ethernet Local Area Network (LAN) (`10.0.10.0/24`) bridged by Layer 2 switch `sw1`. `r2` and `r4` run FRRouting (FRR) and already have Open Shortest Path First version 2 (OSPFv2) enabled on the LAN, yet they have **no neighbor adjacency**. In this lab you find why they refuse to peer and watch the neighbor state machine bring them to `Full`.
<!-- /only -->
<!-- only: frr -->
Four FRRouting (FRR) routers share one Area 0 Ethernet Local Area Network (LAN) (`10.0.10.0/24`) bridged by Layer 2 switch `sw1`. `r2` and `r4` already have Open Shortest Path First version 2 (OSPFv2) enabled on the LAN, yet they have **no neighbor adjacency**. In this lab you find why they refuse to peer and watch the neighbor state machine bring them to `Full`.
<!-- /only -->

| Node | Platform | Role | Loopback (Router ID) | LAN Interface |
|------|----------|------|----------------------|---------------|
| `r2` | FRR | Area 0 router | `10.255.0.2/32` (`lo`) | `eth1` `10.0.10.2/24` → sw1 |
| `r4` | FRR | Area 0 router | `10.255.0.4/32` (`lo`) | `eth1` `10.0.10.4/24` → sw1 |
| `sw1` | Host (bridge) | Layer 2 switch (`br0`) | — | bridges `r1`–`r4` |

<!-- only: srl -->
`r1` and `r3` (Nokia SR Linux) are connected to `sw1` but do not run OSPF yet; you will add them in the next lab.

```play
say: This lesson is about how two OSPF routers decide to become neighbors. Four routers share one Ethernet LAN,
  10.0.10.0/24, through the switch sw1. Two of them, r2 and r4, run FRR and already have OSPF turned on for the
  LAN, yet they are not neighbors. By the end you'll know exactly why, you'll watch the fix happen on the live lab,
  and you'll be able to read every step a neighbor takes on its way from Down to Full.
focus: []
show: "Hello mismatch vs neighbor bring-up on r2–r4"
card: 0
```
<!-- /only -->
<!-- only: frr -->
`r1` and `r3` (also FRR) are connected to `sw1` but do not run OSPF yet; you will add them in the next lab.
<!-- /only -->

## Concepts for this lab

For the full background on OSPF packet headers, all eight neighbor states, and network types, read `ospf-reading-adjacencies-and-network-types`. Everything you need for this lab is taught here.

### How OSPF rides on the wire

OSPF packets normally travel only one link, from a router to its direct neighbors (virtual links are the exception). So OSPF does not use Transmission Control Protocol (TCP) or User Datagram Protocol (UDP). Its packets ride directly inside IPv4 packets, marked by two header values (Request for Comments (RFC) 2328 Appendix A.1):

- **IP protocol number 89** says "this is OSPF".
- **Time to Live (TTL) = 1** on the multicast packets, which RFC 2328 says are "meant to travel a single hop only", so a router never forwards them.

On broadcast and point-to-point links, routers send their **Hello** packets to **`224.0.0.5` (AllSPFRouters)** (RFC 2328 §8.1). Every OSPF router listens to this multicast address.

```figure
type: stack
title: An OSPF Hello on the wire, from r2 to everyone on the LAN
note: "Encapsulation from RFC 2328 §8.1 and Appendix A.1."
layers:
  - {name: Ethernet, bytes: 14, note: "to 01:00:5e:00:00:05, the multicast MAC for 224.0.0.5"}
  - {name: IPv4, bytes: 20, highlight: true, note: "protocol 89 · TTL 1 · to 224.0.0.5"}
  - {name: OSPF header, bytes: 24, note: "the same on all five packet types", group: OSPF}
  - {name: Hello body, bytes: var, note: "settings, then the neighbors heard", group: OSPF}
```

<!-- only: srl -->
```play
say: OSPF packets only ever travel one link, from a router to its direct neighbors, so OSPF doesn't use TCP or UDP.
  Its packets ride directly inside IPv4, marked by IP protocol number 89, with a TTL of 1, so no router ever forwards
  them off the link. Hellos go to the multicast address 224.0.0.5, AllSPFRouters, which every OSPF router listens
  to.
zoom: prev
mark: [[OSPF header, Hello body], IPv4, [IPv4, Ethernet]]
```

<!-- /only -->
OSPF has five packet types, and the show cards in this lab step through all five. Each one starts with the same **24-byte common header** (RFC 2328 Appendix A.3.1). The header carries the Version (`2`), the Type, the Packet Length, the sender's 32-bit **Router ID** and the 32-bit **Area ID**. A Checksum and the Authentication fields follow.

| Type | Packet | Its job |
|---|---|---|
| `1` | Hello | finds neighbors and checks that they agree |
| `2` | Database Description (DD) | lists the headers of the Link-State Advertisements (LSAs) a router holds; LSAs are the pieces of the network map |
| `3` | Link State Request | asks for the LSAs a router is missing |
| `4` | Link State Update (LSU) | carries full LSAs |
| `5` | Link State Acknowledgment (LSAck) | confirms that an LSA arrived |

<!-- only: srl -->
```play
say: There are five packet types. Hello finds neighbors. Database Description lists the LSAs a router holds, the
  pieces of the network map. Link State Request asks for missing ones, Link State Update carries them, and Link
  State Acknowledgment confirms they arrived.
zoom: prev
mark:
- - Hello
  - Database Description (DD)
  - Link State Request
  - Link State Update (LSU)
  - Link State Acknowledgment (LSAck)
- Hello
- Database Description (DD)
- - Link State Request
  - Link State Update (LSU)
  - Link State Acknowledgment (LSAck)
```

<!-- /only -->
```figure
type: header
title: OSPFv2 Hello packet, common header then Hello body
note: "Layout from RFC 2328 Appendix A.3.1 and A.3.2."
fields:
  - {name: Version, bits: 8, value: 2, about: "OSPF version"}
  - {name: Type, bits: 8, value: 1, about: "Packet type: 1 is Hello"}
  - {name: Packet Length, short: Length, bits: 16, about: "Whole OSPF packet in bytes"}
  - {name: Router ID, bits: 32, about: "The sender's unique 32-bit identity"}
  - {name: Area ID, bits: 32, value: "0.0.0.0", highlight: true, about: "The area this link belongs to; must match"}
  - {name: Checksum, bits: 16, about: "Internet checksum over the packet"}
  - {name: AuType, bits: 16, about: "Authentication type: 0 none, 1 simple, 2 cryptographic"}
  - {name: Authentication, bits: 64, about: "Password or cryptographic data"}
  - {name: Network Mask, bits: 32, about: "The interface's subnet mask"}
  - {name: HelloInterval, short: Hello Int., bits: 16, highlight: true, about: "Seconds between Hellos; must match"}
  - {name: DN, bits: 1, about: "Used in LSAs only (RFC 4576); no meaning in a Hello"}
  - {name: O, bits: 1, about: "Opaque LSAs supported"}
  - {name: DC, bits: 1, about: "Demand circuits supported"}
  - {name: L, bits: 1, about: "Link-local signaling data follows"}
  - {name: "N/P", bits: 1, about: "N: NSSA-capable (Hello); P: translate to Type 5 (Type 7 LSA)"}
  - {name: MC, bits: 1, about: "Multicast extensions supported"}
  - {name: E, bits: 1, about: "External routing capable; 0 in a stub area or NSSA"}
  - {name: MT, bits: 1, about: "Multi-topology routing supported"}
  - {name: Router Priority, short: Priority, bits: 8, about: "DR election priority; 0 means ineligible"}
  - {name: RouterDeadInterval, short: Dead Interval, bits: 32, highlight: true, about: "Seconds of silence before a neighbor is declared dead; must match"}
  - {name: Designated Router, bits: 32, about: "Interface address of the current DR, or 0.0.0.0"}
  - {name: Backup Designated Router, short: Backup DR, bits: 32, about: "Interface address of the current BDR, or 0.0.0.0"}
  - {name: Neighbor, bits: var, about: "Router IDs heard recently, 32 bits each (zero or more)"}
```
<!-- only: srl -->

```play
say: 'Here is a Hello, field by field. Every OSPF packet starts with the same 24-byte header: the version, the type,
  the length, the sender''s Router ID, the Area ID, a checksum and the authentication fields. Then come the Hello''s
  own fields: the network mask, the HelloInterval, the option bits, the router priority, the RouterDeadInterval,
  the Designated and Backup Designated Routers, and at the end the Router IDs of every neighbor this router has
  heard. The highlighted fields are settings both routers must agree on.'
zoom: prev
mark:
- null
- - Version
  - Type
  - Packet Length
  - Router ID
  - Area ID
  - Checksum
  - AuType
  - Authentication
- - Network Mask
  - HelloInterval
  - a
  - O
  - b
  - L
  - c
  - d
  - E
  - e
  - Router Priority
  - RouterDeadInterval
  - Designated Router
  - Backup Designated Router
  - Neighbor
- - Area ID
  - AuType
  - Authentication
  - Network Mask
  - HelloInterval
  - E
  - RouterDeadInterval
wait: 2
```
<!-- /only -->

### What must match in a Hello packet

Before two routers trade network maps, they check that they were set up to work together. **RFC 2328 §8.2 and §10.5** list the fields that every incoming Hello must agree on (RFC 3101 §2.1 adds the N-bit). If any of them disagrees with the receiving interface, the router drops the Hello. The neighbor state machine never even starts.

- **Area ID** (e.g., `0.0.0.0`): the Area ID in the OSPF header must match the receiving interface's area (§8.2).
- **HelloInterval and RouterDeadInterval** (defaults `10 s` / `40 s` on Ethernet): how often a router speaks, and how long it waits without a Hello before it declares a peer dead. Both must equal the receiving interface's values (§10.5).
- **Network Mask** (e.g., `255.255.255.0`): checked on broadcast, Non-Broadcast Multi-Access (NBMA) and point-to-multipoint networks; point-to-point links ignore it (§10.5). The RFC says these fields "are really describing the attached network's configuration".
- **Options `E`-bit and `N`-bit** (e.g., `External Routing: Capable`): the E-bit must match the area's external-routing capability (§10.5), and the N-bit must match for a Not-So-Stubby Area (NSSA) (RFC 3101 §2.1).
- **Authentication** type (the AuType must match the area's, §8.2) and the key, if configured.
- A **different Router ID**: FRR silently discards a Hello that carries its own Router ID (`ospfd/ospf_packet.c`); the RFC doesn't spell this check out.

Other fields may differ: the Router Priority, the Designated Router (DR) and Backup Designated Router (BDR) fields, and the neighbor list. They carry information, not settings. (The DR speaks for a shared LAN and the BDR is its standby; the next lab shows how they are chosen.)

A worked example: `r2` has priority 50, area `0.0.0.0`, Hello 10 s, Dead 40 s and a /24 mask. Suppose a router with priority 0 sends it a Hello for area `0.0.0.1`, with the same timers and mask. The priority differs, which is fine. The area differs, which is fatal. Each router compares the received Hello with its *own* interface setting, so the check fails on both sides at once. Neither router creates a neighbor entry.

<details class="deeper"><summary>Going deeper: how the two timers really work</summary>

The **HelloInterval** is a send timer: every 10 seconds the interface sends a Hello. The
**RouterDeadInterval** is a receive timer kept per neighbor, called the **inactivity timer**. Each
accepted Hello from that neighbor restarts it at the full 40 seconds; if it ever reaches zero the
neighbor goes straight to `Down` (RFC 2328 §10.2, event InactivityTimer), the adjacency stops
counting, and the router re-originates its Router-LSA without it.

That countdown is the
`Dead Time` column in `show ip ospf neighbor`: in a healthy adjacency it never drops below about
30 seconds, because a Hello resets it every 10.

Intermediate System to Intermediate System (IS-IS) works differently: each side advertises its own holding time, and adjacent routers may use different values ([RFC 3719 §2.2](https://www.rfc-editor.org/rfc/rfc3719.html#section-2.2)). An OSPF
Hello does carry the sender's dead interval, but RFC 2328 uses it only for the must-match check: the
receiver times the neighbor with the dead interval configured on its own interface. The RFC doesn't say why it chose this design.

FRR 10.4 also supports sub-second Hellos: `ip ospf dead-interval minimal hello-multiplier 4` sets a
1-second dead interval and sends 4 Hellos per second ([FRR docs](https://docs.frrouting.org/en/stable-10.4/ospfd.html)). The RFC's whole-second fields give OSPF a minimum detection time of two seconds; Bidirectional Forwarding Detection (BFD), in the convergence labs, supplements the Hellos to reach smaller detection times ([RFC 5882 §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.1)).

</details>

<!-- only: srl -->
```play
say: 'RFC 2328 §10.5 lists what every incoming Hello must agree on: the Area ID, the HelloInterval and the RouterDeadInterval,
  the network mask on a LAN, the stub-area option bits, and the authentication. A router also ignores a Hello that
  carries its own Router ID. If any check fails, the Hello is dropped without a word, and the neighbor state machine
  never even starts. Other fields, like the priority or the neighbor list, may differ: they carry information, not
  settings.'
zoom: same
mark:
- - Area ID
  - HelloInterval
  - RouterDeadInterval
  - Network Mask
  - E
  - AuType
  - Authentication
- Router ID
- - Area ID
  - HelloInterval
  - RouterDeadInterval
  - Network Mask
  - E
  - AuType
  - Authentication
- - Router Priority
  - Neighbor
```

```play
say: 'Watch r2 check three imagined Hellos: one for the wrong area, one with the wrong mask, and one with
  a different priority, which is fine.'
show: What must match, and what may differ
card: 0
```

<!-- /only -->
Step through `r2` checking Hellos field by field, using `r1` and `r3` (not running OSPF yet) as examples:

<!-- only: srl -->
```play
show: next
focus:
- r1
- r2
- r3
- sw1
say: The wrong area is dropped. The wrong mask is dropped. The different priority is accepted, because priority
  only decides who becomes the Designated Router.
card: [1, 2, 3]
wait: 2
```

```show
title: What must match, and what may differ
text: Each failed check drops the Hello; a different priority is fine.
simplifies: Imagined settings on r1 and r3, which don't run OSPF in this lab yet, so their Hellos carry no field table; one Hello per check.
tables:
  "r2's check of incoming Hellos":
    columns: [sender, field, sender has, r2 has, result]
    rows: []
simulate:
  - caption: Suppose r1 put its LAN interface in area 0.0.0.1. Its Hello's Area ID doesn't match r2's eth1, so r2 drops it before the state machine starts.
    send: [{path: [r1, sw1, r2], label: "Hello · area 0.0.0.1", color: "#1c7ed6", drop: "area mismatch"}]
    tables: {"r2's check of incoming Hellos": {set: [[r1, Area ID, 0.0.0.1, 0.0.0.0, dropped]]}}
  - caption: Suppose r3 used a /25 mask on the 10.0.10.0/24 LAN. On a broadcast network the Network Mask must match too, so r2 drops it.
    send: [{path: [r3, sw1, r2], label: "Hello · mask /25", color: "#1c7ed6", drop: "mask mismatch"}]
    tables: {"r2's check of incoming Hellos": {set: [[r3, Network Mask, /25, /24, dropped]]}}
  - caption: Router Priority differs between routers in this series (r1 100, r2 50, r3 and r4 0), and that is fine. Once its other fields match, a Hello from r4 with priority 0 passes, because priority only decides the DR election.
    send: [{path: [r4, sw1, r2], label: "Hello · pri 0", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area ID: 0.0.0.0, Mask: 255.255.255.0, Priority: 0}, tag: [Priority]}]
    tables: {"r2's check of incoming Hellos": {set: [[r4, Priority, "0", "50", accepted]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: What must match, and what may differ
text: Each failed check drops the Hello; a different priority is fine.
simplifies: Imagined settings on r1 and r3, which don't run OSPF in this lab yet; one Hello per check.
tables:
  "r2's check of incoming Hellos":
    columns: [sender, field, sender has, r2 has, result]
    rows: []
simulate:
  - caption: Suppose r1 put its LAN interface in area 0.0.0.1. Its Hello's Area ID doesn't match r2's eth1, so r2 drops it before the state machine starts.
    send: [{path: [r1, sw1, r2], label: "Hello · area 0.0.0.1", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area ID: 0.0.0.1, Mask: 255.255.255.0, Hello/Dead: 10/40 s}, tag: [Area ID], drop: "area mismatch"}]
    tables: {"r2's check of incoming Hellos": {set: [[r1, Area ID, 0.0.0.1, 0.0.0.0, dropped]]}}
  - caption: Suppose r3 used a /25 mask on the 10.0.10.0/24 LAN. On a broadcast network the Network Mask must match too, so r2 drops it.
    send: [{path: [r3, sw1, r2], label: "Hello · mask /25", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.3, Area ID: 0.0.0.0, Mask: 255.255.255.128, Hello/Dead: 10/40 s}, tag: [Mask], drop: "mask mismatch"}]
    tables: {"r2's check of incoming Hellos": {set: [[r3, Network Mask, /25, /24, dropped]]}}
  - caption: Router Priority differs between routers in this series (r1 100, r2 50, r3 and r4 0), and that is fine. Once its other fields match, a Hello from r4 with priority 0 passes, because priority only decides the DR election.
    send: [{path: [r4, sw1, r2], label: "Hello · pri 0", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area ID: 0.0.0.0, Mask: 255.255.255.0, Priority: 0}, tag: [Priority]}]
    tables: {"r2's check of incoming Hellos": {set: [[r4, Priority, "0", "50", accepted]]}}
```
<!-- /only -->

**Why be so strict?** Take the area-type check, the one on the E-bit. It lets an administrator find a wrongly configured router, and traffic goes around that router until it is fixed, "to avoid potential looping situations" ([RFC 1247 Appendix F.1.1](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.1.1)). In other words, a refused neighbor is how the mistake gets noticed.

<details class="deeper"><summary>Going deeper: where the area-type check comes from</summary>

**Where the area-type check comes from.** It was added in OSPF version 2, in 1991, in the same step as stub areas and the Options field in the Hello ([RFC 1247 Appendix F.1.1](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.1.1)).

</details>

### The neighbor state machine (Down to Full)

<!-- only: srl -->
Once the Hellos match, OSPF tracks each neighbor with a state. Each step up the ladder proves one more thing, from "I hear you" to "our maps match". This is the neighbor finite state machine (RFC 2328 §10.1–§10.3). Each box says what the state means in plain words, with the RFC's name for it underneath. The first three states are about hearing each other; the last four sync the maps:
<!-- /only -->
<!-- only: frr -->
Once the Hellos match, OSPF tracks each neighbor with a state. Each step up the ladder proves one more thing, from "I hear you" to "our maps match". This is the neighbor finite state machine (RFC 2328 §10.1–§10.3):
<!-- /only -->

<!-- only: srl -->
```mermaid
stateDiagram-v2
  direction TB
  state "Getting acquainted: Hellos" as Meet {
    direction LR
    state "<b>Nothing heard</b><br/><small>Down</small>" as Down
    state "<b>One-way</b><br/>I hear you<br/><small>Init</small>" as Init
    state "<b>Two-way</b><br/>we hear each other<br/><small>2-Way</small>" as TwoWay
    [*] --> Down
    Down --> Init: Hello
    Init --> TwoWay: my ID in its Hello
  }
  state "Syncing the maps: the database exchange" as Sync {
    direction LR
    state "<b>Exchange start</b><br/>who sends first?<br/>MTU check<br/><small>ExStart</small>" as ExStart
    state "<b>Exchange</b><br/>swap LSA lists<br/><small>Exchange</small>" as Exchange
    state "<b>Loading</b><br/>fetch the rest<br/><small>Loading</small>" as Loading
    state "<b>Full</b><br/>maps match<br/><small>Full</small>" as Full
    ExStart --> Exchange: leader set
    Exchange --> Loading: swapped
    Loading --> Full: fetched
  }
  Meet --> Sync: two-way and should pair up
```

```play
say: 'Once the Hellos match, OSPF tracks each neighbor with a state, and every step proves one more thing.
  First, nothing heard: the RFC calls this Down. One-way: I hear you, which the RFC calls Init. Two-way: you
  hear me too, because my own Router ID is in your Hello''s neighbor list. Exchange start: we agree who sends first,
  and check that our MTUs match; the RFC calls it ExStart. Exchange: we swap the headers of every LSA we hold.
  Loading: we fetch the LSAs we''re missing. And Full: our maps match. One detail for later: on a shared LAN, two
  routers that are neither the Designated Router nor its backup stop at two-way on purpose. That is healthy, and it
  is the next lesson.'
focus: []
zoom: prev
mark:
- null
- Nothing heard
- One-way
- Two-way
- Exchange start
- Exchange
- Loading
- Full
- Two-way
```
<!-- /only -->
<!-- only: frr -->
```mermaid
stateDiagram-v2
  state "2-Way" as TwoWay
  [*] --> Down
  Down --> Init: Hello received
  Init --> TwoWay: Own RID seen in Hello
  TwoWay --> ExStart: AdjOK? (DR/BDR or P2P)
  ExStart --> Exchange: Leader/Follower + MTU OK
  Exchange --> Loading: LSA header lists swapped
  Loading --> Full: Missing LSAs fetched
```
<!-- /only -->

- **Down → Init:** a valid Hello arrived, so this router hears the neighbor: one-way reachability. Its own Router ID is not yet in the neighbor's list of routers heard.
- **Init → 2-Way:** this router's own Router ID appears in the neighbor's Hello. Now each side knows the other hears it: two-way communication. On a broadcast LAN, two routers that are neither DR nor BDR stop here on purpose.
- **2-Way → ExStart:** the two routers trade empty **DD** packets. They elect a **Leader** (the higher Router ID; RFC 9454) and check the **Interface Maximum Transmission Unit (MTU)** (RFC 2328 §10.6).
- **Exchange → Loading → Full:** the routers swap LSA headers in DD packets. Each requests the LSAs it lacks with **Link State Request** packets and receives full copies in **LSU** packets. It confirms them with **LSAck** packets. Once their Link-State Databases (LSDBs) match, the neighbors are **`Full`**.

### Reading `show ip ospf neighbor` on FRR

Every column in FRR's neighbor table tells you where a peer sits in the state machine:

| Column | Meaning |
|---|---|
| `Neighbor ID` | The peer's 32-bit OSPF Router ID (e.g., `10.255.0.2`) |
| `Pri` | The peer's OSPF interface priority (`0`–`255`) for the DR/BDR election |
| `State` | `<FSM State>/<Role>`, such as `Full/DR`, `Full/Backup`, `2-Way/DROther`, or `Full/-` (point-to-point) |
| `Up Time` | Time since the neighbor last moved up the state machine (FRR's "last progress" timestamp). For a `Full` neighbor, it is how long it has been `Full` |
| `Dead Time` | Countdown (from `40 s`) until the neighbor is declared dead if no Hello arrives; resets on every Hello |
| `Address` | The peer's interface IP address on this link |
| `Interface` | Local interface and local IP address (`eth1:10.0.10.4`) |
| `RXmtL` / `RqstL` / `DBsmL` | Queue lengths for Retransmission List, Request List, and Database Summary List — all `0` when cleanly converged |

<!-- only: srl -->
```play
say: FRR's neighbor table tells you where each peer sits on that ladder. The State column reads state slash role,
  like Full/DR or 2-Way/DROther. Dead Time counts down from 40 seconds and starts again with every Hello. The last
  three columns count LSAs waiting to be resent, requested or described, and all read 0 once the neighbors have
  converged.
zoom: prev
mark:
- null
- State
- Dead Time
- RXmtL
```

Step through the real table on both routers, read one column group at a time, once Task 1 is done:

```show
title: Reading show ip ospf neighbor, column by column
text: r4 and r2 about 75 s after Task 1 brought them to Full, then r4 read three times in the first 20 s.
simplifies: Readings from one run, with FRR's wide column padding narrowed to fit; the values are as printed.
scene: {type: terminal, host: "r4, then r2 (FRR 10.4.1)", prompt: "#", from: "ospf-adjacencies-hellos, show ip ospf neighbor on r4 and r2 after Task 1"}
simulate:
  - caption: "Who: Neighbor ID is r2's Router ID, 10.255.0.2, and Pri is r2's priority, 50. Address is r2's address on this LAN, and Interface is r4's own end, eth1 with 10.0.10.4."
    run:
      cmd: show ip ospf neighbor
      out: |
        Neighbor ID Pri State        Up Time Dead Time Address   Interface      RXmtL RqstL DBsmL
        10.255.0.2   50 Full/DR      1m13s     35.254s 10.0.10.2 eth1:10.0.10.4     0     0     0
      hl: {"10.255.0.2   50": info, "10.0.10.2 eth1:10.0.10.4": info}
  - caption: "State is two things: where r2 is in the state machine (Full: databases in sync) and r2's role on the LAN (DR). Up Time says it has been Full for 1 min 13 s."
    run: {hl: {"Full/DR": ok, "1m13s": info}}
  - caption: "The last three columns count LSAs still waiting: to be resent (RXmtL), requested (RqstL) and described (DBsmL). All 0 means nothing is pending."
    run: {hl: {"0     0     0": ok}}
  - caption: "On r2 the same neighbor reads Full/DROther: r4 is an ordinary router on the LAN, never DR, because its priority is 0."
    run:
      cmd: show ip ospf neighbor
      out: |
        Neighbor ID Pri State        Up Time Dead Time Address   Interface      RXmtL RqstL DBsmL
        10.255.0.4    0 Full/DROther 1m15s     34.413s 10.0.10.4 eth1:10.0.10.2     0     0     0
      hl: {"Full/DROther": ok, "10.255.0.4    0": info}
  - caption: "Just after Full, r4 still had RXmtL 1: an LSA it sent r2 wasn't acknowledged yet. A few seconds later it was."
    run:
      cmd: show ip ospf neighbor
      out: |
        10.255.0.2   50 Full/DR      3.147s    35.551s 10.0.10.2 eth1:10.0.10.4     1     0     0
      hl: {"1     0     0": warn}
  - caption: "Dead Time counts down from 40 s. Five seconds later it reads 30.2 s: no Hello from r2 for almost 10 s."
    run:
      cmd: show ip ospf neighbor
      out: |
        10.255.0.2   50 Full/DR      8.457s    30.241s 10.0.10.2 eth1:10.0.10.4     0     0     0
      hl: {"30.241s": warn}
  - caption: "Eleven seconds after that it reads 39.3 s: a Hello came in between and the countdown started again. In a healthy adjacency it never gets near 0."
    run:
      cmd: show ip ospf neighbor
      out: |
        10.255.0.2   50 Full/DR      19.430s   39.268s 10.0.10.2 eth1:10.0.10.4     0     0     0
      hl: {"39.268s": ok}
```

<!-- /only -->
## Fixing the Hello mismatch on r2–r4

Older protocols such as Routing Information Protocol (RIP) simply broadcast their routes on a timer, so one misconfigured router can silently corrupt the network. OSPF checks first, and keeps checking. Before two routers exchange maps, their Hellos must show the same key settings, and each must repeat the other's Router ID back. Think of a radio check: both on the same channel, and each reads back the other's call sign.

<details class="deeper"><summary>Going deeper: RFC 2328 Hello packet fields and authentication</summary>

Per RFC 2328 Appendix A.3.2, a Hello is the 24-byte common header followed by the Hello body: the fields drawn in the figure under Concepts. The neighbor list holds the Router IDs heard within the last Dead interval. The authentication type and credentials must also match before a Hello is accepted.

The size grows with the LAN. The fixed part is 24 bytes of header plus 20 bytes of Hello body, so a
Hello listing no neighbors is 44 bytes of OSPF; each neighbor heard adds 4 bytes. On this LAN, once
all four routers run OSPF, each Hello lists three neighbors: 56 bytes of OSPF, inside a 20-byte IPv4
header with destination address 224.0.0.5, protocol 89 and TTL 1.

The IPv4 header's Differentiated Services field
is set to Internetwork Control (precedence 6), so a router with a priority queue for it can send it ahead of user traffic (RFC 2328 Appendix A.1).

The Options byte you'll see in a capture from `r2` and `r4` normally has the **E-bit** (0x02, area 0
carries external routes). RFC 5250 §3.1 says the **O-bit** (0x40, opaque LSAs supported) belongs only in Database
<!-- only: srl -->
Description packets and should not be set in Hellos; FRR sets it in DD packets only once opaque
support is switched on (`capability opaque`). Only the E and N bits take part in the must-match
check.
<!-- /only -->
<!-- only: frr -->
Description packets and should not be set in Hellos. FRR follows that, and sets it in its DD packets
only once opaque support is switched on (`capability opaque`); these labs leave it off, so FRR's DD
packets show `Options [External]` too. Only the E and N bits take part in the must-match check.
<!-- /only -->

The neighbor list holds Router IDs, but the DR and BDR fields hold *interface addresses*
(`10.0.10.2`), not Router IDs. That is a classic source of confusion when reading captures.

</details>

<!-- only: srl -->
```play
say: 'Now the live lab. Older protocols such as RIP simply broadcast their routes on a timer, so one misconfigured
  router can quietly corrupt the network. OSPF checks first, and keeps checking. Think of a radio check: both on
  the same channel, and each reads back the other''s call sign.'
focus: []
show: "Hello mismatch vs neighbor bring-up on r2–r4"
card: 0
```

<!-- /only -->
Step through what the capture shows on the LAN today, and the bring-up once Task 1 fixes `r4`'s timers:

<!-- only: srl -->
```play
show: next
focus:
- r2
- r4
- sw1
say: 'A capture on r2''s eth1 shows the problem. r4 sends a Hello every 5 seconds, r2 every 10. r4''s Hello says
  Hello Timer 5 s, Dead Timer 20 s, priority 0. r2''s says 10 and 40, priority 50, and names r2 itself, 10.0.10.2,
  as the Designated Router. The timers must match exactly, so each router drops the other''s Hellos, and both stay
  Down.'
card: [0, 1, ~, ~, ~]
mark:
- null
- null
- - 5/20 s
  - '0'
- - 10/40 s
  - '50'
  - 10.0.10.2
- - 5/20 s
  - 10/40 s
wait: 3
```

```show
title: "Hello mismatch vs neighbor bring-up on r2–r4"
text: "Live mode captures OSPF Hellos on r2:eth1 right now: r4 sends every 5 s while r2 sends every 10 s. Simulate steps through the mismatch, then the Down → Full exchange after Task 1."
live: {link: "r2:eth1", filter: "proto 89", match: "Hello", label: "OSPF Hello", color: "#1c7ed6"}
start:
  ports:
    r2:eth1: {text: "r4: Down", tone: muted}
    r4:eth1: {text: "r2: Down", tone: muted}
simulate:
  - caption: "Before Task 1, r4's Hello says Hello/Dead 5/20 s, but r2's eth1 uses 10/40 s. The timers must match exactly, so r2 drops it, and r4 drops r2's Hellos for the same reason. Both stay Down."
    send:
      - path: [r4, sw1, r2]
        label: "Hello 5/20 s"
        color: "#c92a2a"
        drop: "timers 5/20 ≠ 10/40"
        bad: [Hello/Dead]
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area: 0.0.0.0, Mask: 255.255.255.0, Hello/Dead: 5/20 s, Priority: 0, Neighbors: none}
        tag: [Hello/Dead]
      - path: [r2, sw1, r4]
        label: "Hello 10/40 s"
        color: "#c92a2a"
        at: 0.4
        drop: "timers 10/40 ≠ 5/20"
        bad: [Hello/Dead]
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.0, Mask: 255.255.255.0, Hello/Dead: 10/40 s, Priority: 50, DR: 10.0.10.2, Neighbors: none}
        tag: [Hello/Dead]
  - caption: "After Task 1, r4 uses the defaults, 10/40 s. Its Hello now passes r2's checks. It lists no neighbors yet, so r2 knows only that it hears r4 and puts r4 in Init."
    send:
      - path: [r4, sw1, r2]
        label: "Hello (10/40, nbr=[])"
        color: "#1c7ed6"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area: 0.0.0.0, Mask: 255.255.255.0, Hello/Dead: 10/40 s, Priority: 0, DR: 0.0.0.0, Neighbors: none}
        new: [Hello/Dead]
        tag: [Hello/Dead, Neighbors]
    ports: {r2:eth1: {text: "r4: Init", tone: info}}
  - caption: "r2's next Hello lists 10.255.0.4. r4 sees its own Router ID in it, so two-way talk is proven: 2-Way. The Hello also names r2 (10.0.10.2) as the DR, and r4 always forms a full adjacency with the DR."
    send:
      - path: [r2, sw1, r4]
        label: "Hello (nbr=[r4]) → 2-Way"
        color: "#1c7ed6"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.0, Mask: 255.255.255.0, Hello/Dead: 10/40 s, Priority: 50, DR: 10.0.10.2, BDR: 0.0.0.0, Neighbors: 10.255.0.4}
        new: [Neighbors]
        tag: [Neighbors, DR]
    ports: {r2:eth1: {text: "r4: 2-Way", tone: info}, r4:eth1: {text: "r2: 2-Way", tone: info}}
  - caption: "ExStart. Each side sends an empty Database Description (DD) packet with the I (Init), M (More) and MS (I am Leader) bits set, its interface MTU (1500, which matches) and its own DD sequence number. r4 has the higher Router ID, so it is Leader; r2 becomes Follower."
    send:
      - path: [r4, sw1, r2]
        label: "DB Desc (I|M|MS, MTU 1500)"
        color: "#2b8a3e"
        pdu: {proto: OSPF DB Description, Router ID: 10.255.0.4, Flags: I|M|MS, MTU: 1500, DD seq: 213572743, LSA headers: 0}
        tag: [Flags, MTU, DD seq]
      - path: [r2, sw1, r4]
        label: "DB Desc (I|M|MS, MTU 1500)"
        color: "#2b8a3e"
        at: 0.4
        pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, DD seq: 433481606, LSA headers: 0}
        tag: [Flags, MTU, DD seq]
    ports: {r2:eth1: {text: "r4: ExStart", tone: warn}, r4:eth1: {text: "r2: ExStart", tone: warn}}
  - caption: "Exchange. r2, the Follower, adopts r4's sequence number 213572743 and sends the header of every LSA it holds, here its own Router-LSA. Headers only, not the LSA itself."
    send:
      - path: [r2, sw1, r4]
        label: "DB Desc (LSA headers)"
        color: "#2b8a3e"
        pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: none, MTU: 1500, DD seq: 213572743, LSA headers: 1}
        new: [DD seq, LSA headers]
        tag: [Flags, DD seq, LSA headers]
    ports: {r2:eth1: {text: "r4: Exchange", tone: warn}, r4:eth1: {text: "r2: Exchange", tone: warn}}
  - caption: "Loading. r4 doesn't have r2's Router-LSA, so it asks for it with a Link State Request, and r2 sends the full LSA in a Link State Update. r4's database now matches r2's: Full."
    send:
      - path: [r4, sw1, r2]
        label: "LS Request"
        color: "#e8590c"
        pdu: {proto: OSPF LS Request, Router ID: 10.255.0.4, Wants: Router-LSA 10.255.0.2}
        tag: [Wants]
      - path: [r2, sw1, r4]
        label: "LS Update → Full"
        color: "#2b8a3e"
        at: 0.9
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSAs: 1, LSA: Router-LSA 10.255.0.2, LSA seq: "0x80000005"}
        tag: [LSA, LSA seq]
    ports: {r2:eth1: {text: "r4: Full", tone: ok}, r4:eth1: {text: "r2: Full/DR", tone: ok}}
  - caption: "r4 acknowledges the LSA with a Link State Acknowledgment, so r2 can take it off its retransmission list. From now on only Hellos every 10 s keep the adjacency alive."
    send:
      - path: [r4, sw1, r2]
        label: "LS Ack"
        color: "#1c7ed6"
        pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.4, Acks: Router-LSA 10.255.0.2, LSA seq: "0x80000005"}
        tag: [Acks]
```

The same bring-up read down the page, one row per packet, from a capture on `r2:eth1` in one run of this lab. The times count from the first Hello captured:

```show
title: From dropped Hellos to Full, packet by packet
text: r2 and r4 on sw1, before and after Task 1, with each router's view of the other at the side.
simplifies: sw1 is left out, it only passes the frames on; of the Hellos before Task 1, the first from each router stands for the rest.
scene:
  type: ladder
  from: "ospf-adjacencies-hellos, capture on r2 eth1 before and after Task 1, FRR 10.4.1"
  parties: [{r2: "r2 (priority 50, DR)"}, {r4: "r4 (priority 0)"}]
start: {mark: {r2: {text: "nothing heard (Down)", tone: muted}, r4: {text: "nothing heard (Down)", tone: muted}}}
simulate:
  - caption: "Before Task 1, r4 says Hello every 5 s and gives up after 20 s; r2 says 10 s and 40 s. The two values must match exactly, so each router throws the other's Hello away. Neither lists the other at all."
    send:
      - {from: r4, to: r2, label: "Hello 5/20 s", time: "0 s", drop: "timers differ", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Hello/Dead: 5/20 s, Priority: "0", DR: 0.0.0.0, Neighbors: none}, tag: [Hello/Dead]}
      - {from: r2, to: r4, label: "10/40 s", time: "+5.26 s", drop: "timers differ", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, Priority: "50", DR: 10.0.10.2, Neighbors: none}, tag: [Hello/Dead]}
  - caption: "Task 1 puts r4 on 10/40 s. r2's next Hello passes r4's checks, so r4 hears r2, but its own Router ID isn't in that Hello yet: one-way, Init. The Hello names r2 itself, 10.0.10.2, as the DR."
    send:
      - {from: r2, to: r4, label: "Hello, DR .2", time: "+45.26 s", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, Priority: "50", DR: 10.0.10.2, Neighbors: none}, tag: [Hello/Dead, DR]}
    mark: {r4: {text: "one-way (Init)", tone: info}}
  - caption: "r4's own next Hello lists r2's Router ID. r2 sees itself in it: two-way. r2 is the DR, so it must sync its database with r4, and moves straight on."
    send:
      - {from: r4, to: r2, label: "Hello 10/40 s, I hear 10.255.0.2", time: "+46.556 s", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Hello/Dead: 10/40 s, Priority: "0", Neighbors: 10.255.0.2}, new: [Hello/Dead, Neighbors], tag: [Neighbors]}
    mark: {r2: {text: "two-way (2-Way)", tone: info}}
  - caption: "Exchange start: each sends an empty Database Description with I, M and MS set, its MTU (1500 on both, so it matches) and its own sequence number. Each claims to lead; the higher Router ID, r4, wins."
    send:
      - {from: r2, to: r4, label: "DD: I lead? seq 1943392313", time: "+46.5569 s", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: "I, M, MS", MTU: "1500", DD seq: "1943392313"}, tag: [Flags, DD seq]}
      - {from: r4, to: r2, label: "DD: I lead? seq 1627320189", time: "+46.5571 s", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.4, Flags: "I, M, MS", MTU: "1500", DD seq: "1627320189"}, tag: [Flags, DD seq]}
    mark: {r2: {text: "who leads? (ExStart)", tone: warn}, r4: {text: "who leads? (ExStart)", tone: warn}}
  - caption: "Exchange: r2 gives way. It sends r4's sequence number back with MS clear, plus the header of the one LSA it holds. r4 answers with the next number, 1627320190, and the header of its own Router-LSA."
    send:
      - {from: r2, to: r4, label: "DD: you lead; I have Router-LSA .2", time: "+46.5573 s", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: none, DD seq: "1627320189", LSA header: "Router-LSA 10.255.0.2", LS seq: "0x80000003"}, new: [Flags, DD seq], tag: [DD seq, LSA header]}
      - {from: r4, to: r2, label: "DD: I have Router-LSA .4", time: "+46.5576 s", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.4, Flags: MS, DD seq: "1627320190", LSA header: "Router-LSA 10.255.0.4", LS seq: "0x80000004"}, tag: [DD seq, LSA header]}
    mark: {r2: {text: "swap lists (Exchange)", tone: warn}, r4: {text: "swap lists (Exchange)", tone: warn}}
  - caption: "Loading: each is missing the other's Router-LSA, so each asks for it with an LS Request, and each answers with an LS Update carrying the whole LSA."
    send:
      - {from: r4, to: r2, label: "LS Request: Router-LSA 10.255.0.2", time: "+46.5576 s", pdu: {proto: OSPF LS Request, Wants: Router-LSA 10.255.0.2}, tag: [Wants]}
      - {from: r2, to: r4, label: "LS Request: Router-LSA 10.255.0.4", time: "+46.5578 s", pdu: {proto: OSPF LS Request, Wants: Router-LSA 10.255.0.4}, tag: [Wants]}
      - {from: r2, to: r4, label: "LS Update: Router-LSA .2", time: "+46.5578 s", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, LS seq: "0x80000003", Links: "2 stub"}, tag: [LSA, LS seq]}
      - {from: r4, to: r2, label: "LS Update: Router-LSA .4", time: "+46.5580 s", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, LS seq: "0x80000004", Links: "2 stub"}, tag: [LSA, LS seq]}
    mark: {r2: {text: "fetching (Loading)", tone: warn}, r4: {text: "fetching (Loading)", tone: warn}}
  - caption: "Full: their databases match. Each router now has a neighbor on the LAN, so each re-issues its Router-LSA with the LAN as a transit link, and r2, the DR, adds a Network-LSA for the LAN. All within 2 ms of r4's Hello."
    send:
      - {from: r4, to: r2, label: "LS Update: Router-LSA .4, LAN transit", time: "+46.5580 s", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.4, LS seq: "0x80000005", Links: "stub, transit 10.0.10.2"}, new: [LS seq, Links], tag: [LS seq, Links]}
      - {from: r2, to: r4, label: "LS Update: Router-LSA .2 + Network-LSA", time: "+46.5582 s", pdu: {proto: OSPF LS Update, LSAs: "2", LSA: "Router-LSA .2, Network-LSA", LS seq: "0x80000004, 0x80000001"}, new: [LSAs], tag: [LSA]}
    mark: {r2: {text: "in sync (Full)", tone: ok}, r4: {text: "in sync (Full/DR)", tone: ok}}
  - caption: "About a second later each acknowledges what it received, in one LS Acknowledge, delayed on purpose so one packet can carry several LSA headers. From now on only a Hello every 10 s keeps the adjacency up."
    send:
      - {from: r2, to: r4, label: "LS Acknowledge", time: "+47.558 s"}
      - {from: r4, to: r2, label: "LS Acknowledge", time: "+47.559 s"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Hello mismatch vs neighbor bring-up on r2–r4"
text: "Live mode captures OSPF Hellos on r2:eth1 right now: r4 sends every 5 s while r2 sends every 10 s. Simulate steps through the mismatch, then the Down → Full exchange after Task 1."
live: {link: "r2:eth1", filter: "proto 89", match: "Hello", label: "OSPF Hello", color: "#1c7ed6"}
start:
  ports:
    r2:eth1: {text: "r4: Down", tone: muted}
    r4:eth1: {text: "r2: Down", tone: muted}
simulate:
  - caption: "Before Task 1, r4's Hello says Hello/Dead 5/20 s, but r2's eth1 uses 10/40 s. The timers must match exactly, so r2 drops it, and r4 drops r2's Hellos for the same reason. Both stay Down."
    send:
      - path: [r4, sw1, r2]
        label: "Hello 5/20 s"
        color: "#c92a2a"
        drop: "timers 5/20 ≠ 10/40"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area: 0.0.0.0, Mask: 255.255.255.0, Hello/Dead: 5/20 s, Priority: 0, Neighbors: none}
        tag: [Hello/Dead]
      - path: [r2, sw1, r4]
        label: "Hello 10/40 s"
        color: "#c92a2a"
        at: 0.4
        drop: "timers 10/40 ≠ 5/20"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.0, Mask: 255.255.255.0, Hello/Dead: 10/40 s, Priority: 50, DR: 10.0.10.2, Neighbors: none}
        tag: [Hello/Dead]
  - caption: "After Task 1, r4 uses the defaults, 10/40 s. Its Hello now passes r2's checks. It lists no neighbors yet, so r2 knows only that it hears r4 and puts r4 in Init."
    send:
      - path: [r4, sw1, r2]
        label: "Hello (10/40, nbr=[])"
        color: "#1c7ed6"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area: 0.0.0.0, Mask: 255.255.255.0, Hello/Dead: 10/40 s, Priority: 0, DR: 0.0.0.0, Neighbors: none}
        new: [Hello/Dead]
        tag: [Hello/Dead, Neighbors]
    ports: {r2:eth1: {text: "r4: Init", tone: info}}
  - caption: "r2's next Hello lists 10.255.0.4. r4 sees its own Router ID in it, so two-way talk is proven: 2-Way. The Hello also names r2 (10.0.10.2) as the DR, and r4 always forms a full adjacency with the DR."
    send:
      - path: [r2, sw1, r4]
        label: "Hello (nbr=[r4]) → 2-Way"
        color: "#1c7ed6"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.0, Mask: 255.255.255.0, Hello/Dead: 10/40 s, Priority: 50, DR: 10.0.10.2, BDR: 0.0.0.0, Neighbors: 10.255.0.4}
        new: [Neighbors]
        tag: [Neighbors, DR]
    ports: {r2:eth1: {text: "r4: 2-Way", tone: info}, r4:eth1: {text: "r2: 2-Way", tone: info}}
  - caption: "ExStart. Each side sends an empty Database Description (DD) packet with the I (Init), M (More) and MS (I am Leader) bits set, its interface MTU (1500, which matches) and its own DD sequence number. r4 has the higher Router ID, so it is Leader; r2 becomes Follower."
    send:
      - path: [r4, sw1, r2]
        label: "DB Desc (I|M|MS, MTU 1500)"
        color: "#2b8a3e"
        pdu: {proto: OSPF DB Description, Router ID: 10.255.0.4, Flags: I|M|MS, MTU: 1500, DD seq: "x (r4 picks)", LSA headers: 0}
        tag: [Flags, MTU, DD seq]
      - path: [r2, sw1, r4]
        label: "DB Desc (I|M|MS, MTU 1500)"
        color: "#2b8a3e"
        at: 0.4
        pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500, DD seq: "y (r2 picks)", LSA headers: 0}
        tag: [Flags, MTU, DD seq]
    ports: {r2:eth1: {text: "r4: ExStart", tone: warn}, r4:eth1: {text: "r2: ExStart", tone: warn}}
  - caption: "Exchange. r2, the Follower, adopts r4's sequence number and sends the header of every LSA it holds, here its own Router-LSA. Headers only, not the LSA itself."
    send:
      - path: [r2, sw1, r4]
        label: "DB Desc (LSA headers)"
        color: "#2b8a3e"
        pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: none, MTU: 1500, DD seq: "x (r4's)", LSA headers: 1}
        new: [DD seq, LSA headers]
        tag: [Flags, DD seq, LSA headers]
    ports: {r2:eth1: {text: "r4: Exchange", tone: warn}, r4:eth1: {text: "r2: Exchange", tone: warn}}
  - caption: "Loading. r4 doesn't have r2's Router-LSA, so it asks for it with a Link State Request, and r2 sends the full LSA in a Link State Update. r4's database now matches r2's: Full."
    send:
      - path: [r4, sw1, r2]
        label: "LS Request"
        color: "#e8590c"
        pdu: {proto: OSPF LS Request, Router ID: 10.255.0.4, Wants: Router-LSA 10.255.0.2}
        tag: [Wants]
      - path: [r2, sw1, r4]
        label: "LS Update → Full"
        color: "#2b8a3e"
        at: 0.9
        pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSAs: 1, LSA: Router-LSA 10.255.0.2}
        tag: [LSA]
    ports: {r2:eth1: {text: "r4: Full", tone: ok}, r4:eth1: {text: "r2: Full/DR", tone: ok}}
  - caption: "r4 acknowledges the LSA with a Link State Acknowledgment, so r2 can take it off its retransmission list. From now on only Hellos every 10 s keep the adjacency alive."
    send:
      - path: [r4, sw1, r2]
        label: "LS Ack"
        color: "#1c7ed6"
        pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.4, Acks: Router-LSA 10.255.0.2}
        tag: [Acks]
```
<!-- /only -->

Inspect the OSPF interfaces and neighbor tables on `r2` and `r4`, and open **Capture** on `r2:eth1` with the **OSPF** preset (`proto 89`):

<!-- only: srl -->
```play
say: 'Let''s ask the routers. On r2, `show ip ospf interface eth1` reports the timers: Hello 10 s and Dead 40 s.
  Then `show ip ospf neighbor` prints only its header line. r2 has no neighbors at all.'
focus:
- r2
run: next
wait: 4
highlight:
- Hello 10s
- Dead 40s
```

<!-- /only -->
```on:r2
show ip ospf interface eth1
show ip ospf neighbor
```
<!-- only: srl -->

```play
say: r4 reports Hello 5 s and Dead 20 s, and State DROther with priority 0, an ordinary router that is never the Designated Router. Its neighbor table is empty too. Neither
  router lists the other, not even as one-way (Init), because a mismatched Hello is thrown away before the state machine starts.
focus:
- r4
run: next
wait: 4
highlight:
- Hello 5s
- Dead 20s
- State DROther, Priority 0
```
<!-- /only -->

```on:r4
show ip ospf interface eth1
show ip ospf neighbor
```

Compare the `Hello` and `Dead` intervals in the two outputs and in the captured Hellos from `10.0.10.2` and `10.0.10.4`. Neither neighbor table lists the other router yet.

One more idea before you predict. A router that could become DR doesn't hold an election the moment its interface comes up. It first spends one RouterDeadInterval (40 s here) in the `Waiting` state, listening for an existing DR. That pause is the **Wait Timer** (RFC 2328 §9 and §9.1).

**Predict.** `show ip ospf interface eth1` on `r4` says `State DROther, Priority 0`. Once `r4`'s timers match `r2`'s (`10 s / 40 s`), will `r4` have to sit through a 40-second Wait Timer before reaching `Full`, or will it advance immediately?

<!-- only: srl -->
```play
say: One more idea before the fix. A router that could become the Designated Router doesn't hold an election the
  moment its interface comes up. It first spends one Dead interval, 40 seconds here, in the state the RFC calls Waiting, listening
  for an existing one. That pause is the Wait Timer, RFC 2328 §9.1. r4 has priority 0. So once its timers match,
  will it sit through a 40-second wait before it reaches Full, or go straight on? Pause and decide.
show: next
card: [0, 0, 1, ~, 2]
think: 4
wait: 1
```

<!-- /only -->
```show
title: Who waits before the DR election on sw1
text: When its LAN interface comes up, a router that could become DR first listens for one Dead interval.
simplifies: States from show ip ospf interface eth1 on r2 and r4 before Task 1; r4's answer comes after the fix.
tables:
  "eth1 when OSPF starts":
    columns: [router, priority, "can be DR?", first state]
    rows: []
simulate:
  - caption: r2 has priority 50, so it may become DR. Before it elects anyone, it spends its Wait Timer, 40 seconds, in the Waiting state, listening for an existing DR.
    ports: {r2:eth1: {text: "Waiting · 40 s", tone: warn}}
    tables: {"eth1 when OSPF starts": {set: [[r2, "50", "yes", "Waiting, 40 s"]]}}
  - caption: r4 has priority 0, so it can never be DR. Once its timers match, does it wait too?
    ports: {r4:eth1: {text: "pri 0 · ?", tone: info}}
    tables: {"eth1 when OSPF starts": {set: [[r2, "50", "yes", "Waiting, 40 s"], [r4, "0", "no", "?"]]}}
```

**Task 1.** On `r4`, remove the mismatched Hello and Dead overrides on `eth1` so it uses the broadcast defaults (`10 s` / `40 s`), matching `r2`:

```on:r4
configure terminal
interface eth1
 no ip ospf hello-interval
 no ip ospf dead-interval
exit
end
```

<!-- only: srl -->
```play
say: Task 1. On r4 we remove the Hello and Dead overrides on eth1, so it falls back to the broadcast defaults, 10
  and 40 seconds, the same as r2. The solution is being applied on the live router now.
focus:
- r4
zoom: prev
solve: 1
wait: 10
```

<!-- /only -->
Confirm `r4` reaches `Full/DR` with `r2`:
<!-- only: srl -->

```play
say: 'Ask r4 again, and run the checks. r2 is listed: Router ID 10.255.0.2, priority 50, state Full/DR, at address
  10.0.10.2. It got there within seconds of the fix, and it never sat through a 40-second wait.'
focus:
- r2
- r4
check: true
run: next
wait: 4
highlight:
- Full/DR
- 10.255.0.2
mark:
- null
- - 10.255.0.2
  - ' 50 '
  - Full/DR
  - 10.0.10.2
- 15.694s
```
<!-- /only -->

```on:r4
show ip ospf neighbor
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

<!-- only: srl -->
```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.2       50 Full/DR         14.210s           35.790s 10.0.10.2       eth1:10.0.10.4                       0     0     0
```
<!-- /only -->
<!-- only: frr -->
```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.2       50 Full/DR         34.991s           30.013s 10.0.10.2       eth1:10.0.10.4                       0     0     0
```
<!-- /only -->

### What happened

Before Task 1, `r2` sent `Hello=10 / Dead=40` while `r4` sent `Hello=5 / Dead=20`. Per RFC 2328 §10.5, both routers dropped each other's Hellos. The state machine never even reached `Init`.

Once the timers matched, `r4` saw its own Router ID in `r2`'s Hello (`2-Way`). It also saw `r2` claiming to be the DR (`10.0.10.2`).

`r4` never ran a Wait Timer at all. RFC 2328 §9.3 sends a router that cannot become DR (`priority 0`) straight to `DROther` when its interface comes up. That is why `r4` showed `State DROther` even with no neighbors. Only DR-eligible routers wait: `r2` showed `State Waiting` for its first 40 seconds. Because `r2` is the DR, the `AdjOK?` decision says "form an adjacency". So `r4` walked straight through `ExStart → Exchange → Loading → Full` with the DR.

In `ExStart` the higher Router ID (`10.255.0.4`) became Leader. That is why the Follower, `r2`, echoed `r4`'s DD sequence number in the "Hello mismatch vs neighbor bring-up" card above. Leader/Follower is chosen per neighbor pair and has nothing to do with who is DR. Here the DR (`r2`) is the Follower.

<!-- only: srl -->
```play
show: next
focus:
- r2
- r4
- sw1
say: 'Here''s what happened. Before the fix, each router dropped the other''s Hellos at the parameter check, so
  neither ever got past Down. After the fix, r4 accepted r2''s Hello, saw its own Router ID in it, and moved to
  two-way. The same Hello named r2 as the Designated Router. r4 never ran a Wait Timer: with priority 0 it can never
  become the Designated Router, so RFC 2328 §9.3 sends it straight to the ordinary router role (DROther) when its interface comes up. Only
  r2, which is eligible, waited. And an ordinary router always forms an adjacency with the Designated Router, so r4 went
  on through exchange start (ExStart), Exchange and Loading to Full.'
card: [0, 1, 2, ~, 3, ~, 4]
mark: [null, null, 10.255.0.4, 10.0.10.2, null, ~, Full/DR]
```

<!-- /only -->
Step through what happened on the LAN, before and after Task 1:

<!-- only: srl -->
```show
title: From dropped Hellos to Full/DR
text: r2 (priority 50) and r4 (priority 0) on sw1, before and after r4's timers were reset.
simplifies: Hellos every 10 seconds and the database exchange are compressed into single steps.
tables:
  "r4's view of r2":
    columns: [moment, state]
    rows:
      - [before Task 1, "-"]
simulate:
  - caption: "Before Task 1: r4's Hello says Hello 5, Dead 20; r2's says 10 and 40. Each drops the other's, so neither lists the other at all."
    send:
      - {path: [r4, sw1, r2], label: "Hello · 5/20", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area ID: 0.0.0.0, Hello/Dead: 5/20 s, Priority: 0}, tag: [Hello/Dead], bad: [Hello/Dead], drop: "timers ≠ 10/40"}
      - {path: [r2, sw1, r4], label: "Hello · 10/40", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area ID: 0.0.0.0, Hello/Dead: 10/40 s, DR: 10.0.10.2}, tag: [Hello/Dead], bad: [Hello/Dead], drop: "timers ≠ 5/20", at: 0.4}
    tables: {"r4's view of r2": {set: [[before Task 1, no entry]]}}
  - caption: Task 1 puts r4 back on 10 and 40. r2's next Hello is accepted, lists r4's Router ID and names r2 itself as DR (10.0.10.2). r4 goes to 2-Way.
    send: [{path: [r2, sw1, r4], label: "Hello · 10/40 · DR .2", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, DR: 10.0.10.2, Neighbors: 10.255.0.4}, new: [Neighbors], tag: [DR, Neighbors]}]
    tables: {"r4's view of r2": {set: [[after Task 1, 2-Way]]}}
  - caption: r4 has priority 0, so it went straight to DROther when its interface came up and never runs a Wait Timer. A DROther always forms an adjacency with the DR, so it moves on to ExStart.
    ports: {r4:eth1: {text: DROther, tone: muted}, r2:eth1: {text: DR, tone: ok}}
    tables: {"r4's view of r2": {set: [[after Task 1, ExStart]]}}
  - caption: They swap DD packets, r4 requests what it lacks and r2 sends it. r4 shows r2 as Full/DR.
    send:
      - {path: [r4, sw1, r2], label: DB Description, pdu: {proto: OSPF DB Description, Router ID: 10.255.0.4, Flags: I|M|MS, MTU: 1500, DD seq: 213572743}, tag: [Flags, DD seq], color: "#2b8a3e"}
      - {path: [r2, sw1, r4], label: DB Description, pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: none, MTU: 1500, DD seq: 213572743, LSA headers: 1}, tag: [Flags, DD seq], color: "#2b8a3e", at: 0.4}
      - {path: [r4, sw1, r2], label: LS Request, pdu: {proto: OSPF LS Request, Router ID: 10.255.0.4, Wants: Router-LSA 10.255.0.2}, tag: [Wants], color: "#e8590c", at: 0.8}
      - {path: [r2, sw1, r4], label: LS Update, pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2}, tag: [LSA], color: "#2b8a3e", at: 1.2}
    tables: {"r4's view of r2": {set: [[after Task 1, Full/DR]]}}
```

```play
say: 'One surprise in exchange start: the higher Router ID, r4, became the Leader of the database exchange, even though
  r2 is the Designated Router. Leader and Designated Router are different jobs, chosen separately. The Designated
  Router is chosen once for the whole LAN; the Leader is chosen for each pair of neighbors.'
show: "Hello mismatch vs neighbor bring-up on r2–r4"
card: 4
mark:
- - 10.255.0.4
  - 10.255.0.2
  - I|M|MS
```
<!-- /only -->
<!-- only: frr -->
```show
title: From dropped Hellos to Full/DR
text: r2 (priority 50) and r4 (priority 0) on sw1, before and after r4's timers were reset.
simplifies: Hellos every 10 seconds and the database exchange are compressed into single steps.
tables:
  "r4's view of r2":
    columns: [moment, state]
    rows:
      - [before Task 1, "-"]
simulate:
  - caption: "Before Task 1: r4's Hello says Hello 5, Dead 20; r2's says 10 and 40. Each drops the other's, so neither lists the other at all."
    send:
      - {path: [r4, sw1, r2], label: "Hello · 5/20", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.4, Area ID: 0.0.0.0, Hello/Dead: 5/20 s, Priority: 0}, tag: [Hello/Dead], drop: "timers ≠ 10/40"}
      - {path: [r2, sw1, r4], label: "Hello · 10/40", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area ID: 0.0.0.0, Hello/Dead: 10/40 s, DR: 10.0.10.2}, tag: [Hello/Dead], drop: "timers ≠ 5/20", at: 0.4}
    tables: {"r4's view of r2": {set: [[before Task 1, no entry]]}}
  - caption: Task 1 puts r4 back on 10 and 40. r2's next Hello is accepted, lists r4's Router ID and names r2 itself as DR (10.0.10.2). r4 goes to 2-Way.
    send: [{path: [r2, sw1, r4], label: "Hello · 10/40 · DR .2", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, DR: 10.0.10.2, Neighbors: 10.255.0.4}, new: [Neighbors], tag: [DR, Neighbors]}]
    tables: {"r4's view of r2": {set: [[after Task 1, 2-Way]]}}
  - caption: r4 has priority 0, so it went straight to DROther when its interface came up and never runs a Wait Timer. A DROther always forms an adjacency with the DR, so it moves on to ExStart.
    ports: {r4:eth1: {text: DROther, tone: muted}, r2:eth1: {text: DR, tone: ok}}
    tables: {"r4's view of r2": {set: [[after Task 1, ExStart]]}}
  - caption: They swap DD packets, r4 requests what it lacks and r2 sends it. r4 shows r2 as Full/DR.
    send:
      - {path: [r4, sw1, r2], label: DB Description, pdu: {proto: OSPF DB Description, Router ID: 10.255.0.4, Flags: I|M|MS, MTU: 1500}, tag: [Flags], color: "#2b8a3e"}
      - {path: [r2, sw1, r4], label: DB Description, pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: M (Follower), MTU: 1500, LSA headers: r2's LSDB}, tag: [Flags, LSA headers], color: "#2b8a3e", at: 0.4}
      - {path: [r4, sw1, r2], label: LS Request, pdu: {proto: OSPF LS Request, Router ID: 10.255.0.4, Wants: Router-LSA 10.255.0.2}, tag: [Wants], color: "#e8590c", at: 0.8}
      - {path: [r2, sw1, r4], label: LS Update, pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSA: Router-LSA 10.255.0.2}, tag: [LSA], color: "#2b8a3e", at: 1.2}
    tables: {"r4's view of r2": {set: [[after Task 1, Full/DR]]}}
```
<!-- /only -->

> **Think about it:** Intermediate System to Intermediate System (IS-IS) does not require Hello timers to match because each Hello carries the sender's own holding time. What does OSPF's strict equality check cost during live timer changes? The RFC doesn't say why timers must match, so reason about what each side's inactivity timer would do if they differed.

```quiz
question: "Before Task 1, `r4` sent Hellos every 5 s (Dead 20 s) and `r2` every 10 s (Dead 40 s). What did `show ip ospf neighbor` on `r4` show for `r2`?"
choices:
  - text: "Nothing: `r2` wasn't listed at all"
    correct: true
    why: "Each router dropped the other's Hellos at the parameter check (RFC 2328 §10.5), so neither ever created a neighbor entry for the other."
  - text: "`r2` in `Init`"
    why: "`Init` needs an accepted Hello. These Hellos fail the timer check and are thrown away before they count."
  - text: "`r2` in `2-Way`, stuck before `ExStart`"
    why: "`2-Way` needs `r4` to see its own Router ID in an accepted Hello from `r2`, which can't happen while every Hello is dropped."
  - text: "`r2` in `Full`, using the faster router's timers"
    why: "OSPF never negotiates timers: Hello and Dead intervals must match exactly, or the Hellos are dropped."
```

```quiz
question: "`r4` accepts `r2`'s Hellos, but `r2`'s Hellos don't list `r4`'s Router ID yet. Which state does `r4` give `r2`?"
choices:
  - text: "`Down`"
    why: "`Down` means no Hello has been heard from that neighbor recently. `r4` is hearing `r2`."
  - text: "`Init`"
    correct: true
    why: "`r4` hears `r2`, but that only proves one direction. Until `r2`'s Hello lists `r4`'s Router ID, `r4` can't tell that `r2` hears it."
  - text: "`2-Way`"
    why: "`2-Way` needs `r4`'s own Router ID in `r2`'s Hello: proof that the conversation works in both directions."
  - text: "`ExStart`"
    why: "`ExStart` comes after `2-Way`, once the two routers decide to form an adjacency and start the Database Description exchange."
```

```quiz
question: "Why did `r4` reach `Full` without waiting 40 seconds?"
choices:
  - text: "With priority 0 it can't become DR, so it never runs the Wait Timer"
    correct: true
    why: "Only DR-eligible routers wait to hear the LAN before an election. r4 went straight to DROther and adjoined the existing DR."
  - text: "The Wait Timer is skipped once timers are reset"
    why: "Resetting the timers only made the Hellos acceptable. The Wait Timer depends on DR eligibility, not on the timer change."
  - text: "r2 told r4 to skip it in its Hello"
    why: "Hellos can name the current DR and BDR, which ends another router's wait early, but r4 never waited in the first place."
```

## Summary

- OSPF packets ride directly inside IP as protocol 89, not over TCP or UDP. Multicast packets carry a Time to Live (TTL)
  of 1, so no router forwards them.
- Routers find each other with Hellos, sent to 224.0.0.5. On Ethernet the defaults are a Hello every 10 seconds and a
  dead interval of 40 seconds.
- A router accepts a Hello only if the area, both timers, the area type and the authentication match its own interface.
  The mask must match too, except on point-to-point links.
- The priority, the DR and BDR fields and the neighbor list may differ. They are information, not settings.
- Neighbors climb from Down through Init and 2-Way to ExStart, Exchange, Loading and Full. Each step proves one more
  thing, from "I hear you" to "our maps match".
- You found r4 sending Hello 5 and Dead 20 against r2's 10 and 40. Each router dropped the other's Hellos, so neither
  listed the other at all.
- With the timers back at the defaults, the pair reached Full.
- r4 never waited 40 seconds, because a router with priority 0 can't become DR and skips the Wait Timer.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hello | The packet that finds neighbors and checks that their settings agree | How OSPF rides on the wire |
| AllSPFRouters | The multicast address 224.0.0.5, which every OSPF router listens to | How OSPF rides on the wire |
| HelloInterval | How often an interface sends a Hello | What must match in a Hello packet |
| RouterDeadInterval | How long a router waits without a Hello before it declares a neighbor dead | What must match in a Hello packet |
| E-bit | The Options bit for external routing; it must match the area's setting | What must match in a Hello packet |
| Init | This router hears the neighbor, but the neighbor has not listed it yet | The neighbor state machine (Down to Full) |
| 2-Way | Each router has seen its own Router ID in the other's Hello | The neighbor state machine (Down to Full) |
| ExStart | The two routers elect a Leader and check the Interface MTU | The neighbor state machine (Down to Full) |
| Leader | The router with the higher Router ID; the Follower echoes its sequence number | The neighbor state machine (Down to Full) |
| Full | The two routers' databases match | The neighbor state machine (Down to Full) |
| Dead Time | The countdown, reset by every Hello, until a neighbor is declared dead | Reading show ip ospf neighbor on FRR |
| Wait Timer | One RouterDeadInterval spent listening for an existing DR before an election | Fixing the Hello mismatch on r2–r4 |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-adjacencies-hellos
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-adjacencies-hellos-frr
```
<!-- /only -->

## Security lens

- Without authentication, any host plugged into the `10.0.10.0/24` LAN can send OSPF Hellos to `224.0.0.5`, form a `Full` adjacency, and inject forged routes into the area.
- An attacker can also send spoofed Hellos with an empty neighbor list using a real router's IP, forcing peers back to `Init` and flapping the adjacency.
- Notice it: `show ip ospf neighbor` shows an unexpected Router ID or address on `eth1`. A **Capture** on `r2:eth1` with the **OSPF** preset shows Hellos from a source address that isn't one of the four routers.
- Stop it: authenticate OSPF with cryptographic keys (RFC 5709, Hashed Message Authentication Code with Secure Hash Algorithm (HMAC-SHA)). Mark host-facing interfaces `passive`, so they never send or accept Hellos.
<!-- only: srl -->

```play
say: 'A security note to finish. Without authentication, any host plugged into this LAN could send Hellos to 224.0.0.5,
  become a full neighbor, and inject forged routes. Real networks authenticate OSPF with cryptographic keys, and
  mark host-facing interfaces passive so they never send or accept Hellos. So that''s the lesson: Hellos must match
  exactly, and then the neighbor state machine walks each pair from Down to Full. Now reset the lab and try it yourself
  with the workbook.'
show: next
card: [0, 2, 3]
```
<!-- /only -->

```show
title: An unauthenticated LAN, and the fix
text: A host on sw1's LAN that is not one of the routers sends OSPF packets.
simplifies: Not a run of this lab; one Hello and one update stand for the whole adjacency, drawn to r2 only.
stage:
  nodes:
    sw1: {at: [300, 150], kind: switch}
    r2: {at: [80, 40]}
    r4: {at: [520, 40]}
    rogue: {at: [300, 300], kind: host, label: not a router}
  links: [sw1-r2, sw1-r4, sw1-rogue]
start:
  ports:
    r2:sw1: {text: "r4: Full", tone: ok}
    r4:sw1: {text: "r2: Full", tone: ok}
simulate:
  - caption: The host sends Hellos to 224.0.0.5 with the LAN's settings. With no authentication, r2 accepts it as a neighbor.
    send: [{path: [rogue, sw1, r2], label: Hello, color: "#c92a2a"}]
    ports: {r2:sw1: {text: "rogue: Full", tone: bad}}
  - caption: Once Full, it floods a forged LSA, and every router in the area installs the false route.
    send: [{path: [rogue, sw1, r2], label: LS Update · forged route, color: "#c92a2a"}]
  - caption: With cryptographic authentication on the LAN, the host's packets fail the check and are dropped; it never becomes a neighbor.
    send: [{path: [rogue, sw1, r2], label: Hello · no valid key, color: "#c92a2a", drop: "auth fails"}]
    ports: {r2:sw1: {text: "r4: Full", tone: ok}}
```

## Further consideration

1. Why does OSPF drop mismatched Hellos silently instead of sending back an error packet explaining which parameter disagreed?
2. How would you change Hello and Dead intervals across a live production broadcast LAN without dropping all adjacencies at once?

## Reference

- [RFC 2328 §10.1–§10.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): Neighbor state machine and Hello packet validation
- [RFC 2328 Appendix A.3.2](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): Hello packet wire format
- [RFC 2328 §9.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-9): interface state machine; an ineligible (priority 0) router goes straight to DROther
- [RFC 2328 Appendix A.2](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A): the Options field (E and O bits)
- [RFC 5250 §3.1](https://www.rfc-editor.org/rfc/rfc5250.html#section-3.1): the O-bit is set only in Database Description packets
- [FRR ospfd/ospf_packet.c](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_packet.c): Hello Options, and the O-bit added to DD packets only with `capability opaque`; [`ospfd/ospf_nsm.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_nsm.c) and [`ospfd/ospf_vty.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_vty.c): `Up Time` is the time since the neighbor's last state progress
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/stable-10.4/ospfd.html): FRR `ospfd` interface commands, defaults (Hello 10 s, dead interval 40 s) and neighbor output; the minimal hello-multiplier option
- [RFC 2328 §8.1, §8.2 and Appendix A.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-8): IP protocol 89, TTL 1 on multicast packets, the Hello destination, the Area ID and AuType checks, and the Internetwork Control precedence
- [RFC 3101 §2.1](https://www.rfc-editor.org/rfc/rfc3101.html#section-2.0): the N-bit must match in Hellos
- [RFC 3719 §2.2](https://www.rfc-editor.org/rfc/rfc3719.html#section-2.2): IS-IS Hellos carry a Holding Time that neighbors may set differently
- [RFC 5882 §10.1](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.1): OSPF's minimum detection time with Hellos alone, and BFD as a supplement
- [RFC 9454](https://www.rfc-editor.org/rfc/rfc9454.html): Leader/Follower replace master/slave in Database Description
- [RFC 5709](https://www.rfc-editor.org/rfc/rfc5709.html): OSPFv2 HMAC-SHA cryptographic authentication
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc1247.html), RFC 1247, July 1991: why Hello Options must agree (Appendix F.1.1)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2328.html), RFC 2328, April 1998: OSPF as an IGP for one Autonomous System, based on link-state technology (§1); the ARPANET protocol as the first link-state protocol (§1.3) (Introduction)
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, 1991: OSPF version 1 in RFC 1131, October 1989 (§2.0, reference [1]); OARnet's switch from RIP in October 1990, adjacencies up in about 2 seconds against RIP's 3 to 6 minutes (§6.3) (Introduction)
- Internet Engineering Steering Group, ["Choosing a 'Common IGP' for the IP Internet"](https://www.rfc-editor.org/rfc/rfc1371.html), RFC 1371, October 1992: OSPF recommended as the common IGP (§1, §7.1) (Introduction)
- [RFC 7938 §4.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-4.3): an IGP such as OSPF as the primary routing protocol of routed data centers; [RFC 4577 §1](https://www.rfc-editor.org/rfc/rfc4577.html#section-1): OSPF inside VPN sites and on the PE-CE link; [RFC 3630](https://www.rfc-editor.org/rfc/rfc3630.html) and [RFC 8665](https://www.rfc-editor.org/rfc/rfc8665.html): traffic engineering and Segment Routing extensions to OSPF (Introduction)

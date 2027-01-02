# OSPF packets, neighbor states and network types

## Introduction

**OSPF in brief.** Open Shortest Path First (OSPF) is a link-state routing protocol: every router
describes its own links, floods that description to the others, and computes its routes from the
map they all share. The `ospf-primer` lesson tells OSPF's full story, from the ARPANET to the
regional network that switched to it in 1990.

Before two Open Shortest Path First (OSPF) routers trade a single route, they run a strict introduction over the link between them. They check that they belong to the same area. They agree on timers and subnet rules. They prove that packets travel in both directions, and they check packet sizes. On a shared switch, they also elect a spokesperson.

This lesson walks through that bring-up step by step. By the end, every state, packet and failure mode in the adjacency labs should make sense.

**Where it came from.** Every check in this bring-up is in the OSPF version 2 standard, Request for
Comments (RFC) 2328 from 1998, but not all of them were there from the start. The area-type check came
in 1991, cryptographic authentication later, and the Maximum Transmission Unit (MTU) check in 1997.
The Designated Router for shared LANs is older than OSPF itself. Each Part tells the history of its
own check, in a "Going deeper" box.

**Where this lesson fits.** This is the first reading after the primer, and it goes with the adjacency
labs: `ospf-adjacencies-hellos`, `ospf-adjacencies-dr-bdr`, `ospf-adjacencies-p2p` and
`ospf-adjacencies-mtu-exstart`. The next reading, `ospf-reading-lsas-lsdb-and-spf`, picks up once two
neighbors are Full and starts trading the map itself.

## Before you start

This lesson assumes the OSPF primer: why routers exchange routing information, what a link's cost is, and what an area is. It also assumes that you can read an Internet Protocol version 4 (IPv4) address and mask. Three terms come up from the first packet on:

- **Router ID:** a router's own 32-bit identity, written like an IPv4 address, for example 10.255.0.2. It names the router, not an interface.
- **Link-State Advertisement (LSA):** a router's description of its own links and their costs. Routers pass LSAs on until every router in the area holds the same set. That set is the **Link-State Database (LSDB)**, the map each router computes its routes from.
- **Adjacency:** the relationship between two neighbors that have agreed to keep their databases the same. This lesson is about how it forms.

## How OSPF rides on the wire

OSPF does not use the Transmission Control Protocol (TCP) or the User Datagram Protocol (UDP). OSPF version 2 (OSPFv2) sits directly inside Internet Protocol version 4 (IPv4) packets, as **IP protocol number 89**. The rules are in Request for Comments (RFC) 2328, §4.3 and Appendix A.1. With no transport layer beneath it, OSPF builds its own sequence numbers, acknowledgments and retransmissions.

Almost all OSPF packets on a normal link use **Time to Live (TTL) = 1**, so they can never be forwarded off the local wire. On Ethernet and point-to-point links, OSPF sends to two well-known link-local multicast addresses:

- **`224.0.0.5` (AllSPFRouters):** every OSPF router on the link listens here. Hellos, updates on point-to-point links, and floods from the Designated Router (DR), the router elected to speak for a shared network, go to this address.
- **`224.0.0.6` (AllDRouters):** only the DR and the Backup Designated Router (BDR) on a broadcast Local Area Network (LAN) listen here. Other routers send their updates to `.6`, and the DR repeats them once on `.5`. The DR and BDR get their own section below.

Step through one Hello on a three-router chain to see why OSPF packets never leave the local link:

```play
say: >-
  Before two OSPF routers trade a single route, they run a strict introduction over the link between them.
  It starts with how OSPF travels.
```
```play
show: A Hello lives and dies on one link
say: >-
  OSPF does not use TCP or UDP. Its packets sit
  straight inside IPv4, marked as IP protocol number 89. With no transport layer underneath, OSPF builds its
  own sequence numbers, acknowledgments and retransmissions. Almost every OSPF packet on a normal link also
  carries a Time to Live, or TTL, of 1.
card: [0, ~, ~, ~]
mark: [(none), "89 (OSPF, no TCP or UDP)", ~, "1"]
```
```play
show: A Hello lives and dies on one link
say: >-
  Here r1 sends a Hello to 224.0.0.5, the address every OSPF router on the link listens on. Its name is
  AllSPFRouters. r2 listens there, so it takes the Hello and hands it to its OSPF process. To forward it,
  r2 would have to lower the TTL to 0, so the packet ends here. r3, two hops away, never sees r1's Hello.
  Each router only talks to the routers on its own wire, and news from further away is passed on hop by
  hop. There is a second address, 224.0.0.6, called AllDRouters. Only two special routers on a shared LAN
  listen there, and they get their own Part later.
card: [1, ~, 2, ~, 3, ~, ~, ~]
mark: [224.0.0.5, ~, RID 10.255.0.2, "TTL 1 · consumed", RID 10.255.0.3, (none), ~, ~]
```

```show
title: A Hello lives and dies on one link
text: r1 sends a Hello on the r1–r2 link. Watch where it goes, and where it doesn't. Each router is labeled with its Router ID (RID).
simplifies: Three routers on point-to-point links; only one Hello is shown, and r2's own Hellos are left out.
stage:
  nodes:
    r1: {at: [40, 120], label: "RID 10.255.0.1"}
    r2: {at: [300, 120], label: "RID 10.255.0.2"}
    r3: {at: [560, 120], label: "RID 10.255.0.3"}
  links: [r1-r2, r2-r3]
tables:
  "The Hello r1 sends":
    columns: [field, value]
    rows:
      - [destination address, 224.0.0.5]
      - [IP protocol, "89 (OSPF, no TCP or UDP)"]
      - [Time to Live, "1"]
simulate:
  - caption: r1 sends a Hello with destination address 224.0.0.5 (AllSPFRouters) and IP protocol 89. There is no TCP or UDP header and no port; OSPF sits straight on IP.
    send: [{from: r1, to: r2, label: "Hello · dst 224.0.0.5", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Dst: 224.0.0.5 AllSPFRouters, IP protocol: 89, TTL: 1}, tag: [Dst, IP protocol], color: "#1c7ed6"}]
  - caption: r2 listens on 224.0.0.5, so it takes the Hello and hands it to its OSPF process. The Time to Live (TTL) was 1, and r2 would have to lower it to 0 to forward it, so the packet ends here.
    ports: {r2:r1: {text: TTL 1 · consumed, tone: info}}
  - caption: r3 never sees r1's Hello. Each router talks only to the routers on the same wire; everything further away arrives as LSAs that each neighbor re-floods hop by hop.
    send: [{from: r2, to: r3, label: "r1's Hello", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Dst: 224.0.0.5, TTL: 1}, tag: [TTL], color: "#c92a2a", drop: "TTL 1: not forwarded"}]
```

Every OSPF packet opens with the same **24-byte common header** (RFC 2328 Appendix A.3.1), followed by a type-specific body.

```play
zoom: next
say: >-
  Every OSPF packet opens with the same 24-byte common header, then a body that depends on the packet type.
  Version is 2, for OSPF version 2. Type says which packet follows, and 1 is a Hello. Packet Length counts
  the whole OSPF packet in bytes, this header included. Router ID is the sender's unique 32-bit identity,
  and Area ID is the area this link belongs to. The checksum covers the packet, not counting the
  authentication data. And AuType says how the packet is authenticated: 0 for none, 1 for a simple password,
  2 for cryptographic, with the password or cryptographic data in the Authentication field.
mark: [(none), Version, Type, Packet Length, [Router ID, Area ID], Checksum, [AuType, Authentication]]
```

```figure
type: header
title: OSPFv2 common header, from a Hello sent by r2
note: "Layout from RFC 2328 Appendix A.3.1."
fields:
  - {name: Version, bits: 8, value: 2, about: "OSPF version; 3 would be OSPFv3"}
  - {name: Type, bits: 8, value: 1, about: "Packet type: 1 is Hello"}
  - {name: Packet Length, short: Length, bits: 16, value: 48, about: "Whole OSPF packet in bytes, including this header"}
  - {name: Router ID, bits: 32, value: "10.255.0.2", about: "The sender's unique 32-bit identity"}
  - {name: Area ID, bits: 32, value: "0.0.0.0", about: "The area this link belongs to"}
  - {name: Checksum, bits: 16, value: "0x4a12", about: "Internet checksum over the packet, not counting Authentication"}
  - {name: AuType, bits: 16, value: 0, about: "Authentication type: 0 none, 1 simple password, 2 cryptographic"}
  - {name: Authentication, bits: 64, about: "Password or cryptographic data, as AuType says"}
```

| Field | Size | Worked example | What it tells the receiver |
|---|---|---|---|
| Version | 8 bits | `2` | OSPFv2 (IPv4); OSPFv3 sets this to `3` |
| Type | 8 bits | `1` | Which of the five OSPF packet types follows |
| Packet Length | 16 bits | `48` | Total OSPF packet length in bytes, including this 24-byte header |
| Router ID | 32 bits | `10.255.0.2` | The sender's unique 32-bit identity in dotted-quad form |
| Area ID | 32 bits | `0.0.0.0` | The OSPF area this link belongs to |
| Checksum | 16 bits | `0x4a12` | Standard 16-bit Internet checksum over the packet (excluding the Authentication field) |
| AuType | 16 bits | `0` | Authentication type: `0` none, `1` simple password, `2` cryptographic |
| Authentication | 64 bits | `0x0000...` | Password or cryptographic sequence metadata (matching `AuType`) |

OSPF defines exactly **five packet types** (RFC 2328 §7.1):

```play
zoom: next
say: >-
  That Type field picks one of exactly five packet types. Type 1, the Hello, discovers neighbors, checks
  that their link settings match, and keeps them alive. Type 2, the Database Description, or DD, is a table
  of contents: the headers of the link-state advertisements, or LSAs, in each router's map. Type 3, the Link
  State Request, asks a neighbor for the full LSAs a router is missing, or holds older copies of. Type 4,
  the Link State Update, carries those full LSAs, as an answer or when a change floods. And type 5, the Link
  State Acknowledgment, confirms that each LSA arrived. So with no TCP underneath, what happens to an LSA
  that gets lost on a link?
mark: [(none), Hello, Database Description (DD), Link State Request, Link State Update (LSU), Link State Acknowledgment (LSAck), ~]
think: 4
wait: 1
```

| Type | Name | Plain-English job |
|---|---|---|
| `1` | Hello | Discover neighbors, verify matching link settings, keep peers alive, and advertise DR/BDR |
| `2` | Database Description (DD) | Elect Leader/Follower, check Interface Maximum Transmission Unit (MTU), and exchange a table of contents (Link-State Advertisement (LSA) headers) of each router's map |
| `3` | Link State Request | Ask a neighbor for the full body of specific LSAs you are missing or hold older copies of |
| `4` | Link State Update (LSU) | Carry one or more full LSAs in response to a Link State Request or when flooding a topology change |
| `5` | Link State Acknowledgment (LSAck) | Confirm receipt of LSAs so hop-by-hop flooding is reliable without TCP |

```play
zoom: same
say: >-
  The acknowledgment never comes back, so the sender keeps the LSA on a retransmission list and keeps
  sending it until an acknowledgment arrives. IP itself never retransmits anything. Protocol 89 only says
  which process gets the packet.
mark: [Link State Acknowledgment (LSAck), (none), ~]
```

Why does TTL 1 matter so much? RFC 2328 requires it on the multicast OSPF packets, which are meant to travel a single hop only ([RFC 2328 Appendix A.1](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-A)). The same appendix suggests that routers send OSPF with the IP precedence set to Internetwork Control, so that routing packets are favored over ordinary traffic.

```quiz
question: "OSPF has no TCP underneath it. What does that mean for an LSA that gets lost on a link?"
choices:
  - text: "It is lost for good; the next periodic flood fixes it"
    why: "OSPF doesn't rely on luck: it acknowledges every LSA and keeps retransmitting until the neighbor confirms it."
  - text: "OSPF's own acknowledgments (LSAck) make it resend the LSA"
    correct: true
    why: "Without a transport layer, OSPF built its own reliability: the sender keeps the LSA on a retransmission list until an LSAck arrives."
  - text: "IP retransmits it, because OSPF uses protocol 89"
    why: "IP itself never retransmits anything. Protocol 89 only says which process gets the packet."
```

```quiz
question: "r1 sends a Hello with destination address 224.0.0.5 and TTL 1. r2 is its neighbor, r3 is two hops away. Who processes the Hello?"
choices:
  - text: "r2 and r3, because both listen on 224.0.0.5"
    why: "Listening on the group isn't enough; the packet has to reach you. With TTL 1, r2 can't forward it, so r3 never receives it."
  - text: "Only r2"
    correct: true
    why: "Hellos are link-local: TTL 1 stops them at the first router, so each router only meets the routers on the same link."
  - text: "Only the DR on the link"
    why: "224.0.0.5 is AllSPFRouters: every OSPF router on the link processes it. 224.0.0.6 is the DR/BDR-only address."
```

## The Hello packet and what must match

A **Hello** packet (Type 1, RFC 2328 Appendix A.3.2) is a roll call that never stops. Think of two pilots doing a radio check before they share flight plans. They check they are on the same channel. They agree on how long silence means a lost signal. And each repeats the other's call sign back, so neither talks into a broken microphone.

```play
zoom: next
say: >-
  Once two routers can reach each other, the first packet they trade is the Hello, type 1: a roll call that
  never stops. Think of two pilots doing a radio check before they share flight plans. They check they're on
  the same channel, agree on how long silence means a lost signal, and each repeats the other's call sign
  back, so neither talks into a broken microphone. Right after the common header, the Hello carries the
  interface's subnet mask, the Network Mask. HelloInterval is the seconds between Hellos, and FRR uses 10 by
  default. The options are capability bits, and two of them matter here. The E bit means external routing
  capable: 1 in a normal area, 0 in a stub area or a Not-So-Stubby Area, an NSSA. The N bit is 1 in an NSSA.
  Router Priority, from 0 to 255 with a default of 1, is used in the Designated Router election, and 0 means
  never elect me. RouterDeadInterval is how many seconds of silence before a neighbor is declared dead,
  normally four times the Hello: 40 seconds on broadcast and point-to-point links. The Designated Router and
  Backup Designated Router fields hold their interface addresses, or 0.0.0.0 if none is elected. And the
  Neighbor list holds the Router ID of every neighbor this router has heard a valid Hello from, within the
  dead interval.
mark: [(none), ~, ~, Network Mask, HelloInterval, ["1 bit: External routing capable; 0 in a stub area or NSSA", "N/P, 1 bit: N: NSSA-capable (Hello); P: translate to Type 5 (Type 7 LSA)"], "1 bit: External routing capable; 0 in a stub area or NSSA", "N/P, 1 bit: N: NSSA-capable (Hello); P: translate to Type 5 (Type 7 LSA)", Router Priority, RouterDeadInterval, [Designated Router, Backup Designated Router], Neighbor]
```

```figure
type: header
title: OSPFv2 Hello body, after the 24-byte common header
note: "Layout from RFC 2328 Appendix A.3.2."
fields:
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

Right after the 24-byte common header, the Hello body carries:

- **Network Mask (32 bits):** the interface's subnet mask, such as `255.255.255.0`.
- **HelloInterval (16 bits):** seconds between Hellos. FRR uses `10` s by default on every network type. Some vendors use `30` s on Non-Broadcast Multi-Access (NBMA) networks (see the network-types table below).
- **Options (8 bits):** capability flags. Two matter here. The **`E`-bit** means "external routing capable": `1` in a normal area, `0` in a stub area or a Not-So-Stubby Area (NSSA). The **`N`-bit** is `1` in an NSSA.
- **Router Priority (8 bits):** `0`–`255`, default `1`. It is used in the DR/BDR election; `0` means "never elect me".
- **RouterDeadInterval (32 bits):** how many seconds to wait without a Hello before declaring a neighbor dead. It is normally four times the `HelloInterval`: 40 s by default on broadcast and point-to-point links. FRR keeps `40` s on every network type, while Cisco IOS uses `120` s on nonbroadcast networks (see the network-types table below).
- **Designated Router (32 bits) and Backup Designated Router (32 bits):** the interface IPv4 addresses of the current DR and BDR on the link, or `0.0.0.0` if none is elected.
- **Neighbor list (32 bits each):** the Router IDs of every neighbor from which this router has heard a valid Hello within the last `RouterDeadInterval`.

A router drops an incoming Hello if one of the first five **must-match** rules fails (RFC 2328 §8.2 and §10.5), and FRR adds a sixth:

1. **Area ID** in the common header must match the receiving interface's area.
2. **Authentication type and key** must match.
3. **HelloInterval** and **RouterDeadInterval** must match exactly. Another routing protocol, Intermediate System to Intermediate System (IS-IS), works differently: each side advertises its own hold time in a Holding Timer field ([RFC 1142](https://www.rfc-editor.org/rfc/rfc1142.html)).
4. **Network Mask** must match on every network type except point-to-point and virtual links, so on broadcast, NBMA and Point-to-MultiPoint networks.
5. **Options `E`-bit and N-bit** (area type) must match so normal, stub, and NSSA routers never mix databases ([RFC 3101 §2.1](https://www.rfc-editor.org/rfc/rfc3101.html#section-2.1) for the `N`-bit).
6. **Router ID must be unique.** RFC 2328 doesn't list this as a Hello check, but FRR silently discards a Hello that carries its own Router ID (ospf_hello() in ospfd/ospf_packet.c).

```play
zoom: next
say: >-
  A router drops any incoming Hello that fails one of five must-match checks. The Area ID in the
  header must match the area of the interface it arrived on. The authentication type and key must match.
  HelloInterval and RouterDeadInterval must match exactly, unlike IS-IS, where each side advertises its own
  hold time. The Network Mask must match too, on every network type except point-to-point and virtual links.
  The E and N bits must match, so normal, stub and NSSA routers never mix databases. And FRR adds a check of
  its own: it ignores a Hello that carries its own Router ID, so Router IDs must be unique. Pass them all, and
  the sender becomes a neighbor, in the Init state.
mark: [(none), "Same area?", "Same authentication?", "Same Hello and Dead?", "Same mask?", "Same E and N bits?", "FRR: not my own Router ID?", "Accept: neighbor in Init"]
```

```mermaid
flowchart LR
  H[Hello arrives] --> A{Same area?}
  A -->|yes| U{Same authentication?}
  U -->|yes| T{Same Hello and Dead?}
  T -->|yes| M{Same mask?}
  M -->|yes| E{Same E and N bits?}
  E -->|yes| R{"FRR: not my own Router ID?"}
  R -->|yes| OK[Accept: neighbor in Init]
  A & U & T & M & E & R -->|no| X[Drop]
```

Step through r2 checking an incoming Hello field by field:

```play
show: next
say: >-
  Watch r2 check r1's Hello, one field at a time. r1 is in area 0.0.0.1 by mistake, so its Area ID doesn't
  match r2's interface, and r2 drops the Hello before the neighbor state machine even starts. With the area
  fixed, r1 uses a 20-second dead interval where r2 uses 40, and timers must match exactly, so r2 drops it
  again. With the timers fixed, r1 has a /25 mask on this broadcast LAN where r2 has /24, and on a
  multi-access network the mask must match too. Now everything that must match does match. r1's priority is
  100 and r2's is 1, but priority only decides the Designated Router election, so r2 accepts the Hello and
  puts r1 in Init. Notice what doesn't have to match: Router Priority, and the Interface MTU. The MTU isn't
  even in the Hello, and it's checked later, in ExStart.
card: [0, 1, 2, 3, 4, ~, ~, ~]
mark: [(none), 0.0.0.1, "dead 20 ≠ 40", /25, (none), "ok (may differ)", [Priority, "ok (may differ)"], (none)]
```

```show
title: r2 checks r1's Hello against its own settings
text: Each failed check drops the Hello. A difference in priority does not.
simplifies: The same Hello shown three times with one field changed each time; the real check runs on every Hello in one pass.
stage:
  nodes:
    sw: {at: [250, 120], kind: switch, label: 10.0.10.0/24}
    r1: {at: [40, 120], label: "RID 10.255.0.1"}
    r2: {at: [460, 120], label: "RID 10.255.0.2"}
  links: [r1-sw, r2-sw]
tables:
  "r2's check of r1's Hello":
    columns: [field, r1 sends, r2 has, result]
    rows: []
simulate:
  - caption: r1 is set up in area 0.0.0.1 by mistake. Its Hello's Area ID doesn't match the area of r2's interface, so r2 drops it before the neighbor state machine even starts.
    send: [{path: [r1, sw, r2], label: "Hello · area 0.0.0.1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Hello/Dead: 10/40 s, Mask: 255.255.255.0}, tag: [Area], color: "#1c7ed6", drop: "area mismatch"}]
    tables: {"r2's check of r1's Hello": {set: [[Area ID, 0.0.0.1, 0.0.0.0, drop]]}}
  - caption: Area fixed, but r1 now uses a 20-second dead interval while r2 uses 40. Timers must match exactly, so r2 drops it again.
    send: [{path: [r1, sw, r2], label: "Hello · dead 20", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.0, Hello/Dead: 10/20 s, Mask: 255.255.255.0}, tag: [Hello/Dead], new: [Area, Hello/Dead], color: "#1c7ed6", drop: "dead 20 ≠ 40"}]
    tables: {"r2's check of r1's Hello": {set: [[Area ID, 0.0.0.0, 0.0.0.0, ok], [Dead interval, "20", "40", drop]]}}
  - caption: Timers fixed, but r1 has a /25 mask on this broadcast LAN where r2 has /24. On a multi-access network the mask must match too.
    send: [{path: [r1, sw, r2], label: "Hello · mask /25", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.0, Hello/Dead: 10/40 s, Mask: 255.255.255.128}, tag: [Mask], new: [Hello/Dead, Mask], color: "#1c7ed6", drop: "mask mismatch"}]
    tables: {"r2's check of r1's Hello": {set: [[Dead interval, "40", "40", ok], [Network Mask, /25, /24, drop]]}}
  - caption: Everything that must match now matches. r1's priority is 100 and r2's is 1, but priority only decides the DR election, so r2 accepts the Hello and r1 becomes a neighbor (Init).
    send: [{path: [r1, sw, r2], label: "Hello · pri 100", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.0, Hello/Dead: 10/40 s, Mask: 255.255.255.0, Priority: 100}, tag: [Priority], new: [Mask], color: "#1c7ed6"}]
    ports: {r2:sw: {text: r1 Init, tone: ok}}
    tables: {"r2's check of r1's Hello": {set: [[Network Mask, /24, /24, ok], [Priority, "100", "1", "ok (may differ)"]]}}
```

<details class="deeper"><summary>Going deeper: when the area-type check arrived</summary>

**The area-type check, 1991.** The stub-area check came with OSPF's second version, in 1991. The Options field was added to the Hello for it ([RFC 1247 Appendix F.1.1](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.1.1)).

</details>

<details class="deeper"><summary>Going deeper: authentication in the common header</summary>

Authentication is checked with the common header, before the Hello body is read (RFC 2328 §8.2), so a key mismatch looks exactly like
silence: no neighbor entry at all. RFC 2328 Appendix D defines three AuTypes.

- **0, null:** the 64-bit Authentication field is ignored. The checksum still protects against
  corruption, not against forgery.
- **1, simple password:** the field holds an 8-byte clear-text password. Anyone who can capture one
  Hello can read it, so it only guards against configuration accidents.
- **2, cryptographic:** the 64-bit field is reused as 16 zero bits, Key ID (8 bits), Auth Data Length
  (8 bits) and a 32-bit **cryptographic sequence number** that must never go down (to stop replay). The OSPF
  checksum is set to 0, and a message digest is *appended* after the packet (outside Packet Length).
  RFC 2328 defined Keyed Message Digest 5 (MD5), a 16-byte digest; RFC 5709 adds the Hash-based Message Authentication
  Code (HMAC) with SHA-1 and SHA-2, and RFC 7474 widens the sequence number to 64 bits so a router
  that reboots can't be replayed with old packets.

Because the digest sits outside the OSPF length, a capture shows IP total length larger than the OSPF
Packet Length by exactly the digest size. FRR supports simple and MD5 per interface
(`ip ospf authentication message-digest`, `ip ospf message-digest-key`) and HMAC-SHA through key
chains.

**Cryptographic authentication.** RFC 2328 credits the cryptographic option to Fred Baker and Ran Atkinson ([RFC 2328 §1.5](https://www.rfc-editor.org/rfc/rfc2328.html#section-1)). The 1994 edition of the standard still listed only the null and simple-password types ([RFC 1583](https://www.rfc-editor.org/rfc/rfc1583.html)). Until the digest arrived, an OSPF password traveled in clear text.

</details>

Notice what does **not** have to match in Hellos: Router Priority and the Interface MTU. Priority only decides who becomes DR. The MTU is not even in the Hello packet; it is checked later, in ExStart.

The area-type check is there for safety. It lets an administrator find a wrongly configured router, and it sends traffic around that router until someone fixes it, "to avoid potential looping situations" ([RFC 1247 Appendix F.1.1](https://www.rfc-editor.org/rfc/rfc1247.html#appendix-F.1.1)). A refused neighbor looks like a failure, but here it is the safe outcome: one missing adjacency instead of a possible loop.

```quiz
question: "r1 and r2 match on area, timers, mask and authentication, but r1 has priority 100 and an MTU of 9000 while r2 has priority 1 and MTU 1500. Do they accept each other's Hellos?"
choices:
  - text: "No, the priorities differ"
    why: "Priority is not a must-match field; it only decides who becomes DR."
  - text: "No, the MTUs differ"
    why: "The MTU isn't even in the Hello. A mismatch shows up later, in the Database Description packets during ExStart."
  - text: "Yes, both Hellos are accepted"
    correct: true
    why: "Every must-match field agrees. The MTU problem will appear later, when the pair try to swap databases."
```

```quiz
question: "One router's interface is in a stub area and its neighbor's isn't; everything else matches. What happens?"
choices:
  - text: "They become neighbors, but external routes are filtered"
    why: "They never get that far: the E-bit in the Hello Options differs, and a Hello whose area type doesn't match is dropped."
  - text: "Each drops the other's Hellos, so they stay Down"
    correct: true
    why: "The E and N bits must match so normal, stub and NSSA routers never mix databases. Mismatched Hellos are dropped."
  - text: "The stub router converts its area to normal"
    why: "OSPF never changes an area's type on its own; the area type is configuration on each router."
```

## The neighbor state machine: Down to Full

Once two routers accept each other's Hellos, OSPF walks each neighbor through a fixed set of states: a **finite state machine (FSM)** (RFC 2328 §10.1–§10.3). Each state answers one question before the pair moves on to the next.

```play
zoom: next
say: >-
  Once two routers accept each other's Hellos, OSPF walks each neighbor through a fixed set of states, a
  finite state machine. Each state answers one question before the pair moves on to the next. Down: no Hello
  has been heard within the dead interval, so the router just sends Hellos to 224.0.0.5 and waits. Attempt is
  used only on NBMA links with neighbors set by hand, where the router sends Hellos straight to them before any
  reply arrives. Init: a valid Hello arrived, but our own Router ID isn't in its neighbor list yet. We hear
  them, but we don't know whether they hear us. 2-Way: a Hello arrived that lists our own Router ID, so talk
  in both directions is proven. On a broadcast LAN, the router now asks whether the pair should become
  adjacent at all, and two routers that are neither the Designated Router nor its backup stay in 2-Way on
  purpose, for good. ExStart: the pair have decided to synchronize their link-state databases, and first
  settle who leads the swap. Exchange: they trade DD packets listing their LSA headers, like comparing
  library catalogs before shipping any books. Loading: each router asks for the LSAs it lacks with Link State
  Requests, and gets them in Link State Updates. If the databases already matched, it skips Loading. Full:
  both routers hold identical databases, and the adjacency is used by the shortest path calculation.
mark: [(none), ~, Down, Attempt, Init, ~, 2-Way, "AdjOK? (DR/BDR or P2P)", ExStart, Exchange, Loading, ~, Full]
```

```mermaid
flowchart TB
  subgraph hello ["Hellos: do we hear each other?"]
    direction LR
    Down -->|NBMA poll sent| Attempt
    Attempt -->|Hello received| Init
    Down -->|Hello received| Init
    Init -->|Own Router ID in Hello| TwoWay["2-Way"]
  end
  subgraph db ["Database swap: do our maps match?"]
    direction LR
    ExStart -->|"Leader/Follower + MTU OK"| Exchange
    Exchange -->|DD summary swap done| Loading
    Loading -->|All LSRs answered| Full
  end
  hello -->|"AdjOK? (DR/BDR or P2P)"| db
```

1. **Down:** no Hello has been heard within the `RouterDeadInterval`. On a normal link, the router simply sends Hellos to `224.0.0.5` and waits.
2. **Attempt:** used only on NBMA links with manually configured neighbors. The router sends Hellos by unicast to a configured neighbor before any reply arrives.
3. **Init:** a valid Hello arrived from the neighbor, but our own Router ID is **not** yet in its Neighbor list. We hear them, but we don't know whether they hear us. We add their Router ID to our next Hello.
4. **2-Way:** a Hello arrived listing **our own Router ID** in its Neighbor list. Each side can now hear the other. SR Linux's neighbor table writes this state as two-way.
   - On a broadcast LAN, the router now asks "should we become adjacent?" (the `AdjOK?` decision, RFC 2328 §10.4). If *neither* side is DR or BDR (two **DROthers**), both routers stay in **`2-Way`** on purpose, for good. Stopping at `2-Way` between two non-DR routers is normal and healthy.
5. **ExStart:** the two routers have decided to form a full adjacency and synchronize their Link-State Databases (LSDBs). Before they swap summaries, they exchange empty **Database Description (DD)** packets to settle two things:
   - **Who leads the exchange.** Both start with three flags set: `I` (Init), `M` (More) and `M/S` (Master/Slave, renamed **Leader/Follower** in RFC 9454). Each picks a starting 32-bit `DD Sequence Number`. The router with the **higher Router ID** becomes **Leader** and controls the sequence number. The Follower echoes the Leader's sequence number, with `I=0, M/S=0`.
   - **The Interface MTU check (RFC 2328 §10.6).** Every DD packet carries the sender's 16-bit **Interface MTU**, for example `1500`. If an incoming DD packet advertises an Interface MTU **larger** than the receiving interface can accept, the router rejects the packet.
6. **Exchange:** the Leader and Follower trade DD packets that list the 20-byte **LSA headers** in their LSDBs. It's like comparing library catalogs before shipping any books. Each router writes down every LSA it lacks, or holds an older copy of, on its **Link State Request List**.
7. **Loading:** if the Request List is not empty, the router sends **Link State Request** packets for those LSAs. The neighbor answers with LSU packets carrying the full LSAs, and the receiver confirms them with an LSAck. If both databases already matched during Exchange, the neighbor skips Loading and goes straight to Full.
8. **Full:** The Request List is empty and both routers hold identical LSDBs for the area. The adjacency is now advertised in Router-LSAs and used by Shortest Path First (SPF).

Step through a real bring-up, one packet at a time (the sequence diagram further down shows the textbook version, with LSAs to fetch):

```play
show: next
say: >-
  Now watch a real bring-up on the point-to-point link between r1 and r2, captured on r2. Both start with
  nothing heard, in Down. r2's Hello lists no neighbors on this link. r1 hears r2, but isn't in r2's list
  yet, so r1 puts r2 in Init. 2.9 milliseconds later, r1's Hello lists 10.255.0.2. r2 finds its own Router
  ID, so two-way talk is proven. On a point-to-point link they always form an adjacency, so r2 moves straight
  on to ExStart. r2 sends an empty DD packet with three flags set: I for Init, M for More, and M S, Master
  Slave, now called Leader Follower. It claims to lead, with its own sequence number. A DD that arrives in
  Init counts as proof of two-way too, so r1 jumps to ExStart and answers with its own claim, sequence 244.
  Each DD also carries the sender's Interface MTU, here 1500 on both. If that MTU is larger than the
  receiving interface can accept, the receiver rejects the packet. The router with the higher Router ID
  becomes Leader and controls the sequence number. That's r2. r1 becomes Follower: it clears I and M S,
  echoes r2's sequence number, and lists its LSA headers. Both are now in Exchange. r2 sends the next number
  with M clear, meaning no more to come, and r1 echoes it. These two already held each other's LSAs, so
  neither found anything missing, and both request lists are empty. So there is no Loading: both go straight
  to Full. The adjacency is new, so each sends a fresh Router-LSA with a point-to-point link to the other,
  and r1 acknowledges r2's.
card: [0, ~, 1, ~, 2, ~, ~, 3, ~, ~, ~, ~, 4, ~, ~, ~, 5, ~, 6, ~]
mark: [(none), "nothing heard (Down)", "Hello, neighbors: none", "heard r2 (Init)", "Hello, neighbors: 10.255.0.2", ~, "2-Way, then ExStart", "DD I|M|MS seq 1346358104", ~, ["DD I|M|MS seq 244", ExStart], (none), ~, (none), Leader (Exchange), ["DD seq 1346358104, 5 headers", "Follower (Exchange)"], ["Leader (Exchange)", "Follower (Exchange)"], ["DD MS seq 1346358105", "DD seq 1346358105"], (none), Full, ["LSU Router-LSA .1 0x80000009", "LSU Router-LSA .2 0x8000000d", "LSAck Router-LSA .2"]]
```

```show
title: r1 and r2 walk from Down to Full
text: "A real bring-up on the point-to-point r1–r2 link, read in each router's state. The link had been blocked until both had dropped the other, then opened. Times count from the first Hello."
simplifies: "Real packets from one capture. These two already held each other's LSAs (learned over a LAN), so Exchange finds nothing missing and Loading is skipped; r2's own LS Acknowledge, one second later, is left out."
scene:
  type: ladder
  from: "ospf-adjacencies-mtu-exstart, r1–r2 reopened after Task 1, capture on r2 eth2 (run Dec 21)"
  parties: [{r1: "r1 (SR Linux, .1)"}, {r2: "r2 (FRR, .2)"}]
start: {mark: {r1: {text: "nothing heard (Down)", tone: muted}, r2: {text: "nothing heard (Down)", tone: muted}}}
simulate:
  - caption: "r2's Hello lists no neighbors on this link. r1 hears r2 but is not yet in r2's list: Init."
    send:
      - {from: r2, to: r1, label: "Hello, neighbors: none", time: "0 s", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, DR: 0.0.0.0, Neighbors: none}, tag: [Neighbors]}
    mark: {r1: {text: "heard r2 (Init)", tone: info}}
  - caption: "r1's Hello lists 10.255.0.2. r2 finds its own Router ID: two-way is proven. A point-to-point link always forms an adjacency, so r2 moves on to ExStart at once."
    send:
      - {from: r1, to: r2, label: "Hello, neighbors: 10.255.0.2", time: "+2.9 ms", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Hello/Dead: 10/40 s, DR: 0.0.0.0, Neighbors: 10.255.0.2}, new: [Neighbors], tag: [Neighbors]}
    mark: {r2: {text: "2-Way, then ExStart", tone: warn}}
  - caption: "ExStart. r2 sends an empty DD with I, M and MS set and its own sequence number. A DD in Init counts as proof of two-way too (RFC 2328 §10.6), so r1 jumps to ExStart and answers with its own."
    send:
      - {from: r2, to: r1, label: "DD I|M|MS seq 1346358104", time: "+3.3 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: "I, M, MS", MTU: "1500", DD seq: "1346358104", LSA headers: "0"}, tag: [Flags, DD seq]}
      - {from: r1, to: r2, label: "DD I|M|MS seq 244", time: "+4.5 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: "I, M, MS", MTU: "1500", DD seq: "244", LSA headers: "0"}, tag: [Flags, DD seq]}
    mark: {r1: {text: "ExStart", tone: warn}}
  - caption: "r2 has the higher Router ID, so r2 is Leader. r1 becomes Follower: it clears I and MS, echoes r2's 1346358104 and lists its LSA headers. Both are in Exchange."
    send:
      - {from: r1, to: r2, label: "DD seq 1346358104, 5 headers", time: "+4.7 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: none, DD seq: "1346358104 (echo)", LSA headers: "Router-LSA .1 .2 .3 .4, Network-LSA"}, new: [Flags, DD seq], tag: [LSA headers]}
    mark: {r1: {text: "Follower (Exchange)", tone: warn}, r2: {text: "Leader (Exchange)", tone: warn}}
  - caption: "r2 sends the next number, 1346358105, with M clear: no more to come. r1 echoes it, also with M clear. Neither list held anything the other lacked, so both Link State Request lists are empty."
    send:
      - {from: r2, to: r1, label: "DD MS seq 1346358105", time: "+4.8 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: MS, DD seq: "1346358105", LSA headers: "0"}, new: [DD seq], tag: [DD seq]}
      - {from: r1, to: r2, label: "DD seq 1346358105", time: "+6.4 ms", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: none, DD seq: "1346358105 (echo)", LSA headers: "0"}, tag: [DD seq]}
  - caption: "No Loading: both go straight to Full. The adjacency is new, so each re-originates its Router-LSA with a point-to-point link to the other, and r1 acknowledges r2's."
    send:
      - {from: r1, to: r2, label: "LSU Router-LSA .1 0x80000009", time: "+6.8 ms", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, LS seq: "0x80000009", New link: "PTP 10.255.0.2, metric 16"}, tag: [LS seq, New link]}
      - {from: r2, to: r1, label: "LSU Router-LSA .2 0x8000000d", time: "+6.8 ms", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.2, LS seq: "0x8000000d", New link: "PTP 10.255.0.1, metric 10"}, tag: [LS seq, New link]}
      - {from: r1, to: r2, label: "LSAck Router-LSA .2", time: "+8.5 ms", pdu: {proto: OSPF LS Acknowledge, Acks: "Router-LSA 10.255.0.2 0x8000000d"}, tag: [Acks]}
    mark: {r1: {text: "Full", tone: ok}, r2: {text: "Full", tone: ok}}
```

The MTU check in ExStart follows the same reasoning as the area-type check. Mismatched MTUs stop large packets from getting through, which harms flooding and can create "black holes" for user traffic. A router that receives a Database Description packet advertising a larger MTU than it can receive drops it, which keeps the adjacency from forming and tells both OSPF and user traffic to avoid that link ([RFC 2178 Appendix G.9](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.9)). So a neighbor stuck in ExStart is the protocol steering traffic away from a link that would lose it.

<details class="deeper"><summary>Going deeper: the Database Description packet and the Leader/Follower rules</summary>

The DD body (RFC 2328 Appendix A.3.3) after the 24-byte common header:

| Field | Size | Example | Meaning |
|---|---|---|---|
| Interface MTU | 16 bits | 1500 | the largest IP packet the sender's interface can send unfragmented; 0 on virtual links |
| Options | 8 bits | 0x42 (O and E bits) | the same capability bits as the Hello |
| Flags | 8 bits | I, M and Leader bits in the low 3 bits | Init (first DD), More (more DDs follow), Master/Slave (now Leader/Follower) |
| DD sequence number | 32 bits | 500 | set by the Leader, echoed by the Follower |
| LSA headers | 20 bytes each | | the table of contents: type, Link State ID, Advertising Router, sequence, checksum, age |

The exchange is a strict ping-pong. The Leader sends DD n; the Follower answers with DD n, which also
**acknowledges** it. Only the Leader retransmits (every RxmtInterval, 5 s by default); the Follower
just repeats its last answer when it sees a duplicate. Exchange ends when both have sent a DD with
M = 0.

Every DD also carries the Options. If anything breaks the ping-pong — a DD with the I bit in
Exchange, a sequence number that is neither the expected one nor a duplicate, or changed Options —
the router raises **SeqNumberMismatch** and drops the neighbor back to ExStart. A
neighbor that keeps returning to ExStart in `show` output can be this, or the MTU check.

How many DDs? A 1,500-byte MTU leaves room for about 70 LSA headers per DD (1500 − 20 IP − 24 OSPF
− 8 DD fields = 1448 bytes, ÷ 20). A database of 7,000 LSAs needs about 100 DD round-trips before
Loading can start.

**The MTU check, 1997.** The Interface MTU field and the check in ExStart arrived with RFC 2178 in 1997 ([RFC 2178 Appendix G.9](https://www.rfc-editor.org/rfc/rfc2178.html#appendix-G.9)).

</details>

<details class="deeper"><summary>Going deeper: every event in the neighbor state machine (RFC 2328 §10.2–10.3)</summary>

The diagram shows the happy path. The full machine is driven by named events, and you'll meet several
of them in `debug` output and logs.

| Event | Raised when | Effect |
|---|---|---|
| HelloReceived | a valid Hello arrives | Down → Init; resets the inactivity timer in every state |
| 2-WayReceived | a Hello lists our Router ID | Init → 2-Way, or straight to ExStart if an adjacency should form |
| AdjOK? | DR/BDR changes on the LAN | 2-Way ↔ ExStart: form or tear down adjacencies |
| NegotiationDone | Leader/Follower agreed | ExStart → Exchange |
| ExchangeDone | both sent their last DD | Exchange → Loading, or Full if nothing to request |
| LoadingDone | the request list empties | Loading → Full |
| SeqNumberMismatch, BadLSReq | a DD or LS Request makes no sense | back to ExStart; the database swap restarts |
| 1-WayReceived | a Hello no longer lists us | back to Init |
| InactivityTimer | no Hello for RouterDeadInterval | → Down |
| KillNbr, LLDown | administrative reset, or the link goes down | → Down at once |

`1-WayReceived` matters on real networks: if a neighbor restarts its OSPF process, its next Hello
lists nobody, so the survivor drops it to Init immediately instead of waiting 40 seconds.

</details>

```play
zoom: next
say: >-
  Here is the textbook version as a ladder, one packet per rung, this time with LSAs missing. Two Hellos prove
  that talk works both ways. Two empty DD packets settle that r2, with the higher Router ID, leads. Two more
  DD packets swap the catalogs. Then a request, an update and an acknowledgment, and both routers are Full.
mark: [(none), ["Hello (Neighbors: [])", "Hello (Neighbors: [10.255.0.1])"], "r2 has higher RID -> r2 is Leader", ["DD (Follower, Seq=500, LSA headers)", "DD (Leader, Seq=501, LSA headers)"], ["LS Request (missing LSAs)", "LS Update (full LSAs)", "LS Ack -> Full"]]
```

```mermaid
sequenceDiagram
  participant R1 as r1 (RID 10.255.0.1)
  participant R2 as r2 (RID 10.255.0.2)
  R1->>R2: Hello (Neighbors: [])
  Note over R2: Init
  R2->>R1: Hello (Neighbors: [10.255.0.1])
  Note over R1: 2-Way -> ExStart
  R1->>R2: DD (Init, More, Leader, Seq=100, MTU=1500)
  R2->>R1: DD (Init, More, Leader, Seq=500, MTU=1500)
  Note over R1,R2: r2 has higher RID -> r2 is Leader
  R1->>R2: DD (Follower, Seq=500, LSA headers)
  R2->>R1: DD (Leader, Seq=501, LSA headers)
  R1->>R2: LS Request (missing LSAs)
  R2->>R1: LS Update (full LSAs)
  R1->>R2: LS Ack -> Full
```


```quiz
question: "r1 shows r2 in Init and stays there. What does r1 know, and what doesn't it know?"
choices:
  - text: "It hears r2, but hasn't seen its own Router ID in r2's Hellos"
    correct: true
    why: "Init means one-way reachability: r1 receives r2's Hellos, but r2's Hellos don't list r1, so r1 can't tell whether r2 hears it."
  - text: "It hears r2, but their databases differ"
    why: "Databases are only compared later, in Exchange. Init is about whether Hellos get through in both directions."
  - text: "It has elected r2 as DR and is waiting for the Wait Timer"
    why: "The DR election runs after 2-Way, and only on broadcast links. Init comes before any of that."
```

```quiz
question: "r1 (Router ID 10.255.0.1) and r2 (Router ID 10.255.0.2) reach ExStart. Which router leads the database exchange?"
choices:
  - text: "r1, because it sent the first DD packet"
    why: "Sending first doesn't matter: both start out claiming to lead, and the Router IDs settle it."
  - text: "r2, because it has the higher Router ID"
    correct: true
    why: "The higher Router ID becomes Leader and controls the DD sequence number; the other becomes Follower and echoes it."
  - text: "Whichever is DR on the link"
    why: "Leader/Follower is a separate, per-neighbor choice for the database swap. It also happens on point-to-point links, which have no DR."
```

## Broadcast LANs, DR/BDR election and network types

A shared Ethernet puts many routers on one wire. Treat every pair of routers on it as a link of its own,
and the adjacencies and the flooding grow with the square of the number of routers, as the numbers below
show.

The fix is to elect one Designated Router per LAN, which originates a single LSA for the network. OSPF
took the idea from IS-IS and added two things (see the box below). Updates go to a multicast address, so one
packet reaches every router on the wire. And a Backup Designated Router stays synchronized, so losing the DR
doesn't mean a fresh database exchange.

```play
show: next
say: >-
  The first link-state protocol ran on the ARPANET, whose packet switches were joined by serial lines, each
  linking just two of them. A shared Ethernet, with many routers on one wire, was a newer problem. Treat
  every pair of routers on it as a link of its own, and r3's new LSA has to go to each neighbor as its own
  copy. The fix came from Digital Equipment Corporation's 1987 design for IS-IS, the ISO link-state
  protocol: elect one Designated Router per LAN, which originates a single LSA for the network. OSPF's
  working group took that idea further. Updates go to a multicast address: r3 sends once to the DR, and the
  DR repeats it once to the group that every OSPF router hears. And a Backup Designated Router stays
  synchronized, so when the DR fails, the backup takes over without a fresh database exchange. In OSPF's
  1990 to 1991 interoperability tests, 13 routers shared one Ethernet with no problems.
card: [{still: 0}, ~, 1, 2, ~, 3, 4, ~]
mark: [(none), ~, [one copy each, r3], [DR speaks for the LAN, r1], ~, [sends once to the DR, BDR · one copy, r3, r2], [BDR → now DR, r2], (none)]
```

```show
title: Where the Designated Router came from
text: Three routers on one Ethernet. r3 has a new LSA to flood.
simplifies: Three routers stand for a LAN of any size; acknowledgments, Hellos and the election itself are left out.
stage:
  nodes:
    sw: {at: [250, 130], kind: switch}
    r1: {at: [40, 30]}
    r2: {at: [460, 30]}
    r3: {at: [40, 240]}
  links: [r1-sw, r2-sw, r3-sw]
start:
  ports: {r2:sw: {text: BDR, tone: info}}
simulate:
  - caption: Treated as separate links, r3's new LSA goes to each neighbor as its own copy, and every pair of routers keeps its own adjacency.
    send:
      - {path: [r3, sw, r1], label: LSA copy 1, color: "#1c7ed6"}
      - {path: [r3, sw, r2], label: LSA copy 2, color: "#1c7ed6", at: 1.5}
    ports: {r3:sw: {text: one copy each, tone: warn}}
  - caption: "IS-IS's idea, 1987: one Designated Router speaks for the LAN and describes it in a single LSA."
    ports: {r3:sw: null, r1:sw: {text: DR speaks for the LAN, tone: ok}}
  - caption: "OSPF's first addition: r3 sends once to the DR at 224.0.0.6 (AllDRouters), and the DR repeats it once to 224.0.0.5 (AllSPFRouters)."
    send:
      - {path: [r3, sw, r1], label: to the DR, color: "#1c7ed6"}
      - {path: [r1, sw, r2], label: to everyone, color: "#1c7ed6", at: 1.5}
    ports: {r3:sw: {text: sends once to the DR, tone: info}, r2:sw: {text: BDR · one copy, tone: ok}}
  - caption: "OSPF's second: the BDR is already synchronized. When the DR fails, it takes over without a new database exchange."
    links: {r1:sw: down}
    ports: {r3:sw: null, r1:sw: {text: down, tone: bad}, r2:sw: {text: BDR → now DR, tone: ok}}
```

<details class="deeper"><summary>Going deeper: where the Designated Router came from</summary>

**Why a shared Ethernet needed something new.** The first link-state protocol ran on the ARPANET, whose packet switches were joined by serial lines,
each linking just two of them (RFC 2328 §1.3). A shared Ethernet, with many routers on one wire, was a
newer problem.

The fix came from Digital Equipment Corporation's 1987 design for Intermediate System to Intermediate
System (IS-IS), the International Organization for Standardization (ISO) link-state protocol: elect
one Designated Router per LAN. OSPF's working group built on that idea and added multicast updates
([RFC 2328 §1.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-1)). In OSPF's 1990–91 interoperability
tests, the election of the Designated and Backup Designated Routers was verified with as many as 13 routers on
one Ethernet ([RFC 1246 §7.5](https://www.rfc-editor.org/rfc/rfc1246.html#section-7.5)).

</details>

**On a shared LAN, OSPF elects one router to speak for the wire, sends updates once to a multicast
group, and keeps a synchronized backup ready.** Here is the problem in numbers, and how the election
works.

Suppose 10 routers share one Ethernet switch. If every router formed a `Full` adjacency with every other router, that single LAN would carry `10 × 9 / 2 = 45` adjacencies, and every topology change would flood across the same switch 45 times. In general, `N` routers need `N × (N − 1) / 2` full-mesh adjacencies.

```play
zoom: next
say: >-
  Suppose 10 routers share one Ethernet switch. If every router formed a Full adjacency with every other,
  that one LAN would carry 10 times 9 over 2, 45 adjacencies, and every topology change would flood across
  the same switch 45 times. In general, N routers need N times N minus 1, over 2. So on a broadcast LAN,
  OSPF elects one Designated Router, the DR, and one Backup Designated Router, the BDR. Think of a meeting
  with a chair and a deputy. Instead of everyone talking over everyone else, each person reports to the chair
  and the deputy, and the chair announces each update once to the room. Every other router, called a
  DROther, goes Full only with the DR and the BDR: 2N minus 3, so 17 instead of 45 for 10 routers. Two
  DROthers stop in two-way. The DR also originates a Type 2 Network-LSA, which stands for the LAN itself, as
  a single hub in the topology.
mark: [(none), "45", "N × (N − 1) / 2", (none), ~, ~, ["2N − 3", "17"], (none), ~]
```

| | Every router Full with every other | With a DR and BDR |
|---|---|---|
| Adjacencies for N routers | N × (N − 1) / 2 | 2N − 3 |
| For 10 routers | 45 | 17 |

OSPF solves this on broadcast LANs by electing one **DR** and one **BDR** (RFC 2328 §7.2, §9.4). Think of a meeting with a chair (the DR) and a deputy (the BDR). Instead of everyone talking over everyone else, each person reports to the chair and deputy, and the chair announces each update once to the room.

- Every other router (a **DROther**) forms `Full` adjacencies **only** with the DR and BDR. That cuts the count to `2N − 3`: 17 instead of 45 for 10 routers.
- Two DROthers stop in **`2-Way`**.
- When a DROther has a new LSA, it sends the LSU to **`224.0.0.6`** (AllDRouters). The DR receives it and floods it once to **`224.0.0.5`** (AllSPFRouters) so every router on the LAN receives a single copy.
- The DR also originates a **Type 2 Network-LSA** representing the LAN itself as a single hub in the topology graph.

How the election works (RFC 2328 §9.4):

1. **Wait Timer (`RouterDeadInterval`, 40 s).** When an interface first comes up on a broadcast LAN, it enters the **Waiting** state for 40 seconds before it may elect anyone. That gives the neighbors time to send Hellos. The wait ends early on the **BackupSeen** event: a Hello from a neighbor that declares itself BDR, or that declares itself DR while no BDR exists. Either way, this LAN has already held an election.
2. **Priority, then Router ID.** Routers with `priority 0` can't be elected. Among the rest (`1`–`255`, default `1`), the **highest priority** wins, and the **highest Router ID** breaks ties.
3. **BDR first, then DR.** The algorithm elects the BDR first, then the DR. If no router has declared itself DR yet, the newly elected BDR is promoted to DR at once, and a second pass elects a new BDR.
4. **No takeover.** Once a DR and BDR are elected, a router that joins later with a higher priority (say `priority 255`) **cannot** replace the working DR. A takeover would tear down adjacencies across the LAN, and the Type 2 Network-LSA would have to be withdrawn and rebuilt. The election is called *non-preemptive*.
5. **The BDR is ready.** The BDR is already `Full` with every router. So the moment the DR is declared dead (its dead interval runs out, or Bidirectional Forwarding Detection reports it), the BDR becomes DR. There is no Wait Timer and no new database exchange.

```play
zoom: next
say: >-
  Here's how the election works. When an interface first comes up on a broadcast LAN, it sits in the
  Waiting state for one dead interval, 40 seconds, so its neighbors have time to send Hellos. The wait ends
  early if a neighbor's Hello claims to be BDR, or claims to be DR while there is no BDR, because then this
  LAN has already held an election. Then the highest priority wins, and the highest Router ID breaks ties.
  A router with priority 0 can never be elected. The BDR is elected first, then the DR. If no router claims
  to be DR yet, the new BDR is promoted to DR at once, and a second pass elects a new BDR. Once a DR and BDR
  are elected, a router that joins later with a higher priority can't replace them. A takeover would tear
  down adjacencies across the LAN, and the Network-LSA would have to be withdrawn and rebuilt, so the
  election is called non-preemptive. And because the BDR is already Full with every router, the moment the
  DR is declared dead, the BDR becomes DR, with no wait and no new database exchange.
mark: [(none), Waiting 40 s, "ends early: an election already happened", "Highest priority, then Router ID", "Priority 0: never elected", "BDR first, then DR", ~, No takeover by later routers, ~, "DR fails: BDR takes over at once"]
```

```mermaid
flowchart TB
  subgraph elect ["The election"]
    direction LR
    U[Interface comes up] --> W[Waiting 40 s]
    W -->|"ends early: an election already happened"| P[Highest priority, then Router ID]
    Z[Priority 0: never elected] -.- P
    P --> B[BDR first, then DR]
  end
  subgraph after ["After the election"]
    direction LR
    N[No takeover by later routers] --> F[DR fails: BDR takes over at once]
  end
  elect --> after
```

Step through a LAN that already has a DR, a higher-priority router joining late, and the DR failing:

```play
show: next
say: >-
  On this LAN, r2 is DR with priority 50, r3 is BDR with priority 1, and r4 has priority 0, so it's a
  DROther. r1, with priority 100, joins late. Its first Hello from r2 already names a DR and a BDR, so r1
  skips the 40-second wait. r1 has the highest priority on the LAN, but the DR and BDR are working, so
  nothing changes. r1 becomes a DROther, and goes Full with r2 and r3 only. Now r2 crashes, and after the
  dead interval its neighbors drop it. r3, the BDR, is already Full with every router, so it becomes DR at
  once, with no wait. A new BDR is elected among the rest, and r1's priority of 100 wins it. When r4, a
  DROther, has a new LSA, it sends the update to 224.0.0.6, AllDRouters, which only the DR and BDR listen
  on. The DR repeats it once to 224.0.0.5, AllSPFRouters, so every router on the LAN gets a single copy.
card: [0, ~, 1, 2, ~, 3, 4, ~, 5, ~]
mark: [[DR, BDR, DROther], "pri 100 · 10.255.0.1", "Hello · DR 10.0.10.2", "100", DROther, down, DR, BDR, "LSU · dst 224.0.0.6", "LSU · dst 224.0.0.5"]
```

```show
title: Non-preemptive election and instant BDR takeover
text: r2 is DR, r4 has priority 0 and r3 has priority 1. r1 joins late with priority 100.
simplifies: Hellos every 10 seconds are compressed into single steps; the Network-LSA and the routes it changes are not shown.
stage:
  nodes:
    sw: {at: [250, 130], kind: switch}
    r1: {at: [40, 30], label: "pri 100 · 10.255.0.1"}
    r2: {at: [460, 30], label: "pri 50 · 10.255.0.2"}
    r3: {at: [40, 230], label: "pri 1 · 10.255.0.3"}
    r4: {at: [460, 230], label: "pri 0 · 10.255.0.4"}
  links: [r1-sw, r2-sw, r3-sw, r4-sw]
start:
  links: {r1:sw: down}
  ports:
    r2:sw: {text: DR, tone: ok}
    r3:sw: {text: BDR, tone: info}
    r4:sw: {text: DROther, tone: muted}
tables:
  "LAN roles":
    columns: [router, priority, role]
    rows:
      - [r2, "50", DR]
      - [r3, "1", BDR]
      - [r4, "0", DROther]
simulate:
  - caption: r1's interface comes up. Its first Hello from r2 already names a DR and a BDR, so r1 skips the 40-second Wait Timer.
    links: {r1:sw: up}
    send: [{path: [r2, sw, r1], label: "Hello · DR 10.0.10.2", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Priority: 50, DR: 10.0.10.2, BDR: 10.0.10.3}, tag: [DR, BDR], color: "#1c7ed6"}]
  - caption: r1 has the highest priority on the LAN, 100, but the DR and BDR are working, so nothing changes. r1 becomes a DROther and goes Full with r2 and r3 only.
    ports: {r1:sw: {text: DROther, tone: muted}}
    tables: {"LAN roles": {set: [[r1, "100", DROther]]}}
  - caption: r2 crashes. After the dead interval its neighbors drop it.
    links: {r2:sw: down}
    ports: {r2:sw: {text: down, tone: bad}}
    tables: {"LAN roles": {del: [r2]}}
  - caption: r3, the BDR, is already Full with every router, so it becomes DR at once with no wait. A new BDR is elected among the rest, and r1's priority 100 wins it.
    ports:
      r3:sw: {text: DR, tone: ok}
      r1:sw: {text: BDR, tone: info}
    tables: {"LAN roles": {set: [[r3, "1", DR], [r1, "100", BDR]]}}
  - caption: r4 sends its next update with destination address 224.0.0.6, reaching the new DR and BDR; the DR repeats it with destination address 224.0.0.5 for everyone.
    send:
      - {path: [r4, sw, r3], label: "LSU · dst 224.0.0.6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Dst: 224.0.0.6 AllDRouters}, tag: [Dst], color: "#e8590c"}
      - {path: [r4, sw, r1], label: "LSU · dst 224.0.0.6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.4, Dst: 224.0.0.6 AllDRouters}, tag: [Dst], color: "#e8590c"}
      - {path: [r3, sw, r1], label: "LSU · dst 224.0.0.5", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Dst: 224.0.0.5 AllSPFRouters}, tag: [Dst], color: "#2b8a3e", at: 1.0}
```

**Why keep a weaker DR?** RFC 2328 admits the rule makes it harder to predict which router will be DR, and says why it is worth it: the DR changes less often. On the map, a new DR looks like the LAN was replaced by a different LAN. Every router on it must send new LSAs, and some traffic may be lost until the databases agree again. The RFC's advice follows from that: set priorities so that the most dependable router ends up as DR ([RFC 2328 §7.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-7)).

**Why have a backup at all?** Without one, a new DR would have to build an adjacency with every router on the LAN first, and the LAN couldn't carry transit traffic meanwhile. The BDR has those adjacencies already. The RFC could have made the switch faster still, by having the BDR send its own Network-LSA in advance. It didn't, and calls this a trade-off between database size and speed ([RFC 2328 §7.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-7)).

On a link with only **two** routers (a direct cable or `/31` transit link), DR election and the 40-second Wait Timer are pure overhead. That is why OSPF defines **network types**:

```play
zoom: next
say: >-
  On a link with only two routers, like a direct cable or a /31 transit link, the DR election and the
  40-second wait are pure overhead. That's why OSPF defines network types. Broadcast, the default on
  Ethernet, elects a DR and BDR and uses both multicast addresses. Point-to-point elects no DR and uses only
  224.0.0.5. NBMA, for legacy Frame Relay and ATM hubs, elects a DR but sends unicast Hellos to neighbors set
  by hand. Point-to-Multipoint suits hub-and-spoke WANs without a DR. RFC 2328 only gives sample timer
  values, so each vendor picks its own. FRR uses 10 and 40 seconds on every type, while Cisco IOS uses 30
  and 120 seconds on nonbroadcast networks. So a nonbroadcast link between FRR and Cisco IOS needs the timers
  set by hand.
mark: [(none), ~, Broadcast, Point-to-Point, NBMA, Point-to-Multipoint, (none), "FRR 10 s / 40 s; Cisco Internetwork Operating System (IOS) 30 s / 120 s", ~]
```

| Network type | DR/BDR elected? | Default Hello / Dead | Multicast or Unicast | Typical use |
|---|---|---|---|---|
| **Broadcast** | Yes | `10 s` / `40 s` | Multicast (`.5` / `.6`) | Shared Ethernet LANs (default on Ethernet) |
| **Point-to-Point** | No | `10 s` / `40 s` | Multicast (`.5` only) | Direct two-router transit links |
| **NBMA** | Yes | FRR `10 s` / `40 s`; Cisco Internetwork Operating System (IOS) `30 s` / `120 s` | Unicast (static neighbors) | Legacy Frame Relay / Asynchronous Transfer Mode (ATM) hubs |
| **Point-to-Multipoint** | No | FRR `10 s` / `40 s`; other vendors differ | Unicast to each neighbor in RFC 2328 §9.5; FRR multicasts unless set `non-broadcast` | Hub-and-spoke Wide Area Networks (WANs) without DR |

Where do these defaults come from? RFC 2328 gives only sample timer values (Appendix C.3), so each vendor picks its own:

- Cisco IOS uses a `10` s Hello on Ethernet and `30` s on nonbroadcast networks, with the dead interval four times the Hello (Cisco's OSPF command reference for `ip ospf hello-interval`, under Reference).
- FRR 10.4 uses `10 s / 40 s` on every network type (`OSPF_HELLO_INTERVAL_DEFAULT` and `OSPF_ROUTER_DEAD_INTERVAL_DEFAULT` in FRR's `lib/libospf.h`).

So a nonbroadcast link between FRR and Cisco IOS needs the timers set by hand.

<details class="deeper"><summary>Going deeper: the interface state machine (RFC 2328 §9.1–9.3)</summary>

Neighbors have states, and so does each OSPF interface. `show` output prints it as the interface's
role, and it decides who a router forms adjacencies with.

| State | Meaning |
|---|---|
| Down | the interface is down; no Hellos are sent |
| Loopback | a loopback; advertised as a /32 stub host route, no Hellos |
| Waiting | broadcast or NBMA, within the first RouterDeadInterval: listening before electing |
| Point-to-point | point-to-point, Point-to-Multipoint or virtual link: no election, adjacent with every neighbor |
| DROther | elected neither DR nor BDR: Full only with the DR and BDR |
| Backup | this router is the BDR |
| DR | this router is the DR and originates the LAN's Network-LSA |

The election re-runs on the **NeighborChange** event: a neighbor reaches or leaves 2-Way, or a
neighbor's Hello changes its priority or its DR/BDR claim. Because the algorithm starts from what
routers already claim in their Hellos, a sitting DR keeps its role: that is the non-preemption you
saw above, written into the algorithm rather than added as a rule.

</details>

Compare the same two-router link as broadcast and as point-to-point:

```play
show: next
say: >-
  Compare the same two-router link, first as broadcast, then as point-to-point. As broadcast, both routers
  trade Hellos and reach two-way, then sit in the Waiting state for 40 seconds, in case other routers turn
  up. Then they elect r2 DR and r1 BDR, and r2 originates a Network-LSA for a LAN that only ever has two
  routers on it. As point-to-point, there's nothing to elect. The moment each sees its own Router ID in the
  other's Hello, they go straight to ExStart, in seconds instead of about 40.
card: [0, 1, 2, 3, ~]
mark: [(none), Waiting 40 s, yes (wasted), (none), seconds]
```

```show
title: Broadcast vs point-to-point on a two-router link
text: Same cable, same timers. Watch how long each takes to start the database swap.
simplifies: Hellos compressed into single steps; times assume both routers come up together with default timers.
stage:
  nodes:
    r1: {at: [80, 120], label: "RID 10.255.0.1"}
    r2: {at: [440, 120], label: "RID 10.255.0.2"}
  links: [{r1-r2: /31}]
tables:
  "Time until ExStart":
    columns: [network type, DR election, wait]
    rows:
      - [broadcast, "-", "-"]
      - [point-to-point, "-", "-"]
simulate:
  - caption: As broadcast, both routers exchange Hellos and reach 2-Way, then sit in the Waiting state for 40 seconds in case other routers turn up.
    send:
      - {from: r1, to: r2, label: Hello, pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, DR: 0.0.0.0 (none yet)}, tag: [DR], color: "#1c7ed6"}
      - {from: r2, to: r1, label: Hello, pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, DR: 0.0.0.0 (none yet)}, tag: [DR], color: "#1c7ed6", at: 0.3}
    ports: {r1:r2: {text: Waiting 40 s, tone: warn}, r2:r1: {text: Waiting 40 s, tone: warn}}
  - caption: After the Wait Timer they elect r2 DR and r1 BDR, and r2 will originate a Network-LSA for a "LAN" that only ever has two routers on it.
    ports: {r1:r2: {text: BDR, tone: info}, r2:r1: {text: DR, tone: ok}}
    tables: {"Time until ExStart": {set: [[broadcast, "yes (wasted)", "~40 s"]]}}
  - caption: As point-to-point, there is nothing to elect. The moment each sees its own Router ID in the other's Hello, they go straight to ExStart.
    send:
      - {from: r1, to: r2, label: Hello, pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: 10.255.0.2}, tag: [Neighbors], color: "#1c7ed6"}
      - {from: r2, to: r1, label: "Hello · seen r1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, DR: 0.0.0.0, BDR: 0.0.0.0, Neighbors: 10.255.0.1}, tag: [Neighbors], color: "#1c7ed6", at: 0.3}
    ports: {r1:r2: {text: ExStart, tone: ok}, r2:r1: {text: ExStart, tone: ok}}
    tables: {"Time until ExStart": {set: [[point-to-point, "no", "seconds"]]}}
```

```quiz
question: "On a LAN, r2 is DR with priority 50. r1 joins later with priority 255. What does r1 become?"
choices:
  - text: "DR straight away, since 255 is the highest priority"
    why: "Election is non-preemptive: replacing a working DR would tear down adjacencies across the LAN, so OSPF never does it."
  - text: "BDR if that slot is empty, otherwise DROther"
    correct: true
    why: "r1 can only fill an empty role. It becomes DR later only if the DR fails and it is BDR by then (or wins the next election)."
  - text: "Nothing until the 40-second Wait Timer runs out"
    why: "r1 hears Hellos that already name a DR, so it cancels the Wait Timer at once."
```

```quiz
question: "Why do labs set two-router /31 links to point-to-point?"
choices:
  - text: "Point-to-point uses faster Hello timers"
    why: "Both types default to 10 s Hellos and a 40 s dead interval. The time saved comes from skipping the election, not the timers."
  - text: "To skip the 40-second wait and a pointless DR election"
    correct: true
    why: "With only two routers there is nothing to save by electing a DR, and the Wait Timer only delays the adjacency."
  - text: "Broadcast links can't use /31 addresses"
    why: "OSPF doesn't care about the prefix length here; a /31 runs fine as broadcast, just slower to come up."
```

## What goes wrong and how you see it

Each check lives at one stage of the state machine. So the state a neighbor is stuck in points straight at the kind of fault:

```play
zoom: next
say: >-
  Each check lives at one stage of the state machine, so the state a neighbor is stuck in points straight
  at the kind of fault. No neighbor entry at all means Hellos are dropped before the state machine even
  starts. Check the area, the Hello and dead intervals, the mask on broadcast links, the stub and NSSA bits,
  and authentication, and look for a passive interface or a duplicate Router ID. A packet capture shows Hellos
  arriving from both sides, with the field that disagrees in plain sight. Stuck in Init means traffic gets
  through in one direction only. One router's Hellos are lost on the way back, through a fiber broken in one
  direction, an access control list, or a Layer 2 filter, so its Router ID never appears in the neighbor's
  Hello. Stuck in 2-Way is healthy between two DROthers, and only a problem if every router on the LAN has
  priority 0, so no DR or BDR is elected. And stuck in ExStart or Exchange is the classic Interface MTU
  mismatch.
mark: [(none), "No neighbor at all (Down)", "Hellos dropped: a must-match field differs", ~, Init, "One way only: its own Hellos are lost on the way back", [2-Way, "Normal between two DROthers; a fault only if every router has priority 0"], [ExStart or Exchange, Interface MTU mismatch]]
```

| Where the neighbor stops | What it points to |
|---|---|
| No neighbor at all (Down) | Hellos dropped: a must-match field differs |
| Init | One way only: its own Hellos are lost on the way back |
| 2-Way | Normal between two DROthers; a fault only if every router has priority 0 |
| ExStart or Exchange | Interface MTU mismatch |

```play
show: Stuck in Init, and stuck in ExStart
say: >-
  Here are two of those faults on the r1 to r2 link, from one real run, starting from Full. First, a filter
  on r2's eth2 throws away everything from r1. r1's Hellos still leave r1, listing r2, but r2 never sees
  them. r2 still lists r1 for a while, because its 40 second dead timer counts from the last Hello it heard.
  When the timer runs out, about 35 seconds after the filter went on, r2 drops r1. r2's next Hello lists
  nobody. r1 hears r2 but is no longer in its list, so r1 falls back to one-way, Init. r1 keeps listing r2,
  and r2 keeps dropping it. So r1 is stuck in Init, and r2 has no neighbor on that link at all, for as long
  as the filter is there. Second, on a fresh clock, the MTU mismatch: r1's MTU is 1400 and r2's is 1500.
  Hellos don't carry the MTU, so both pass two-way and reach ExStart. r1's DD says 1400, which fits r2,
  because smaller is fine. But r2 is Leader, with the higher Router ID, and waits for r1 to follow. r2's DD
  says 1500, more than r1's interface can take, so r1 drops it, and its Bad MTU counter climbs. 5 seconds
  later r2 resends the very same packet, and r1 drops it again. Both stay stuck in ExStart.
card: [0, 1, ~, 2, ~, 3, ~, ~, 4, 5, ~, ~, ~, 6, ~, ~]
mark: [(none), "Hello, I hear 10.255.0.2", ~, (none), "r1 gone (Down)", "Hello, I hear nobody", "one-way (Init)", "Hello, I hear 10.255.0.2", ["stuck in Init", Down], (none), ExStart, "DD 1400", (none), "DD I|M|MS, MTU 1500", "DD again", "stuck in ExStart"]
```

- **No neighbor entry at all (stuck in `Down`):** Hellos are being dropped before the state machine even starts. Check the Area ID, the Hello and Dead intervals, the Network Mask (on broadcast links), the stub/NSSA options (`E`/`N` bits) and authentication. Also check for a passive interface or a duplicate Router ID. A packet capture shows Hellos arriving from both sides, with the field that disagrees in plain sight.
- **Stuck in `Init`:** traffic gets through in one direction only. One router hears Hellos, but its own Hellos are lost on the way back: a fiber broken in one direction, an Access Control List (ACL), or a Layer 2 filter. So its Router ID never appears in the neighbor's Hello.
- **Stuck in `2-Way`:** healthy between two DROthers. It is only a problem if *every* router on the LAN has `priority 0`, so no DR or BDR is elected.
- **Stuck in `ExStart` or `Exchange`:** the classic **Interface MTU mismatch**. The router with the smaller MTU drops the other router's DD packets, and its `Bad MTUs` counter climbs. The router with the larger MTU accepts the smaller one's DD packets, because smaller is fine. But it can't finish the Leader/Follower negotiation, so it resends empty `I|M|M/S` DD packets every 5 seconds.
- **Network-type mismatch** (`broadcast` on one end, `point-to-point` on the other): depending on the implementations, the pair either reach `Full` with no routes across the link, or get stuck part-way.

The network type isn't a field in the Hello, and both types default to `10 s / 40 s` timers, so the Hellos are accepted either way. What happens next differs. The module's point-to-point labs measured both cases (MTUs matched, `r1` and `r2` on a `/31`):

```play
zoom: next
say: >-
  Now a subtler fault: the two ends disagree on the network type, broadcast on one and point-to-point on
  the other. The network type isn't a field in the Hello, and both types default to 10 and 40 second
  timers, so the Hellos are accepted either way. What happens next depends on the implementations. The
  module's point-to-point labs measured three pairs, with matching MTUs, on a /31. Two FRR routers both
  reached Full after about 75 seconds. But no routes crossed the link: both loopback routes went the other
  way. SR Linux against FRR, either way round, got stuck part-way, with no adjacency at all. So which of the
  three is the most dangerous?
mark: [(none), ~, ~, ~, "FRR ↔ FRR, r1 broadcast, r2 point-to-point", "None: both loopback routes went via the other path", ["None: no adjacency"], ~]
think: 4
wait: 1
```

| Pair | What the neighbor tables showed | Routes across the link |
|---|---|---|
| FRR ↔ FRR, `r1` broadcast, `r2` point-to-point | Both `Full` after about 75 s: `r1` showed `r2` as `Full/DR`, `r2` showed `r1` as `Full/-` | None: both loopback routes went via the other path |
| SR Linux `r1` broadcast ↔ FRR `r2` point-to-point | `r1` elected `r2` as DR and sat in `two-way`, counting bad neighbor states; `r2` sat in `ExStart`, resending its DD packet | None: no adjacency |
| SR Linux `r1` point-to-point ↔ FRR `r2` broadcast | `r2` elected itself DR and showed `r1` only as `Init/DROther`; `r1` listed no neighbor on the link | None: no adjacency |

The FRR pair is the dangerous one, because monitoring sees a healthy `Full` adjacency. Here is why no routes appear:

- **The broadcast side** ran its election and chose the other router as DR (equal priorities, higher Router ID). Its Router-LSA describes the link as a **Type 2 (transit network)** link to the DR's address.
- **The point-to-point side** never acts as DR, so no Network-LSA for that address is ever originated. Its Router-LSA describes a **Type 1 (point-to-point)** link to the other Router ID.
- **SPF** only uses a link if both ends describe it and link back to each other (RFC 2328 §16.1, step 2(b)). That two-way check fails in both directions, so SPF uses no path across the link. Each router still reaches the link's own subnet, through its stub or transit entry.

```play
zoom: next
say: >-
  The FRR pair, because monitoring sees a healthy Full adjacency. Here's why no routes appear. The broadcast
  side, r1, ran its election and chose r2 as DR, so its Router-LSA describes a Type 2 transit network link,
  to the DR's address. But r2, the point-to-point side, never acts as DR, so no Network-LSA for that address
  is ever originated. r2's Router-LSA describes a Type 1 point-to-point link, to r1's Router ID. The shortest
  path calculation only uses a link if both ends describe it and link back to each other. That two-way check
  fails in both directions, so no path crosses the link, though each router still reaches the link's own
  subnet. Stuck or silently unused, the cure is the same: set both ends to the same network type.
mark: [(none), ~, "Type 2 transit network, to the DR's address", "No: no Network-LSA is ever originated", "Type 1 point-to-point, to r1's Router ID", (none), ["No: no Network-LSA is ever originated", "No: r1 describes a transit network instead"], (none)]
```

| Router | Network type | Its Router-LSA describes the link as | Does the other end link back? |
|---|---|---|---|
| r1 | broadcast | Type 2 transit network, to the DR's address | No: no Network-LSA is ever originated |
| r2 | point-to-point | Type 1 point-to-point, to r1's Router ID | No: r1 describes a transit network instead |

Stuck or silently unused, the cure is the same: set both ends to the same network type.

Step through the two faults that leave a neighbor stuck part-way:

```show
title: Stuck in Init, and stuck in ExStart
text: "Two faults on the same r1–r2 link, from one real run. First r2 stops hearing r1 (a filter on r2's eth2 drops everything from r1); later, a fresh clock, the MTU mismatch before Task 1."
simplifies: "A few packets from each fault; Hellos repeat every 10 s and DDs every 5 s. The two faults ran at different times; each part has its own clock."
scene:
  type: ladder
  from: "ospf-adjacencies-mtu-exstart, capture on r2 eth2 before and after Task 1 (run Dec 21)"
  parties: [{r1: "r1 (SR Linux, .1)"}, {r2: "r2 (FRR, .2)"}]
start: {mark: {r1: {text: "Full", tone: ok}, r2: {text: "Full", tone: ok}}}
simulate:
  - caption: "Fault 1 starts at 0 s: a filter on r2's eth2 throws away everything from r1. r1's Hellos still leave r1, listing r2, but r2 never sees them."
    send:
      - {from: r1, to: r2, label: "Hello, I hear 10.255.0.2", time: "+4.6 s", drop: "filtered", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Neighbors: 10.255.0.2}, tag: [Neighbors]}
  - caption: "r2 still lists r1 for now: its 40 s dead timer counts from the last Hello it heard, 5.4 s before the filter. It runs out at about +34.6 s, and r2 drops r1."
    send:
      - {from: r2, to: r1, label: "Hello", time: "+34.3 s", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Neighbors: 10.255.0.1}, tag: [Neighbors]}
    mark: {r2: {text: "r1 gone (Down)", tone: bad}}
  - caption: "r2's next Hello lists nobody. r1 hears r2 but is no longer in its list, so r1 falls back to one-way, Init. r1 keeps listing r2, and r2 keeps dropping it."
    send:
      - {from: r2, to: r1, label: "Hello, I hear nobody", time: "+44.3 s", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Neighbors: none}, new: [Neighbors], tag: [Neighbors]}
      - {from: r1, to: r2, label: "Hello, I hear 10.255.0.2", time: "+44.6 s", drop: "filtered", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Neighbors: 10.255.0.2}, tag: [Neighbors]}
    mark: {r1: {text: "one-way (Init)", tone: warn}}
  - caption: "Stuck: r1 shows r2 as init, and r2 has no neighbor on eth2 at all. It stays this way as long as the filter does."
    mark: {r1: {text: "stuck in Init", tone: bad}, r2: {text: "Down", tone: bad}}
  - caption: "Fault 2, a new clock: the MTU mismatch before Task 1 (r1 ip-mtu 1400, r2 1500). Hellos don't carry the MTU, so both pass two-way. r1's DD says 1400, which fits r2, but r2 leads and waits for r1 to follow."
    send:
      - {from: r1, to: r2, label: "DD 1400", time: "0 s", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: "I, M, MS", MTU: "1400", DD seq: "4"}, tag: [MTU]}
    mark: {r1: {text: "ExStart", tone: warn}, r2: {text: "ExStart", tone: warn}}
  - caption: "r2's DD says 1500, more than r1 can take, so r1 drops it and counts a bad MTU. 5 s later r2 resends the very same packet, and r1 drops it again."
    send:
      - {from: r2, to: r1, label: "DD I|M|MS, MTU 1500", time: "+1.232 s", drop: "too big", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: "I, M, MS", MTU: "1500", DD seq: "1155178666"}, tag: [MTU]}
      - {from: r2, to: r1, label: "DD again", time: "+6.233 s", drop: "too big", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: "I, M, MS", MTU: "1500", DD seq: "1155178666"}, tag: [DD seq]}
    mark: {r1: {text: "stuck in ExStart", tone: bad}, r2: {text: "stuck in ExStart", tone: bad}}
```

```quiz
question: "r1 shows r2 as `Full`, but no routes via r2 appear. The link is broadcast on r1 and point-to-point on r2. Why?"
choices:
  - text: "The Hello timers differ, so routes time out"
    why: "Both types default to 10 s / 40 s, which is exactly why the Hellos match and the pair reach Full."
  - text: "Each side describes the link differently, so SPF can't match the two halves"
    correct: true
    why: "r1 describes a transit network waiting for a Network-LSA, r2 a point-to-point link to a Router ID. SPF needs both ends to agree before it uses a link."
  - text: "r2 refuses to send LSAs to a broadcast neighbor"
    why: "The LSDBs do synchronize; the problem is what the LSAs say, not whether they are sent."
```

## Seen in a running lab

The adjacency labs show every stage of this lesson in a capture and a neighbor table.

**A Hello on the wire.** A capture of one Hello in `ospf-adjacencies-hellos`, with IP protocol 89,
TTL 1, destination `224.0.0.5` and the must-match fields of the Hello body:

```play
zoom: next
say: >-
  Here's what all this looks like in the adjacency labs, starting with one captured Hello from the Hellos
  lab. The first line is the IP header. TTL 1 keeps the Hello on this link, and protocol 89 means no TCP or
  UDP. The destination is 224.0.0.5, AllSPFRouters. Below it, Backbone Area, the 10 and 40 second timers, and
  the /24 mask are the fields a neighbor must match. Priority 50 and Designated Router 10.0.10.2 show r2
  already acting as DR, and there's no BDR line, so there is no BDR yet. The neighbor list holds
  10.255.0.4: r2 hears r4, which moves r4 on to two-way when it reads this packet.
mark: [(none), (none), [ttl 1, proto OSPF (89)], 224.0.0.5, [Backbone Area, "Hello Timer 10s, Dead Timer 40s, Mask 255.255.255.0"], [Priority 50, Designated Router 10.0.10.2], 10.255.0.4]
```

```text
r2# tcpdump -lni eth1 -c1 -vv 'proto ospf and src host 10.0.10.2'
IP (tos 0xc0, ttl 1, id 54840, offset 0, flags [none], proto OSPF (89), length 68)
    10.0.10.2 > 224.0.0.5: OSPFv2, Hello, length 48
	Router-ID 10.255.0.2, Backbone Area, Authentication Type: none (0)
	Options [External]
	  Hello Timer 10s, Dead Timer 40s, Mask 255.255.255.0, Priority 50
	  Designated Router 10.0.10.2
	  Neighbor List:
	    10.255.0.4
```

The first line is the IP header: TTL 1 keeps the Hello on this link, `proto OSPF (89)` means no TCP
or UDP, and the destination is AllSPFRouters. Below it, `Backbone Area` (area 0), the 10 s / 40 s
timers and the `/24` mask are the fields a neighbor must match. `Priority 50` and `Designated Router
10.0.10.2` show r2 already acting as DR (no BDR line, so there is none yet), and the Neighbor List
holds `10.255.0.4`: r2 hears r4, which is what moves r4 on to 2-Way when it reads this packet.

**The neighbor table at Full and at 2-Way.** On a broadcast LAN in `ospf-adjacencies-dr-bdr`, FRR
prints `<State>/<Role>`: `Full/DR` and `Full/Backup` towards the DR and BDR, `2-Way/DROther`
between two routers that are neither:

```play
zoom: next
say: >-
  Next, the neighbor table on r4, in the DR and BDR lab. FRR prints the state, a slash, and the neighbor's
  role. r4 has priority 0, so it's a DROther. It's Full with r2, the DR, and with r1, the BDR, which has
  priority 100 but joined after r2 was already DR. With r3, another DROther, it stops at two-way: they see
  each other in Hellos but never exchange databases. Dead Time counts down from 40 seconds and jumps back
  each time a Hello arrives, so a value well below 30 seconds on a 10-second Hello link means Hellos are being
  lost. And the last three columns are the retransmit, request and database summary list lengths, all 0
  once the databases agree.
mark: [(none), (none), (none), [Full/DR, Full/Backup], 2-Way/DROther, Dead Time, [RXmtL, RqstL, DBsmL]]
```

```text
r4# show ip ospf neighbor

Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1      100 Full/Backup     39.254s           37.871s 10.0.10.1       eth1:10.0.10.4                       0     0     0
10.255.0.2       50 Full/DR         48.038s           36.960s 10.0.10.2       eth1:10.0.10.4                       0     0     0
10.255.0.3        0 2-Way/DROther   43.037s           37.438s 10.0.10.3       eth1:10.0.10.4                       0     0     0
```

r4 is a DROther (priority 0). It is `Full` with r2 (the DR, priority 50) and r1 (the BDR, priority
100: it joined after r2 was already DR, and the election does not pre-empt). With r3, another DROther,
it stops at `2-Way`: they see each other in Hellos but never exchange databases. `Dead Time` counts
down from 40 s and jumps back each time a Hello arrives, so a value well below 30 s on a 10 s Hello
link means Hellos are being lost. `RXmtL`, `RqstL` and `DBsmL` are the retransmit, request and
database-summary list lengths, all 0 once the databases agree.

**Stuck in ExStart.** In `ospf-adjacencies-mtu-exstart`, the side with the smaller MTU drops every
DD and the adjacency never leaves ExStart:

```play
zoom: next
say: >-
  Last, an adjacency stuck in ExStart, in the MTU lab. r2 lists r1 twice: Full/Backup across the LAN, and
  ExStart on the point-to-point link eth2. The dash means no DR role, as on any point-to-point link. The
  Hellos match, so the Dead Time stays fresh, but the database exchange never starts.
mark: [(none), [Full/Backup, ExStart/-], ExStart/-, 35.953s]
```

```text
r2# show ip ospf neighbor

Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1      100 Full/Backup     1m23s             36.953s 10.0.10.1       eth1:10.0.10.2                       0     0     0
10.255.0.3        0 Full/DROther    1m23s             36.526s 10.0.10.3       eth1:10.0.10.2                       0     0     0
10.255.0.4        0 Full/DROther    1m28s             34.815s 10.0.10.4       eth1:10.0.10.2                       0     0     0
10.255.0.1        1 ExStart/-       34.452s           35.953s 10.0.1.0        eth2:10.0.1.1                        0     0     0
```

```play
zoom: next
say: >-
  r1's side, an SR Linux router, gives the reason. Bad MTUs counts the DD packets from r2 that r1 dropped,
  because they advertise a larger MTU, 1500, than r1's own IP MTU of 1400. Read 14 seconds later, it was 11:
  one more drop for every DD that r2 retransmits.
mark: [exstart, Bad MTUs, ~]
```

```text
r1# show network-instance default protocols ospf neighbor detail
...
Neighbor Rtr Id : 10.255.0.2 Interface: ethernet-1/2.0
...
Neighbor IP Addr : 10.0.1.1
Local IF IP Addr : 10.0.1.0
Area Id          : 0.0.0.0
Designated Rtr   : 0.0.0.0
Backup Desig Rtr : 0.0.0.0
Neighbor State   : exstart
...
Bad MTUs         : 8
...
```

r2 lists r1 twice: `Full/Backup` across the LAN, and `ExStart/-` on the point-to-point link `eth2`
(the `-` means no DR role, as on any point-to-point link). The Hellos match, so the Dead Time stays
fresh, but the database exchange never starts. r1's side gives the reason: `Bad MTUs` counts r2's DD
packets that r1 dropped because they advertise a larger MTU (1500) than r1's own `ip-mtu` (1400). Read
it again 14 seconds later and it was `11`: one more drop for every DD r2 retransmits.

Step through the same kind of table, read on `r2` of `ospf-adjacencies-mtu-exstart` in a fresh run:

```play
show: next
say: >-
  Here is the same kind of table, read again on r2 in a fresh run. On the LAN, r1 has priority 100 and is the
  DR, so it shows Full/DR. r3 and r4 have priority 0, so they can never be DR or BDR, and show Full/DROther.
  r2 is Full with all three, because r2 is the BDR. The fourth row is r1 again, on the point-to-point link,
  eth2. A point-to-point link has no DR, so the role is a dash, and the state is ExStart. The Dead Time on
  that row is fresh, 32.4 of 40 seconds, so the Hellos still arrive. It's the DD packets, not the Hellos,
  that are lost, which points at the MTU. After Task 1 sets r1's IP MTU to 1500, the same row reads Full,
  with nothing waiting in any of the three lists.
card: [0, 1, ~, ~, 2, ~, ~, ~, 3]
mark: [(none), Full/DR, Full/DROther, (none), "eth2:10.0.1.1", ExStart/-, 32.424s, ~, Full/-]
```

```show
title: One neighbor table, three states
text: "r2 sits on a LAN with r1, r3 and r4, and on a point-to-point link to r1. Read before Task 1 fixes the MTU, then again after."
simplifies: "FRR's wide column padding narrowed to fit; the values are as printed. The after-Task-1 reading shows only the changed row."
scene: {type: terminal, host: "r2 (FRR 10.4.1)", prompt: "r2#", from: "ospf-adjacencies-mtu-exstart, r2 before and after Task 1 (throwaway run, Dec 21)"}
simulate:
  - caption: "The LAN first. r1 has priority 100 and is the DR: Full/DR. r3 and r4 have priority 0, so they can never be DR or BDR: Full/DROther. r2 is Full with all three because r2 is the BDR (r1's own detail lists Backup Desig Rtr 10.0.10.2)."
    run:
      cmd: show ip ospf neighbor
      out: |
        Neighbor ID Pri State        Up Time Dead Time Address   Interface      RXmtL RqstL DBsmL
        10.255.0.1  100 Full/DR      19.003s   39.428s 10.0.10.1 eth1:10.0.10.2     0     0     0
        10.255.0.3    0 Full/DROther 19.002s   30.148s 10.0.10.3 eth1:10.0.10.2     0     0     0
        10.255.0.4    0 Full/DROther 20.577s   37.830s 10.0.10.4 eth1:10.0.10.2     0     0     0
      hl: {"Full/DR": ok, "Full/DROther": ok}
  - caption: "The fourth row is r1 again, on the other link, eth2. A point-to-point link has no DR, so the role is a dash. The state is ExStart: the Hellos pass, but the database swap never starts. Dead Time is fresh (32.4 s of 40), so the Hellos still arrive. It is the DD packets that are lost, which points at the MTU."
    run:
      cmd: ""
      out: |
        10.255.0.1    1 ExStart/-    57.809s   32.424s 10.0.1.0  eth2:10.0.1.1      0     0     0
      hl: {"ExStart/-": bad, "eth2:10.0.1.1": info, "32.424s": warn}
  - caption: "After Task 1 sets r1's ip-mtu to 1500: the same row reads Full/-, up for 35.6 s, with nothing waiting in any of the three lists."
    run:
      cmd: show ip ospf neighbor
      out: |
        Neighbor ID Pri State        Up Time Dead Time Address   Interface      RXmtL RqstL DBsmL
        10.255.0.1    1 Full/-       35.605s   34.645s 10.0.1.0  eth2:10.0.1.1      0     0     0
      hl: {"Full/-": ok, "    0     0     0": ok}
```

## Summary

- OSPF rides directly on IP as protocol 89 and provides its own acknowledgments and retransmissions. Its multicast
  packets carry a Time to Live (TTL) of 1, so they stay on the link.
- Five packet types do all the work: Hello, Database Description, Link State Request, Link State Update and Link
  State Acknowledgment.
- Two routers accept each other's Hellos only if the area, authentication, timers and area type match. The mask must match
  too, except on point-to-point and virtual links.
- Neighbors climb from Down through Init and 2-Way to ExStart, Exchange, Loading and Full. The state where a neighbor
  stops points to the fault.
- The Interface MTU is not in the Hello. A mismatch shows up later, as a neighbor stuck in ExStart or Exchange.
- On a broadcast LAN the routers elect a Designated Router and a backup. The other routers become Full only with those
  two and stay in 2-Way with each other, which is healthy.
- A working Designated Router keeps its role even if a router with a higher priority joins later.
- On a link with two routers, the point-to-point type skips the election and the 40-second wait. Both ends must use the
  same type, or no route uses the link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Router ID | A router's own 32-bit identity, written like an IPv4 address | Before you start |
| Link-State Advertisement (LSA) | A router's description of its own links and their costs | Before you start |
| Hello | The packet that discovers neighbors, checks the settings and keeps the relationship alive | The Hello packet and what must match |
| RouterDeadInterval | How many seconds to wait without a Hello before declaring a neighbor dead | The Hello packet and what must match |
| Init | We hear the neighbor, but it has not listed us yet | The neighbor state machine: Down to Full |
| 2-Way | The neighbor's Hello lists our Router ID, so each side hears the other | The neighbor state machine: Down to Full |
| ExStart | The pair settle who leads the database exchange and check the Interface MTU | The neighbor state machine: Down to Full |
| Leader and Follower | The higher Router ID leads the exchange and controls the sequence number; the other echoes it | The neighbor state machine: Down to Full |
| Full | Both routers hold identical databases, and SPF uses the adjacency | The neighbor state machine: Down to Full |
| Designated Router (DR) | The elected router that speaks for a shared LAN and floods updates to it once | Broadcast LANs, DR/BDR election and network types |
| DROther | A router that is neither DR nor BDR | Broadcast LANs, DR/BDR election and network types |
| Network type | The setting that decides whether a link holds an election, such as broadcast or point-to-point | Broadcast LANs, DR/BDR election and network types |

## Check your understanding

1. Two routers on an Ethernet link have `r1` at `Hello 10 / Dead 40` and `r2` at `Hello 5 / Dead 20`. Which state will each router show for the other?

   <details class="deeper"><summary>Answer</summary>

   Neither router will show the other at all (`Down` / empty neighbor table). RFC 2328 §10.5 drops Hellos with mismatched Hello or Dead intervals before the neighbor state machine even enters `Init`.

   </details>

2. On a shared LAN, `r2` is already DR with `priority 50`, and `r4` is a DROther with `priority 0`. `r1` boots up later with `priority 100`. Who ends up as DR and BDR?

   <details class="deeper"><summary>Answer</summary>

   `r2` stays DR because OSPF DR election is non-preemptive. Because there was no BDR (`r4` has `priority 0`), `r1` takes the open BDR slot immediately.

   </details>

3. `r1` (MTU 1400, Router ID `10.255.0.1`) and `r2` (MTU 1500, Router ID `10.255.0.2`) peer over a point-to-point link. Which router drops incoming DD packets, and why do both get stuck in `ExStart`?

   <details class="deeper"><summary>Answer</summary>

   Only `r1` drops `r2`'s DD packets, because `1500 > 1400`. `r2` accepts `r1`'s `1400 <= 1500` DD packets, but because `r2` has the higher Router ID, `r2` is Leader and waits for `r1` to echo its DD sequence number. Because `r1` never accepts `r2`'s DD packets, neither can leave `ExStart`.

   </details>

4. Why can a `broadcast` ↔ `point-to-point` mismatch reach `Full`, as it does between two FRR routers, yet install no routes across the link?

   <details class="deeper"><summary>Answer</summary>

   Both network types default to `10 s` Hello and `40 s` Dead timers, and the network type isn't in the Hello, so the Hellos are accepted. Whether the DD exchange then finishes depends on the implementations. Two FRR routers reached `Full` in `ospf-adjacencies-p2p-frr`. SR Linux against FRR stalled in `two-way`/`ExStart` or `Init` in `ospf-adjacencies-p2p`.

   Once `Full`, the `broadcast` router advertises a Transit Network link to a DR whose Network-LSA nobody originates. The `point-to-point` router advertises a Point-to-Point link. So SPF can't find a two-way link between them in the LSDB (RFC 2328 §16.1).

   </details>

## Where you'll see this

- `ospf-adjacencies-hellos`: mismatched Hello/Dead intervals and walking the neighbor state machine to `Full`.
- `ospf-adjacencies-dr-bdr`: non-preemptive DR/BDR election, `2-Way/DROther`, and multicast `224.0.0.5` vs `224.0.0.6`.
- `ospf-adjacencies-p2p`: switching a `/31` transit link from `broadcast` to `point-to-point` to skip the Wait Timer and DR election.
- `ospf-adjacencies-mtu-exstart`: diagnosing an Interface MTU mismatch stuck in `ExStart` from DD captures and `Bad MTUs` counters.
- `ospf-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2328.html), RFC 2328, 1998: the first link-state protocol, for the ARPANET's single-vendor switches on synchronous serial lines; the Designated Router from Digital Equipment Corporation's 1987 IS-IS proposal; OSPF's enhanced DR and multicast (§1.3, [Ref2]); TTL 1 and the precedence of OSPF packets (Appendix A.1), why a sitting DR is kept (§7.3), why there is a Backup DR and why it sends no Network-LSA (§7.4), who developed cryptographic authentication (§1.5)
- J. Moy, ["OSPF Protocol Analysis"](https://www.rfc-editor.org/rfc/rfc1245.html), RFC 1245, 1991: the DR's extra flooding load, the Backup DR so a cutover doesn't wait for synchronization, 13 routers on one Ethernet in interoperability testing (§3.5)
- J. Moy (editor), ["Experience with the OSPF Protocol"](https://www.rfc-editor.org/rfc/rfc1246.html), RFC 1246, 1991: the three interoperability rounds, September 1990 to February 1991 (§7.0, Table 4), 13 routers on one Ethernet (§7.5)
- [RFC 2328](https://www.rfc-editor.org/rfc/rfc2328.html): IP protocol 89 (§4.3, Appendix A.1), the common header, Hello and Database Description formats (Appendix A.3.1–A.3.3), the five packet types (§7.1), interface and neighbor state machines (§9.1–§9.3, §10.1–§10.3), DR election (§7.2, §9.4), Hello sending on each network type (§9.5), Hello checks (§8.2, §10.5), DD exchange and retransmission (§10.6, §10.8), SPF step 2(b), where the vertex's LSA must exist and link back (§16.1), authentication (Appendix D), sample timer values (Appendix C.3).
- Live output from `ospf-adjacencies-p2p` (SR Linux 25.10.1 and FRR 10.4.1) and `ospf-adjacencies-p2p-frr` (FRR 10.4.1): both network-type mismatches, neighbor states, Router-LSAs and routes
- [RFC 5709](https://www.rfc-editor.org/rfc/rfc5709.html) and [RFC 7474 §2](https://www.rfc-editor.org/rfc/rfc7474.html#section-2): HMAC-SHA authentication and the 64-bit sequence number (boot count plus counter).
- [RFC 9454](https://www.rfc-editor.org/rfc/rfc9454.html): Leader/Follower replaces Master/Slave.
- [FRR 10.4 OSPFv2 documentation](https://docs.frrouting.org/en/latest/ospfd.html): `ip ospf authentication`, `ip ospf authentication key-chain` (HMAC-SHA), `ip ospf network point-to-multipoint [non-broadcast]`; defaults in [`lib/libospf.h`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h).
- [Cisco IOS IP Routing: OSPF Command Reference, `ip ospf hello-interval`](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-i1.html): 10 s on Ethernet, 30 s on nonbroadcast networks.
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc1247.html), RFC 1247, July 1991: why the Options field was added to the Hello (Appendix F.1.1)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc2178.html), RFC 2178, July 1997: why the MTU check was added and why it blocks the adjacency (Appendix G.9)
- J. Moy, ["OSPF Version 2"](https://www.rfc-editor.org/rfc/rfc1583.html), RFC 1583, March 1994: only two authentication types in the 1994 edition (Appendix D)
- [RFC 3101 §2.1](https://www.rfc-editor.org/rfc/rfc3101.html#section-2.1): the N-bit must match among all members of an NSSA. [RFC 1142](https://www.rfc-editor.org/rfc/rfc1142.html): the IS-IS Hello's Holding Timer field. [FRR ospfd/ospf_packet.c](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_packet.c): a Hello from the router's own Router ID is dropped.

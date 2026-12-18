# OSPF packets, neighbor states and network types

Before two Open Shortest Path First (OSPF) routers trade a single route, they run a strict introduction over the link between them. They check that they belong to the same area. They agree on timers and subnet rules. They prove that packets travel in both directions, and they check packet sizes. On a shared switch, they also elect a spokesperson.

This lesson walks through that bring-up step by step. By the end, every state, packet and failure mode in the adjacency labs should make sense.

## How OSPF rides on the wire

OSPF does not use the Transmission Control Protocol (TCP) or the User Datagram Protocol (UDP). OSPF version 2 (OSPFv2) sits directly inside Internet Protocol version 4 (IPv4) packets, as **IP protocol number 89**. The rules are in Request for Comments (RFC) 2328, §4.3 and Appendix A.1. With no transport layer beneath it, OSPF builds its own sequence numbers, acknowledgements and retransmissions.

Almost all OSPF packets on a normal link use **Time to Live (TTL) = 1**, so they can never be forwarded off the local wire. On Ethernet and point-to-point links, OSPF sends to two well-known link-local multicast addresses:

- **`224.0.0.5` (AllSPFRouters):** every OSPF router on the link listens here. Hellos, updates on point-to-point links, and floods from the Designated Router (DR) go to this address.
- **`224.0.0.6` (AllDRouters):** only the DR and the Backup Designated Router (BDR) on a broadcast Local Area Network (LAN) listen here. Other routers send their updates to `.6`, and the DR repeats them once on `.5`. The DR and BDR get their own section below.

Step through one Hello on a three-router chain to see why OSPF packets never leave the local link:

```show
title: A Hello lives and dies on one link
text: r1 sends a Hello on the r1–r2 link. Watch where it goes, and where it doesn't. Each router is labelled with its Router ID (RID).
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

| Type | Name | Plain-English job |
|---|---|---|
| `1` | Hello | Discover neighbors, verify matching link settings, keep peers alive, and advertise DR/BDR |
| `2` | Database Description (DD) | Elect Leader/Follower, check Interface Maximum Transmission Unit (MTU), and exchange a table of contents (Link-State Advertisement (LSA) headers) of each router's map |
| `3` | Link State Request | Ask a neighbor for the full body of specific LSAs you are missing or hold older copies of |
| `4` | Link State Update (LSU) | Carry one or more full LSAs in response to a Link State Request or when flooding a topology change |
| `5` | Link State Acknowledgment (LSAck) | Confirm receipt of LSAs so hop-by-hop flooding is reliable without TCP |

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

```figure
type: header
title: OSPFv2 Hello body, after the 24-byte common header
note: "Layout from RFC 2328 Appendix A.3.2."
fields:
  - {name: Network Mask, bits: 32, about: "The interface's subnet mask"}
  - {name: HelloInterval, short: Hello Int., bits: 16, highlight: true, about: "Seconds between Hellos; must match"}
  - {name: DN, bits: 1, about: "Down bit: loop prevention for VPN routes"}
  - {name: O, bits: 1, about: "Opaque LSAs supported"}
  - {name: DC, bits: 1, about: "Demand circuits supported"}
  - {name: L, bits: 1, about: "Link-local signalling data follows"}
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
- **RouterDeadInterval (32 bits):** how many seconds to wait without a Hello before declaring a neighbor dead. It is normally four times the `HelloInterval`: `40` s by default on broadcast and point-to-point links, `120` s on NBMA and Point-to-Multipoint.
- **Designated Router (32 bits) and Backup Designated Router (32 bits):** the interface IPv4 addresses of the current DR and BDR on the link, or `0.0.0.0` if none is elected.
- **Neighbor list (32 bits each):** the Router IDs of every neighbor from which this router has heard a valid Hello within the last `RouterDeadInterval`.

Per RFC 2328 §10.5, a router silently drops any incoming Hello if any of these **must-match** rules fail:

1. **Area ID** in the common header must match the receiving interface's area.
2. **Authentication type and key** must match.
3. **HelloInterval** and **RouterDeadInterval** must match exactly (unlike Intermediate System to Intermediate System (IS-IS), where each side advertises its own hold time).
4. **Network Mask** must match on multi-access networks (broadcast and NBMA); it is not checked on point-to-point or virtual links.
5. **Options `E`-bit and `N`-bit** (area type) must match so normal, stub, and NSSA routers never mix databases.
6. **Router ID must be unique** — a router ignores a Hello carrying its own Router ID.

Step through r2 checking an incoming Hello field by field:

```show
title: r2 checks r1's Hello against its own settings
text: Each failed check silently drops the Hello. A difference in priority does not.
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

<details class="deeper"><summary>Going deeper: authentication in the common header</summary>

Authentication is checked before anything else in the packet, so a key mismatch looks exactly like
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

</details>

Notice what does **not** have to match in Hellos: Router Priority and the Interface MTU. Priority only decides who becomes DR. The MTU is not even in the Hello packet; it is checked later, in ExStart.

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
    why: "The E and N bits must match so normal, stub and NSSA routers never mix databases. Mismatched Hellos are silently dropped."
  - text: "The stub router converts its area to normal"
    why: "OSPF never changes an area's type on its own; the area type is configuration on each router."
```

## The neighbor state machine: Down to Full

Once two routers accept each other's Hellos, OSPF walks each neighbor through a fixed set of states: a **finite state machine (FSM)** (RFC 2328 §10.1–§10.3). Each state answers one question before the pair moves on to the next.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Attempt: NBMA poll sent
  Attempt --> Init: Hello received
  Down --> Init: Hello received
  Init --> TwoWay: Own Router ID in Hello
  TwoWay --> ExStart: AdjOK? (DR/BDR or P2P)
  ExStart --> Exchange: Leader/Follower + MTU OK
  Exchange --> Loading: DD summary swap done
  Loading --> Full: All LSRs answered
```

1. **Down:** no Hello has been heard within the `RouterDeadInterval`. On a normal link, the router simply sends Hellos to `224.0.0.5` and waits.
2. **Attempt:** used only on NBMA links with manually configured neighbors. The router sends Hellos by unicast to a configured neighbor before any reply arrives.
3. **Init:** a valid Hello arrived from the neighbor, but our own Router ID is **not** yet in its Neighbor list. We hear them, but we don't know whether they hear us. We add their Router ID to our next Hello.
4. **2-Way:** a Hello arrived listing **our own Router ID** in its Neighbor list. Two-way talk is now proven. On a broadcast LAN, the router now asks "should we become adjacent?" (the `AdjOK?` decision, RFC 2328 §10.4). If *neither* side is DR or BDR, both routers stay in **`2-Way`** on purpose, for good. Stopping at `2-Way` between two non-DR routers is normal and healthy.
5. **ExStart:** the two routers have decided to form a full adjacency and synchronise their Link-State Databases (LSDBs). Before they swap summaries, they exchange empty **Database Description (DD)** packets to settle two things:
   - **Who leads the exchange.** Both start with three flags set: `I` (Init), `M` (More) and `M/S` (Master/Slave, renamed **Leader/Follower** in RFC 9454). Each picks a starting 32-bit `DD Sequence Number`. The router with the **higher Router ID** becomes **Leader** and controls the sequence number. The Follower echoes the Leader's sequence number, with `I=0, M/S=0`.
   - **The Interface MTU check (RFC 2328 §10.6).** Every DD packet carries the sender's 16-bit **Interface MTU**, for example `1500`. If an incoming DD packet advertises an Interface MTU **larger** than the receiving interface can accept, the router rejects the packet.
6. **Exchange:** the Leader and Follower trade DD packets that list the 20-byte **LSA headers** in their LSDBs. It's like comparing library catalogues before shipping any books. Each router writes down every LSA it lacks, or holds an older copy of, on its **Link State Request List**.
7. **Loading:** if the Request List is not empty, the router sends **Link State Request** packets for those LSAs. The neighbor answers with LSU packets carrying the full LSAs, and the receiver confirms them with an LSAck. If both databases already matched during Exchange, the neighbor skips Loading and goes straight to Full.
8. **Full:** The Request List is empty and both routers hold identical LSDBs for the area. The adjacency is now advertised in Router-LSAs and used by Shortest Path First (SPF).

Step through the same bring-up as the sequence diagram below, one packet at a time:

```show
title: r1 and r2 walk from Down to Full
text: Watch each router's state for the other, and who becomes Leader of the database swap.
simplifies: A point-to-point link, so no DR. One DD packet of LSA headers each way and one missing LSA; the real exchange may take several of each.
stage:
  nodes:
    r1: {at: [80, 120], label: "RID 10.255.0.1"}
    r2: {at: [440, 120], label: "RID 10.255.0.2"}
  links: [r1-r2]
tables:
  "Neighbor state":
    columns: [router, state for the other]
    rows:
      - [r1, Down]
      - [r2, Down]
simulate:
  - caption: r1's Hello lists no neighbors yet. r2 now hears r1, but doesn't know whether r1 hears it, so r2 puts r1 in Init.
    send: [{from: r1, to: r2, label: "Hello · seen: none", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Neighbors: none}, tag: [Neighbors], color: "#1c7ed6"}]
    tables: {"Neighbor state": {set: [[r2, Init]]}}
  - caption: r2's Hello lists 10.255.0.1. r1 sees its own Router ID, so two-way talk is proven. On a point-to-point link they always form an adjacency, so r1 goes straight on to ExStart.
    send: [{from: r2, to: r1, label: "Hello · seen: 10.255.0.1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Neighbors: 10.255.0.1}, tag: [Neighbors], color: "#1c7ed6"}]
    tables: {"Neighbor state": {set: [[r1, ExStart]]}}
  - caption: Both send empty DD packets with the I, M and M/S flags set, each claiming to lead with its own sequence number (100 and 500). Each DD also carries the Interface MTU, 1500 on both sides.
    send:
      - {from: r1, to: r2, label: "DD I/M/MS seq 100", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: I|M|MS, DD seq: 100, LSA headers: 0}, tag: [Flags, DD seq], color: "#1c7ed6"}
      - {from: r2, to: r1, label: "DD I/M/MS seq 500", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, DD seq: 500, LSA headers: 0}, tag: [Flags, DD seq], color: "#1c7ed6", at: 0.3}
    tables: {"Neighbor state": {set: [[r2, ExStart]]}}
  - caption: r2 has the higher Router ID, so r2 is Leader. r1 becomes Follower, echoes sequence 500 and sends its LSA headers. Both are now in Exchange.
    send: [{from: r1, to: r2, label: "DD seq 500 · headers", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: M, DD seq: 500 (echo), LSA headers: r1's LSAs}, tag: [Flags, DD seq], new: [Flags, DD seq], color: "#1c7ed6"}]
    ports: {r2:r1: {text: Leader, tone: info}, r1:r2: {text: Follower, tone: muted}}
    tables: {"Neighbor state": {set: [[r1, Exchange], [r2, Exchange]]}}
  - caption: r2 sends its headers with sequence 501. r1 compares the catalogue with its own LSDB and finds one LSA it lacks, so it puts it on its Link State Request list and enters Loading.
    send: [{from: r2, to: r1, label: "DD seq 501 · headers", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: MS, DD seq: 501, LSA headers: r2's LSAs}, tag: [DD seq, LSA headers], new: [DD seq], color: "#1c7ed6"}]
    tables: {"Neighbor state": {set: [[r1, Loading], [r2, Full]]}}
  - caption: r1 asks for the missing LSA, r2 sends it in an LS Update, and r1 acknowledges it. The request list is empty, so r1 is Full too.
    send:
      - {from: r1, to: r2, label: LS Request, pdu: {proto: OSPF LS Request, Router ID: 10.255.0.1, Wants: the LSA r1 lacks}, tag: [Wants], color: "#1c7ed6"}
      - {from: r2, to: r1, label: LS Update, pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, LSAs: 1}, tag: [LSAs], color: "#2b8a3e", at: 0.5}
      - {from: r1, to: r2, label: LS Ack, pdu: {proto: OSPF LS Ack, Router ID: 10.255.0.1, Acks: that LSA}, tag: [Acks], color: "#2b8a3e", at: 1.0}
    ports: {r1:r2: {text: Full, tone: ok}, r2:r1: {text: Full, tone: ok}}
    tables: {"Neighbor state": {set: [[r1, Full]]}}
```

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
neighbor that keeps returning to ExStart in `show` output is usually this, or the MTU check.

How many DDs? A 1,500-byte MTU leaves room for about 70 LSA headers per DD (1500 − 20 IP − 24 OSPF
− 8 DD fields = 1448 bytes, ÷ 20). A database of 7,000 LSAs needs about 100 DD round-trips before
Loading can start.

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

Suppose 10 routers share one Ethernet switch. If every router formed a `Full` adjacency with every other router, that single LAN would carry `10 × 9 / 2 = 45` adjacencies, and every topology change would flood across the same switch 45 times. In general, `N` routers need `N × (N − 1) / 2` full-mesh adjacencies.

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

Step through a LAN that already has a DR, a higher-priority router joining late, and the DR failing:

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

On a link with only **two** routers (a direct cable or `/31` transit link), DR election and the 40-second Wait Timer are pure overhead. That is why OSPF defines **network types**:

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

- **No neighbor entry at all (stuck in `Down`):** Hellos are being dropped before the state machine even starts. Check the Area ID, the Hello and Dead intervals, the Network Mask (on broadcast links), the stub/NSSA options (`E`/`N` bits) and authentication. Also check for a passive interface or a duplicate Router ID. A packet capture shows Hellos arriving from both sides, with the field that disagrees in plain sight.
- **Stuck in `Init`:** traffic gets through in one direction only. One router hears Hellos, but its own Hellos are lost on the way back: a fiber broken in one direction, an Access Control List (ACL), or a Layer 2 filter. So its Router ID never appears in the neighbor's Hello.
- **Stuck in `2-Way`:** healthy between two DROthers. It is only a problem if *every* router on the LAN has `priority 0`, so no DR or BDR is elected.
- **Stuck in `ExStart` or `Exchange`:** the classic **Interface MTU mismatch**. The router with the smaller MTU drops the other router's DD packets, and its `Bad MTUs` counter climbs. The router with the larger MTU accepts the smaller one's DD packets, because smaller is fine. But it can't finish the Leader/Follower negotiation, so it resends empty `I|M|M/S` DD packets every 5 seconds.
- **Network-type mismatch** (`broadcast` on one end, `point-to-point` on the other): depending on the implementations, the pair either reach `Full` with no routes across the link, or get stuck part-way. The network type isn't a field in the Hello, and both types default to `10 s / 40 s` timers, so the Hellos are accepted either way. What happens next differs. The module's point-to-point labs measured both cases (MTUs matched, `r1` and `r2` on a `/31`):

| Pair | What the neighbor tables showed | Routes across the link |
|---|---|---|
| FRR ↔ FRR, `r1` broadcast, `r2` point-to-point | Both `Full` after about 75 s: `r1` showed `r2` as `Full/DR`, `r2` showed `r1` as `Full/-` | None: both loopback routes went via the other path |
| SR Linux `r1` broadcast ↔ FRR `r2` point-to-point | `r1` elected `r2` as DR and sat in `two-way`, counting bad neighbor states; `r2` sat in `ExStart`, resending its DD packet | None: no adjacency |
| SR Linux `r1` point-to-point ↔ FRR `r2` broadcast | `r2` elected itself DR and showed `r1` only as `Init/DROther`; `r1` listed no neighbor on the link | None: no adjacency |

The FRR pair is the dangerous one, because monitoring sees a healthy `Full` adjacency. Here is why no routes appear:

- **The broadcast side** ran its election and chose the other router as DR (equal priorities, higher Router ID). Its Router-LSA describes the link as a **Type 2 (transit network)** link to the DR's address.
- **The point-to-point side** never acts as DR, so no Network-LSA for that address is ever originated. Its Router-LSA describes a **Type 1 (point-to-point)** link to the other Router ID.
- **SPF** only uses a link if both ends describe it and link back to each other (RFC 2328 §16.1, step 2(b)). That two-way check fails in both directions, so SPF uses no path across the link. Each router still reaches the link's own subnet, through its stub or transit entry.

Stuck or silently unused, the cure is the same: set both ends to the same network type.

Step through the two faults that leave a neighbor stuck part-way:

```show
title: Stuck in Init, and stuck in ExStart
text: First a one-way link, then an MTU mismatch.
simplifies: Two separate faults on the same picture, one after the other; retransmissions every 5 or 10 seconds are shown once.
stage:
  nodes:
    r1: {at: [80, 120], label: "RID 10.255.0.1"}
    r2: {at: [440, 120], label: "RID 10.255.0.2"}
  links: [r1-r2]
tables:
  "Neighbor state":
    columns: [router, state for the other]
    rows:
      - [r1, Down]
      - [r2, Down]
simulate:
  - caption: "Fault 1: a filter drops everything r2 sends towards r1. r1's Hellos still reach r2, so r2 shows r1 in Init."
    send:
      - {from: r1, to: r2, label: Hello, pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Neighbors: none}, tag: [Neighbors], color: "#1c7ed6"}
      - {from: r2, to: r1, label: "Hello · seen r1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Neighbors: 10.255.0.1}, tag: [Neighbors], color: "#1c7ed6", drop: one-way filter}
    tables: {"Neighbor state": {set: [[r2, Init]]}}
  - caption: r2's Hellos, which would prove two-way talk, never arrive. r1 stays Down and r2 stays in Init for as long as the filter is there.
    ports: {r2:r1: {text: Init, tone: warn}}
  - caption: "Fault 2: the filter is gone, but r1's MTU is 1400 and r2's is 1500. Hellos don't carry the MTU, so both reach 2-Way and then ExStart."
    send: [{from: r2, to: r1, label: "Hello · seen r1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Neighbors: 10.255.0.1}, tag: [Neighbors], color: "#1c7ed6"}]
    ports: {r2:r1: null}
    tables: {"Neighbor state": {set: [[r1, ExStart], [r2, ExStart]]}}
  - caption: r2's DD packet says MTU 1500, more than r1's interface can take, so r1 rejects it and its Bad MTU counter climbs. r1's DD says 1400, which r2 accepts.
    send:
      - {from: r2, to: r1, label: "DD MTU 1500", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.2, Flags: I|M|MS, MTU: 1500}, tag: [MTU], color: "#1c7ed6", drop: "1500 > 1400"}
      - {from: r1, to: r2, label: "DD MTU 1400", pdu: {proto: OSPF DB Description, Router ID: 10.255.0.1, Flags: I|M|MS, MTU: 1400}, tag: [MTU], color: "#1c7ed6", at: 0.4}
  - caption: r2 is Leader (higher Router ID) and waits for r1 to echo its sequence number, which never happens because r1 drops r2's DDs. Both resend every 5 seconds and stay in ExStart.
    ports: {r1:r2: {text: ExStart, tone: bad}, r2:r1: {text: ExStart, tone: bad}}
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
    why: "The LSDBs do synchronise; the problem is what the LSAs say, not whether they are sent."
```

## Seen in a running lab

The adjacency labs show every stage of this lesson in a capture and a neighbor table.

**A Hello on the wire.** A capture of one Hello in `ospf-adjacencies-hellos`, with IP protocol 89,
TTL 1, destination `224.0.0.5` and the must-match fields of the Hello body:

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

```text
r2# show ip ospf neighbor

Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1      100 Full/Backup     1m23s             36.953s 10.0.10.1       eth1:10.0.10.2                       0     0     0
10.255.0.3        0 Full/DROther    1m23s             36.526s 10.0.10.3       eth1:10.0.10.2                       0     0     0
10.255.0.4        0 Full/DROther    1m28s             34.815s 10.0.10.4       eth1:10.0.10.2                       0     0     0
10.255.0.1        1 ExStart/-       34.452s           35.953s 10.0.1.0        eth2:10.0.1.1                        0     0     0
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

- [RFC 2328](https://www.rfc-editor.org/rfc/rfc2328): IP protocol 89 (§4.3, Appendix A.1), the common header, Hello and Database Description formats (Appendix A.3.1–A.3.3), the five packet types (§7.1), interface and neighbor state machines (§9.1–§9.3, §10.1–§10.3), DR election (§7.2, §9.4), Hello sending on each network type (§9.5), Hello checks (§10.5), DD exchange and retransmission (§10.6, §10.8), SPF step 2(b), where the vertex's LSA must exist and link back (§16.1), authentication (Appendix D), sample timer values (Appendix C.3).
- Live output from `ospf-adjacencies-p2p` (SR Linux 25.10.1 and FRR 10.4.1) and `ospf-adjacencies-p2p-frr` (FRR 10.4.1): both network-type mismatches, neighbor states, Router-LSAs and routes
- [RFC 5709](https://www.rfc-editor.org/rfc/rfc5709) and [RFC 7474 §2](https://www.rfc-editor.org/rfc/rfc7474#section-2): HMAC-SHA authentication and the 64-bit sequence number (boot count plus counter).
- [RFC 9454](https://www.rfc-editor.org/rfc/rfc9454): Leader/Follower replaces Master/Slave.
- [FRR 10.4 OSPFv2 documentation](https://docs.frrouting.org/en/latest/ospfd.html): `ip ospf authentication`, `ip ospf authentication key-chain` (HMAC-SHA), `ip ospf network point-to-multipoint [non-broadcast]`; defaults in [`lib/libospf.h`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/libospf.h).
- [Cisco IOS IP Routing: OSPF Command Reference, `ip ospf hello-interval`](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-i1.html): 10 s on Ethernet, 30 s on nonbroadcast networks.

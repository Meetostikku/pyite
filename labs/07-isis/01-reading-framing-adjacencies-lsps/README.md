# IS-IS framing, NETs, adjacencies, and LSP flooding

Before you configure your first Intermediate System to Intermediate System (IS-IS) router, it helps to see the whole engine from the wire up. This lesson walks through the four building blocks shared by every IS-IS lab: how frames travel below Internet Protocol (IP), how routers name themselves, how two neighbors agree a link works in both directions, and how routers flood a shared map and run Shortest Path First (SPF).

## Why IS-IS sits directly on Layer 2

Most routing protocols you meet early on — Open Shortest Path First (OSPF) and Border Gateway Protocol (BGP) — ride inside IP packets. IS-IS does not. It was designed in the late 1980s for the Open Systems Interconnection (OSI) Connectionless Network Service (CLNS) under International Organization for Standardization (ISO) standard ISO/IEC 10589, and later extended to carry IP routes in Request for Comments (RFC) 1195.

Instead of wrapping a routing message inside an IP header, an IS-IS router places its Protocol Data Unit (PDU) directly inside a Layer 2 Ethernet frame. Because there is no IP header, an IS-IS frame cannot be routed across hops: it only ever crosses a single physical or virtual link.

```figure
type: header
title: "Ethernet 802.3 + Logical Link Control (LLC) + IS-IS common header"
fields:
  - {name: "Destination MAC address", bits: 48, value: "09:00:2b:00:00:05", about: "Media Access Control address: the all-IS-IS-routers multicast"}
  - {name: "Source MAC address", bits: 48, about: "Media Access Control address of the sending port"}
  - {name: "Length", bits: 16, about: "Size of the payload after this field (802.3 length, not an EtherType)"}
  - {name: "Destination Service Access Point", short: "DSAP", bits: 8, value: "0xfe", about: "Logical Link Control destination: 0xfe means OSI network layer"}
  - {name: "Source Service Access Point", short: "SSAP", bits: 8, value: "0xfe", about: "Logical Link Control source: 0xfe means OSI network layer"}
  - {name: "Control", bits: 8, value: "0x03", about: "Unnumbered Information frame: no acknowledgements at this layer"}
  - {name: "Intradomain Routing Protocol Discriminator", short: "NLPID", bits: 8, value: "0x83", highlight: true, about: "Network Layer Protocol Identifier: 0x83 means IS-IS, where IP would put its own number"}
  - {name: "Length Indicator", short: "Length", bits: 8, about: "Length of this PDU's fixed header in bytes"}
  - {name: "Version/Protocol ID Extension", short: "Version", bits: 8, value: 1, about: "IS-IS version, always 1"}
  - {name: "ID Length", bits: 8, about: "Size of System IDs in this domain; 0 means the default of 6 bytes"}
  - {name: "Reserved", bits: 3, value: 0, about: "Unused, sent as zero"}
  - {name: "PDU Type", bits: 5, about: "Which kind of PDU follows: Hello, LSP, CSNP or PSNP"}
  - {name: "Version", bits: 8, value: 1, about: "PDU version, always 1"}
  - {name: "Reserved ", bits: 8, value: 0, about: "Unused, sent as zero"}
  - {name: "Maximum Area Addresses", short: "Max Areas", bits: 8, about: "How many area addresses are allowed; 0 means the default of 3"}
```

```mermaid
block-beta
  columns 4
  a["802.3 Ethernet<br/>Dst MAC: 09:00:2b:00:00:05"] b["LLC (3 B)<br/>FE FE 03"] c["IS-IS Header<br/>NLPID 0x83"] d["TLVs<br/>variable"]
```

On standard Ethernet, an IS-IS frame uses an Institute of Electrical and Electronics Engineers (IEEE) 802.3 header (where bytes 12–13 hold the payload length, up to `1500` bytes), followed by a 3-byte Logical Link Control (LLC) header (`DSAP 0xfe`, `SSAP 0xfe`, `Control 0x03`), and then the IS-IS common header starting with Network Layer Protocol Identifier (NLPID) `0x83`.

What if a router sends a jumbo IS-IS frame larger than `1500` bytes? Because the 802.3 Length field stops at `1500` (`0x05dc`), jumbo frames switch bytes 12–13 to Ethernet II EtherType `0x8870` (*Jumbo LLC*) before the same 3-byte LLC header. Every standard IS-IS PDU goes to one of three Layer 2 multicast Media Access Control (MAC) addresses:

| Destination MAC | Name | Used for |
|---|---|---|
| `09:00:2b:00:00:05` | AllIntermediateSystems (AllIS) | Point-to-point (P2P) IS-IS over Ethernet (RFC 5309) |
| `01:80:c2:00:00:14` | AllL1IS | Level 1 broadcast Local Area Network (LAN) frames |
| `01:80:c2:00:00:15` | AllL2IS | Level 2 broadcast LAN frames |

Running directly on Layer 2 gives IS-IS two operational advantages. First, an attacker on the Internet cannot send a spoofed IS-IS packet to your router's IP address because IS-IS does not listen on IP. Second, adding IPv6 or Segment Routing never required a brand-new protocol version — only new data blocks inside the same Layer 2 PDU.

<details class="deeper"><summary>Going deeper: the nine PDU types and how big each may be</summary>

The 5-bit PDU Type in the common header says which of nine messages follows (ISO/IEC 10589 §9). Every one shares the same 8-byte common header, then a
type-specific fixed header, then Type-Length-Value (TLV) blocks.

| PDU Type | Name | Fixed header | Sent to (Ethernet) |
|---|---|---|---|
| 15 | Level 1 LAN Hello | 27 bytes | `01:80:c2:00:00:14` |
| 16 | Level 2 LAN Hello | 27 bytes | `01:80:c2:00:00:15` |
| 17 | Point-to-point Hello (both levels) | 20 bytes | `09:00:2b:00:00:05` |
| 18 | Level 1 Link State PDU (LSP) | 27 bytes | same as the circuit's Hellos |
| 20 | Level 2 LSP | 27 bytes | same as the circuit's Hellos |
| 24 | Level 1 Complete Sequence Numbers PDU (CSNP) | 33 bytes | same |
| 25 | Level 2 CSNP | 33 bytes | same |
| 26 | Level 1 Partial Sequence Numbers PDU (PSNP) | 17 bytes | same |
| 27 | Level 2 PSNP | 17 bytes | same |

Notice that LAN Hellos come in one per level, while a point-to-point Hello serves both levels at once
and says which with its 2-bit Circuit Type field (1 = Level 1, 2 = Level 2, 3 = both). LSPs, CSNPs and
PSNPs are always per level: Level 1 and Level 2 keep separate databases.

How big may an LSP be? Every router in a level must be able to receive every LSP, so the originating
buffer size (`originatingL1LSPBufferSize`, default 1492 bytes) must fit the smallest Maximum Transmission Unit (MTU) in the level.
An LSP is never fragmented on the wire; instead the router splits what it has to say over up to 256
LSP fragments, each with its own LSP ID. FRR calls the setting `lsp-mtu`.

</details>

Step through where one IS-IS frame can go, and what changes when it is bigger than 1500 bytes:

```show
title: An IS-IS frame lives and dies on one link
text: r1 sends a normal Hello and later a jumbo one; follow each frame and see who keeps it.
simplifies: A diamond of four routers; only r1's frames are shown, and the LLC and IS-IS headers are squeezed into the labels.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 230], label: south}
    r4: {at: [460, 130], label: east}
  links: [r1-r2, r1-r3, r2-r4, r3-r4]
simulate:
  - caption: r1 sends a Hello in an 802.3 frame with destination MAC address 09:00:2b:00:00:05 (AllIS), then the Logical Link Control (LLC) header FE FE 03 and the IS-IS header starting with 0x83. There is no IP header anywhere.
    send: [{from: r1, to: r2, label: "802.3 · LLC · 0x83 IIH", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001"}}]
  - caption: r2 hands the frame to its IS-IS process and stops there. It has no IP destination address to route on, so r2 never forwards it toward r4; r4 only ever hears r2's own Hellos.
    send: [{from: r2, to: r4, label: "r1's IIH?", color: "#c92a2a", drop: "never forwarded", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0002"}}]
    ports: {r2:r1: {text: consumed here, tone: ok}}
  - caption: Later r1 sends a Hello padded to 9000 bytes on a jumbo link. The 802.3 Length field stops at 1500 (0x05dc), so bytes 12–13 carry EtherType 0x8870 (Jumbo LLC) instead, followed by the same LLC header.
    send: [{from: r1, to: r3, label: "0x8870 · LLC · IIH 9000 B", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "PDU length": "9000 bytes"}}]
    ports: {r1:r3: {text: jumbo · 0x8870, tone: info}}
```

```quiz
question: "r1 and r4 are two hops apart, with r2 between them. Can r4 receive r1's IS-IS Hello directly?"
choices:
  - text: "No: an IS-IS frame has no IP header, so r2 consumes it and never forwards it"
    correct: true
    why: "IS-IS sits straight on Layer 2. A frame crosses one link, the receiving router processes it, and that's the end of its journey."
  - text: "Yes: r2 forwards it because the destination MAC address is a multicast"
    why: "A router doesn't bridge multicast frames between its interfaces. The IS-IS multicast addresses reach every IS-IS router on one link only."
  - text: "Yes, if r1 sets a high enough Time to Live"
    why: "There is no Time to Live field to set: that lives in the IP header, which IS-IS frames don't have."
```

## The Network Entity Title (NET)

Because IS-IS speaks below IP, a router cannot use an IPv4 Router ID as its primary identity. Instead, every IS-IS router is configured with at least one **Network Entity Title (NET)** — an OSI Network Service Access Point (NSAP) address whose final selector byte is `00` (RFC 1195 §5).

Think of a NET like a street address split into country (Authority and Format Identifier), postal district (Area ID), house number (System ID), and apartment (NSAP Selector (NSEL)). Written in hexadecimal bytes separated by dots, a typical 10-byte NET looks like this:

```text
49 . 0001 . 0000.0000.0001 . 00
│    │      │                 └─ NSAP Selector (NSEL, 1 byte): always 0x00 for a router
│    │      └─────────────────── System ID (6 bytes): unique router name
│    └────────────────────────── Area ID (2 bytes here): local area 0001
└─────────────────────────────── Authority and Format Identifier (1 byte): 0x49 = private
```

- **Authority and Format Identifier:** `49` is the private OSI prefix, analogous to RFC 1918 private IPv4 space (`10.0.0.0/8`). Almost every production network uses `49`.
- **Area ID:** Combined with the Authority and Format Identifier (`49.0001`), this forms the **Area Address** (1 to 13 bytes total). Level 1 neighbors must share at least one Area Address; Level 2 neighbors do not.
- **System ID:** Fixed at **6 bytes** (12 hex digits) in IP networks. Every router in the entire IS-IS domain must have a unique System ID. Operators commonly encode the router's loopback IPv4 address — for example, `10.255.0.1` padded to three digits per octet (`010.255.000.001`) and regrouped in fours as `0102.5500.0001` — or use a clean sequential scheme like `0000.0000.0001`.
- **NSAP Selector (NSEL):** Always `00` to identify the router's network layer itself rather than a transport service on top.

The Area Address matters most at Level 1. Watch what it does to two pairs of neighbors:

```show
title: Level 1 needs a shared area; Level 2 doesn't
text: r1 is in area 49.0001; r2 and r3 are in area 49.0002.
simplifies: Three routers and one Hello per link; the routers' other checks (MTU, authentication) are assumed to pass.
stage:
  nodes:
    r1: {at: [250, 30], label: "49.0001"}
    r2: {at: [60, 230], label: "49.0002"}
    r3: {at: [440, 230], label: "49.0002"}
  links: [{r1-r2: Level 1 only}, {r1-r3: Level 2}, {r2-r3: Level 1 only}]
simulate:
  - caption: r1 and r2 run Level 1 only on their link. r1's Level 1 Hello lists area 49.0001; r2 has no area in common, so it ignores the Hello and no adjacency forms.
    send: [{from: r1, to: r2, label: "L1 IIH area 49.0001", color: "#c92a2a", drop: "no common area", pdu: {proto: "IS-IS L1 IIH", "Source ID": "0000.0000.0001", Area: "49.0001"}}]
    ports: {r2:r1: {text: no adjacency, tone: bad}}
  - caption: r2 and r3 share area 49.0002, so their Level 1 Hellos are accepted and the Level 1 adjacency comes up.
    send:
      - {from: r2, to: r3, label: "L1 IIH area 49.0002", color: "#1c7ed6", pdu: {proto: "IS-IS L1 IIH", "Source ID": "0000.0000.0002", Area: "49.0002"}}
      - {from: r3, to: r2, label: "L1 IIH area 49.0002", color: "#1c7ed6", pdu: {proto: "IS-IS L1 IIH", "Source ID": "0000.0000.0003", Area: "49.0002"}}
    ports: {r2:r3: {text: L1 Up, tone: ok}, r3:r2: {text: L1 Up, tone: ok}}
  - caption: r1 and r3 run Level 2. The Level 2 backbone joins different areas, so their areas don't have to match, and the adjacency comes up.
    send:
      - {from: r1, to: r3, label: "L2 IIH area 49.0001", color: "#1c7ed6", pdu: {proto: "IS-IS L2 IIH", "Source ID": "0000.0000.0001", Area: "49.0001"}}
      - {from: r3, to: r1, label: "L2 IIH area 49.0002", color: "#1c7ed6", pdu: {proto: "IS-IS L2 IIH", "Source ID": "0000.0000.0003", Area: "49.0002"}}
    ports: {r1:r3: {text: L2 Up, tone: ok}, r3:r1: {text: L2 Up, tone: ok}}
```

```quiz
question: "r1 (`49.0001.0000.0000.0001.00`) and r3 (`49.0002.0000.0000.0003.00`) are configured Level 1 only on their link. Do they form an adjacency?"
choices:
  - text: "No: Level 1 neighbors must share at least one Area Address"
    correct: true
    why: "Level 1 is routing inside one area, so a Level 1 Hello from another area is ignored."
  - text: "Yes: their System IDs are different, which is all IS-IS checks"
    why: "Unique System IDs are needed, but Level 1 also checks the area. Different areas only meet at Level 2."
  - text: "Yes, but only after one of them changes its NSEL to 01"
    why: "The NSEL is always 00 on a router; it has nothing to do with which areas may meet."
```

```quiz
question: "Two routers are both given System ID `0000.0000.0001`. What does every router in the domain see?"
choices:
  - text: "The LSP `0000.0000.0001.00-00` keeps changing between two contents, with ever-rising sequence numbers"
    correct: true
    why: "Each router sees the other's LSP as a stale copy of its own and re-originates with a higher sequence number, so the two fight forever and routes flap."
  - text: "Two separate LSPs, because the routers' areas or interfaces differ"
    why: "The LSP ID is built from the System ID alone (plus pseudonode and fragment numbers), so both routers write to the same LSP ID."
  - text: "Nothing: the second router simply fails to start IS-IS"
    why: "Neither router can tell locally that its System ID is taken; the conflict only shows up in the flooding."
```

**What goes wrong:** If two routers share the same 6-byte System ID, both originate Link State PDUs (LSPs) with the exact same LSP ID. Each router sees the other's LSP as a stale copy of its own, increments its sequence number, and re-floods — triggering a continuous sequence-number race (a "LSP storm") and oscillating routes across the domain.

## Point-to-point adjacencies and the three-way handshake

Routers discover neighbors by sending **Intermediate System Hello (IIH)** PDUs out of every non-passive IS-IS interface. On a two-router link configured as `point-to-point` (P2P), both ends exchange **P2P IIH** frames (PDU Type 17).

Original ISO/IEC 10589 P2P Hellos carried no neighbor list. That created a subtle failure mode: if a fiber pair broke in only one direction — say `r1` could still hear `r3`, while `r3` heard nothing from `r1` — then `r1` declared its adjacency `Up` and forwarded user traffic straight into a dead fiber.

**RFC 5303** closed this hole by adding **Type-Length-Value (TLV) 240 (*Point-to-Point Three-Way Adjacency*)** to every P2P Hello. TLV 240 works like a two-way radio check: you do not start sending traffic until the far end reads your callsign back to you.

Here is the one-way fiber failure, first with the old two-way Hellos and then with TLV 240:

```show
title: A one-way fiber, before and after TLV 240
text: The fiber carrying r1's frames toward r3 is cut; r3's frames still reach r1.
simplifies: One point-to-point link, Hellos slowed down; the two halves are the same failure seen with old and new Hellos.
stage:
  nodes:
    r1: {at: [80, 130]}
    r3: {at: [480, 130]}
  links: [r1-r3]
start:
  ports:
    r1:r3: {text: Down, tone: muted}
    r3:r1: {text: Down, tone: muted}
simulate:
  - caption: r1's Hellos are lost in the cut fiber, so r3 hears nothing from r1.
    send: [{from: r1, to: r3, label: IIH, color: "#c92a2a", drop: "fiber cut", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001"}}]
  - caption: Old Hellos (no TLV 240). r3's Hellos still reach r1. They carry no neighbor list, so r1 can't tell that r3 is deaf to it, and r1 declares the adjacency Up.
    send: [{from: r3, to: r1, label: old IIH, color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0003"}}]
    ports: {r1:r3: {text: Up (wrong), tone: bad}}
  - caption: r1 now sends user traffic toward r3, straight into the dead fiber.
    send: [{from: r1, to: r3, label: user traffic, color: "#e8590c", drop: "fiber cut"}]
  - caption: With TLV 240, r3's Hello says State 2 (Down) and lists no neighbor. r1 hears it, so r1 only moves to Initializing (1).
    send: [{from: r3, to: r1, label: "IIH TLV240 state 2", color: "#1c7ed6", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0003", "3-way state": "Down (2)"}}]
    ports: {r1:r3: {text: Initializing, tone: warn}}
  - caption: r1 waits for a Hello that echoes its own System ID. Since r3 never hears r1, that never comes, so r1 never goes Up and never routes into the dead fiber.
    send: [{from: r3, to: r1, label: "IIH TLV240 state 2", color: "#1c7ed6", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0003", "3-way state": "Down (2)"}}]
```

The handshake on a healthy link takes three Hellos. Follow the state byte, which counts down as
things get better:

```show
title: TLV 240 between r1 and r3
text: Each Hello's TLV 240 carries the sender's state and, once it has one, the neighbor's System ID and circuit ID.
simplifies: One point-to-point link, Hellos slowed down and shown only when the state changes.
stage:
  nodes:
    r1: {at: [80, 130], label: "0000.0000.0001"}
    r3: {at: [480, 130], label: "0000.0000.0003"}
  links: [r1-r3]
start:
  ports:
    r1:r3: {text: Down (2), tone: muted}
    r3:r1: {text: Down (2), tone: muted}
simulate:
  - caption: r1 sends a Hello with TLV 240 State 2 (Down) and no neighbor fields; it hears nobody yet.
    send: [{from: r1, to: r3, label: "state 2, no neighbor", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "3-way state": "Down (2)"}}]
  - caption: r3 hears r1, moves to Initializing and replies with State 1, listing r1's System ID and circuit ID.
    send: [{from: r3, to: r1, label: "state 1, nbr 0001", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0003", "3-way state": "Initializing (1)", Neighbor: "0001"}}]
    ports: {r3:r1: {text: Initializing (1), tone: warn}}
  - caption: r1 sees its own System ID echoed back, which proves r3 hears it. r1 goes straight to Up and sends State 0, listing r3.
    send: [{from: r1, to: r3, label: "state 0, nbr 0003", color: "#2b8a3e", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "3-way state": "Up (0)", Neighbor: "0003"}}]
    ports: {r1:r3: {text: Up (0), tone: ok}}
  - caption: r3 sees its own System ID echoed back and goes Up too. Now both routers start syncing their databases.
    ports: {r3:r1: {text: Up (0), tone: ok}}
```

```quiz
question: "With TLV 240, r1 hears r3's Hellos but r3 never hears r1's. What state does r1 settle in?"
choices:
  - text: "Initializing: it hears r3, but r3's Hellos never echo r1's System ID"
    correct: true
    why: "Up needs proof that the far end hears you, which is your own System ID read back in its Hello. A one-way link never provides that."
  - text: "Up: r1 is receiving Hellos, so the link works"
    why: "That was the old behaviour without TLV 240, and it sent traffic into dead fibers. Hearing a neighbor only proves one direction."
  - text: "Down: r1 can't hear anything from r3"
    why: "r1 can hear r3; it is r3 that can't hear r1. Hearing r3 moves r1 out of Down."
```

```figure
type: header
title: "TLV 240, point-to-point three-way adjacency"
note: "Layout from RFC 5303 §3.2."
fields:
  - {name: "Type", bits: 8, value: "240"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; shorter while the neighbor fields are left out"}
  - {name: "Adjacency Three-Way State", short: "State", bits: 8, highlight: true, about: "2 Down, 1 Initializing, 0 Up"}
  - {name: "Extended Local Circuit ID", short: "Local Circuit ID", bits: 32, about: "The sender's own number for this link"}
  - {name: "Neighbor System ID", bits: 48, about: "The neighbor's System ID, echoed back; left out while Down"}
  - {name: "Neighbor Extended Local Circuit ID", short: "Neighbor Circuit ID", bits: 32, about: "The neighbor's circuit number, echoed back"}
```

Inside TLV 240 sit four fields:
- **Adjacency Three-Way State (1 byte):** counts *down* as health improves — `2 = Down`, `1 = Initializing`, `0 = Up`.
- **Extended Local Circuit ID (4 bytes):** the sender's unique identifier for this link, so two parallel links between the same pair of routers never collide.
- **Neighbor System ID (6 bytes):** the remote router's System ID (omitted while in `Down`).
- **Neighbor Extended Local Circuit ID (4 bytes):** the remote router's circuit ID echoed back.

```mermaid
stateDiagram-v2
  [*] --> Down
    Down --> Initializing: receive State=Down
  Down --> Up: receive State=Init (echoes our SysID)
  Initializing --> Up: receive State=Init or Up
  Up --> Initializing: receive State=Down
  Up --> Down: Holding Time expires
  Initializing --> Down: Holding Time expires
```

Watch the three-frame exchange between `r1` and `r3`:
1. `r1` sends a P2P IIH with TLV 240 `State = Down (2)` and no neighbor fields ("I hear nobody").
2. `r3` receives it, transitions to `Initializing`, and replies with TLV 240 `State = Initializing (1)` listing `r1`'s System ID and Circuit ID ("I hear `r1`").
3. `r1` sees its own System ID echoed back, transitions straight to `Up`, and sends TLV 240 `State = Up (0)` listing `r3`. When `r3` sees its own System ID echoed back, `r3` transitions to `Up` too.

<details class="deeper"><summary>Going deeper: the complete RFC 5303 state table</summary>

RFC 5303 §3.2 gives the whole machine as a table: your current state down the side, the state in
the Hello you just received across the top. Before the table is consulted, a check runs: if the
Hello carries a Neighbor System ID or Neighbor Circuit ID and either doesn't match yours, the Hello
is discarded. That stops a router from going Up with the wrong neighbor on a miswired link.

| You are \ Hello says | Down | Initializing | Up |
|---|---|---|---|
| **Down** | go Initializing | go Up | stay Down |
| **Initializing** | stay Initializing | go Up | go Up |
| **Up** | go Initializing | stay Up | stay Up |

Two cells surprise people. **Down, receive Up → stay Down**: the neighbor claims an adjacency you
don't have, which happens after you restart and it hasn't noticed yet. You keep sending Down, the
neighbor sees it and drops to Initializing, and the handshake runs again from scratch. **Up, receive
Down → go Initializing**: the neighbor has lost the adjacency (it restarted, or its Holding Time ran
out), so you stop trusting the link at once rather than waiting for your own Holding Time.

The Extended Local Circuit ID is 32 bits because the old 8-bit circuit ID could only number 255
interfaces, and every link needs its own number at each end. A router with RFC 5303 turned off
(FRR: `no isis three-way-handshake`) falls back to the two-way behaviour of the old standard.

</details>

### Hello padding, MTU, and asymmetric timers

Unlike OSPF — which checks Maximum Transmission Unit (MTU) by comparing a 2-byte number in its Database Description packets — IS-IS tests the physical link directly. ISO/IEC 10589 pads Hellos with **Padding TLVs (TLV 8)** up to the larger of the interface MTU and the largest LSP the router may originate: every LAN Hello (§8.4.1), but only the first point-to-point Hello (§8.2.3). RFC 3719 §6 recommends padding point-to-point Hellos until the adjacency is Up, and many implementations pad every Hello by default (FRR does).

If `r2` has a 9500-byte interface MTU and pads its Hello to 9514 bytes on the wire, while `r1`'s physical port MTU is 9232 bytes, `r1` drops `r2`'s oversized frame at the port hardware before the IS-IS process ever sees it. Meanwhile, if `r1` sends unpadded 53-byte Hellos, `r2` hears `r1` fine and gets stuck in `Initializing` while `r1` reports zero neighbors. That asymmetric stuck state — `Initializing` on one side, nothing on the other, plus rising port ingress errors — is the classic signature of an IS-IS MTU or padding mismatch.

Step through that stuck state:

```show
title: Padding meets a smaller port MTU
text: r2 pads its Hellos to its 9500-byte MTU; r1's port only accepts 9232 bytes, and r1 sends small unpadded Hellos.
simplifies: One point-to-point link; the Hellos repeat every few seconds in reality, with the same result each time.
stage:
  nodes:
    r1: {at: [80, 130], label: "MTU 9232, no padding"}
    r2: {at: [480, 130], label: "MTU 9500, pads"}
  links: [r1-r2]
start:
  ports:
    r1:r2: {text: no neighbor, tone: muted}
    r2:r1: {text: Down, tone: muted}
simulate:
  - caption: r1 sends a small 53-byte Hello. It fits easily, so r2 hears r1 and moves to Initializing.
    send: [{from: r1, to: r2, label: IIH 53 B, color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "PDU length": "53 bytes"}}]
    ports: {r2:r1: {text: Initializing, tone: warn}}
  - caption: r2 answers with a Hello padded to 9514 bytes on the wire. r1's port drops it in hardware, before IS-IS ever sees it, and counts an ingress error.
    send: [{from: r2, to: r1, label: IIH 9514 B, color: "#c92a2a", drop: "frame > MTU 9232", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0002", "PDU length": "9514 bytes"}}]
    ports: {r1:r2: {text: in-errors rising, tone: bad}}
  - caption: r1 never hears r2, so it never echoes r2's System ID, and r2 stays in Initializing forever. Initializing on one side, nothing on the other, and rising errors are the signature of an MTU or padding mismatch.
    send: [{from: r1, to: r2, label: IIH 53 B, color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "PDU length": "53 bytes"}}]
```

```quiz
question: "r2 shows r1 in `Initializing`, r1 shows no neighbors at all, and r1's port in-errors keep rising. What's the most likely cause?"
choices:
  - text: "r2's padded Hellos are bigger than r1's port MTU, so r1 drops them in hardware"
    correct: true
    why: "r1's small Hellos reach r2 (hence Initializing), but r2's full-size ones never reach r1's IS-IS process, which is why r1 sees nobody and counts errors."
  - text: "The two routers' Hello timers don't match"
    why: "IS-IS Hello timers don't need to match: each side uses the Holding Time its neighbor sends."
  - text: "The two routers are in different Level 2 areas"
    why: "Level 2 neighbors don't need a common area. And an area mismatch wouldn't make the port count errors."
```

One surprise for engineers coming from OSPF: **IS-IS hello timers do not need to match**. Every IIH stamps the sender's own **Holding Time** (in seconds) in its header. If `r1` sends Hellos every `9 s` with a `27 s` Holding Time and `r2` sends Hellos every `3 s` with a `30 s` Holding Time, `r1` simply waits up to `30 s` for `r2`, and `r2` waits up to `27 s` for `r1`. Both sides stay `Up` cleanly.

Each router tracks its neighbor with the neighbor's own number:

```show
title: Different Hello timers, both sides Up
text: r1 sends every 9 s with Holding Time 27 s; r2 sends every 3 s with Holding Time 30 s.
simplifies: One link; only a few Hellos are shown, and the timers are shown in a table instead of counting down.
stage:
  nodes:
    r1: {at: [80, 130], label: "hello 9 s, hold 27 s"}
    r2: {at: [480, 130], label: "hello 3 s, hold 30 s"}
  links: [r1-r2]
tables:
  "Hold timers in use":
    columns: [router, waits for, up to]
    rows:
      - [r1, r2, "-"]
      - [r2, r1, "-"]
simulate:
  - caption: r2 sends a Hello stamped with Holding Time 30 s. r1 sets its timer for r2 to 30 s, not its own 27 s.
    send: [{from: r2, to: r1, label: "IIH hold 30", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}}]
    tables: {"Hold timers in use": {set: [[r1, r2, "30 s"]]}}
  - caption: r1 sends a Hello stamped with Holding Time 27 s, and r2 sets its timer for r1 to 27 s.
    send: [{from: r1, to: r2, label: "IIH hold 27", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}]
    tables: {"Hold timers in use": {set: [[r2, r1, "27 s"]]}}
  - caption: r2 keeps sending every 3 s and r1 every 9 s. Each Hello resets the receiver's timer, well before it runs out, so both stay Up.
    send:
      - {from: r2, to: r1, label: "IIH hold 30", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}}
      - {from: r2, to: r1, label: "IIH hold 30", color: "#1c7ed6", at: 0.6, pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0002", "Holding Time": "30 s"}}
      - {from: r1, to: r2, label: "IIH hold 27", color: "#1c7ed6", at: 1.2, pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "Holding Time": "27 s"}}
    ports: {r1:r2: {text: Up, tone: ok}, r2:r1: {text: Up, tone: ok}}
```

```quiz
question: "r1 sends Hellos every 9 s with Holding Time 27 s, r2 every 3 s with Holding Time 30 s. How long does r2 wait after r1's last Hello before declaring r1 down?"
choices:
  - text: "27 s, the Holding Time r1 stamped in its Hello"
    correct: true
    why: "Each Hello carries its sender's own Holding Time, and the receiver uses exactly that number for that neighbor."
  - text: "30 s, r2's own Holding Time"
    why: "r2's own number is what r1 uses for r2. A router never applies its own Holding Time to its neighbor."
  - text: "The adjacency never comes up because the timers differ"
    why: "That's OSPF, which needs matching Hello and Dead intervals. IS-IS tolerates any mix."
```

What *must* match for a P2P adjacency to form?
- **Circuit type:** both ends must agree on `point-to-point` (a P2P Hello to `09:00:2b:00:00:05` and a LAN Hello to `01:80:c2:00:00:15` never interoperate).
- **Level:** at least one common level (L1 with L1, or L2 with L2).
- **Area Address:** must share at least one Area ID for Level 1 (not required for Level 2).
- **Authentication:** if enabled, both ends must share the same algorithm and key.
- **Link MTU / padding:** padded Hellos must physically fit through the far end's receive MTU.

## LSPs, TLVs, and the Link-State Database

Once an adjacency reaches `Up`, IS-IS does not hold it back in `ExStart` or `Loading` like OSPF. The adjacency is immediately `Up`, and both routers synchronize their **Link-State Database (LSDB)** using three PDU types:
- **Link State PDU (LSP):** a router's self-description — its neighbors, link costs, and attached IP prefixes.
- **Complete Sequence Numbers PDU (CSNP):** a full table of contents listing the header `(LSP ID, Sequence Number, Remaining Lifetime, Checksum)` of every LSP in the sender's LSDB.
- **Partial Sequence Numbers PDU (PSNP):** a short list of specific LSP headers used either to **request** missing or newer LSPs or to **acknowledge** received LSPs on a P2P link.

Every LSP is identified by a 3-part **LSP ID** written `<System-ID>.<Pseudonode-ID>-<Fragment-Number>`. A router's own primary LSP is always `.00-00` (for example, `0000.0000.0001.00-00`, or `r1.00-00` once Dynamic Hostname resolves it). Non-zero pseudonode IDs (like `r2.97-00`) belong to broadcast LANs, and non-zero fragment numbers (`.00-01`, `.00-02`) appear only if a router has more TLVs than fit in one LSP.

```figure
type: header
title: "IS-IS LSP header"
note: "Layout from ISO/IEC 10589 and RFC 1142."
fields:
  - {name: "Common Header", bytes: 8, about: "The 8 fixed bytes that start every IS-IS PDU: protocol discriminator 0x83, version, ID length, PDU type"}
  - {name: "PDU Length", bits: 16, about: "Size of the whole PDU in bytes"}
  - {name: "Remaining Lifetime", bits: 16, highlight: true, about: "Seconds until this LSP expires; counts down"}
  - {name: "System ID", bits: 48, about: "Which router originated this LSP"}
  - {name: "Pseudonode ID", bits: 8, about: "0 for a router's own LSP; non-zero for a LAN pseudonode"}
  - {name: "LSP Number", bits: 8, about: "Fragment number; 0 unless the LSP did not fit in one piece"}
  - {name: "Sequence Number", bits: 32, highlight: true, about: "Rises with every new version of this LSP; higher wins"}
  - {name: "Checksum", bits: 16, about: "Fletcher checksum over the LSP, used to detect corruption"}
  - {name: "Partition Repair", short: "P", bits: 1, about: "Whether the router supports repairing a partitioned Level 1 area"}
  - {name: "ATT Error", bits: 1, about: "Attached via the error metric; IP routers do not use it"}
  - {name: "ATT Expense", bits: 1, about: "Attached via the expense metric; IP routers do not use it"}
  - {name: "ATT Delay", bits: 1, about: "Attached via the delay metric; IP routers do not use it"}
  - {name: "ATT Default", bits: 1, about: "Attached via the default metric: this router reaches other areas through Level 2"}
  - {name: "LSP Database Overload", short: "OL", bits: 1, about: "Overload: other routers must not send transit traffic through this router"}
  - {name: "IS Type", bits: 2, about: "Level of the originating router: 1 means Level 1, 3 means Level 2"}
```

Four header fields govern every LSP's lifecycle:
- **Sequence Number (32-bit):** starts at `0x00000001` and increments by 1 whenever the router originates a newer version. Higher always wins.
- **Remaining Lifetime (16-bit):** counts **down** in seconds (default `1200 s`) toward `0` — the opposite of OSPF's age counter, which counts up. The originator refreshes its LSP long before it hits zero.
- **Checksum (16-bit Fletcher checksum):** verifies integrity across the LSP body. A copy flooded with `Remaining Lifetime = 0` and its TLVs stripped is a **purge**: "delete this LSP everywhere" (ISO/IEC 10589 §7.3.16.4).
- **Flags byte (`P | ATT | OL | IS Type`):** carries the **Attached (ATT)** bit (for L1/L2 borders) and the **Overload (OL)** bit (to drain transit traffic).

<details class="deeper"><summary>Going deeper: which copy is newer, and what happens when the counter runs out</summary>

When two copies of the same LSP ID meet, a router decides which is newer in this order (ISO/IEC
10589 §7.3.16):

1. **Higher sequence number wins.** Lifetime and contents don't matter.
2. **Same sequence number, one has Remaining Lifetime 0:** the purge wins, so a deletion can't be
   undone by a stale live copy.
3. **Same sequence number, both alive:** they are the same LSP. If the checksums differ, something is
   wrong; when the originator itself receives such a copy, it re-originates with sequence + 1 so its
   own version wins everywhere.

A router that receives an *older* copy than it holds doesn't just ignore it: it floods its newer copy
back toward the sender, which fixes the stale neighbor.

What if a router's own LSP comes back with a *higher* sequence number than it ever sent? That is
the duplicate System ID fight below, or a copy from before a reboot that is still in the network.
The router jumps its sequence number past the stranger and re-floods. Sequence numbers are 32 bits;
at 0xFFFFFFFF ISO 10589 §7.3.16.1 makes the router disable its IS-IS routing for at least MaxAge plus ZeroAgeLifetime (1200 + 60 s) so every old copy expires, then start again at 1. At one refresh every 15 minutes that
takes over 100,000 years; a router can only get there if someone floods forged LSPs at it.

The two defaults that set the rhythm: **MaxAge** 1200 s (the starting Remaining Lifetime) and
**maxLSPGenerationInterval** 900 s (the refresh period). The refresh must be comfortably shorter
than the lifetime. FRR sets them with `max-lsp-lifetime` and `lsp-refresh-interval`.

</details>

Here is one LSP's whole life, seen from r4, which only ever receives it:

```show
title: The life of r1.00-00
text: Watch the sequence number go up and the Remaining Lifetime go down, through a refresh and a purge.
simplifies: The diamond of four routers; minutes are squeezed into steps, and only r4's copy is shown.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 230], label: south}
    r4: {at: [460, 130], label: east}
  links: [r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r4's copy of r1.00-00":
    columns: [field, value]
    rows:
      - [Sequence Number, "-"]
      - [Remaining Lifetime, "-"]
simulate:
  - caption: r1 originates its LSP with Sequence Number 0x00000001 and Remaining Lifetime 1200 s, and floods it. It reaches r4 through both r2 and r3; the second copy is a duplicate that r4 ignores.
    send:
      - {path: [r1, r2, r4], label: "r1.00-00 seq 1", color: "#1c7ed6", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", Sequence: "1"}}
      - {path: [r1, r3, r4], label: "r1.00-00 seq 1", color: "#1c7ed6", at: 0.3, pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", Sequence: "1"}}
    tables: {"r4's copy of r1.00-00": {set: [[Sequence Number, "0x00000001"], [Remaining Lifetime, "1200 s"]]}}
  - caption: Every router counts the Remaining Lifetime down in its own copy, one second at a time. Fifteen minutes later r4's copy is at about 300 s.
    tables: {"r4's copy of r1.00-00": {set: [[Remaining Lifetime, "≈ 300 s"]]}}
  - caption: Long before zero, r1 refreshes the LSP with the same content, Sequence Number 0x00000002 and a fresh 1200 s. The higher number wins everywhere.
    send:
      - {path: [r1, r2, r4], label: "r1.00-00 seq 2", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", Sequence: "2"}}
    tables: {"r4's copy of r1.00-00": {set: [[Sequence Number, "0x00000002"], [Remaining Lifetime, "1200 s"]]}}
  - caption: Later r1 is taken out of service and purges its LSP, flooding a copy with Remaining Lifetime 0 and the body removed. r4 marks it as purged and removes it from its LSDB a short while later.
    send:
      - {path: [r1, r2, r4], label: "r1.00-00 lifetime 0", color: "#c92a2a", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", Lifetime: "0 s", TLVs: "none (header only)"}}
    tables: {"r4's copy of r1.00-00": {set: [[Remaining Lifetime, "0 (purged)"]]}}
```

```quiz
question: "r4 holds r1.00-00 with sequence 0x00000005 and 200 s left. A copy arrives with sequence 0x00000004 and 1200 s left. Which does r4 keep?"
choices:
  - text: "Its own copy, sequence 0x00000005: the higher sequence number is newer"
    correct: true
    why: "The sequence number decides which copy is newer. Remaining Lifetime only matters when the sequence numbers are equal."
  - text: "The arriving copy, because it has more lifetime left"
    why: "More lifetime doesn't mean newer. A higher sequence number always wins, and r4 even sends its newer copy back to fix the sender."
  - text: "Both, as two fragments of r1's LSP"
    why: "Fragments have different LSP IDs (r1.00-01, r1.00-02). These are two versions of the same LSP ID, and only one can be kept."
```

Inside the LSP body, every piece of information is a **Type-Length-Value (TLV)** block: a 1-byte Type code, a 1-byte Length (0–255 bytes), and the Value payload. If a router encounters a TLV Type it does not understand, it skips forward by `Length` bytes and keeps reading. That simple rule is why IS-IS absorbed wide metrics, IPv6, Multi-Topology, and Segment Routing without a protocol rewrite.

| TLV | Name | RFC | What it carries |
|---|---|---|---|
| **1** | Area Addresses | RFC 1195 §5.1 | The router's configured Area IDs (`49.0001`) |
| **22** | Extended IS Reachability | RFC 5305 §3 | Adjacent neighbor System IDs + 24-bit outbound link metrics |
| **129** | Protocols Supported | RFC 1195 §5.3.1 | Supported NLPIDs (`0xcc` = IPv4, `0x8e` = IPv6) |
| **132** | IPv4 Interface Address | RFC 1195 §5.3.2 | Local IPv4 addresses on IS-IS interfaces |
| **135** | Extended IP Reachability | RFC 5305 §4 | Attached IPv4 prefixes + 32-bit metrics + Up/Down bit |
| **137** | Dynamic Hostname | RFC 5301 §3 | Human-readable router name (`r1`) for display in `show` output |

## Reliable flooding on point-to-point links

How do two P2P neighbors guarantee their LSDBs stay identical?

```mermaid
sequenceDiagram
  participant r1
  participant r2
  Note over r1,r2: Adjacency reaches Up
  r1->>r2: L2 CSNP (my full LSP table of contents)
  r2->>r1: L2 CSNP (my full LSP table of contents)
  r1->>r2: L2 PSNP (request missing/newer LSPs)
  r2->>r1: L2 LSP r2.00-00 (Seq 0x00000003)
  r1->>r2: L2 PSNP (Ack r2.00-00 Seq 0x00000003)
```

1. **Initial sync:** When a P2P link comes `Up`, both routers send a **CSNP** listing every LSP they hold. Each side compares the peer's CSNP against its own LSDB: if it is missing an LSP or holds an older sequence number, it sends a **PSNP** requesting it.
2. **Ongoing flooding:** Whenever a router originates or receives a newer LSP, it floods that LSP out every other adjacency and marks it on a retransmission list for each P2P neighbor.
3. **Explicit acknowledgment:** When a P2P neighbor receives the LSP, it stores it and sends back a **PSNP** containing the LSP's header as a receipt. The sender clears the retransmission flag once that PSNP arrives; if no PSNP arrives within the retransmission interval (default `5 s`), it resends the LSP.

<details class="deeper"><summary>Going deeper: the two flags that drive flooding</summary>

Inside each router, flooding is two flags per LSP per interface (ISO/IEC 10589 §7.3.15):

- **`SRM`** (Send Routing Message, the standard spells it "Routeing"): "send this LSP out of this
  interface". Set when a newer LSP arrives on every interface *except* the one it came in on, and
  set again when an acknowledgement doesn't come back in time.
- **`SSN`** (Send Sequence Numbers): "acknowledge or request this LSP on this interface". Each PSNP
  interval (FRR default 2 s) the router gathers every LSP with `SSN` set into one PSNP, so one PSNP
  often acknowledges many LSPs.

On a point-to-point link `SRM` stays set until a PSNP or a CSNP covering that LSP comes back; the LSP is
resent every minimumLSPTransmissionInterval (default 5 s). On a broadcast LAN `SRM` is cleared as soon
as the LSP is sent once: there are no per-LSP acknowledgements, and the DIS's periodic CSNP catches
anything lost: the Designated Intermediate System (DIS) of `isis-reading-broadcast-dis`.

The CSNP when a point-to-point adjacency comes up is the cheap way to resync: only headers cross the
link, and each side requests just what it lacks. FRR also keeps sending CSNPs on point-to-point
links every `csnp-interval` (default 10 s) as a safety net; the standard doesn't require that.

</details>

Watch all three stages on the r1–r2 link, including a lost acknowledgment:

```show
title: Sync, flood and acknowledge on r1–r2
text: The link has just come Up; r1 is missing r2's newest LSP.
simplifies: One point-to-point link, slowed down; each router's LSDB is reduced to one entry.
stage:
  nodes:
    r1: {at: [80, 130], label: west}
    r2: {at: [480, 130], label: north}
  links: [r1-r2]
tables:
  "r1's copy of r2.00-00":
    columns: [field, value]
    rows:
      - [sequence, "0x00000002"]
simulate:
  - caption: The adjacency reaches Up, and both routers at once send a CSNP listing every LSP header they hold.
    send:
      - {from: r1, to: r2, label: "CSNP: r2 seq 2", color: "#1c7ed6", pdu: {proto: "IS-IS CSNP", "Source ID": "0000.0000.0001.00", Entries: "r2 seq 2"}}
      - {from: r2, to: r1, label: "CSNP: r2 seq 3", color: "#1c7ed6", pdu: {proto: "IS-IS CSNP", "Source ID": "0000.0000.0002.00", Entries: "r2 seq 3"}}
  - caption: r1 sees that r2 lists r2.00-00 at sequence 3 and its own copy is older, so r1 sends a PSNP asking for it.
    send: [{from: r1, to: r2, label: "PSNP: request r2", color: "#1c7ed6", pdu: {proto: "IS-IS PSNP", "Source ID": "0000.0000.0001.00", Purpose: "request r2"}}]
  - caption: r2 sends the LSP and puts it on r1's retransmission list until r1 acknowledges.
    send: [{from: r2, to: r1, label: "LSP r2.00-00 seq 3", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.00-00", Sequence: "3"}}]
    ports: {r2:r1: {text: awaiting PSNP, tone: warn}}
    tables: {"r1's copy of r2.00-00": {set: [[sequence, "0x00000003"]]}}
  - caption: r1 acknowledges with a PSNP carrying the LSP header, but the PSNP is lost on the link.
    send: [{from: r1, to: r2, label: "PSNP: ack seq 3", color: "#2b8a3e", drop: lost, pdu: {proto: "IS-IS PSNP", "Source ID": "0000.0000.0001.00", Acknowledges: "seq 3"}}]
  - caption: After 5 s with no acknowledgment r2 resends the LSP. r1 already has it, so it just acknowledges again, and this time r2 clears the flag.
    send:
      - {from: r2, to: r1, label: "LSP seq 3 (resend)", color: "#1c7ed6", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.00-00", Sequence: "3"}}
      - {from: r1, to: r2, label: "PSNP: ack seq 3", color: "#2b8a3e", at: 0.9, pdu: {proto: "IS-IS PSNP", "Source ID": "0000.0000.0001.00", Acknowledges: "seq 3"}}
    ports: {r2:r1: {text: in sync, tone: ok}}
```

```quiz
question: "On a point-to-point link, r2 floods an LSP to r1 but gets no PSNP back. What does r2 do?"
choices:
  - text: "Resends the LSP after the retransmission interval, until a PSNP acknowledges it"
    correct: true
    why: "On point-to-point links every LSP is acknowledged explicitly with a PSNP. Until it arrives, the LSP stays on r2's retransmission list for r1."
  - text: "Waits for the next CSNP from r1 to see whether it arrived"
    why: "That's how a broadcast LAN works, where the DIS's periodic CSNPs replace per-LSP acknowledgments. On point-to-point links, acknowledgments are explicit."
  - text: "Tears the adjacency down"
    why: "A lost acknowledgment is normal and is fixed by resending. Only the Holding Time running out brings an adjacency down."
```

## Wide metrics and Dijkstra's SPF

Original ISO/IEC 10589 gave each link a **6-bit narrow metric** (`1–63`) and capped total path cost at `1023`. In a modern network mixing 1G, 10G, 100G, and 400G links, 63 steps cannot express the speed ratio between links, nor can narrow TLVs carry Traffic Engineering or Segment Routing sub-TLVs.

**RFC 5305** introduced **wide metrics**:
- **TLV 22** (*Extended IS Reachability*) expands link metrics to **24 bits** (`0` to `16,777,215`). The top value, `16,777,215` (2²⁴−1), is reserved: a link advertised with it is left out of normal SPF (RFC 5305 §3), which is how a link is kept visible to traffic engineering but carries no ordinary traffic.
- **TLV 135** (*Extended IP Reachability*) expands prefix metrics to **32 bits** and reserves a bit for L2→L1 loop prevention.

Every router runs **Dijkstra's Shortest Path First (SPF)** algorithm independently over the shared LSDB:
1. Place itself at the root of the tree with cost `0`.
2. Build the router-to-router graph using **TLV 22** edges. Crucially, each router advertises only its **outbound** link metric, so SPF sums outbound metrics in the direction traffic travels.
3. Hang **TLV 135** IPv4 prefixes as leaves off each router vertex, adding the leaf's prefix metric to the vertex's path cost.

<details class="deeper"><summary>Going deeper: Dijkstra step by step, and the checks SPF makes on every edge</summary>

SPF keeps two lists: **`PATHS`** (routers whose best cost is final) and **`TENT`** (tentative: found,
but a cheaper path may still turn up). Starting with only itself in `PATHS` at cost 0:

1. Put every neighbor of the router just moved to `PATHS` into `TENT` at (its cost + link metric). If a
   router is already in `TENT` at a higher cost, replace it; at an equal cost, add the second next hop
   (that is how Equal-Cost Multi-Path (ECMP) arises).
2. Move the cheapest `TENT` entry to `PATHS`. Its cost is now final.
3. Repeat until `TENT` is empty. Then attach every router's prefixes (TLV 135) as leaves.

Before an edge from A to B is used, SPF checks that **B also lists A** in its own LSP: the
**two-way connectivity check** of the ISO decision process. A router that lists a neighbor which
doesn't list it back adds nothing to the tree. That catches half-dead links and stale LSPs from a
router that already lost the adjacency.

Two more rules change the tree. A router with the **Overload bit** set is placed in `PATHS` but SPF
doesn't continue *through* it, so only its own prefixes are reachable. A **pseudonode** (a LAN, in
`isis-reading-broadcast-dis`) is a vertex whose outbound edges cost 0, so a LAN costs only the
metric into it.

</details>

**Worked example:** Suppose `r1` and `r4` sit at opposite corners of a diamond (`r1–r2–r4` north, `r1–r3–r4` south), every transit link has default metric `10`, `r1` advertises its passive loopback at metric `0`, and `r4` advertises its passive loopback at metric `10`.
- From `r1` to `r4`'s loopback: `10 (r1→r2) + 10 (r2→r4) + 10 (r4 lo) = 30` (and `30` via `r3` — a tie!).
- From `r4` to `r1`'s loopback: `10 (r4→r2) + 10 (r2→r1) + 0 (r1 lo) = 20`.
- If you raise `r1–r2` to metric `50` on **`r1` only**, `r1 → r4` moves south (`30 < 70`), while `r4 → r1` still sees `20` on both paths (asymmetric routing). Raising **both** ends of `r1–r2` to `50` steers both directions cleanly onto `r1–r3–r4`.

Step through the worked example. Each chip is the metric that end advertises for its outbound
direction:

```show
title: Outbound metrics and asymmetric paths
text: Every transit link starts at metric 10; watch what changes when one end, then both ends, of r1–r2 go to 50.
simplifies: The diamond from the worked example; only loopback-to-loopback traffic is shown, and Equal-Cost Multi-Path (ECMP) ties are shown as two packets.
stage:
  nodes:
    r1: {at: [40, 130], label: "lo metric 0"}
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 230], label: south}
    r4: {at: [460, 130], label: "lo metric 10"}
  links: [r1-r2, r1-r3, r2-r4, r3-r4]
start:
  ports:
    r1:r2: "10"
    r2:r1: "10"
tables:
  "Path costs":
    columns: [direction, via r2, via r3]
    rows:
      - [r1 to r4 loopback, "30", "30"]
      - [r4 to r1 loopback, "20", "20"]
simulate:
  - caption: All transit links are metric 10. Both directions tie, so each router splits traffic over the north and south paths.
    send:
      - {path: [r1, r2, r4], label: "dst r4 lo", color: "#e8590c"}
      - {path: [r1, r3, r4], label: "dst r4 lo", color: "#e8590c"}
  - caption: Raise the metric to 50 on r1's end only. r1's outbound cost via r2 becomes 50 + 10 + 10 = 70, so r1's traffic moves south.
    ports: {r1:r2: {text: "50", tone: warn}}
    tables: {"Path costs": {set: [[r1 to r4 loopback, "70", "30"]]}}
    send: [{path: [r1, r3, r4], label: "dst r4 lo", color: "#e8590c"}]
  - caption: r2's end still advertises 10 toward r1, so r4 still sees 20 both ways and keeps sending half its replies through r2. The two directions now take different paths.
    send:
      - {path: [r4, r2, r1], label: "dst r1 lo", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "dst r1 lo", color: "#c2255c"}
  - caption: Raise r2's end to 50 as well. Now r4's cost via r2 is 10 + 50 = 60 against 20 via r3, so both directions use r1–r3–r4.
    ports: {r2:r1: {text: "50", tone: warn}}
    tables: {"Path costs": {set: [[r4 to r1 loopback, "60", "20"]]}}
    send: [{path: [r4, r3, r1], label: "dst r1 lo", color: "#c2255c"}]
```

Now run `r1`'s SPF yourself on the same diamond, with `PATHS` and `TENT` beside it. Step through
once, then click `r1–r2`, set the cost out of `r1` to `50` and run it again: `r2` first enters `TENT`
at `50`, and later gets **cheaper** at `30` through `r4` (`10 + 10 + 10`), which replaces the `50`
(ISO/IEC 10589 Annex C.2.4, Step 1d). Set the cost out of `r2` instead and nothing in `r1`'s tree moves:
`r1` only ever adds the metrics pointing away from itself.

```show
title: "Try it: r1's SPF with PATHS and TENT"
text: Step through r1's run, then click a link to change the metric out of either end, or fail it, and run SPF again.
engine: spf
simplifies: Level 1 routers on point-to-point links, no prefixes (TLV 135 leaves) and no Overload bit; every link passes the two-way check, and a failed link is down in both directions.
spf: {root: r1, protocol: isis}
stage:
  nodes:
    r1: [40, 130]
    r2: {at: [250, 30], label: north}
    r3: {at: [250, 230], label: south}
    r4: [460, 130]
  links: [{r1-r2: 10}, {r1-r3: 10}, {r2-r4: 10}, {r3-r4: 10}]
```

```quiz
question: "You raise the metric of the r1–r2 link to 50 on r1 only. Which traffic moves off the link?"
choices:
  - text: "Only traffic that r1 sends out toward r2; traffic arriving from r2 is unchanged"
    correct: true
    why: "Each router advertises only its own outbound metric in TLV 22. r2 still advertises 10 for its end, so routers sending through r2 toward r1 see no change."
  - text: "Both directions, because the link's cost is shared by its two ends"
    why: "A link has two metrics in IS-IS, one per direction, each set and advertised by the router at that end."
  - text: "None, until r2 runs SPF again"
    why: "r1 reruns SPF with its own new metric straight away; r1's own outbound choice changes without waiting for r2."
```

## Seen in a running lab

In `isis-fundamentals-lsps-flooding-spf`, Task 1 starts IS-IS on `r4` (FRR). A few seconds later its
LSP sits in `r2`'s database, and each line of the detail view is one TLV from the table above:

```text
r2# show isis database detail r4.00-00
Area core:
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r4.00-00                  112   0x00000002  0x75ea    1153    0/0/0
  Protocols Supported: IPv4
  Area Address: 49.0001
  Hostname: r4
  TE Router ID: 10.255.0.4
  Router Capability: 10.255.0.4 , D:0, S:0
  Extended Reachability: 0000.0000.0002.00 (Metric: 10)
  Extended Reachability: 0000.0000.0003.00 (Metric: 10)
  IPv4 Interface Address: 10.255.0.4
  Extended IP Reachability: 10.0.3.0/31 (Metric: 10)
  Extended IP Reachability: 10.255.0.4/32 (Metric: 10)
  Extended IP Reachability: 10.0.4.0/31 (Metric: 10)
```

The header line repeats the LSP's identity: 112 bytes, sequence 2 (r4 has rebuilt its LSP once since
starting), and 1153 s of its 1200 s lifetime left. `Protocols Supported` (TLV 129), `Area Address`
(TLV 1), `Hostname` (TLV 137) and `IPv4 Interface Address` (TLV 132) describe r4 itself. The two
`Extended Reachability` lines are TLV 22, the graph's edges: one per neighbor, by System ID
(`...0002` is r2, `...0003` r3), each with r4's outbound metric. The `Extended IP Reachability` lines
are TLV 135, the leaves: r4's loopback and its two link subnets. `TE Router ID` and `Router
Capability` are extra TLVs FRR adds; this lesson doesn't use them.

SPF turns those LSPs into routes. The end of `show isis route` on r2:

```text
r2# show isis route
...
IS-IS L2 IPv4 routing table:

 Prefix         Metric  Interface  Nexthop   Label(s)
 ------------------------------------------------------
 10.0.1.0/31    20      eth1       10.0.1.0  -
 10.0.2.0/31    20      eth1       10.0.1.0  -
 10.0.3.0/31    20      eth2       10.0.3.1  -
 10.0.4.0/31    20      eth2       10.0.3.1  -
 10.255.0.1/32  10      eth1       10.0.1.0  -
 10.255.0.2/32  0       -          -         -
 10.255.0.3/32  20      eth1       10.0.1.0  -
                        eth2       10.0.3.1  -
 10.255.0.4/32  20      eth2       10.0.3.1  -
```

The metric is the sum of the link metrics along the path plus the prefix's own metric. r4's loopback
costs 20: 10 for the r2–r4 link and 10 that r4 put on the prefix in TLV 135. r3's loopback costs 20
both ways round the diamond, so r2 keeps two next hops.

## Check your understanding

1. A router's NET is `49.0002.0102.5500.0004.00`. What is its Area Address, its 6-byte System ID, and what loopback IPv4 address was it derived from?

   <details class="deeper"><summary>Answer</summary>

   Area Address `49.0002`, System ID `0102.5500.0004`, derived from loopback `10.255.0.4` (`010.255.000.004` regrouped into four-digit blocks). The trailing `00` is the NSEL for a router.

   </details>

2. On a point-to-point link between two routers, `r2` stays stuck in `Initializing` while `r1` shows zero neighbors and rising physical port `in-error-packets`. What is happening on the wire?

   <details class="deeper"><summary>Answer</summary>

   `r1`'s small unpadded Hellos reach `r2` (moving `r2` to `Initializing`), while `r2`'s MTU-padded Hellos exceed `r1`'s physical port MTU and are dropped before `r1`'s IS-IS process sees them. Because `r1` never hears `r2`, `r1` never echoes `r2`'s System ID in TLV 240.

   </details>

3. `r1` sends P2P Hellos every `9 s` (Holding Time `27 s`), and `r2` sends P2P Hellos every `3 s` (Holding Time `30 s`). Will the IS-IS adjacency come up?

   <details class="deeper"><summary>Answer</summary>

   Yes. Unlike OSPF, IS-IS hello and hold timers do not need to match. Each router reads the Holding Time stamped in its peer's Hello and tracks that neighbor with that timer (`r1` uses `30 s` for `r2`; `r2` uses `27 s` for `r1`).

   </details>

4. Why must you raise the IS-IS metric on **both** ends of a transit link to steer traffic symmetrically off that link?

   <details class="deeper"><summary>Answer</summary>

   TLV 22 carries only a router's *outbound* link metric. Raising the metric on `r1`'s end changes SPF for traffic leaving `r1`, but does not change `r2`'s advertised cost back toward `r1`, creating asymmetric routing unless both ends are updated together.

   </details>

## Where you'll see this

- `isis-fundamentals-below-ip-three-way`: Ethernet framing below IP, NET configuration, and the RFC 5303 three-way handshake in captures.
- `isis-fundamentals-interop-padding-timers`: hello padding against port MTU, EtherType `0x8870`, and asymmetric SR Linux ↔ FRR timers.
- `isis-fundamentals-lsps-flooding-spf`: inspecting TLVs 22, 135, and 137 in the LSDB, CSNP/PSNP flooding, and vendor SPF and Equal-Cost Multi-Path (ECMP) defaults.
- `isis-fundamentals-wide-metrics-steering`: symmetric path steering with RFC 5305 wide metrics.
- `isis-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): the IS-IS standard (free download from ISO)
- [RFC 1142](https://www.rfc-editor.org/rfc/rfc1142): OSI IS-IS Intra-domain Routing Protocol (the ISO/IEC 10589 text)
- [RFC 1195 §5, §5.1, §5.3.1, §5.3.2](https://www.rfc-editor.org/rfc/rfc1195): Use of OSI IS-IS for routing in TCP/IP and dual environments
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918): Address Allocation for Private Internets
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301): Dynamic Hostname Exchange Mechanism for IS-IS
- [RFC 5303 §3.2](https://www.rfc-editor.org/rfc/rfc5303): Three-Way Handshake for IS-IS Point-to-Point Adjacencies
- [RFC 5305 §3, §4](https://www.rfc-editor.org/rfc/rfc5305): IS-IS Extensions for Traffic Engineering
- [RFC 5309](https://www.rfc-editor.org/rfc/rfc5309): Point-to-Point Operation over LAN in Link State Routing Protocols
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults such as MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s, Hello 3 s × 10, priority 64
- [FRR isisd documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR IS-IS commands
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults
- [FRR isisd source, isis_pdu.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_pdu.h): fixed header lengths: common 8 bytes plus LAN Hello 19, P2P Hello 12, LSP 19, CSNP 25, PSNP 9
- [RFC 3719 §6](https://www.rfc-editor.org/rfc/rfc3719#section-6): ISO/IEC 10589 pads only the first point-to-point Hello; pad until the adjacency is Up
- [FRR 10.4.1 frr-isisd.yang](https://github.com/FRRouting/frr/blob/frr-10.4.1/yang/frr-isisd.yang): defaults: Hello padding `always`, LSP refresh 900 s, max-lsp-lifetime 1200 s and at least refresh + 300 s, lsp-gen-interval 30 s, spf-interval 1 s

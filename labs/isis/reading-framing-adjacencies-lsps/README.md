# IS-IS framing, NETs, adjacencies, and LSP flooding

## Introduction

**Where IS-IS came from, in short.** Intermediate System to Intermediate System (IS-IS) is the
link-state routing protocol that Digital Equipment Corporation (DEC) built for DECnet Phase V, that
the International Organization for Standardization (ISO) published as ISO/IEC 10589, and that
Request for Comments (RFC) 1195 taught to route the Internet Protocol (IP) as well. The
`isis-primer` lesson tells that story in full.

**What this lesson covers.** Before you configure your first IS-IS router, it helps to see the whole engine from the wire up. This lesson walks through the four building blocks every IS-IS lab uses:

1. how frames travel below the Internet Protocol (IP);
2. how routers name themselves;
3. how two neighbors agree that a link works in both directions;
4. how routers flood a shared map and run Shortest Path First (SPF) over it.

**How these pieces grew.** The Hello, the LSP and the flooding rules come from the ISO standard, but
much of what this lesson shows was added later, one RFC at a time. Router names in LSPs (TLV 137)
were first defined in RFC 2763 in February 2000. RFC 3719, in February 2004, collected advice for
routers from different vendors to work together, including how to pad Hellos. Wide metrics first
appeared in RFC 3784 in June 2004. The three-way handshake for point-to-point links came in RFC 5303,
in October 2008. Each Part below explains the problem that made its addition necessary.

**Where this lesson fits.** It comes right after `isis-primer` and goes one level deeper on the ideas
every IS-IS lab uses. The first hands-on series, starting with `isis-fundamentals-below-ip-three-way`,
puts each of the four building blocks on a real link.

## Before you start

This lesson assumes the IS-IS primer, which introduces each idea in short form, and the OSPF primer for comparison. You should know:

- how an Ethernet frame is built and what a multicast MAC address is;
- how to read hexadecimal bytes;
- what a link-state protocol does: routers flood descriptions of their links, and each one computes paths from the result.

## Why IS-IS sits directly on Layer 2

Most routing protocols you meet early on, such as Open Shortest Path First (OSPF) and Border Gateway Protocol (BGP), ride inside IP packets. IS-IS does not. It was designed for the Connectionless Network Service (CLNS), the network layer of Open Systems Interconnection (OSI). Its standard is ISO/IEC 10589, from the International Organization for Standardization (ISO). Request for Comments (RFC) 1195 later extended it to carry IP routes.

Instead of wrapping a routing message inside an IP header, an IS-IS router puts its Protocol Data Unit (PDU, ISO's word for a packet) directly inside a Layer 2 Ethernet frame. With no IP header, an IS-IS frame cannot be routed across hops. It only ever crosses one physical or virtual link.

```play
zoom: next
say: >-
  Most routing protocols you meet early on, such as OSPF and BGP, ride inside IP packets. IS-IS does not.
  It was designed for the Connectionless Network Service, CLNS, the network layer of OSI,
  and RFC 1195 later extended it to carry IP routes. Instead of wrapping its message in an IP header, an
  IS-IS router puts its Protocol Data Unit, or PDU, which is ISO's word for a packet, straight inside a
  Layer 2 Ethernet frame. With no IP header, the frame can't be routed across hops, so it only ever crosses
  one physical or virtual link.
mark: [[OSPF and BGP, IP packet], IS-IS, ~, "IS-IS PDU, no IP header", "crosses one link only"]
```

```mermaid
flowchart LR
  subgraph ip["OSPF and BGP"]
    direction LR
    e1["Ethernet frame"] --> i1["IP packet"] --> o1["routing message"]
  end
  subgraph l2["IS-IS"]
    direction LR
    e2["Ethernet frame"] --> p2["IS-IS PDU, no IP header"] --> c2["crosses one link only"]
  end
```

```play
zoom: next
say: >-
  Here is the start of an IS-IS frame on standard Ethernet, read left to right. It opens with an 802.3
  header: the destination MAC address 09:00:2b:00:00:05, the multicast for all IS-IS routers, then the
  sending port's own MAC address. Bytes 12 and 13 hold the Length field, the size of the payload after it,
  up to 1500 bytes, and not an EtherType. Next comes a 3-byte Logical Link Control header, LLC for short,
  with the bytes FE FE 03. The two FE bytes are its destination and source service access points, and FE
  means the OSI network layer. 03 marks an unnumbered information frame, with no acknowledgments at this
  layer. Then the IS-IS common header starts, and its first byte, the Network Layer Protocol Identifier, or
  NLPID, is 83 in hex, which means IS-IS, where IP would put its own number. The version fields are always
  1, and ID Length gives the size of System IDs, where 0 means the default of 6 bytes. The 5-bit PDU Type
  says which kind of PDU follows: a Hello, an LSP, a CSNP or a PSNP, which this lesson gets to later. And
  Maximum Area Addresses says how many area addresses are allowed, where 0 means the default of 3.
mark: [(none), [Destination MAC address, Source MAC address], Length, [DSAP, SSAP, Control], [DSAP, SSAP], Control, NLPID, [Version, ID Length], PDU Type, Max Areas]
```

```figure
type: header
title: "Ethernet 802.3 + Logical Link Control (LLC) + IS-IS common header"
fields:
  - {name: "Destination MAC address", bits: 48, value: "09:00:2b:00:00:05", about: "Media Access Control address: the all-IS-IS-routers multicast"}
  - {name: "Source MAC address", bits: 48, about: "Media Access Control address of the sending port"}
  - {name: "Length", bits: 16, about: "Size of the payload after this field (802.3 length, not an EtherType)"}
  - {name: "Destination Service Access Point", short: "DSAP", bits: 8, value: "0xfe", about: "Logical Link Control destination: 0xfe means OSI network layer"}
  - {name: "Source Service Access Point", short: "SSAP", bits: 8, value: "0xfe", about: "Logical Link Control source: 0xfe means OSI network layer"}
  - {name: "Control", bits: 8, value: "0x03", about: "Unnumbered Information frame: no acknowledgments at this layer"}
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

Read the figure left to right. On standard Ethernet, an IS-IS frame starts with an Institute of Electrical and Electronics Engineers (IEEE) 802.3 header. In it, bytes 12–13 hold the payload length, up to `1500` bytes. Next comes a 3-byte Logical Link Control (LLC) header (`DSAP 0xfe`, `SSAP 0xfe`, `Control 0x03`). Then the IS-IS common header starts, with Network Layer Protocol Identifier (NLPID) `0x83`.

What if a router sends a jumbo IS-IS frame, larger than `1500` bytes? The 802.3 Length field stops at `1500` (`0x05dc`). In the lab capture, a jumbo IS-IS frame puts Ethernet II EtherType 0x8870 in bytes 12–13 instead, before the same 3-byte LLC header. The [IEEE EtherType registry](https://standards-oui.ieee.org/ethertype/eth.txt) lists `0x8870` as LLC encapsulation (IEEE Std 802.1AC).

Every standard IS-IS PDU goes to one of three Layer 2 multicast Media Access Control (MAC) addresses. Level 1 (L1) and Level 2 (L2) in the table are the two tiers of IS-IS routing: Level 1 works inside one area, and Level 2 connects the areas ([RFC 1195 §1.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.2)).

```play
zoom: next
say: >-
  Every standard IS-IS PDU goes to one of three Layer 2 multicast MAC addresses. 09:00:2b:00:00:05, named
  AllIntermediateSystems, is for point-to-point IS-IS over Ethernet. 01:80:c2:00:00:14 carries Level 1
  frames on a broadcast LAN, and 01:80:c2:00:00:15 carries Level 2 LAN frames. Levels and LANs get their
  own lessons, so this one stays on point-to-point links.
mark: [(none), ["09:00:2b:00:00:05", AllIntermediateSystems (AllIS), Point-to-point (P2P) IS-IS over Ethernet (RFC 5309)], ["01:80:c2:00:00:14", AllL1IS, Level 1 broadcast Local Area Network (LAN) frames, "01:80:c2:00:00:15", AllL2IS, Level 2 broadcast LAN frames], (none)]
```

| Destination MAC | Name | Used for |
|---|---|---|
| `09:00:2b:00:00:05` | AllIntermediateSystems (AllIS) | Point-to-point (P2P) IS-IS over Ethernet (RFC 5309) |
| `01:80:c2:00:00:14` | AllL1IS | Level 1 broadcast Local Area Network (LAN) frames |
| `01:80:c2:00:00:15` | AllL2IS | Level 2 broadcast LAN frames |

Running directly on Layer 2 gives IS-IS two operational advantages. First, an attacker on the Internet cannot send a spoofed IS-IS packet to your router's IP address, because IS-IS does not listen on IP (Gill and Mitchell, RIPE 47: it "runs directly on L2", which is harder to spoof or attack). Second, IPv6 was added with the same method as IPv4, new data blocks inside the same PDUs, not a new protocol version ([RFC 5308 §1](https://www.rfc-editor.org/rfc/rfc5308.html#section-1)).

```play
zoom: next
say: >-
  Running directly on Layer 2 gives IS-IS two operational advantages. First, an attacker on the Internet
  can't send a spoofed IS-IS packet to your router's IP address, because IS-IS doesn't listen on IP.
  Second, adding IPv6 or Segment Routing never needed a new protocol version, only new data blocks inside
  the same Layer 2 PDU.
mark: [IS-IS directly on Layer 2, "No spoofed packet from the Internet: it does not listen on IP", "IPv6 and Segment Routing: new data blocks in the same PDU, no new version"]
```

```mermaid
flowchart LR
  l2["IS-IS directly on Layer 2"] --> a1["No spoofed packet from the Internet: it does not listen on IP"]
  l2 --> a2["IPv6 and Segment Routing: new data blocks in the same PDU, no new version"]
```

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

```play
show: An IS-IS frame lives and dies on one link
say: >-
  Now follow one IS-IS frame on a diamond of four routers. r1 sends a Hello, an IIH, in an 802.3 frame to
  09:00:2b:00:00:05, with the LLC header FE FE 03 and an IS-IS header that starts with 83 in hex. There is
  no IP header anywhere in it. r2 hands the frame to its own IS-IS process, and the frame stops there: with
  no IP destination address to route on, r2 never forwards it toward r4. So r4 only ever hears r2's own
  Hellos. So can r1 reach a router two hops away with one Hello?
card: [0, 1, ~, 2, ~, ~]
mark: [(none), r1, ~, [consumed here, never forwarded], ~, ~]
think: 4
wait: 1
```

```play
show: An IS-IS frame lives and dies on one link
say: >-
  No. Each Hello crosses one link, and the router at the far end consumes it. Now r1 sends a Hello padded
  to 9000 bytes on a jumbo link, bigger than 1500 bytes. The 802.3 Length field stops at 1500, so a jumbo
  frame can't use it. Instead, bytes 12 and 13 carry an EtherType, 88 70 in hex, registered for LLC encapsulation, followed
  by the same 3-byte LLC header.
card: [{still: 2}, ~, 3, ~, ~]
mark: [consumed here, ~, (none), "jumbo · 0x8870", ~]
```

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
  - caption: Later r1 sends a Hello padded to 9000 bytes on a jumbo link. The 802.3 Length field stops at 1500 (0x05dc), so bytes 12–13 carry EtherType 0x8870 (LLC encapsulation) instead, followed by the same LLC header.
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

IS-IS speaks below IP, so a router cannot use an IPv4 Router ID as its main identity. Instead, every IS-IS router is configured with at least one **Network Entity Title (NET)**. A NET is an OSI Network Service Access Point (NSAP) address whose final selector byte is `00` ([RFC 1195 §1.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.2), [§3.3](https://www.rfc-editor.org/rfc/rfc1195.html#section-3.3)).

Think of a NET as a street address in four parts:

- country: the Authority and Format Identifier;
- postal district: the Area ID;
- house number: the System ID;
- apartment: the NSAP Selector (NSEL).

Written in hexadecimal bytes separated by dots, a typical 10-byte NET looks like this:

```play
zoom: next
say: >-
  IS-IS speaks below IP, so a router can't use an IPv4 Router ID as its main identity. Instead, every
  IS-IS router is configured with at least one Network Entity Title, or NET: an OSI Network Service Access
  Point address, an NSAP, whose final selector byte is 00. Think of it as a street address in four parts,
  written in hexadecimal bytes separated by dots. The country is the Authority and Format Identifier, 1
  byte, and here it is 49. The postal district is the Area ID, 2 bytes here, for local area 0001. Together with
  the 49, it forms the Area Address, 49.0001, which can be 1 to 13 bytes in all. The house number is the
  System ID, fixed at 6 bytes, or 12 hex digits, in IP networks, and every router in the whole IS-IS domain
  must have a unique one. And the apartment is the NSAP Selector, or NSEL: always 00 for a router, because
  it names the router's network layer itself rather than a transport service on top.
mark: [(none), "49 . 0001 . 0000.0000.0001 . 00", ~, "Authority and Format Identifier (1 byte): 0x49 in these labs", "Area ID (2 bytes here): local area 0001", ["Authority and Format Identifier (1 byte): 0x49 in these labs", "Area ID (2 bytes here): local area 0001"], "System ID (6 bytes): unique router name", "NSAP Selector (NSEL, 1 byte): always 0x00 for a router"]
```

```text
49 . 0001 . 0000.0000.0001 . 00
│    │      │                 └─ NSAP Selector (NSEL, 1 byte): always 0x00 for a router
│    │      └─────────────────── System ID (6 bytes): unique router name
│    └────────────────────────── Area ID (2 bytes here): local area 0001
└─────────────────────────────── Authority and Format Identifier (1 byte): 0x49 in these labs
```

- **Authority and Format Identifier:** the first byte of the address. These labs use `49` on every router (this is unrelated to IPv4 private space such as `10.0.0.0/8`), so the NET starts with `49`.
- **Area ID:** Combined with the Authority and Format Identifier (`49.0001`), this forms the **Area Address** ([RFC 1195 §1.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.2)). Level 1 neighbors must share at least one Area Address; Level 2 neighbors do not.
- **System ID:** Fixed at **6 bytes** (12 hex digits) in IP networks ([RFC 1195 §3.3](https://www.rfc-editor.org/rfc/rfc1195.html#section-3.3)). Every router in the entire IS-IS domain must have a unique System ID. One convention builds it from the router's loopback IPv4 address. For example, `10.255.0.1` is padded to three digits per octet (`010.255.000.001`) and regrouped in fours as `0102.5500.0001`. Others use a plain sequence like `0000.0000.0001`.
- **NSAP Selector (NSEL):** Always `00` to identify the router's network layer itself rather than a transport service on top.

```play
zoom: next
say: >-
  Operators often build the System ID from the router's loopback IPv4 address. 10.255.0.1 is padded to
  three digits per octet, then regrouped in fours as 0102.5500.0001. Others use a plain sequence, like
  0000.0000.0001.
mark: ["loopback 10.255.0.1", ["padded to three digits per octet: 010.255.000.001", "regrouped in fours: 0102.5500.0001"], "or a plain sequence: 0000.0000.0001"]
```

```mermaid
flowchart LR
  lo["loopback 10.255.0.1"] --> pad["padded to three digits per octet: 010.255.000.001"] --> sys["regrouped in fours: 0102.5500.0001"]
  seq["or a plain sequence: 0000.0000.0001"]
```

**Why the address is split this way.** The 1990 text of the standard explains why its designers fixed a layout instead of leaving it open. A part that is unique by itself makes duplicate addresses much less likely. That is the system ID: if it is copied from a network card's built-in 48-bit address, nobody has to hand out numbers centrally. A part set aside for the shape of the network saves memory and bandwidth. That is the area. The selector matters only inside the destination, so other routers never store it or even look at it ([RFC 1142 §B.2.1](https://www.rfc-editor.org/rfc/rfc1142.html#appendix-B.2.1)).

The Area Address matters most at Level 1. Watch what it does to two pairs of neighbors:

```play
show: next
say: >-
  The Area Address matters most at Level 1: Level 1 neighbors must share at least one Area Address, and
  Level 2 neighbors don't have to. Here each router's area is printed under its name: r1 sits alone in one area, and r2 and r3 share the other. r1 and r2
  run Level 1 only on their link. r1's Level 1 Hello lists area 49.0001, but r2 has no area in common, so r2
  ignores the Hello, and no adjacency forms. r2 and r3 share area 49.0002, so each accepts the other's
  Level 1 Hello. Their Level 1 adjacency comes up. r1 and r3 run Level 2, and the Level 2 backbone joins
  different areas, so their areas don't have to match. They accept each other's Hellos, and the Level 2
  adjacency comes up too.
card: [0, ~, ~, 1, 2, ~, 3, ~]
mark: [(none), [r1, r2, r3], "Level 1 only", no adjacency, "49.0002", L1 Up, Level 2, L2 Up]
```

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
      - {from: r3, to: r2, color: "#1c7ed6", at: 1}
    ports: {r2:r3: {text: L1 Up, tone: ok}, r3:r2: {text: L1 Up, tone: ok}}
  - caption: r1 and r3 run Level 2. The Level 2 backbone joins different areas, so their areas don't have to match, and the adjacency comes up.
    send:
      - {from: r1, to: r3, label: "L2 IIH area 49.0001", color: "#1c7ed6", pdu: {proto: "IS-IS L2 IIH", "Source ID": "0000.0000.0001", Area: "49.0001"}}
      - {from: r3, to: r1, label: "L2 IIH area 49.0002", color: "#1c7ed6", at: 1, pdu: {proto: "IS-IS L2 IIH", "Source ID": "0000.0000.0003", Area: "49.0002"}}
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

```play
zoom: next
say: >-
  What goes wrong with a duplicate System ID? Each router describes itself in a Link State PDU, an LSP,
  filed under an LSP ID built from its System ID. If two routers share a System ID, both originate LSPs with
  the exact same LSP ID. Each sees the other's LSP as a stale copy of its own, raises its sequence number,
  and floods again. The result is an endless sequence-number race, an LSP storm, and routes that flap
  across the domain.
mark: [(none), "LSP ID 0000.0000.0001.00-00", ["System ID 0000.0000.0001", "LSP ID 0000.0000.0001.00-00"], ["a stale copy of its own LSP", "raises its sequence number, floods again"], "an endless race: an LSP storm, routes flap"]
```

```mermaid
sequenceDiagram
  participant a as one router
  participant b as another router
  Note over a,b: System ID 0000.0000.0001
  a->>b: LSP ID 0000.0000.0001.00-00
  Note over b: a stale copy of its own LSP
  b->>a: raises its sequence number, floods again
  Note over a: a stale copy of its own LSP
  a->>b: raises its sequence number, floods again
  Note over a,b: an endless race: an LSP storm, routes flap
```

**What goes wrong with a duplicate System ID.** Each router describes itself in a Link State PDU (LSP), filed under an LSP ID built from its System ID. If two routers share a System ID, both originate LSPs with the exact same LSP ID. Each sees the other's LSP as a stale copy of its own, raises its sequence number, and floods again. The result is an endless sequence-number race (an "LSP storm") and routes that flap across the domain.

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

## Point-to-point adjacencies and the three-way handshake

Routers discover neighbors by sending **Intermediate System Hello (IIH)** PDUs out of every non-passive IS-IS interface. On a two-router link configured as `point-to-point`, both ends exchange **P2P IIH** frames (PDU Type 17).

**The problem.** The original ISO/IEC 10589 P2P Hellos carried no neighbor list. A fiber pair can break in only one direction: say `r1` still hears `r3`, but `r3` hears nothing from `r1`. Then `r1` declared its adjacency `Up` anyway, and sent user traffic straight into a dead fiber.

**The fix.** RFC 5303 added **Type-Length-Value (TLV) 240** (*Point-to-Point Three-Way Adjacency*) to every P2P Hello. A TLV is a labeled block of data inside a PDU. TLV 240 works like a two-way radio check: you don't start sending traffic until the far end reads your callsign back to you.

Here is the one-way fiber failure, first with the old two-way Hellos and then with TLV 240:

```play
show: next
say: >-
  Routers discover neighbors by sending Intermediate System Hellos, or IIHs, out of every non-passive IS-IS
  interface. On a two-router link configured as point-to-point, both ends exchange point-to-point IIHs,
  PDU Type 17. The original ISO standard's point-to-point Hellos carried no neighbor list. And a fiber pair can
  break in only one direction: here r1's Hellos are lost in the cut fiber, so r3 hears nothing from r1.
  r3's old Hellos still reach r1, but they carry no neighbor list, so r1 can't tell that r3 is deaf to it,
  and r1 declares the adjacency Up anyway. Then r1 sends user traffic straight into the dead fiber. The fix
  came in RFC 5303: TLV 240, the Point-to-Point Three-Way Adjacency TLV, in every point-to-point Hello. A
  TLV, short for Type-Length-Value, is a labeled block of data inside a PDU, and TLV 240 works like a
  two-way radio check: you don't start sending traffic until the far end reads your callsign back to you.
  With TLV 240, r3's Hello says State 2, Down, and lists no neighbor, so r1, which hears it, only moves to
  Initializing. r1 then waits for a Hello that echoes its own System ID. Since r3 never hears r1, that never
  comes, so r1 never goes Up, and never routes into the dead fiber.
card: [0, ~, ~, 1, 2, 3, 4, ~, ~, 5, ~]
mark: [(none), [r1, r3], (none), fiber cut, Up (wrong), ~, (none), ~, Initializing, (none), Initializing]
```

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

TLV 240 is a new field rather than a spare header bit because routers were already known to skip option codes they do not recognize (see the fold below).

<details class="deeper"><summary>Going deeper: why a new TLV, and not a spare bit</summary>

**Why a new TLV, and not a spare bit?** The NetWare Link Services Protocol, a variant of IS-IS, already had a similar handshake, and kept it in two reserved bits of the Hello's header. In theory that is safe, because routers are supposed to ignore reserved bits. The authors of RFC 5303 still called it risky: untested mechanisms like it had caused problems in other protocols. New option codes had already been shown to work, by integrated IS-IS itself ([RFC 5303 §2.1](https://www.rfc-editor.org/rfc/rfc5303.html#section-2.1)).

</details>

The handshake on a healthy link takes three Hellos. Follow the state byte, which counts down as
things get better:

```play
show: TLV 240 between r1 and r3
say: >-
  On a healthy link, the handshake takes three Hellos, and the state byte counts down as things get
  better. This is a real bring-up on the r1 to r3 link, captured on r1, starting with neither router
  hearing anyone. r3's first Hello carries a 5-byte TLV 240, with State 2, Down, and r3's circuit ID, but
  no neighbor fields, because r3 hears nobody yet. r1 hears r3, so it moves to Initializing and replies
  with State 1, and its TLV 240 is now 15 bytes long, listing r3's System ID and circuit ID. r3 is in Down,
  and it has just received a Hello saying Initializing, with its own System ID in it. What does r3 do?
card: [0, ~, 1, 2, ~, ~]
mark: [(none), "hears no one (2)", "Hello: down (2), no neighbor", ["Hello: init (1), I hear 0003", "init: hears r3 (1)"], ["Hello: init (1), I hear 0003", "init: hears r3 (1)"], ~]
think: 4
wait: 1
```

```play
show: TLV 240 between r1 and r3
say: >-
  It goes straight to Up: seeing its own System ID echoed back proves that r1 hears it, and RFC 5303 sends
  a router in Down that receives Initializing straight to Up. So r3 sends State 0, listing r1. Then r1 sees
  State Up in r3's Hello, with its own System ID listed as the neighbor, and goes Up too, so now both
  routers hear each other. The four Hellos took 16 milliseconds in all, and now both routers start syncing
  their databases.
card: [3, ~, 4, ~]
mark: ["Hello: up (0), I hear 0001", ["Hello: up (0), I hear 0001", "up: both hear (0)"], "Hello: up (0), I hear 0003", "up: both hear (0)"]
```

```show
title: TLV 240 between r1 and r3
text: A real bring-up on r1–r3, captured on r1. r1 had been sending Hellos for a while; then r3 started IS-IS.
simplifies: Only the Hellos that change a state, with their other TLVs left out; the four took 16 ms in all.
scene:
  type: ladder
  from: "isis-fundamentals-below-ip-three-way, capture on r1 e1-2, SR Linux 25.10.1"
  parties: [{r1: "r1 · 0000.0000.0001"}, {r3: "r3 · 0000.0000.0003"}]
start: {mark: {r1: {text: "hears no one (2)", tone: muted}, r3: {text: "hears no one (2)", tone: muted}}}
simulate:
  - caption: r3's first Hello has a 5-byte TLV 240, State 2 (Down) and r3's circuit ID, with no neighbor fields. It hears nobody yet.
    send: [{from: r3, to: r1, label: "Hello: down (2), no neighbor", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0003, TLV 240 length: 5 bytes, 3-way state: Down (2)}, tag: [3-way state]}]
  - caption: r1 hears r3, moves to Initializing and replies with State 1. Its TLV 240 is now 15 bytes, listing r3's System ID and circuit ID.
    send: [{from: r1, to: r3, label: "Hello: init (1), I hear 0003", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, TLV 240 length: 15 bytes, 3-way state: Initializing (1), Neighbor: 0000.0000.0003}, new: [3-way state, Neighbor], tag: [3-way state, Neighbor]}]
    mark: {r1: {text: "init: hears r3 (1)", tone: warn}}
  - caption: r3 sees its own System ID echoed back, which proves r1 hears it. A router in Down that receives Initializing goes straight to Up (RFC 5303), so r3 sends State 0, listing r1.
    send: [{from: r3, to: r1, label: "Hello: up (0), I hear 0001", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0003, TLV 240 length: 15 bytes, 3-way state: Up (0), Neighbor: 0000.0000.0001}, new: [3-way state, Neighbor], tag: [3-way state, Neighbor]}]
    mark: {r3: {text: "up: both hear (0)", tone: ok}}
  - caption: r1 sees Up with its own System ID and goes Up too. Now both routers start syncing their databases.
    send: [{from: r1, to: r3, label: "Hello: up (0), I hear 0003", pdu: {proto: IS-IS P2P IIH, Source ID: 0000.0000.0001, TLV 240 length: 15 bytes, 3-way state: Up (0), Neighbor: 0000.0000.0003}, new: [3-way state], tag: [3-way state]}]
    mark: {r1: {text: "up: both hear (0)", tone: ok}}
```

```quiz
question: "With TLV 240, r1 hears r3's Hellos but r3 never hears r1's. What state does r1 settle in?"
choices:
  - text: "Initializing: it hears r3, but r3's Hellos never echo r1's System ID"
    correct: true
    why: "Up needs proof that the far end hears you, which is your own System ID read back in its Hello. A one-way link never provides that."
  - text: "Up: r1 is receiving Hellos, so the link works"
    why: "That was the old behavior without TLV 240, and it sent traffic into dead fibers. Hearing a neighbor only proves one direction."
  - text: "Down: r1 can't hear anything from r3"
    why: "r1 can hear r3; it is r3 that can't hear r1. Hearing r3 moves r1 out of Down."
```

```play
zoom: next
say: >-
  Here is TLV 240 itself, laid out as in RFC 5303, after its type, 240, and its length. The State byte
  counts down as health improves: 2 is Down, 1 is Initializing, and 0 is Up. The Extended Local Circuit ID
  is the sender's own number for this link, so two parallel links between the same pair of routers never
  collide. The two neighbor fields echo back the remote router's System ID and circuit ID. They're left out
  while the sender is Down, which is why the TLV is shorter then.
mark: [[Type, Length], State, Extended Local Circuit ID, [Neighbor SysID, Neighbor Extended Local Circuit ID], [Neighbor SysID, Neighbor Extended Local Circuit ID, Length]]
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
  - {name: "Neighbor SysID", bits: 48, about: "Neighbor System ID: the neighbor's System ID, echoed back; left out while Down"}
  - {name: "Neighbor Extended Local Circuit ID", short: "Neighbor Circuit ID", bits: 32, about: "The neighbor's circuit number, echoed back"}
```

Two things in the figure are worth a second look. The **State** byte counts *down* as health improves: `2 = Down`, `1 = Initializing`, `0 = Up`. The **Extended Local Circuit ID** is the sender's own number for this link, so two parallel links between the same pair of routers never collide. The two neighbor fields echo back the remote router's System ID and circuit ID, and are left out while the sender is `Down`.

```play
zoom: next
say: >-
  The state diagram is the same handshake as a machine: each arrow is what a router does when a Hello with
  that state arrives. In Down, a Hello saying Down moves you to Initializing, and one saying Initializing,
  which echoes your System ID, moves you straight to Up. In Initializing, a Hello saying Initializing or Up
  takes you to Up. In Up, a Hello saying Down sends you back to Initializing. And in Up or Initializing,
  when the Holding Time expires, you go back to Down.
mark: [(none), [Down, Initializing, "receive State=Init (echoes our SysID)"], "receive State=Init or Up", [Up, Initializing], "Holding Time expires"]
```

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

The state diagram is the card above as a machine: each arrow is "what I do when a Hello with this state arrives".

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

The Extended Local Circuit ID is 32 bits because the old 8-bit circuit ID limited a router to 255
point-to-point interfaces ([RFC 5303 §1, §2.2](https://www.rfc-editor.org/rfc/rfc5303.html#section-2.2)). A router with RFC 5303 turned off
(FRR: `no isis three-way-handshake`) falls back to the two-way behavior of the old standard.

</details>

### Hello padding, MTU, and asymmetric timers

OSPF checks the Maximum Transmission Unit (MTU) by comparing a 2-byte number in its Database Description packets. IS-IS tests the physical link directly instead: it fills its Hellos with **Padding TLVs (TLV 8)** until they are full size. If a full-size Hello can't cross the link, no adjacency forms.

```play
zoom: next
say: >-
  Next, the link's size. OSPF checks the Maximum Transmission Unit, the MTU, by comparing a 2-byte number in
  its Database Description packets. IS-IS tests the physical link directly instead: it fills its Hellos
  with Padding TLVs, TLV 8, until they're full size. If a full-size Hello can't cross the link, no
  adjacency forms.
mark: [(none), [OSPF, compares a 2-byte number in its Database Description packets], [IS-IS, "fills its Hellos with Padding TLVs (TLV 8) until they are full size; if a full-size Hello can't cross the link, no adjacency forms"], ~]
```

| Protocol | How it checks the MTU |
|---|---|
| OSPF | compares a 2-byte number in its Database Description packets |
| IS-IS | fills its Hellos with Padding TLVs (TLV 8) until they are full size; if a full-size Hello can't cross the link, no adjacency forms |

How big is "full size"? ISO/IEC 10589 pads up to the larger of the interface MTU and the largest LSP the router may originate. It pads every LAN Hello (§8.4.1), but only the first point-to-point Hello (§8.2.3). RFC 3719 §6 recommends padding point-to-point Hellos until the adjacency is Up. FRR pads every Hello by default.

```play
zoom: next
say: >-
  How big is full size? The ISO standard pads up to the larger of the interface MTU and the largest LSP the router
  may originate. It pads every LAN Hello, but only the first point-to-point Hello. RFC 3719 recommends
  padding point-to-point Hellos until the adjacency is Up. And many implementations pad every Hello by
  default, FRR among them.
mark: [(none), [Full size, "the larger of the interface MTU and the largest LSP the router may originate"], [ISO/IEC 10589, "every LAN Hello, but only the first point-to-point Hello"], [RFC 3719 §6, point-to-point Hellos until the adjacency is Up], [FRR, "every Hello, by default"]]
```

| Who | Pads |
|---|---|
| Full size | the larger of the interface MTU and the largest LSP the router may originate |
| ISO/IEC 10589 | every LAN Hello, but only the first point-to-point Hello |
| RFC 3719 §6 | point-to-point Hellos until the adjacency is Up |
| FRR | every Hello, by default |

RFC 3719 asks for more than one padded Hello because many point-to-point links cannot tell the routers that a big frame was lost ([RFC 3719 §6](https://www.rfc-editor.org/rfc/rfc3719.html#section-6); see the fold below).

<details class="deeper"><summary>Going deeper: why one padded Hello stopped being enough</summary>

**Why one padded Hello stopped being enough.** The ISO standard assumed that the link layer underneath would notice a frame it couldn't deliver, disconnect, and tell both routers. With that help, a single full-size Hello was a fair test. By February 2004, RFC 3719 observed that point-to-point links often lacked that service, so the one big Hello could be dropped in silence. That is why it says to keep padding until the adjacency is Up ([RFC 3719 §6](https://www.rfc-editor.org/rfc/rfc3719.html#section-6)).

</details>

Here is how a padding mismatch looks. `r2` has a 9500-byte interface MTU and pads its Hellos to 9514 bytes on the wire. `r1`'s physical port MTU is only 9232 bytes, and `r1` sends small, unpadded Hellos. Step through what each router sees:

```play
show: next
say: >-
  Here's how a padding mismatch looks. r2 has a 9500-byte interface MTU and pads its Hellos to 9514 bytes on
  the wire, while r1's physical port MTU is only 9232 bytes, and r1 sends small, unpadded Hellos. r1 sends a
  small 53-byte Hello, which fits easily, so r2 hears r1 and moves to Initializing. r2 answers with a Hello
  padded to 9514 bytes, and r1's port drops it in hardware, before IS-IS ever sees it, and counts an
  ingress error. r1 never hears r2, so it never echoes r2's System ID, and r2 stays in Initializing
  forever. Initializing on one side, nothing on the other, and rising errors: that's the signature of an
  MTU or padding mismatch.
card: [0, ~, 1, 2, 3, ~]
mark: [(none), [r1, r2], Initializing, in-errors rising, Initializing, [Initializing, in-errors rising]]
```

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

One surprise for engineers coming from OSPF: **IS-IS Hello timers do not need to match**. Every IIH stamps the sender's own **Holding Time** (in seconds) in its header, and the receiver uses that number for that neighbor. Say `r1` sends Hellos every `9 s` with a `27 s` Holding Time, and `r2` every `3 s` with a `30 s` Holding Time. Then `r1` waits up to `30 s` for `r2`, `r2` waits up to `27 s` for `r1`, and both sides stay `Up`:

```play
show: next
say: >-
  One surprise for engineers coming from OSPF: IS-IS Hello timers don't need to match. Every IIH stamps the
  sender's own Holding Time, in seconds, and the receiver uses that number for that neighbor. Here r1, on
  SR Linux, sends Hellos every 9 seconds with a 27-second Holding Time, and r2, on FRR, every 3 seconds with
  a 30-second Holding Time. In this capture, r1 stamps 27 on its Hello at 0.65 seconds, and r2 stamps 30 on
  its Hello at 2.78 seconds. r2 sends again at 5.63 and 8.53 seconds, about every 3 seconds, while r1 sends
  nothing, and r2's timer for r1 keeps counting down from 27. r1's next Hello comes at 9.68 seconds, 9
  seconds after its last one, and resets r2's timer to 27 well before it runs out. r2 keeps its 3-second
  rhythm, at 14.23 and 17.10 seconds, while r1 stays quiet again. Then r1 sends at 18.73 seconds, and r2
  at 20.09. That's three Hellos from r2 for each one from r1, and the two routers never agreed on a timer,
  yet both stay Up: r1 waits up to 30 seconds for r2, and r2 waits up to 27 seconds for r1.
card: [0, ~, ~, 1, 2, 3, 4, 5, ~]
mark: [(none), ~, ["r1, hold 27 s", "r2, hold 30 s"], ["0.65 s · hold 27", "2.78 s · hold 30"], ["5.63 s", "8.53 s"], "9.68 s · hold 27", ["14.23 s", "17.10 s"], ["18.73 s · hold 27", "20.09 s"], ["r1, hold 27 s", "r2, hold 30 s"]]
```

```show
title: Different Hello timers, both sides Up
text: The first 21 s after r1 (SR Linux) and r2 (FRR) came Up, from a capture on r1's side of the link. Each cell is a Hello, at its time.
simplifies: Hellos only, timed from the moment both sides were Up; the LSPs and CSNPs in between are left out.
scene:
  type: lanes
  from: "isis-fundamentals-interop-padding-timers, capture on r1 e1-1 after Task 1"
  lanes: [{r1: "r1, hold 27 s"}, {r2: "r2, hold 30 s"}]
  slots: [{s0: "0–3 s"}, {s3: "3–6 s"}, {s6: "6–9 s"}, {s9: "9–12 s"}, {s12: "12–15 s"}, {s15: "15–18 s"}, {s18: "18–21 s"}]
simulate:
  - caption: Each Hello carries its sender's own Holding Time. r1 stamps 27 s on its Hello at 0.65 s, and r2 stamps 30 s on its Hello at 2.78 s. Each receiver times the other with the number it received.
    pins: {now: s0}
    mark: {r1.s0: {text: "0.65 s · hold 27", tone: info}, r2.s0: {text: "2.78 s · hold 30", tone: info}}
  - caption: r2 sends again at 5.63 s and 8.53 s, about every 3 s. r1 sends nothing in this time, and r2's timer for r1 keeps counting down from 27.
    pins: {now: s6}
    mark: {r2.s3: {text: 5.63 s, tone: info}, r2.s6: {text: 8.53 s, tone: info}, r1.s3: {text: "-", tone: muted}, r1.s6: {text: "-", tone: muted}}
  - caption: r1's next Hello comes at 9.68 s, 9 s after its last one, and resets r2's timer to 27 well before it runs out.
    pins: {now: s9}
    mark: {r1.s9: {text: "9.68 s · hold 27", tone: ok}, r2.s9: {text: 11.25 s, tone: info}}
  - caption: r2 keeps its 3 s rhythm, 14.23 s and 17.10 s, while r1 stays quiet again.
    pins: {now: s15}
    mark: {r2.s12: {text: 14.23 s, tone: info}, r2.s15: {text: 17.10 s, tone: info}, r1.s12: {text: "-", tone: muted}, r1.s15: {text: "-", tone: muted}}
  - caption: r1 at 18.73 s, r2 at 20.09 s. Three Hellos from r2 for each one from r1, and the two routers never agreed on a timer, yet both stay Up.
    pins: {now: s18}
    mark: {r1.s18: {text: "18.73 s · hold 27", tone: ok}, r2.s18: {text: 20.09 s, tone: info}}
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

```play
zoom: next
say: >-
  So what must match for a point-to-point adjacency to form? Both ends must agree on the circuit type,
  point-to-point: a point-to-point Hello to 09:00:2b:00:00:05 and a LAN Hello to 01:80:c2:00:00:15 never
  work together. They need at least one common level, Level 1 with Level 1, or Level 2 with Level 2. For
  Level 1, they must share at least one Area ID, which Level 2 doesn't require. If authentication is
  enabled, both ends must use the same algorithm and key. And padded Hellos must physically fit through the
  far end's receive MTU.
mark: [(none), [Circuit type, "both ends agree on point-to-point: a P2P Hello to 09:00:2b:00:00:05 and a LAN Hello to 01:80:c2:00:00:15 never interoperate"], [Level, "at least one common level (L1 with L1, or L2 with L2)"], [Area Address, at least one shared Area ID for Level 1 (not required for Level 2)], [Authentication, "if enabled, the same algorithm and key at both ends"], [Link MTU / padding, padded Hellos must physically fit through the far end's receive MTU]]
```

| Must match | What it means |
|---|---|
| **Circuit type** | both ends agree on `point-to-point`: a P2P Hello to `09:00:2b:00:00:05` and a LAN Hello to `01:80:c2:00:00:15` never interoperate |
| **Level** | at least one common level (L1 with L1, or L2 with L2) |
| **Area Address** | at least one shared Area ID for Level 1 (not required for Level 2) |
| **Authentication** | if enabled, the same algorithm and key at both ends |
| **Link MTU / padding** | padded Hellos must physically fit through the far end's receive MTU |

## LSPs, TLVs, and the Link-State Database

Once an adjacency reaches `Up`, IS-IS does not hold it back in `ExStart` or `Loading` like OSPF. The adjacency is `Up` at once, and both routers synchronize their **Link-State Database (LSDB)** using three PDU types:

```play
zoom: next
say: >-
  Once an adjacency reaches Up, IS-IS doesn't hold it back in states like OSPF's ExStart or Loading. The
  adjacency is Up at once, and both routers synchronize their Link-State Database, the LSDB, using three
  PDU types. An LSP is a router's self-description: its neighbors, link costs, and attached IP prefixes. A
  Complete Sequence Numbers PDU, or CSNP, is a full table of contents: the header of every LSP in the
  sender's LSDB, with its LSP ID, sequence number, remaining lifetime and checksum. And a Partial Sequence
  Numbers PDU, or PSNP, is a short list of specific LSP headers, used either to request missing or newer
  LSPs, or to acknowledge received LSPs on a point-to-point link.
mark: [(none), PDU, [LSP, "a router's self-description: its neighbors, link costs, and attached IP prefixes"], [Complete Sequence Numbers PDU (CSNP), "a full table of contents: the header (LSP ID, Sequence Number, Remaining Lifetime, Checksum) of every LSP in the sender's LSDB"], [Partial Sequence Numbers PDU (PSNP), "a short list of specific LSP headers, to request missing or newer LSPs, or to acknowledge received LSPs on a P2P link"]]
```

| PDU | What it is |
|---|---|
| **LSP** | a router's self-description: its neighbors, link costs, and attached IP prefixes |
| **Complete Sequence Numbers PDU (CSNP)** | a full table of contents: the header `(LSP ID, Sequence Number, Remaining Lifetime, Checksum)` of every LSP in the sender's LSDB |
| **Partial Sequence Numbers PDU (PSNP)** | a short list of specific LSP headers, to **request** missing or newer LSPs, or to **acknowledge** received LSPs on a P2P link |

Every LSP is identified by a 3-part **LSP ID**, written `<System-ID>.<Pseudonode-ID>-<Fragment-Number>`. A router's own first LSP is always `.00-00`: for example `0000.0000.0001.00-00`, shown as `r1.00-00` once the router's hostname is known. Non-zero pseudonode IDs (like `r2.97-00`) belong to broadcast LANs. Non-zero fragment numbers (`.00-01`, `.00-02`) appear only if a router has more TLVs than fit in one LSP.

```play
zoom: next
say: >-
  Every LSP is identified by a 3-part LSP ID: the System ID, a pseudonode ID, and a fragment number. A
  router's own first LSP is always dot 00 dash 00, for example 0000.0000.0001.00-00, shown as r1.00-00 once
  the router's hostname is known. A non-zero pseudonode ID, like r2.97-00, belongs to a broadcast LAN. And
  non-zero fragment numbers, like r1.00-01, appear only if a router has more TLVs than fit in one LSP.
mark: [[System ID, Pseudonode ID, Fragment number], ["0000.0000.0001.00-00 (r1.00-00)", "0000.0000.0001, shown as r1", "00: the router's own LSP", "00: its first fragment"], ["r2.97-00", r2, "97: a broadcast LAN", "00, first fragment"], ["r1.00-01", "r1, again", "00, its own LSP", "01: more TLVs than fit in one LSP"]]
```

| LSP ID | System ID | Pseudonode ID | Fragment number |
|---|---|---|---|
| `0000.0000.0001.00-00` (`r1.00-00`) | 0000.0000.0001, shown as r1 | 00: the router's own LSP | 00: its first fragment |
| `r2.97-00` | r2 | 97: a broadcast LAN | 00, first fragment |
| `r1.00-01` | r1, again | 00, its own LSP | 01: more TLVs than fit in one LSP |

```play
zoom: next
say: >-
  Here is the LSP's header. After the 8-byte common header and the PDU length comes the Remaining
  Lifetime, the seconds until this LSP expires, counting down. Then the LSP ID's three parts: the System ID
  of the router that originated it, the pseudonode ID, and the LSP number, its fragment. Next, the 32-bit
  Sequence Number rises with every new version of this LSP, and the higher one wins. The checksum is a
  Fletcher checksum over the LSP, used to detect corruption. And the last byte holds flags: the Attached
  bits, the Overload bit, and the level of the router that sent it.
mark: [[Common Header, PDU Length], Remaining Lifetime, [System ID, Pseudonode ID, LSP Number], Sequence Number, Checksum, [ATT, a, b]]
```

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
  - {name: "ATT", bits: 4, about: "Attached bits for the error, expense, delay and default metrics; IP routers use only the default one: this router reaches other areas through Level 2"}
  - {name: "LSP Database Overload", short: "OL", bits: 1, about: "Overload: other routers must not send transit traffic through this router"}
  - {name: "IS Type", bits: 2, about: "Level of the originating router: 1 means Level 1, 3 means Level 2"}
```

Four header fields govern every LSP's lifecycle:

```play
zoom: same
say: >-
  Four header fields govern every LSP's life. The Sequence Number starts at 1, and goes up by 1 whenever
  the router originates a newer version: higher always wins. The Remaining Lifetime counts down in
  seconds, from 1200 by default, toward 0, the opposite of OSPF's age counter, which counts up, and the
  originator refreshes its LSP long before it hits zero. The checksum verifies the LSP body, and a copy
  flooded with Remaining Lifetime 0 and its TLVs stripped is a purge, which means delete this LSP
  everywhere. And the flags byte carries the Attached bit, for borders between Level 1 and Level 2, and
  the Overload bit, to drain transit traffic.
mark: [(none), Sequence Number, Remaining Lifetime, [Checksum, Remaining Lifetime], [ATT, a]]
```
- **Sequence Number (32-bit):** starts at `0x00000001` and increments by 1 whenever the router originates a newer version. Higher always wins.
- **Remaining Lifetime (16-bit):** counts **down** in seconds (default `1200 s`) toward `0` — the opposite of OSPF's age counter, which counts up. The originator refreshes its LSP long before it hits zero.
- **Checksum (16-bit Fletcher checksum):** verifies integrity across the LSP body. A copy flooded with `Remaining Lifetime = 0` and its TLVs stripped is a **purge**: "delete this LSP everywhere" (ISO/IEC 10589 §7.3.16.4).
- **Flags byte (`P | ATT | OL | IS Type`):** carries the **Attached (ATT)** bit (for L1/L2 borders) and the **Overload (OL)** bit (to drain transit traffic).

### Why the sequence number only ever goes up

"Higher always wins" sounds too obvious to need saying. It was learned the hard way. The OSPF
lesson on LSAs (`ospf-reading-lsas-lsdb-and-spf`) tells the
ARPANET outage of 27 October 1980 in full. In short: the ARPANET's packet switches, Interface Message
Processors (IMPs), flooded routing updates with a **6-bit** sequence number compared around a circle.
A faulty IMP dropped bits, and three copies of one update, numbered 8, 40 and 44, each counted as newer
than another. They flooded round and round, and the network was unusable for several hours (RFC 789).

Digital's IS-IS designers described the ARPANET's flooding as unstable in rare circumstances and
built a self-stabilizing one instead. Here, that shows as **a 32-bit sequence number compared in a
straight line: higher always wins, and the counter never wraps around**. Three copies can never each
beat another, and a stale copy is always overwritten by the newer one, as the details below show.

```play
show: next
say: >-
  Higher always wins sounds too obvious to need saying, but it was learned the hard way. In October 1980, the
  ARPANET's packet switches flooded routing updates with a six-bit sequence number, compared around a circle.
  A faulty switch dropped bits, and three copies of one update ended up loose in the network, numbered 8, 40
  and 44. On the circle, 44 is newer than 40, and 40 is newer than 8. And 8 is newer than 44, so the copies
  replaced each other in a loop that never ended. The network was unusable for several hours. IS-IS's
  designers built a self-stabilizing flooding instead: a 32-bit sequence number compared in a straight line,
  so higher always wins, and the counter never wraps around. Three copies can never each beat another.
card: [0, ~, 1, 2, 3, ~, 4, ~]
mark: [(none), ~, [IMP A, IMP B, IMP C], ["44 vs 40", "44", "40 vs 8", "40"], ["8 vs 44", "8", "44", loop], ~, ["44 (IS-IS: 44)", "40 (IS-IS: 40)", "8 (IS-IS: 44)", "44 kept"], ~]
```

```show
title: Three copies that each beat another
text: The 1980 ARPANET rule, on three of its packet switches, then the same three numbers under IS-IS's rule.
simplifies: Three switches stand for the whole ARPANET; the real copies circulated among all of them for hours, and the faulty switch that corrupted the bits is not shown.
stage:
  nodes:
    a: {at: [60, 40], label: IMP A}
    b: {at: [400, 40], label: IMP B}
    c: {at: [230, 230], label: IMP C}
  links: [a-b, b-c, c-a]
tables:
  "Which copy is newer?":
    columns: [pair, "6-bit circle (1980)"]
    rows:
      - [44 vs 40, "-"]
      - [40 vs 8, "-"]
      - [8 vs 44, "-"]
simulate:
  - caption: Three copies of one update are loose in the network, the same except for their sequence numbers, 8, 40 and 44, after dropped bits changed them.
    send:
      - {from: a, to: b, label: "seq 8", color: "#1c7ed6"}
      - {from: b, to: c, label: "seq 40", color: "#1c7ed6", at: 0.4}
      - {from: c, to: a, label: "seq 44", color: "#1c7ed6", at: 0.8}
  - caption: On the circle of 64, 44 is newer than 40, and 40 is newer than 8, because each is ahead by at most half the circle. The IMP holding the older copy replaces it and floods the new one.
    send:
      - {from: c, to: b, label: "seq 44 replaces 40", color: "#e8590c"}
      - {from: b, to: a, label: "seq 40 replaces 8", color: "#e8590c", at: 0.6}
    tables: {"Which copy is newer?": {set: [[44 vs 40, "44"], [40 vs 8, "40"]]}}
  - caption: And 8 is newer than 44, because 8 is ahead of 44 the short way round, past 63. So the copies replace each other in a loop that never ends.
    send:
      - {from: a, to: c, label: "seq 8 replaces 44", color: "#c92a2a"}
    tables: {"Which copy is newer?": {set: [[8 vs 44, "8"]]}}
    ports: {a:c: {text: loop, tone: bad}, c:a: {text: loop, tone: bad}}
  - caption: The network was unusable for several hours in 1980. IS-IS compares its 32-bit numbers in a straight line, so 44 beats 40 and 8 both, every IMP keeps 44, and the flooding stops.
    tables: {"Which copy is newer?": {set: [[44 vs 40, "44 (IS-IS: 44)"], [40 vs 8, "40 (IS-IS: 40)"], [8 vs 44, "8 (IS-IS: 44)"]]}}
    ports: {a:c: {text: 44 kept, tone: ok}, c:a: {text: 44 kept, tone: ok}}
```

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
the duplicate System ID fight above, or a copy from before a reboot that is still in the network.
The router jumps its sequence number past the stranger and re-floods.

Sequence numbers are 32 bits;
at 0xFFFFFFFF ISO 10589 §7.3.16.1 makes the router disable its IS-IS routing for at least MaxAge plus ZeroAgeLifetime (1200 + 60 s) so every old copy expires, then start again at 1. At one refresh every 15 minutes that
takes over 100,000 years; a router can only get there if someone floods forged LSPs at it.

The two defaults that set the rhythm: **MaxAge** 1200 s (the starting Remaining Lifetime) and
**maxLSPGenerationInterval** 900 s (the refresh period). The refresh must be comfortably shorter
than the lifetime. FRR sets them with `max-lsp-lifetime` and `lsp-refresh-interval`.

</details>

Here is part of one LSP's life in a real run, seen from r2, which only ever receives it:

```play
show: next
say: >-
  Here is part of one LSP's life in a real run, seen from r2, which only ever receives it. r2 holds
  version 7 of r1's LSP, with 1133 seconds left, and counts it down on its own clock. Almost two minutes
  later, it's still the same version, now at 1024 seconds: only the owner, r1, can reset the clock. Then r1
  floods a new version, 8, with a fresh 1200 seconds, and since the higher sequence number wins, r2 replaces
  its copy. Next, Task 1 of the lab raises r1's lifetime to 3600 seconds, and right after it's committed,
  r1 floods version 1, with lifetime 3600: it has started its numbering over. r2 still holds version 8, the
  higher number, so it keeps that, and sends it back to r1, with 1128 seconds left. r1 sees a copy of its
  own LSP that's newer than its own, so it jumps past it: 19 milliseconds later it floods version 9, and 4
  seconds later version 10, both with lifetime 3600. About a minute after Task 1, r2's copy reads 3541
  seconds, counting down from the new lifetime. With a refresh interval of 1800, r1 will flood the next
  version long before it runs out.
card: [0, 1, 2, 3, 4, ~, 5, 6, ~]
mark: [(none), ["0x00000007", "1133 s"], ["0x00000007", "1024 s"], ["0x00000008", "1200 s (as sent)"], "r1 sends 1, r2 keeps 8", ["r1 sends 1, r2 keeps 8", "1128 s (r2 sends)"], ["0x0000000a", "3600 s (as sent)"], "3541 s", ~]
```

```show
title: The life of r1.00-00
text: r2's copy of r1's LSP in a throwaway run of isis-operations-convergence-lsp-lifetime-poi. r1 runs SR Linux with lifetime 1200 s until Task 1 raises it to 3600 s.
simplifies: Readings of r2's show isis database, and the versions r1 and r2 sent from a capture on their link. Only r1's LSP is shown. The purge at the end of an LSP's life is in the reading lesson on operations.
scene:
  type: lanes
  from: "isis-operations-convergence-lsp-lifetime-poi, throwaway run, FRR 10.4.1 and SR Linux 25.10.1"
  lanes: [{seq: "sequence"}, {hold: "time left on r2"}]
  slots: [{a: "+0 s"}, {b: "+112 s"}, {c: "+121 s"}, {d: "+193 s"}, {e: "+197 s"}, {f: "+251 s"}]
simulate:
  - caption: r2 holds version 0x00000007 of r1's LSP with 1133 s left, and counts it down on its own clock.
    pins: {now: a}
    mark: {seq.a: {text: "0x00000007", tone: info}, hold.a: {text: "1133 s", tone: ok}}
  - caption: Almost two minutes later, still the same version, now at 1024 s. Only the owner, r1, can reset the clock.
    pins: {now: b}
    mark: {seq.b: {text: "0x00000007", tone: muted}, hold.b: {text: "1024 s", tone: warn}}
  - caption: r1 floods a new version, 0x00000008, with a fresh 1200 s. The higher sequence number wins, so r2 replaces its copy.
    pins: {now: c}
    mark: {seq.c: {text: "0x00000008", tone: ok}, hold.c: {text: "1200 s (as sent)", tone: ok}}
  - caption: Right after Task 1 is committed, r1 floods version 0x00000001 with lifetime 3600; it has started its numbering over. r2 still holds 0x00000008, the higher number, so it keeps that and sends it back to r1 (1128 s left).
    pins: {now: d}
    mark: {seq.d: {text: "r1 sends 1, r2 keeps 8", tone: warn}, hold.d: {text: "1128 s (r2 sends)", tone: warn}}
  - caption: r1 sees a copy of its own LSP that is newer than its own, so it jumps past it. 19 ms later it floods 0x00000009, and 4 s later 0x0000000a, both with lifetime 3600.
    pins: {now: e}
    mark: {seq.e: {text: "0x0000000a", tone: ok}, hold.e: {text: "3600 s (as sent)", tone: ok}}
  - caption: About a minute after Task 1 r2's copy reads 3541 s, counting down from the new lifetime. With refresh 1800, r1 will flood the next version long before it runs out.
    pins: {now: f}
    mark: {seq.f: {text: "0x0000000a", tone: muted}, hold.f: {text: "3541 s", tone: ok}}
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

Inside the LSP body, every piece of information is a **TLV** block: a 1-byte Type code, a 1-byte Length (0–255 bytes), and the Value. A router that meets a TLV Type it does not understand skips forward by `Length` bytes and keeps reading. That simple rule is why IS-IS absorbed wide metrics, IPv6, Multi-Topology and Segment Routing without a protocol rewrite.

```play
zoom: next
say: >-
  Inside the LSP body, every piece of information is a TLV block: a 1-byte Type code, a 1-byte Length, from
  0 to 255 bytes, and the Value. A router that meets a TLV type it doesn't understand skips forward by
  Length bytes, and keeps reading. That simple rule is why IS-IS absorbed wide metrics, IPv6,
  Multi-Topology and Segment Routing without a protocol rewrite.
mark: [[Type, Length, Value], Length, (none)]
```

```figure
type: header
title: "One TLV block"
fields:
  - {name: "Type", bits: 8, about: "Which kind of information follows"}
  - {name: "Length", bits: 8, about: "Bytes of Value that follow, 0 to 255; a router skips that many when it doesn't know the Type"}
  - {name: "Value", bytes: "0-255", about: "The information itself"}
```

```play
zoom: next
say: >-
  Here are the TLVs you'll meet first. TLV 1, Area Addresses, carries the router's configured Area IDs.
  TLV 22 lists adjacent neighbors' System IDs, with 24-bit outbound link
  metrics. TLV 129, Protocols Supported, lists the NLPIDs the router supports, one for IPv4 and one for
  IPv6. TLV 132 holds the local IPv4 addresses on IS-IS interfaces. TLV 135, Extended IP Reachability,
  carries attached IPv4 prefixes, with 32-bit metrics. And TLV 137, Dynamic Hostname, carries a
  human-readable router name, like r1, for show output.
mark: [(none), ["1", Area Addresses, RFC 1195 §5.1, "The router's configured Area IDs (49.0001)"], ["22", Extended IS Reachability, RFC 5305 §3, "Adjacent neighbor System IDs + 24-bit outbound link metrics"], ["129", Protocols Supported, RFC 1195 §5.3.1, "Supported NLPIDs (0xcc = IPv4, 0x8e = IPv6)"], ["132", IPv4 Interface Address, RFC 1195 §5.3.2, "Local IPv4 addresses on IS-IS interfaces"], ["135", Extended IP Reachability, RFC 5305 §4, "Attached IPv4 prefixes + 32-bit metrics + Up/Down bit"], ["137", Dynamic Hostname, RFC 5301 §3, "Human-readable router name (r1) for display in show output"]]
```

| TLV | Name | RFC | What it carries |
|---|---|---|---|
| **1** | Area Addresses | RFC 1195 §5.1 | The router's configured Area IDs (`49.0001`) |
| **22** | Extended IS Reachability | RFC 5305 §3 | Adjacent neighbor System IDs + 24-bit outbound link metrics |
| **129** | Protocols Supported | RFC 1195 §5.3.1 | Supported NLPIDs (`0xcc` = IPv4, `0x8e` = IPv6) |
| **132** | IPv4 Interface Address | RFC 1195 §5.3.2 | Local IPv4 addresses on IS-IS interfaces |
| **135** | Extended IP Reachability | RFC 5305 §4 | Attached IPv4 prefixes + 32-bit metrics + Up/Down bit |
| **137** | Dynamic Hostname | RFC 5301 §3 | Human-readable router name (`r1`) for display in `show` output |

**Why routers announce their own names.** Before TLV 137, operators kept a table of router names and System IDs by hand, on every router, and one new router meant editing them all. The Domain Name System (DNS) was another option, but it might be slow or unreachable just when the network is in trouble. So TLV 137 carries the name in the LSP, something the protocol already floods to every router ([RFC 5301 §1–§2](https://www.rfc-editor.org/rfc/rfc5301.html#section-1)).

<details class="deeper"><summary>Going deeper: where TLV 137 came from</summary>

**Router names in LSPs.** In February 2000 Naiming Shen and Henk Smit published [RFC 2763](https://www.rfc-editor.org/rfc/rfc2763.html), which first defined TLV 137.

</details>

## Reliable flooding on point-to-point links

How do two P2P neighbors guarantee their LSDBs stay identical?

```play
zoom: next
say: >-
  How do two point-to-point neighbors guarantee that their LSDBs stay identical? It takes three stages.
  First, the initial sync: when a point-to-point link comes Up, both routers send a CSNP listing every LSP
  they hold. Each side compares the peer's CSNP against its own LSDB, and if it's missing an LSP or holds an
  older sequence number, it sends a PSNP requesting it. Second, ongoing flooding: whenever a router
  originates or receives a newer LSP, it floods that LSP out every other adjacency, and marks it on a
  retransmission list for each point-to-point neighbor. Third, explicit acknowledgment: when the neighbor
  receives the LSP, it stores it and sends back a PSNP holding the LSP's header as a receipt. The sender
  clears the retransmission flag once that PSNP arrives, and if none arrives within the retransmission
  interval, 5 seconds by default, it resends the LSP.
mark: [(none), ~, ["Adjacency reaches Up", "L2 CSNP (my full LSP table of contents)"], "L2 PSNP (request missing/newer LSPs)", "L2 LSP r2.00-00 (Seq 0x00000003)", "L2 PSNP (Ack r2.00-00 Seq 0x00000003)", ~]
```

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
3. **Explicit acknowledgment:** When a P2P neighbor receives the LSP, it stores it and sends back a **PSNP** holding the LSP's header as a receipt. The sender clears the retransmission flag once that PSNP arrives. If no PSNP arrives within the retransmission interval (default `5 s`), it resends the LSP.

<details class="deeper"><summary>Going deeper: the two flags that drive flooding</summary>

Inside each router, flooding is two flags per LSP per interface (ISO/IEC 10589 §7.3.15):

- **`SRM`** (Send Routing Message, the standard spells it "Routeing"): "send this LSP out of this
  interface". Set when a newer LSP arrives on every interface *except* the one it came in on, and
  set again when an acknowledgment doesn't come back in time.
- **`SSN`** (Send Sequence Numbers): "acknowledge or request this LSP on this interface". Each PSNP
  interval (FRR default 2 s) the router gathers every LSP with `SSN` set into one PSNP, so one PSNP
  often acknowledges many LSPs.

On a point-to-point link `SRM` stays set until a PSNP or a CSNP covering that LSP comes back; the LSP is
resent every minimumLSPTransmissionInterval (default 5 s). On a broadcast LAN `SRM` is cleared as soon
as the LSP is sent once. There are no per-LSP acknowledgments; instead the periodic CSNP from the
Designated Intermediate System (DIS, see `isis-reading-broadcast-dis`) catches anything lost.

The CSNP when a point-to-point adjacency comes up is the cheap way to resync: only headers cross the
link, and each side requests just what it lacks. FRR also keeps sending CSNPs on point-to-point
links every `csnp-interval` (default 10 s) as a safety net; the standard doesn't require that.

</details>

Watch all three stages on the r1–r2 link:

```play
show: next
say: >-
  Now watch all three stages on the r1 to r2 link, captured on r1's side, as r2, running FRR, joins r1,
  running SR Linux, which already holds r1's and r3's LSPs. As the adjacency comes Up, each router sends a
  CSNP listing every LSP header it holds. r2 lists only its own, and r1 lists r1 at sequence 3 and r3 at
  sequence 2. Each sees LSPs that the other lacks, and floods them at once: r1 sends its own LSP, and r2
  sends its own, within a millisecond. Now r1 holds all three maps. At 0.1 seconds, r1 also floods r3's
  LSP, which r2 was missing, and at 0.2 seconds it floods a new version of its own, sequence 4, because it
  now has r2 as a neighbor to list. Now r2 holds all three maps too. Each acknowledges what it received
  with a PSNP. On a point-to-point link, every LSP is acknowledged this way, and until the PSNP arrives,
  the sender keeps the LSP on its retransmission list, and would send it again. About 8 seconds after Up,
  both routers' periodic CSNPs list the same three LSPs at the same sequence numbers. The databases match.
card: [0, 1, ~, 2, ~, 3, ~, 4, ~, 5, ~]
mark: [["maps: r1 3, r3 2", "maps: r2 seq 1"], ["what I hold (CSNP): r2 seq 1", "what I hold (CSNP): r1 3, r3 2"], ~, ["r1's map (LSP r1.00-00 seq 3)", "r2's map (LSP r2.00-00 seq 1)"], "maps: r1, r2, r3", ["r3's map (LSP r3.00-00 seq 2)", "r1's new map (LSP r1.00-00 seq 4)"], "maps: r1, r2, r3", ["got it (PSNP ack): r1 4, r3 2", "got it (PSNP ack): r2 seq 1"], ~, "what I hold (CSNP): r1 4, r2 1, r3 2", ~]
```

```show
title: Sync, flood and acknowledge on r1–r2
text: r2 (FRR) joins r1 (SR Linux), which already holds r1's and r3's LSPs. Captured on r1's side of the link.
simplifies: Hellos are left out after Up; each PDU shows only its LSP entries. Times are from the capture, counted from Up.
scene:
  type: ladder
  from: "isis-fundamentals-interop-padding-timers, capture on r1 e1-1 during Task 1"
  parties: [{r1: "r1 (SR Linux)"}, {r2: "r2 (FRR)"}]
start: {mark: {r1: {text: "maps: r1 3, r3 2", tone: info}, r2: {text: "maps: r2 seq 1", tone: info}}}
simulate:
  - caption: As the adjacency comes Up, each router sends a CSNP listing every LSP header it holds. r2 lists only its own; r1 lists r1 at sequence 3 and r3 at sequence 2.
    send:
      - {from: r2, to: r1, label: "what I hold (CSNP): r2 seq 1", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, Entries: r2.00-00 seq 1}}
      - {from: r1, to: r2, label: "what I hold (CSNP): r1 3, r3 2", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0001.00, Entries: "r1 seq 3, r3 seq 2"}}
  - caption: Each sees LSPs the other lacks and floods them at once. r1 sends its own LSP and r2 sends its own, within a millisecond.
    send:
      - {from: r1, to: r2, label: "r1's map (LSP r1.00-00 seq 3)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0001.00-00, Sequence: "0x00000003"}}
      - {from: r2, to: r1, label: "r2's map (LSP r2.00-00 seq 1)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0002.00-00, Sequence: "0x00000001"}}
    mark: {r1: {text: "maps: r1, r2, r3", tone: ok}}
  - caption: At 0.1 s r1 also floods r3's LSP, which r2 was missing. At 0.2 s r1 floods a new version of its own, sequence 4, because it now has r2 as a neighbor to list.
    send:
      - {from: r1, to: r2, label: "r3's map (LSP r3.00-00 seq 2)", pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0003.00-00, Sequence: "0x00000002"}}
      - {from: r1, to: r2, label: "r1's new map (LSP r1.00-00 seq 4)", at: 1, pdu: {proto: IS-IS L2 LSP, LSP ID: 0000.0000.0001.00-00, Sequence: "0x00000004", IS Neighbor: "r3 m10, r2 m10"}, new: [Sequence, IS Neighbor]}
    mark: {r2: {text: "maps: r1, r2, r3", tone: ok}}
  - caption: Each acknowledges what it received with a PSNP. On a point-to-point link every LSP is acknowledged this way; until the PSNP arrives, the sender keeps the LSP on its retransmission list and would send it again.
    send:
      - {from: r2, to: r1, label: "got it (PSNP ack): r1 4, r3 2", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0002.00, Acknowledges: "r1 seq 4, r3 seq 2"}}
      - {from: r1, to: r2, label: "got it (PSNP ack): r2 seq 1", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001.00, Acknowledges: r2.00-00 seq 1}}
  - caption: About 8 s after Up, both routers' periodic CSNPs list the same three LSPs at the same sequence numbers. The databases match.
    send:
      - {from: r1, to: r2, label: "what I hold (CSNP): r1 4, r2 1, r3 2", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0001.00, Entries: "r1 seq 4, r2 seq 1, r3 seq 2"}}
      - {from: r2, to: r1, label: "what I hold (CSNP): r1 4, r2 1, r3 2", pdu: {proto: IS-IS L2 CSNP, Source ID: 0000.0000.0002.00, Entries: "r1 seq 4, r2 seq 1, r3 seq 2"}}
```

```quiz
question: "On a point-to-point link, r2 floods an LSP to r1 but gets no PSNP back. What does r2 do?"
choices:
  - text: "Resends the LSP after the retransmission interval, until a PSNP acknowledges it"
    correct: true
    why: "On point-to-point links every LSP is acknowledged explicitly with a PSNP. Until it arrives, the LSP stays on r2's retransmission list for r1."
  - text: "Waits for the next CSNP from r1 to see whether it arrived"
    why: "That's how a broadcast LAN works, where periodic CSNPs from the Designated Intermediate System (DIS) replace per-LSP acknowledgments. On point-to-point links, acknowledgments are explicit."
  - text: "Tears the adjacency down"
    why: "A lost acknowledgment is normal and is fixed by resending. Only the Holding Time running out brings an adjacency down."
```

## Wide metrics and Dijkstra's SPF

The original ISO/IEC 10589 gave each link a **6-bit narrow metric** (`1–63`) and capped the total path cost at `1023`. A modern network mixes 1G, 10G, 100G and 400G links, and 63 steps cannot express the speed ratios between them. Narrow TLVs also cannot carry Traffic Engineering or Segment Routing sub-TLVs.

**RFC 5305** introduced **wide metrics**:
- **TLV 22** (*Extended IS Reachability*) expands link metrics to **24 bits** (`0` to `16,777,215`). The top value, `16,777,215` (2²⁴−1), is reserved. A link advertised with it is left out of normal SPF (RFC 5305 §3): it stays visible to traffic engineering but carries no ordinary traffic.
- **TLV 135** (*Extended IP Reachability*) expands prefix metrics to **32 bits** and reserves a bit for L2→L1 loop prevention.

```play
zoom: next
say: >-
  The original ISO standard gave each link a 6-bit narrow metric, from 1 to 63, and capped the total path cost
  at 1023. A modern network mixes 1G, 10G, 100G and 400G links, and 63 steps can't express the speed
  ratios between them. Narrow TLVs also can't carry Traffic Engineering or Segment Routing sub-TLVs. So RFC
  5305 introduced wide metrics. TLV 22 expands link metrics to 24 bits, from 0
  to 16,777,215. That top value is reserved: a link advertised with it is left out of normal SPF, so it
  stays visible to traffic engineering, but carries no ordinary traffic. And TLV 135, Extended IP
  Reachability, expands prefix metrics to 32 bits, and reserves a bit for Level 2 to Level 1 loop
  prevention.
mark: [[Narrow (ISO/IEC 10589), 6 bits per link, "1–63 per link, path total capped at 1023; no Traffic Engineering or Segment Routing sub-TLVs"], ~, ~, (none), ["Wide link metric: TLV 22 (RFC 5305)", 24 bits, "0 to 16,777,215; the top value is reserved: left out of normal SPF"], ~, ["Wide prefix metric: TLV 135 (RFC 5305)", 32 bits, "plus a bit reserved for L2→L1 loop prevention"]]
```

| Metric | Size | Range and limits |
|---|---|---|
| Narrow (ISO/IEC 10589) | 6 bits per link | `1–63` per link, path total capped at `1023`; no Traffic Engineering or Segment Routing sub-TLVs |
| Wide link metric: TLV 22 (RFC 5305) | 24 bits | `0` to `16,777,215`; the top value is reserved: left out of normal SPF |
| Wide prefix metric: TLV 135 (RFC 5305) | 32 bits | plus a bit reserved for L2→L1 loop prevention |

The two sizes are deliberate: a link gets 24 bits and a prefix 32, so the cost of a route inside one area is very unlikely to be cut off when it is advertised to another ([RFC 5305 §1, §3](https://www.rfc-editor.org/rfc/rfc5305.html#section-1)).

<details class="deeper"><summary>Going deeper: a bigger metric was not the main goal</summary>

**A bigger metric was not the main goal.** Henk Smit and Tony Li first published the wide TLVs in June 2004, as RFC 3784, to carry the link details that traffic engineering needs. A larger metric range and a better way to encode prefixes were secondary goals ([RFC 5305 §1](https://www.rfc-editor.org/rfc/rfc5305.html#section-1)).


</details>

Every router runs **Dijkstra's SPF** algorithm on its own over the shared LSDB:
1. Place itself at the root of the tree with cost `0`.
2. Build the router-to-router graph using **TLV 22** edges. Crucially, each router advertises only its **outbound** link metric, so SPF sums outbound metrics in the direction traffic travels.
3. Hang **TLV 135** IPv4 prefixes as leaves off each router vertex, adding the leaf's prefix metric to the vertex's path cost.

```play
zoom: next
say: >-
  Every router runs Dijkstra's SPF algorithm on its own, over the shared LSDB. First, it places itself at
  the root of the tree, with cost 0. Second, it builds the router-to-router graph from TLV 22 edges.
  Crucially, each router advertises only its outbound link metric, so SPF sums outbound metrics in the
  direction traffic travels. Third, it hangs the TLV 135 IPv4 prefixes as leaves off each router, adding
  the leaf's prefix metric to that router's path cost.
mark: [(none), "Step 1: itself at the root, cost 0", "Step 2: router graph from TLV 22 edges", "sums outbound metrics, in the direction traffic travels", ["Step 3: TLV 135 prefixes as leaves", "adds each prefix metric to its router's path cost"]]
```

```mermaid
flowchart LR
  s1["Step 1: itself at the root, cost 0"] --> s2["Step 2: router graph from TLV 22 edges"] --> s3["Step 3: TLV 135 prefixes as leaves"]
  s2 -.- out["sums outbound metrics, in the direction traffic travels"]
  s3 -.- add["adds each prefix metric to its router's path cost"]
```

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

**Worked example.** `r1` and `r4` sit at opposite corners of a diamond: `r1–r2–r4` is the north path, `r1–r3–r4` the south. Every transit link has the default metric `10`. `r1` advertises its passive loopback at metric `0`, and `r4` advertises its passive loopback at metric `10`.
- From `r1` to `r4`'s loopback: `10 (r1→r2) + 10 (r2→r4) + 10 (r4 lo) = 30` (and `30` via `r3` — a tie!).
- From `r4` to `r1`'s loopback: `10 (r4→r2) + 10 (r2→r1) + 0 (r1 lo) = 20`.
- Raise `r1–r2` to metric `50` on **`r1` only**: `r1 → r4` moves south (`30 < 70`), but `r4 → r1` still sees `20` on both paths. The two directions now differ (asymmetric routing).
- Raise **both** ends of `r1–r2` to `50`: both directions move cleanly onto `r1–r3–r4`.

Step through the worked example. Each chip is the metric that end advertises for its outbound
direction:

```play
show: next
say: >-
  Here's a worked example on a diamond: r1 and r4 sit at opposite corners, with r1, r2, r4 as the north
  path, and r1, r3, r4 as the south. Every transit link has the default metric 10, r1 advertises its
  passive loopback at metric 0, and r4 advertises its loopback at metric 10. From r1 to r4's loopback,
  that's 10 plus 10 plus 10, 30, through r2, and 30 through r3 too: a tie, so r1 splits its traffic over
  both paths. From r4 back to r1's loopback, it's 10 plus 10 plus 0, 20, both ways. Now raise the metric of
  the r1 to r2 link to 50, but on r1's end only, and watch where r1's traffic goes. r1's outbound cost
  through r2 becomes 50 plus 10 plus 10, 70, so its traffic moves south, through r3, where it's still 30.
  But r2's end still advertises 10 toward r1, so r4 still sees 20 both ways, and keeps sending half its
  replies through r2. The two directions now take different paths: that's asymmetric routing. Now raise
  r2's end of the same link to 50 as well, so both ends of the r1 to r2 link advertise 50, and watch where
  r4's replies go. r4's cost through r2 becomes 10 plus 50, 60, against 20 through r3, so both
  directions use r1, r3, r4.
card: [0, ~, 1, ~, 2, ~, 3, ~, 4, ~]
mark: [[r1, r4], "10", [r1 to r4 loopback, "30"], [r4 to r1 loopback, "20"], "50", [r1 to r4 loopback, "70", "30"], [r4 to r1 loopback, "20"], ~, "50", [r4 to r1 loopback, "60", "20"]]
```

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
      - {path: [r1, r3, r4], label: "dst r4 lo", color: "#e8590c", at: 1}
  - caption: Raise the metric to 50 on r1's end only. r1's outbound cost via r2 becomes 50 + 10 + 10 = 70, so r1's traffic moves south.
    ports: {r1:r2: {text: "50", tone: warn}}
    tables: {"Path costs": {set: [[r1 to r4 loopback, "70", "30"]]}}
    send: [{path: [r1, r3, r4], label: "dst r4 lo", color: "#e8590c"}]
  - caption: r2's end still advertises 10 toward r1, so r4 still sees 20 both ways and keeps sending half its replies through r2. The two directions now take different paths.
    send:
      - {path: [r4, r2, r1], label: "dst r1 lo", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "dst r1 lo", color: "#c2255c", at: 1}
  - caption: Raise r2's end to 50 as well. Now r4's cost via r2 is 10 + 50 = 60 against 20 via r3, so both directions use r1–r3–r4.
    ports: {r2:r1: {text: "50", tone: warn}}
    tables: {"Path costs": {set: [[r4 to r1 loopback, "60", "20"]]}}
    send: [{path: [r4, r3, r1], label: "dst r1 lo", color: "#c2255c"}]
```

Now run `r1`'s SPF yourself on the same diamond, with `PATHS` and `TENT` beside it. Step through
once. Then click `r1–r2`, set the cost out of `r1` to `50`, and run it again. `r2` first enters `TENT`
at `50`. Later it gets **cheaper**, at `30` through `r4` (`10 + 10 + 10`), and that replaces the `50`
(ISO/IEC 10589 Annex C.2.4, Step 1d). Set the cost out of `r2` instead, and nothing in `r1`'s tree moves:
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

```play
zoom: next
say: >-
  Here's all of this in a running lab. In the LSPs, flooding and SPF lab, Task 1 starts IS-IS on r4,
  running FRR. A few seconds later, its LSP sits in r2's database, and each line of the detail view is one
  TLV from the table we saw. The header line repeats the LSP's identity: 112 bytes long, sequence 2,
  because r4 has rebuilt its LSP once since starting, and 1153 seconds of its 1200 second lifetime left.
  Protocols Supported is TLV 129, Area Address is TLV 1, and Hostname is TLV 137, and together with the
  IPv4 Interface Address, TLV 132, they describe r4 itself. The two Extended Reachability lines are TLV 22,
  the graph's edges: one per neighbor, by System ID, ending in 2 for r2 and in 3 for r3, each with r4's
  outbound metric. The Extended IP Reachability lines are TLV 135, the leaves: r4's loopback and its two
  link subnets. TE Router ID and Router Capability are extra TLVs that FRR adds, and this lesson doesn't
  use them.
mark: [(none), ~, "r4.00-00", ["112", "0x00000002", "1153"], ["Protocols Supported: IPv4", "Area Address: 49.0001", "Hostname: r4", "IPv4 Interface Address: 10.255.0.4"], ["Extended Reachability: 0000.0000.0002.00 (Metric: 10)", "Extended Reachability: 0000.0000.0003.00 (Metric: 10)"], ["Extended IP Reachability: 10.0.3.0/31", "Extended IP Reachability: 10.255.0.4/32", "Extended IP Reachability: 10.0.4.0/31"], ["TE Router ID: 10.255.0.4", "Router Capability: 10.255.0.4 , D:0, S:0"]]
```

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
(TLV 1), `Hostname` (TLV 137) and `IPv4 Interface Address` (TLV 132) describe r4 itself.

The two
`Extended Reachability` lines are TLV 22, the graph's edges: one per neighbor, by System ID
(`...0002` is r2, `...0003` r3), each with r4's outbound metric. The `Extended IP Reachability` lines
are TLV 135, the leaves: r4's loopback and its two link subnets. `TE Router ID` and `Router
Capability` are extra TLVs FRR adds; this lesson doesn't use them.

SPF turns those LSPs into routes. The end of `show isis route` on r2:

```play
zoom: next
say: >-
  SPF turns those LSPs into routes. Here's the end of r2's IS-IS route table. The metric is the sum of the
  link metrics along the path, plus the prefix's own metric. r4's loopback costs 20: 10 for the r2 to r4
  link, and 10 that r4 put on the prefix in TLV 135. r3's loopback costs 20 both ways round the diamond,
  so r2 keeps two next hops.
mark: [(none), "IS-IS L2 IPv4 routing table:", " Prefix         Metric", "10.255.0.4/32  20      eth2       10.0.3.1  -", ["10.255.0.3/32  20      eth1       10.0.1.0  -", "                        eth2       10.0.3.1  -"]]
```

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

Step through the same two outputs, from one LSP to the routes SPF builds from it:

```show
title: r4's LSP in r2's database, then r2's routes
text: isis-fundamentals-lsps-flooding-spf, a few seconds after Task 1 starts IS-IS on r4.
simplifies: The outputs above; the route table keeps only the loopback routes, without its header lines.
scene: {type: terminal, host: "r2 (FRR 10.4)", prompt: "r2#", from: "isis-fundamentals-lsps-flooding-spf, FRR 10.4 on pyite/frr (README output)"}
simulate:
  - caption: The header line is the LSP's identity. Sequence 2 means r4 has rebuilt its LSP once; 1153 of its 1200 s lifetime are left.
    run:
      cmd: show isis database detail r4.00-00
      out: |
        LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
        r4.00-00                  112   0x00000002  0x75ea    1153    0/0/0
      hl: {"0x00000002": info, "1153": warn}
  - caption: These TLVs describe r4 itself. Protocols Supported is TLV 129, Area Address TLV 1, Hostname TLV 137.
    run:
      cmd: ""
      out: |
          Protocols Supported: IPv4
          Area Address: 49.0001
          Hostname: r4
          TE Router ID: 10.255.0.4
          Router Capability: 10.255.0.4 , D:0, S:0
      hl: {"Protocols Supported": info, "Area Address": info, "Hostname: r4": info}
  - caption: The two Extended Reachability lines are TLV 22, the graph's edges. Each names a neighbor by System ID, with r4's outbound metric.
    run:
      cmd: ""
      out: |
          Extended Reachability: 0000.0000.0002.00 (Metric: 10)
          Extended Reachability: 0000.0000.0003.00 (Metric: 10)
      hl: {"0000.0000.0002.00": ok, "0000.0000.0003.00": ok}
  - caption: TLV 132 gives r4's interface address. The Extended IP Reachability lines are TLV 135, the leaves, r4's loopback and its two link subnets.
    run:
      cmd: ""
      out: |
          IPv4 Interface Address: 10.255.0.4
          Extended IP Reachability: 10.0.3.0/31 (Metric: 10)
          Extended IP Reachability: 10.255.0.4/32 (Metric: 10)
          Extended IP Reachability: 10.0.4.0/31 (Metric: 10)
      hl: {"10.255.0.4/32 (Metric: 10)": ok}
  - caption: SPF turns the LSPs into routes. r4's loopback costs 20, 10 for the r2–r4 link plus the 10 r4 put on the prefix. r3's loopback costs 20 both ways round, so r2 keeps two next hops.
    run:
      cmd: show isis route
      out: |
         Prefix         Metric  Interface  Nexthop   Label(s)
         10.255.0.1/32  10      eth1       10.0.1.0  -
         10.255.0.2/32  0       -          -         -
         10.255.0.3/32  20      eth1       10.0.1.0  -
                                eth2       10.0.3.1  -
         10.255.0.4/32  20      eth2       10.0.3.1  -
      hl: {"10.255.0.4/32  20": ok, "eth2       10.0.3.1  -\n": info}
```

## Summary

- IS-IS packets sit directly in Ethernet frames, after a 3-byte LLC header. With no IP header, a frame crosses one link and is never routed.
- A NET names the whole router. Its area address decides which routers can be Level 1 neighbors, and its System ID must be unique in the domain.
- TLV 240 makes a point-to-point adjacency three-way: a router goes Up only when the neighbor's Hello repeats its own System ID.
- Padded Hellos test the link's MTU. Hello timers need not match, because each router uses the Holding Time its neighbor sends.
- Every LSP has an ID, a sequence number, a remaining lifetime and a checksum. The higher sequence number is always the newer copy.
- A router skips a TLV it does not understand by its length, which is why IS-IS can grow without a new version.
- On a point-to-point link, CSNPs compare databases, and a PSNP acknowledges each LSP. An LSP without an acknowledgment is sent again.
- Wide metrics give a link 24 bits. SPF adds outbound metrics only, so changing one end of a link can make the two directions differ.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Logical Link Control (LLC) header | The 3-byte header between the Ethernet header and IS-IS | Why IS-IS sits directly on Layer 2 |
| Network Entity Title (NET) | The OSI address of a router, ending in a selector of 00 | The Network Entity Title (NET) |
| Area Address | The front part of the NET, which Level 1 neighbors must share | The Network Entity Title (NET) |
| System ID | The 6-byte part of the NET that is unique to each router | The Network Entity Title (NET) |
| Intermediate System Hello (IIH) | The packet that finds neighbors and keeps an adjacency alive | Point-to-point adjacencies and the three-way handshake |
| Three-way adjacency (TLV 240) | The Hello field that carries the sender's state and the neighbor it hears | Point-to-point adjacencies and the three-way handshake |
| Holding Time | The time, stamped in each Hello, that the receiver waits before it drops the sender | Hello padding, MTU, and asymmetric timers |
| Link State PDU (LSP) | A router's description of its neighbors, link costs and attached prefixes | LSPs, TLVs, and the Link-State Database |
| LSP ID | System ID, pseudonode ID and fragment number, which together name one LSP | LSPs, TLVs, and the Link-State Database |
| Type-Length-Value (TLV) | A block with a 1-byte type, a 1-byte length and a value | LSPs, TLVs, and the Link-State Database |
| Complete Sequence Numbers PDU (CSNP) | A list of the header of every LSP in the sender's database | LSPs, TLVs, and the Link-State Database |
| Partial Sequence Numbers PDU (PSNP) | A short list of LSP headers that requests or acknowledges LSPs | Reliable flooding on point-to-point links |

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

- Eric C. Rosen (BBN), ["Vulnerabilities of Network Control Protocols: An Example"](https://www.rfc-editor.org/rfc/rfc789.html), RFC 789, 1981: the 27 October 1980 ARPANET outage; 6-bit circular sequence numbers, the copies 8, 40 and 44, dropped bits, several hours unusable, patching every IMP took three to four hours
- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: the first deployed link-state protocol was BBN's for the ARPANET; its flooding was unstable in rare circumstances, and IS-IS uses a self-stabilizing one (§5); IS-IS was built for DECnet Phase V and adopted by ISO (Abstract; Introduction)
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): the IS-IS standard (free download from ISO)
- [RFC 1142](https://www.rfc-editor.org/rfc/rfc1142.html): OSI IS-IS Intra-domain Routing Protocol (the ISO/IEC 10589 text); why the address layout is fixed: the area, ID and selector fields (Annex B.2.1)
- [RFC 1195 §1.2, §3.3, §5, §5.1, §5.3.1, §5.3.2](https://www.rfc-editor.org/rfc/rfc1195.html): Use of OSI IS-IS for routing in TCP/IP and dual environments; NET, area address and system ID (§1.2, §3.3)
- [RFC 5308 §1](https://www.rfc-editor.org/rfc/rfc5308.html#section-1): Routing IPv6 with IS-IS; the same method as RFC 1195
- [IEEE EtherType registry](https://standards-oui.ieee.org/ethertype/eth.txt): 0x8870, LLC encapsulation (IEEE Std 802.1AC)
- Vijay Gill and Jon Mitchell, ["OSPF to ISIS"](https://ripe47.ripe.net/presentations/ripe47-eof-ospf.pdf), RIPE 47, January 2004: IS-IS runs directly on Layer 2, harder to spoof or attack
- Naiming Shen and Henk Smit, ["Dynamic Hostname Exchange Mechanism for IS-IS"](https://www.rfc-editor.org/rfc/rfc2763.html), RFC 2763, February 2000: the first definition of TLV 137 (Introduction; LSPs Part)
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301.html): Dynamic Hostname Exchange Mechanism for IS-IS; hand-kept name tables, the drawbacks of DNS, and names carried in LSPs (§1–§2)
- [RFC 5303 §3.2](https://www.rfc-editor.org/rfc/rfc5303.html): Three-Way Handshake for IS-IS Point-to-Point Adjacencies; why a new option was chosen over reserved header bits (§2.1); published October 2008 (Introduction)
- [RFC 5305 §3, §4](https://www.rfc-editor.org/rfc/rfc5305.html): IS-IS Extensions for Traffic Engineering; traffic engineering as the main goal, and why links get 24 bits and prefixes 32 (§1, §3)
- [RFC 5309](https://www.rfc-editor.org/rfc/rfc5309.html): Point-to-Point Operation over LAN in Link State Routing Protocols
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults such as MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s, Hello 3 s × 10, priority 64
- [FRR isisd documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR IS-IS commands
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults
- [FRR isisd source, isis_pdu.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_pdu.h): fixed header lengths: common 8 bytes plus LAN Hello 19, P2P Hello 12, LSP 19, CSNP 25, PSNP 9
- [RFC 3719 §6](https://www.rfc-editor.org/rfc/rfc3719.html#section-6): ISO/IEC 10589 pads only the first point-to-point Hello; pad until the adjacency is Up; why padding only the first point-to-point Hello was no longer enough (§6); published February 2004 (Introduction)
- Henk Smit and Tony Li, ["IS-IS Extensions for Traffic Engineering"](https://www.rfc-editor.org/rfc/rfc3784.html), RFC 3784, June 2004: the first publication of the wide TLVs (Introduction; Wide metrics Part)
- [FRR 10.4.1 frr-isisd.yang](https://github.com/FRRouting/frr/blob/frr-10.4.1/yang/frr-isisd.yang): defaults: Hello padding `always`, LSP refresh 900 s, max-lsp-lifetime 1200 s and at least refresh + 300 s, lsp-gen-interval 30 s, spf-interval 1 s

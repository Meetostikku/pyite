# IS-IS basics

Intermediate System to Intermediate System (IS-IS) is the routing protocol that most large Internet
providers run inside their networks. This module takes it apart in six labs. This lesson comes first:
the ideas and words the labs assume, with no commands.

If you've done the Open Shortest Path First (OSPF) module, you already know most of the story. IS-IS
is also a **link-state** Interior Gateway Protocol (IGP): every router describes its own links,
floods that description to every other router, and runs Shortest Path First (SPF) over the shared
map to find its own best paths. What differs is the vocabulary, the addressing, and a few design
choices that turned out to age well.

## Names first: an IS is a router

IS-IS comes from the International Organization for Standardization (ISO) world, not the Internet
world, so it uses ISO words:

| ISO word | Everyday word |
|---|---|
| Intermediate System (IS) | a router |
| End System | a host |
| circuit | an interface, a link |
| Protocol Data Unit (PDU) | a packet |
| domain | the whole IS-IS network |

So "Intermediate System to Intermediate System" just means "router to router".

In ISO words, here is one host sending a packet across two routers, and the two routers talking to
each other about it:

```show
title: Intermediate Systems, an End System and a circuit
text: Step through the same picture twice, once in everyday words and once in ISO words.
simplifies: Two routers and one host on point-to-point links; the routing protocol's own work is only hinted at.
stage:
  nodes:
    h1: {at: [60, 130], kind: host, label: End System}
    r1: {at: [300, 130], label: Intermediate System}
    r2: {at: [540, 130], label: Intermediate System}
  links:
    - {h1-r1: circuit}
    - {r1-r2: circuit}
simulate:
  - caption: h1 is a host, which ISO calls an End System. It sends an ordinary IP packet with destination address beyond r2; its first hop is r1.
    send: [{path: [h1, r1, r2], label: IP packet, color: "#e8590c"}]
  - caption: r1 and r2 are routers, which ISO calls Intermediate Systems. Every few seconds they exchange Hello Protocol Data Units (PDUs), ISO's word for packets, on the circuit between them.
    send:
      - {from: r1, to: r2, label: Hello PDU, color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001"}}
      - {from: r2, to: r1, label: Hello PDU, color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0002"}}
    ports:
      r1:r2: {text: circuit up, tone: ok}
      r2:r1: {text: circuit up, tone: ok}
  - caption: The whole set of routers speaking IS-IS to each other is the domain. Here the domain is just r1 and r2; the host h1 never speaks IS-IS at all.
    ports:
      h1:r1: {text: no IS-IS, tone: muted}
```

```quiz
question: "In IS-IS words, which of these is an Intermediate System?"
choices:
  - text: "A router that forwards packets between links"
    correct: true
    why: "Intermediate System is ISO's name for a router: it sits in the middle of a path and forwards for others."
  - text: "A laptop that sends packets for its user"
    why: "That's an End System: a host at the end of a path, which sends and receives but doesn't forward for others."
  - text: "The link between two routers"
    why: "ISO calls a link or interface a circuit. An Intermediate System is the device at each end."
```

## It doesn't run over IP

OSPF packets ride inside the Internet Protocol (IP). IS-IS packets don't: they sit **directly in Ethernet frames**, with no IP
header at all. IS-IS was built for the Connectionless Network Service (CLNS), ISO's own network
layer, and was later taught to carry IP routes too.

That has two pleasant side effects. A router can run IS-IS before it has a single IP address
configured, and nobody on the Internet can send an IS-IS packet to your router from far away,
because there's no IP address to send it to. The labs show the frames in a capture: no IP layer
between Ethernet and IS-IS.

The card shows both effects: an IS-IS frame needs no IP address, and it can't be routed beyond the
link it was sent on.

```show
title: IS-IS rides directly in Ethernet, so it stays on the link
text: Watch an IS-IS Hello cross one link, then a remote host try to reach r1's IS-IS process.
simplifies: Three routers and one remote host; Hellos are shown once instead of every few seconds.
stage:
  nodes:
    r1: {at: [60, 130], label: no IP address yet}
    r2: {at: [300, 130]}
    r3: {at: [540, 130]}
    x1: {at: [780, 130], kind: host, label: remote host}
  links: [r1-r2, r2-r3, r3-x1]
simulate:
  - caption: r1 has no IP address configured yet, but it can still send an IS-IS Hello. The Hello sits directly inside an Ethernet frame, with destination Media Access Control (MAC) address the IS-IS multicast address, and no IP header at all.
    send: [{from: r1, to: r2, label: "Ethernet | IS-IS Hello", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001"}}]
    ports: {r1:r2: {text: no IP · IS-IS ok, tone: ok}}
  - caption: r2 answers the same way. The adjacency on this link needs only the two routers' MAC addresses and IS-IS settings, never an IP route.
    send: [{from: r2, to: r1, label: "Ethernet | IS-IS Hello", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0002"}}]
    ports: {r2:r1: {text: adjacent, tone: ok}}
  - caption: A remote host tries to send something to r1's IS-IS process. There is no IP address and no protocol number to aim at, and an IS-IS frame is never routed, so r3 cannot carry it toward r1.
    send: [{path: [x1, r3, r2], label: "IS-IS PDU?", color: "#c92a2a", drop: "not routable"}]
```

```quiz
question: "r1 has IS-IS running but no IP address on its link to r2. Can r1 and r2 still become IS-IS neighbors?"
choices:
  - text: "Yes: IS-IS Hellos travel directly in Ethernet frames, so no IP address is needed"
    correct: true
    why: "IS-IS uses its own network layer (CLNS) and sits straight on the link layer, so the adjacency forms on MAC addresses alone. Carrying IP routes is a separate job."
  - text: "No: every routing protocol needs an IP address on the link"
    why: "That's true for OSPF, which rides in IP, but not for IS-IS, which never puts an IP header on its packets."
  - text: "Only if r2 has an IP address it can share with r1"
    why: "Neither router needs an IP address to exchange IS-IS PDUs; they are addressed by MAC address on the shared link."
```

```mermaid
block-beta
  columns 3
  a["Ethernet"] b["IS-IS PDU"] c["TLVs"]
  d["Ethernet"] e["IP"] f["OSPF"]
```

<details class="deeper"><summary>Going deeper: what is really between Ethernet and IS-IS</summary>

"Directly in Ethernet" is nearly, but not quite, true. An IS-IS frame is an old-style Institute of Electrical and Electronics Engineers (IEEE) 802.3
frame: bytes 12–13 hold the payload length (at most 1500) instead of an EtherType. A 3-byte Logical
Link Control (LLC) header follows, always `FE FE 03`: `FE` means "Open Systems Interconnection (OSI) network layer" and `03` means
"unnumbered information, no acknowledgements". Then comes the IS-IS header, whose first byte is
`0x83`, the number that says "this is IS-IS" (ISO/IEC 10589 §9).

The destination Media Access Control (MAC) address is a multicast that only IS-IS routers listen to:
`01:80:c2:00:00:14` for Level 1 on a shared Local Area Network (LAN), `01:80:c2:00:00:15` for Level 2, and
`09:00:2b:00:00:05` (AllISs) on point-to-point links over Ethernet (Request for Comments (RFC) 5309 §4.1). Routers don't
forward these multicasts between interfaces, which is the real reason an IS-IS packet never leaves its
link. `isis-reading-framing-adjacencies-lsps` draws every byte.

</details>

## The NET: one address for the whole router

Each router needs an ISO address of its own, the **Network Entity Title (NET)**. It's written in hex,
in dotted groups, and has three parts you care about:

| Part | Example | Meaning |
|---|---|---|
| area | `49.0001` | which area the router is in (49 means "private", like 10.0.0.0) |
| system ID | `1921.6800.1001` | this router's unique name, 6 bytes |
| selector | `00` | always 00 for a router |

Put together: `49.0001.1921.6800.1001.00`. A common habit is to build the system ID from the
router's loopback address: 192.168.0.1 becomes 192.168.000.001, regrouped as 1921.6800.0001.

The NET is like a postal address: the area is the town, the system ID is the house. Two routers with
the **same system ID** confuse every other router's map, which is why every router in the domain
needs its own.

<details class="deeper"><summary>Going deeper: how long a NET can be, and why a router can have three</summary>

A NET is an ISO Network Service Access Point (NSAP) address with the last byte set to 00. It is 8 to
20 bytes long. The system ID is always 6 bytes in IP networks and the selector always 1 byte, so
everything in front of them, the **area address**, is 1 to 13 bytes. `49.0001` is a short private
one: the Authority and Format Identifier `49` means "locally administered", and `0001` is the
area number you picked.

A router may be configured with up to three area addresses at once (the IS-IS header's "Maximum Area
Addresses" field, where 0 means the default of 3). They all describe the same area: two Level 1
routers become neighbors if they share any one of them. Operators use this to renumber an area
without an outage: add the new area address everywhere, then remove the old one.

</details>

Here is why a duplicate system ID hurts: two routers fight over the same entry in everyone's map.

```show
title: Two routers with the same system ID
text: Each LSP is filed under its sender's system ID. Step through what happens when r3 is given r1's.
simplifies: Three routers; Link State Protocol Data Units (LSPs, the map entries) are shown as one flood each, and the real fight repeats many times a minute.
stage:
  nodes:
    r1: {at: [60, 130], label: "0000.0000.0001"}
    r2: {at: [300, 130], label: "0000.0000.0002"}
    r3: {at: [540, 130], label: "0000.0000.0001 (typo)"}
  links: [r1-r2, r2-r3]
tables:
  "r2's map, by system ID":
    columns: [system ID, sequence, describes]
    rows:
      - ["0000.0000.0002", "0x05", "r2 itself"]
simulate:
  - caption: r1 floods its LSP, filed under its system ID 0000.0000.0001, with sequence number 0x07. r2 stores it.
    send: [{from: r1, to: r2, label: "LSP 0001 seq 0x07", color: "#1c7ed6", pdu: {proto: "IS-IS LSP", "LSP ID": "0000.0000.0001.00-00", Sequence: "0x07"}}]
    tables: {"r2's map, by system ID": {set: [["0000.0000.0001", "0x07", "r1's links"]]}}
  - caption: r3 was given the same system ID by mistake. Its LSP, with sequence 0x08, looks to r2 like a newer copy of the same router, so r2 replaces r1's entry with r3's links.
    send: [{from: r3, to: r2, label: "LSP 0001 seq 0x08", color: "#c92a2a", pdu: {proto: "IS-IS LSP", "LSP ID": "0000.0000.0001.00-00", Sequence: "0x08"}}]
    tables: {"r2's map, by system ID": {set: [["0000.0000.0001", "0x08", "r3's links!"]]}}
  - caption: r2 floods the newer copy on, and it reaches r1. r1 sees an LSP under its own name that it didn't write, so it re-originates its own with a higher sequence number, 0x09.
    send:
      - {from: r2, to: r1, label: "LSP 0001 seq 0x08", color: "#c92a2a", pdu: {proto: "IS-IS LSP", "LSP ID": "0000.0000.0001.00-00", Sequence: "0x08"}}
      - {from: r1, to: r2, label: "LSP 0001 seq 0x09", color: "#1c7ed6", at: 0.8, pdu: {proto: "IS-IS LSP", "LSP ID": "0000.0000.0001.00-00", Sequence: "0x09"}}
    tables: {"r2's map, by system ID": {set: [["0000.0000.0001", "0x09", "r1's links"]]}}
  - caption: r3 does the same, and the fight never ends. Every router's map keeps flipping between two different pictures, so routes flap. A system ID must be unique in the domain.
    send: [{from: r3, to: r2, label: "LSP 0001 seq 0x0A", color: "#c92a2a", pdu: {proto: "IS-IS LSP", "LSP ID": "0000.0000.0001.00-00", Sequence: "0x0A"}}]
    ports: {r2:r3: {text: flapping, tone: bad}, r2:r1: {text: flapping, tone: bad}}
    tables: {"r2's map, by system ID": {set: [["0000.0000.0001", "0x0A", "r3's links!"]]}}
```

```quiz
question: "Two routers in different areas, `49.0001.0000.0000.0005.00` and `49.0002.0000.0000.0005.00`, share a Level 2 backbone. Is that a problem?"
choices:
  - text: "Yes: they have the same system ID, so their Level 2 LSPs overwrite each other"
    correct: true
    why: "The area is not part of an LSP's name. Both routers originate LSPs as 0000.0000.0005, so on the backbone they fight over one entry."
  - text: "No: the areas differ, so the full NETs are different"
    why: "The area tells routers which area you're in, but LSPs are filed by system ID alone; the area does not tell them apart."
  - text: "No: the selector byte 00 keeps them apart"
    why: "Both selectors are 00; it just says 'this is a router', so it can't tell two routers apart."
```

## Neighbors: the IIH and the three-way handshake

Routers find each other with **Intermediate System Hello (IIH)** packets, sent every few seconds out
of each IS-IS interface. On a point-to-point link the two routers go through a **three-way
handshake**: Down, then Initializing ("I hear you"), then Up ("I hear you hearing me"). It's the
same idea as OSPF's 2-Way: neither side trusts the link until both have heard each other.

Step through the handshake on one point-to-point link. Each Hello carries the sender's state and,
once it has one, the system ID of the neighbor it hears:

```show
title: The three-way handshake on r1–r2
text: Follow both routers' adjacency states, one Hello at a time.
simplifies: One point-to-point link, Hellos slowed down; real Hellos repeat every few seconds whether or not the state changes.
stage:
  nodes:
    r1: {at: [100, 130], label: "0000.0000.0001"}
    r2: {at: [500, 130], label: "0000.0000.0002"}
  links: [r1-r2]
start:
  ports:
    r1:r2: {text: Down, tone: muted}
    r2:r1: {text: Down, tone: muted}
simulate:
  - caption: r1 sends an Intermediate System Hello (IIH) saying "my state is Down, I hear nobody yet".
    send: [{from: r1, to: r2, label: "IIH: Down", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "3-way state": "Down"}}]
  - caption: r2 now hears r1, so it moves to Initializing ("I hear you") and sends a Hello naming r1's system ID as the neighbor it hears.
    send: [{from: r2, to: r1, label: "IIH: Init, hear 0001", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0002", "3-way state": "Init", Neighbor: "0001"}}]
    ports: {r2:r1: {text: Initializing, tone: warn}}
  - caption: r1 finds its own system ID in r2's Hello, which proves r2 hears r1. r1 goes Up and says so, naming r2.
    send: [{from: r1, to: r2, label: "IIH: Up, hear 0002", color: "#2b8a3e", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "3-way state": "Up", Neighbor: "0002"}}]
    ports: {r1:r2: {text: Up, tone: ok}}
  - caption: r2 now finds its own system ID in r1's Hello, so it goes Up too. Both directions are proven, and the two routers start exchanging their maps.
    ports: {r2:r1: {text: Up, tone: ok}}
```

```quiz
question: "r2 hears r1's Hellos, but r1's Hellos never list r2's system ID. Which state does r2 hold for r1?"
choices:
  - text: "Initializing"
    correct: true
    why: "r2 hears r1, but has no proof that r1 hears r2. Up needs its own system ID in r1's Hello."
  - text: "Up"
    why: "Up means both directions are proven. A link where only one direction works is exactly what the handshake exists to catch."
  - text: "Down"
    why: "Down means r2 hears nothing at all from r1. Here r2 does hear r1's Hellos."
```

Some things must agree, or the routers stay strangers: the **level** (below), the **area** for
Level 1, authentication if it's on, and the link's **Maximum Transmission Unit (MTU)**. IS-IS checks
the MTU in a blunt way: it **pads** its Hellos to the full frame size, so if a big Hello can't cross
the link, no adjacency forms.

Here is that padding check catching a link whose MTU is smaller than the routers think:

```show
title: Padded Hellos test the link's MTU
text: A full-size Hello either crosses the link or nothing does.
simplifies: One link whose middle switch carries smaller frames than the routers expect; real Hellos repeat every few seconds and the routers just keep trying.
stage:
  nodes:
    r1: {at: [60, 130], label: "MTU 1500"}
    sw1: {at: [300, 130], kind: switch, label: "MTU 1400"}
    r2: {at: [540, 130], label: "MTU 1500"}
  links: [r1-sw1, sw1-r2]
simulate:
  - caption: r1 believes the link carries 1500-byte frames, so it pads its Hello with filler up to the full size.
    send: [{from: r1, to: sw1, label: "IIH padded to 1500", color: "#1c7ed6", pdu: {proto: "IS-IS IIH", "Source ID": "0000.0000.0001", "PDU length": "1500 bytes (padded)"}}]
  - caption: The switch in the middle only carries 1400-byte frames, so it drops the padded Hello. r2 never hears r1.
    send: [{from: sw1, to: r2, label: "IIH 1500", color: "#c92a2a", drop: "frame > MTU 1400"}]
    ports: {r2:sw1: {text: Down, tone: bad}, r1:sw1: {text: Down, tone: bad}}
  - caption: Small packets would have crossed, but a big Link State PDU would later have been lost. Padding turns a silent future failure into "no adjacency" today, where it's easy to spot.
    ports: {sw1:r1: {text: MTU mismatch, tone: warn}}
```

```quiz
question: "Why does IS-IS pad its Hellos to the full MTU instead of sending small ones?"
choices:
  - text: "So an MTU problem stops the adjacency instead of silently losing big LSPs later"
    correct: true
    why: "If a full-size Hello can't cross, the routers never become neighbors, which is easy to see. Without padding they would come up and then drop their largest map updates."
  - text: "To make the Hellos harder to forge"
    why: "Padding is filler with no secret in it. Authentication is a separate feature."
  - text: "Because Ethernet can't carry frames smaller than the MTU"
    why: "Ethernet carries any frame from 64 bytes up to the MTU. The padding is IS-IS's own choice, to test the top of that range."
```

## LSPs: the map, in labelled boxes

Each router describes itself in a **Link State Protocol Data Unit (LSP)**: its neighbors and their
metrics, and the IP prefixes it reaches. Like an OSPF Link-State Advertisement (LSA), every LSP has a **sequence number**
(higher is newer) and a **remaining lifetime** that counts down; the router refreshes it long before
it reaches zero.

Inside an LSP, everything is packed as a **Type-Length-Value (TLV)**: a number saying what kind of
item this is, its length, and the item. TLV 22 lists neighbors, TLV 135 lists IPv4 prefixes, TLV 236
lists IPv6 prefixes.

TLVs are like labelled boxes in a removal van: a router that finds a box with a label it doesn't
know skips it and unpacks the rest. That's why IS-IS took on IPv6 and segment routing with new TLVs
rather than a new protocol version.

<details class="deeper"><summary>Going deeper: an LSP's name, its numbers and its timers</summary>

Every LSP is filed under an **LSP ID** of three parts: the originator's system ID, a pseudonode
number (00 for the router itself, non-zero for a LAN it speaks for as Designated Intermediate System, below) and a fragment number
(00 unless the router has more to say than fits in one LSP; up to 256 fragments, numbered 0 to 255). So
`0000.0000.0002.00-00` is r2's own first LSP, and `r2.00-00` is how `show` output prints it once
the hostname TLV is known.

Three numbers in the LSP header decide what every router does with a copy:

- **Sequence number** (32 bits): starts at 1, and the originator adds 1 each time it changes or
  refreshes the LSP. A higher number always wins.
- **Remaining lifetime** (16 bits, seconds): starts at 1200 by default and counts down in every
  router's copy. The originator refreshes every 900 s by default (ISO/IEC 10589 maxAge and
  maxLSPGenerationInterval), so a live LSP never reaches 0.
- **Checksum** (16 bits): a Fletcher checksum over the LSP, so a corrupted copy is spotted.

An LSP whose lifetime reaches 0 is **purged**: flooded once more with lifetime 0 and no body, so
every router deletes it. The labs on lifetime and purges (`isis-operations-convergence-lsp-lifetime-poi`) watch this happen.

</details>

Watch r2 build and flood its LSP, and an older router skip a box it doesn't know:

```show
title: r2's LSP, packed in labelled boxes
text: Follow one LSP from origin to two neighbors, one of which is older software.
simplifies: Three routers; the LSP is shown with three TLVs and the real one carries more (hostname, area, protocols).
stage:
  nodes:
    r1: {at: [60, 130], label: knows TLV 236}
    r2: {at: [300, 130]}
    r3: {at: [540, 130], label: older software}
  links: [r1-r2, r2-r3]
tables:
  "r2's LSP, sequence 0x05":
    columns: [TLV, contents]
    rows:
      - ["22 (neighbors)", "r1 metric 10, r3 metric 10"]
      - ["135 (IPv4 prefixes)", "10.255.0.2/32"]
      - ["236 (IPv6 prefixes)", "2001:db8::2/128"]
simulate:
  - caption: r2 describes itself in one LSP. Each item is a Type-Length-Value (TLV) box; the sequence number 0x05 says how new this copy is.
  - caption: r2 floods the LSP out both links. Its remaining lifetime starts counting down at once; r2 will refresh it long before zero.
    send:
      - {from: r2, to: r1, label: "LSP r2 seq 0x05", color: "#1c7ed6", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.00-00", Sequence: "0x05"}}
      - {from: r2, to: r3, label: "LSP r2 seq 0x05", color: "#1c7ed6", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.00-00", Sequence: "0x05"}}
  - caption: r1 understands all three TLVs and stores r2's neighbors, IPv4 prefix and IPv6 prefix.
    ports: {r1:r2: {text: "22·135·236 used", tone: ok}}
  - caption: r3 is older and doesn't know TLV 236. It reads the length, skips that box, and still uses TLV 22 and 135. It also keeps the whole LSP, unknown box included, and floods it on unchanged.
    ports: {r3:r2: {text: skips TLV 236, tone: warn}}
```

```quiz
question: "r3 receives an LSP containing a TLV type it has never heard of. What does r3 do?"
choices:
  - text: "Skips that TLV using its length, uses the rest, and floods the LSP on unchanged"
    correct: true
    why: "The length field tells r3 how far to jump. Keeping and flooding the whole LSP lets newer routers further on still use the TLV."
  - text: "Drops the whole LSP as malformed"
    why: "That would make every new feature break old routers. TLVs exist so old routers can ignore what they don't understand."
  - text: "Removes the unknown TLV before flooding it on"
    why: "An LSP is flooded exactly as its originator built it; changing it would also break its checksum."
```

```figure
type: header
title: "Generic TLV, shown as TLV 135 (IPv4 prefixes)"
fields:
  - {name: "Type", bits: 8, value: "135", highlight: true, about: "Which kind of item this is: 135 means IPv4 prefixes"}
  - {name: "Length", bits: 8, about: "How many bytes of value follow, so a router can skip a TLV it does not know"}
  - {name: "Value", bytes: var, highlight: true, about: "The item itself; for TLV 135: metric, prefix length, prefix"}
```

## Flooding with a checklist: CSNP and PSNP

Each router passes a new LSP to all its neighbors. To make sure nothing is missed, IS-IS uses two
kinds of checklist:

- a **Complete Sequence Numbers PDU (CSNP)** lists every LSP the sender holds and its sequence
  number: "here's my whole table of contents";
- a **Partial Sequence Numbers PDU (PSNP)** asks for, or acknowledges, specific LSPs: "please send me
  r3's latest", or "got it".

A neighbor that sees an older or missing entry in a CSNP asks for it with a PSNP. All the LSPs
together form the router's **Link-State Database (LSDB)**, and SPF runs over that.

Step through one CSNP catching a missing update, and the PSNPs that fix it:

```show
title: A CSNP finds a stale LSP, PSNPs fix it
text: r1 has just heard r3's newest LSP; r2 is still behind.
simplifies: Three routers on point-to-point links, slowed down; only one LSP is out of date.
stage:
  nodes:
    r1: {at: [60, 130]}
    r2: {at: [300, 130]}
    r3: {at: [540, 130]}
  links: [r1-r2, r2-r3]
tables:
  "r2's LSDB":
    columns: [LSP, sequence]
    rows:
      - [r1, "0x07"]
      - [r2, "0x05"]
      - [r3, "0x03"]
simulate:
  - caption: r1 sends a Complete Sequence Numbers PDU (CSNP), its table of contents. It lists r3's LSP at sequence 0x04.
    send: [{from: r1, to: r2, label: "CSNP r1 7 r2 5 r3 4", color: "#1c7ed6", pdu: {proto: "IS-IS CSNP", "Source ID": "0000.0000.0001.00", Entries: "r1 7 r2 5 r3 4"}}]
  - caption: r2 compares the list with its own LSDB and finds its copy of r3's LSP is older (0x03). It asks for the new one with a Partial Sequence Numbers PDU (PSNP).
    send: [{from: r2, to: r1, label: "PSNP: send r3", color: "#1c7ed6", pdu: {proto: "IS-IS PSNP", "Source ID": "0000.0000.0002.00", Purpose: "send r3"}}]
    ports: {r2:r1: {text: r3 LSP stale, tone: warn}}
  - caption: r1 sends r3's LSP, sequence 0x04. r2 installs it.
    send: [{from: r1, to: r2, label: "LSP r3 seq 0x04", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00", Sequence: "0x04"}}]
    tables: {"r2's LSDB": {set: [[r3, "0x04"]]}}
  - caption: r2 acknowledges with a PSNP ("got it"), so r1 stops resending. Now r2's LSDB matches r1's, and r2 runs Shortest Path First (SPF) over it.
    send: [{from: r2, to: r1, label: "PSNP: ack r3 0x04", color: "#2b8a3e", pdu: {proto: "IS-IS PSNP", "Source ID": "0000.0000.0002.00", Acknowledges: "r3 0x04"}}]
    ports: {r2:r1: {text: in sync, tone: ok}}
```

```quiz
question: "r2 receives a CSNP that lists an LSP r2 doesn't have at all. What does r2 send?"
choices:
  - text: "A PSNP asking for that LSP"
    correct: true
    why: "A missing entry is the same as an older one: r2 asks for exactly the LSPs it lacks with a Partial Sequence Numbers PDU."
  - text: "Its own CSNP, listing everything it holds"
    why: "A CSNP is a full summary, not a request. r2 needs to ask for one specific LSP, which is the PSNP's job."
  - text: "Nothing: it waits for the LSP to be flooded again"
    why: "That could take until the next refresh, many minutes later. The whole point of the CSNP is to let r2 ask straight away."
```

## Metrics: narrow and wide

The original IS-IS metric was tiny: 6 bits per link, at most 63, so a 100-gigabit and a 10-gigabit
link were hard to tell apart. **Wide metrics** (24 bits per link) fixed that, and every modern
network uses them. The fundamentals lab shows what happens when one router still speaks narrow.

<details class="deeper"><summary>Going deeper: the exact limits, old and new</summary>

Narrow metrics live in TLV 2 (neighbors) and TLV 128/130 (IPv4 prefixes): 6 bits per link (1–63) and
a total path cost of at most 1023 (ISO/IEC 10589 MaxLinkMetric and MaxPathMetric). Wide metrics
(RFC 5305) live in TLV 22 (neighbors, 24 bits per link, 1–16,777,214) and TLV 135 (IPv4 prefixes,
32 bits). A link advertised with the very top value, 16,777,215, is left out of the normal SPF on
purpose (RFC 5305 §3); it is still visible to traffic engineering. A prefix advertised with a metric above 0xFE000000 is left out of normal SPF (RFC 5305 §4), and path totals are capped at that value (§3).

Both ends must agree on the style: a router that only reads narrow TLVs can't see wide ones at all,
so a mixed network splits into routers that can't see each other's links. RFC 3787 §5 describes the
"transition" mode that sends both during a migration.

</details>

Here is r1 choosing between a fast and a slow path, first with narrow metrics, then with wide ones:

```show
title: Narrow metrics can't tell 100G from 10G
text: r1 reaches r4 over a 100-gigabit path through r2 or a 10-gigabit path through r3.
simplifies: Metrics are shown per path, not per link; real SPF adds the link metrics along each path.
stage:
  nodes:
    r1: {at: [60, 130]}
    r2: {at: [300, 30], label: 100G path}
    r3: {at: [300, 230], label: 10G path}
    r4: {at: [540, 130]}
  links: [r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r1's paths to r4":
    columns: [path, narrow cost, wide cost]
    rows:
      - [via r2 (100G), "-", "-"]
      - [via r3 (10G), "-", "-"]
simulate:
  - caption: With narrow metrics each link is capped at 63. Scaled to bandwidth, both the 10G and the 100G links hit the cap, so both paths cost the same.
    tables: {"r1's paths to r4": {set: [[via r2 (100G), "126", "-"], [via r3 (10G), "126", "-"]]}}
  - caption: SPF sees a tie and splits traffic over both paths, so half of it takes the slow 10G path.
    send:
      - {path: [r1, r2, r4], label: traffic, color: "#e8590c"}
      - {path: [r1, r3, r4], label: traffic, color: "#e8590c"}
    ports: {r1:r3: {text: "tie · slow", tone: warn}}
  - caption: With wide metrics (24 bits per link) the 100G links can cost 10 and the 10G links 100. The difference is now visible.
    tables: {"r1's paths to r4": {set: [[via r2 (100G), "126", "20"], [via r3 (10G), "126", "200"]]}}
    ports: {r1:r3: null}
  - caption: SPF picks the 100G path through r2 alone.
    send: [{path: [r1, r2, r4], label: traffic, color: "#e8590c"}]
    ports: {r1:r2: {text: best · 20, tone: ok}}
```

```quiz
question: "Why did networks move to wide metrics?"
choices:
  - text: "Six bits (at most 63 per link) left too little room to tell fast links from slower ones"
    correct: true
    why: "With 63 as the ceiling, every fast link ends up at the same small number. Wide metrics give 24 bits per link, room for any bandwidth scale."
  - text: "Narrow metrics could not carry IPv4 prefixes"
    why: "Narrow TLVs carry IPv4 prefixes fine; the trouble is only the size of the metric field."
  - text: "Wide metrics make SPF run faster"
    why: "SPF does the same work either way. Wide metrics change the numbers, not the algorithm."
```

## Levels: a two-tier map

OSPF splits a big network into areas around a backbone. IS-IS does it with **levels**:

- **Level 1 (L1)** is routing inside one area. An L1 router knows its own area in detail and nothing
  outside it.
- **Level 2 (L2)** is the backbone that connects areas. L2 routers know every area's prefixes.
- A **Level 1/2 (L1/L2)** router sits in both, like an OSPF Area Border Router (ABR).

```mermaid
flowchart TD
  subgraph A1["area 49.0001"]
    r1["r1 (L1)"] --- r2["r2 (L1/L2)"]
  end
  subgraph A2["area 49.0002"]
    r3["r3 (L1/L2)"] --- r4["r4 (L1)"]
  end
  r2 ---|"L2 backbone"| r3
```

Two differences from OSPF trip people up. First, in IS-IS a router is in one area, and the **area
border runs on the link** between routers, not through a router. Second, an L1 router has no route
to other areas at all. Instead, an L1/L2 router sets the **Attached (ATT) bit** in its L1 LSP,
meaning "I can reach the rest of the world", and L1 routers send outside traffic to the nearest one
with a default route.

Step through an L1 router reaching another area, with no route to it at all:

```show
title: The ATT bit gives r1 a way out
text: r1 is Level 1 only in area 49.0001; 10.9.0.0/16 lives behind r4 in area 49.0002.
simplifies: One router per role; Level 2 LSPs between r2 and r3 are not shown.
stage:
  nodes:
    r1: {at: [40, 130], label: L1 · 49.0001}
    r2: {at: [260, 130], label: L1/L2 · 49.0001}
    r3: {at: [480, 130], label: L1/L2 · 49.0002}
    r4: {at: [700, 130], label: L1 · 49.0002}
  links: [r1-r2, {r2-r3: L2 backbone}, r3-r4]
tables:
  "r1's routes":
    columns: [prefix, next hop]
    rows:
      - ["10.1.0.0/16 (own area)", r2]
simulate:
  - caption: r1 knows its own area in detail but has no route to 10.9.0.0/16 in area 49.0002; Level 1 LSPs never leave their area.
  - caption: r2 is Level 1/2 and has the backbone map, so it sets the Attached (ATT) bit in its Level 1 LSP.
    send: [{from: r2, to: r1, label: "L1 LSP r2, ATT=1", color: "#1c7ed6", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r2.00-00", "ATT bit": "1"}}]
    ports: {r2:r1: {text: ATT set, tone: ok}}
  - caption: r1 sees the ATT bit and installs a default route with next hop r2, its nearest Level 1/2 router.
    tables: {"r1's routes": {set: [["0.0.0.0/0", r2]]}}
  - caption: A packet with destination address 10.9.1.1 matches only the default route. r2 forwards it on the Level 2 route it learned from r3, and r3 delivers it inside its own area.
    send: [{path: [r1, r2, r3, r4], label: dst 10.9.1.1, color: "#e8590c"}]
```

"Nearest" can mean a long way round for some destinations. To fix that, an L1/L2 router can **leak**
selected L2 routes down into L1. Leaked routes carry an **up/down bit** so they never get leaked back
up again, which would risk a loop. The next card shows "nearest" going wrong, and a leaked route
fixing it:

```show
title: Leaking a route past the nearest exit
text: r1's area has two exits. r2 is closer to r1, but r3 is much closer to 10.9.0.0/16.
simplifies: Four routers; r4 stands for the whole rest of the network beyond the backbone.
stage:
  nodes:
    r1: {at: [40, 130], label: L1}
    r2: {at: [260, 30], label: L1/L2}
    r3: {at: [260, 230], label: L1/L2}
    r4: {at: [480, 130], label: has 10.9.0.0/16}
  links: [{r1-r2: cost 10}, {r1-r3: cost 20}, {r2-r4: cost 100}, {r3-r4: cost 10}]
tables:
  "r1's routes":
    columns: [prefix, next hop, total cost]
    rows:
      - ["0.0.0.0/0", r2, "10 + 100"]
simulate:
  - caption: Both r2 and r3 set the ATT bit, and r1 follows the nearest one, r2, at cost 10. Traffic for 10.9.0.0/16 then crosses r2's slow cost-100 link, a total of 110.
    send: [{path: [r1, r2, r4], label: dst 10.9.1.1, color: "#e8590c"}]
  - caption: r3 leaks the Level 2 route 10.9.0.0/16 into Level 1, setting the up/down bit to mark it as "came down from Level 2".
    send: [{from: r3, to: r1, label: "L1 LSP: 10.9/16, up/down=1", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "IP Reach": "10.9/16", "Up/Down": "1"}}]
    tables: {"r1's routes": {set: [["10.9.0.0/16", r3, "20 + 10"]]}}
  - caption: r1 now has a specific route, which beats the default, so traffic goes through r3 at a total of 30.
    send: [{path: [r1, r3, r4], label: dst 10.9.1.1, color: "#e8590c"}]
  - caption: r2 also sees the leaked route in Level 1. Because the up/down bit is set, r2 must not advertise it back up into Level 2, so it can't loop back to where it came from.
    ports: {r2:r1: {text: "up/down=1: no re-leak", tone: warn}}
```

```quiz
question: "An L1 router has two L1/L2 routers in its area, both setting the ATT bit. Which one does it send outside traffic to?"
choices:
  - text: "The nearest one, by IS-IS metric inside the area"
    correct: true
    why: "The default route points at the closest L1/L2 router with ATT set. The L1 router can't see past it, so it can't judge which exit is closer to the destination."
  - text: "The one closest to the destination"
    why: "That's what it would like, but an L1 router has no Level 2 map, so it doesn't know where the destination is. Leaking specific routes gives it that information."
  - text: "Both, split evenly regardless of cost"
    why: "Traffic is only split when the two are equally near; otherwise the nearer one wins."
```

```quiz
question: "Why does a leaked route carry the up/down bit?"
choices:
  - text: "So no L1/L2 router advertises it back up into Level 2, which could cause a loop"
    correct: true
    why: "The bit marks the route as having come down from Level 2. An L1/L2 router seeing it set leaves it out of what it advertises into Level 2."
  - text: "So L1 routers prefer it over the default route"
    why: "They already prefer it, because a specific prefix always beats a default route. The bit is about loops, not preference."
  - text: "To tell the L1 router whether the destination is up or down"
    why: "The name is misleading: it means 'came down a level', not whether the destination is reachable."
```

## The DIS: a spokesperson for a shared link

On a shared Ethernet with several routers, a Local Area Network (LAN), IS-IS elects a **Designated Intermediate System (DIS)**.
The DIS creates a **pseudonode**: an imaginary router that stands for the LAN itself, so the map
shows each real router linked to the pseudonode instead of to every other router. The DIS also
sends CSNPs every few seconds so everyone on the LAN can check they're in sync.

It's like OSPF's Designated Router (DR), with two differences: there's **no backup**, and the
election **pre-empts**. A new router with a higher priority (0–127, default 64; on a tie, the higher
MAC address) takes over at once. That's cheap in IS-IS, because every router on the LAN is adjacent to every other one
anyway. On a link with only two routers none of this is needed, so labs set it to point-to-point.

Step through an election on a four-router LAN, and a newcomer taking over:

```show
title: Electing the DIS, and pre-emption
text: r1, r2 and r3 share one switch; r4 joins later with a higher priority.
simplifies: Hellos are shown once per router, and the pseudonode is shown in the table rather than drawn.
stage:
  nodes:
    sw1: {at: [300, 130], kind: switch, label: the LAN}
    r1: {at: [60, 40], label: priority 64}
    r2: {at: [540, 40], label: priority 64}
    r3: {at: [60, 230], label: priority 100}
    r4: {at: [540, 230], label: priority 127}
  links: [r1-sw1, r2-sw1, r3-sw1, r4-sw1]
start:
  links: {r4:sw1: down}
tables:
  "The LAN":
    columns: [item, value]
    rows:
      - [DIS, none yet]
      - [pseudonode LSP, none]
simulate:
  - caption: r1, r2 and r3 each send LAN Hellos carrying their priority. Every router hears every other one and becomes adjacent to each of them.
    send:
      - {from: r1, to: sw1, label: "IIH prio 64", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0001", Priority: "64"}}
      - {from: r2, to: sw1, label: "IIH prio 64", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0002", Priority: "64"}}
      - {from: r3, to: sw1, label: "IIH prio 100", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0003", Priority: "100"}}
  - caption: r3 has the highest priority, so it becomes the Designated Intermediate System (DIS). It originates a pseudonode LSP, r3.01, listing r1, r2 and r3 as attached to the LAN.
    ports: {r3:sw1: {text: DIS, tone: ok}}
    tables: {"The LAN": {set: [[DIS, r3], [pseudonode LSP, "r3.01: r1 r2 r3"]]}}
  - caption: Every few seconds the DIS sends a CSNP to the LAN so every router can check its LSDB against r3's list.
    send: [{from: r3, to: sw1, label: CSNP, color: "#1c7ed6", pdu: {proto: "IS-IS CSNP", "Source ID": "0000.0000.0003.00"}}]
  - caption: r4 joins with priority 127 and sends its Hello. There is no backup DIS to wait for and no rule protecting the current DIS.
    links: {r4:sw1: up}
    send: [{from: r4, to: sw1, label: "IIH prio 127", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0004", Priority: "127"}}]
  - caption: r4 pre-empts at once and becomes DIS with its own pseudonode LSP, r4.01. r3 purges r3.01. Nothing breaks, because every router was already adjacent to every other one.
    ports: {r3:sw1: null, r4:sw1: {text: DIS, tone: ok}}
    tables: {"The LAN": {set: [[DIS, r4], [pseudonode LSP, "r4.01: r1 r2 r3 r4"]]}}
```

```quiz
question: "The DIS on a LAN has priority 100. A router with priority 110 joins. What happens?"
choices:
  - text: "The newcomer becomes DIS straight away"
    correct: true
    why: "IS-IS elections pre-empt: the highest priority wins whenever it appears. It's cheap, because all routers on the LAN are already adjacent to each other."
  - text: "Nothing until the current DIS fails"
    why: "That's OSPF's DR behaviour. IS-IS has no such protection for the current DIS."
  - text: "The newcomer becomes backup DIS"
    why: "IS-IS has no backup DIS; if the DIS fails, the others simply elect a new one."
```

## IPv6: one map or two

IS-IS carries IPv6 with new TLVs. In **single topology**, IPv4 and IPv6 share one map, so every link
must run both; a link with IPv4 only becomes a **black hole** for IPv6. In **Multi-Topology (MT)**,
IPv6 gets a map of its own, and the two may differ.

Step through the black hole, and multi-topology fixing it:

```show
title: One map or two for IPv6
text: The r1–r2–r4 path is cheaper, but the r2–r4 link has no IPv6.
simplifies: Four routers with path costs only; SPF and the LSPs are not shown.
stage:
  nodes:
    r1: {at: [60, 130]}
    r2: {at: [300, 30]}
    r3: {at: [300, 230]}
    r4: {at: [540, 130], label: has 2001:db8:4::/64}
  links: [{r1-r2: cost 10}, {r1-r3: cost 20}, {r2-r4: IPv4 only}, {r3-r4: cost 20}]
start:
  ports: {r2:r4: {text: IPv4 only, tone: warn}}
tables:
  "r1's best path to r4":
    columns: [family, map, next hop]
    rows:
      - [IPv4, shared, r2]
      - [IPv6, shared, r2]
simulate:
  - caption: In single topology there is one map. SPF picks the cheaper path through r2 for both IPv4 and IPv6.
    send: [{path: [r1, r2, r4], label: IPv4 packet, color: "#e8590c"}]
  - caption: An IPv6 packet follows the same path, but r2 has no IPv6 on its link to r4, so it is dropped. The link is a black hole for IPv6.
    send: [{path: [r1, r2, r4], label: IPv6 packet, color: "#c92a2a", drop: "no IPv6 here"}]
  - caption: With Multi-Topology (MT), IPv6 gets a map of its own. The r2–r4 link isn't in it, so the IPv6 SPF picks the path through r3.
    tables: {"r1's best path to r4": {set: [[IPv6, IPv6 only, r3]]}}
  - caption: IPv4 still takes r2; IPv6 now arrives through r3.
    send:
      - {path: [r1, r2, r4], label: IPv4 packet, color: "#e8590c"}
      - {path: [r1, r3, r4], label: IPv6 packet, color: "#2b8a3e"}
```

```quiz
question: "With multi-topology on, an IPv6 packet's best path differs from an IPv4 packet's to the same router. Is something wrong?"
choices:
  - text: "No: each topology has its own map, so SPF can choose different paths"
    correct: true
    why: "That's the point of Multi-Topology: IPv6 follows only links that run IPv6, with its own metrics."
  - text: "Yes: IS-IS always sends both families the same way"
    why: "Only in single topology, where one map serves both. That's what causes the black hole."
  - text: "Yes: it means one family is missing an LSP"
    why: "Both topologies are built from the same LSPs. They differ because each family uses its own TLVs and metrics."
```

## Operations: the overload bit

A router that's starting up, or about to be worked on, can set the **overload bit** (OL) in its LSP:
"don't send transit traffic through me". Others still reach the router itself, but route around it.
It's a polite "closed for repairs" sign. Forgetting to clear it afterwards is a classic fault.

Watch r2 put up the sign, and traffic flow around it:

```show
title: The overload bit on r2
text: r1 reaches r4 through r2 until r2 is overloaded.
simplifies: Four routers, slowed down; the new SPF run on r1 takes milliseconds in reality.
stage:
  nodes:
    r1: {at: [60, 130]}
    r2: {at: [300, 30], label: maintenance}
    r3: {at: [300, 230]}
    r4: {at: [540, 130]}
  links: [{r1-r2: cost 10}, {r1-r3: cost 20}, {r2-r4: cost 10}, {r3-r4: cost 20}]
simulate:
  - caption: Normally r1 sends traffic for r4 through r2, the cheaper path at total cost 20.
    send: [{path: [r1, r2, r4], label: dst r4, color: "#e8590c"}]
  - caption: Before maintenance r2 sets the overload (OL) bit and floods a new LSP.
    send:
      - {from: r2, to: r1, label: "LSP r2, OL=1", color: "#1c7ed6", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.00-00", "ATT/P/OL": "0/0/1"}}
      - {from: r2, to: r4, label: "LSP r2, OL=1", color: "#1c7ed6", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.00-00", "ATT/P/OL": "0/0/1"}}
    ports: {r2:r1: {text: overloaded, tone: warn}, r2:r4: {text: overloaded, tone: warn}}
  - caption: r1 reruns SPF and won't use r2 as a transit router, so traffic for r4 now goes through r3 at cost 40.
    send: [{path: [r1, r3, r4], label: dst r4, color: "#e8590c"}]
  - caption: r2 itself is still reachable. A packet with destination address r2's own loopback still goes straight to r2.
    send: [{from: r1, to: r2, label: dst r2 loopback, color: "#e8590c"}]
```

```quiz
question: "r2 has the overload bit set. r1 sends a ping with destination address r2's own loopback. What happens?"
choices:
  - text: "It reaches r2: overload only stops r2 being used as a transit router"
    correct: true
    why: "Other routers still compute routes to r2's own prefixes; they just won't send traffic through r2 toward anything beyond it."
  - text: "It's dropped: an overloaded router is removed from every map"
    why: "r2's LSP stays in every LSDB. Only paths that would pass through r2 are avoided."
  - text: "It goes the long way round through r3 first"
    why: "There's no way to reach r2's own address without arriving at r2; SPF still uses the direct link."
```

## Seen in a running lab

In `isis-fundamentals-lsps-flooding-spf`, after Task 1 brings `r4` up, FRR router `r2` has two
neighbors (`r1`, SR Linux, and `r4`, FRR) and the whole Level 2 map:

```text
r2# show isis neighbor
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r1                  eth1        2  Up            20       2020.2020.2020
 r4                  eth2        2  Up            30       2020.2020.2020
```

Neighbors are listed by name, not address: the System ID from each router's NET, shown as the
hostname the router advertises. `L 2` is the level and `Up` the end of the three-way handshake.
`Holdtime` counts down the seconds left before the neighbor is dropped and starts again with each
Hello. These links are point-to-point, which have no MAC-address neighbor to record, so the SNPA
(Subnetwork Point of Attachment, the Layer 2 address) column holds FRR's placeholder
`2020.2020.2020`: six bytes of `0x20`, the code for a space character.

```text
r2# show isis database
Area core:
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  134   0x00000003  0x5b6b    1157    0/0/0
r2.00-00             *    112   0x00000002  0x2d42    1176    0/0/0
r3.00-00                  134   0x00000003  0xdfd1    1158    0/0/0
r4.00-00                  112   0x00000002  0x75ea    1154    0/0/0
    4 LSPs
```

One LSP per router, the `*` marking r2's own. The LSP ID is the System ID, a pseudonode byte (`00`:
a real router) and a fragment number (`-00`). `Holdtime` here is the remaining lifetime, counting
down from 1200 s. `ATT/P/OL` are the attached, partition-repair and overload bits, all clear in a
single-level network that is not in maintenance.

## Check your understanding

1. A router's NET is `49.0002.1921.6800.0007.00`. What's its area, and what's its system ID?

   <details class="deeper"><summary>Answer</summary>

   Area 49.0002 and system ID 1921.6800.0007 (built from the loopback 192.168.0.7). The final 00
   says it's a router.

   </details>

2. Why can't someone on the Internet send an IS-IS packet to your router?

   <details class="deeper"><summary>Answer</summary>

   IS-IS packets travel directly in link-layer frames, not in IP. There's no IP address to aim them
   at, so they only ever come from a device on the same link.

   </details>

3. An L1 router in area 49.0001 has no route to 10.9.0.0/16 in another area. How does traffic for it
   leave the area?

   <details class="deeper"><summary>Answer</summary>

   An L1/L2 router in the area sets the ATT bit in its L1 LSP. The L1 router installs a default route
   to the nearest L1/L2 router, which knows the L2 routes.

   </details>

4. Two routers share an IPv4-only link in a single-topology IS-IS network that also carries IPv6.
   What happens to IPv6 traffic whose best path uses that link?

   <details class="deeper"><summary>Answer</summary>

   It's dropped. One map means SPF picks the same path for both, but the link can't carry IPv6.
   Multi-topology fixes it by giving IPv6 its own map.

   </details>

## Where you'll see this

Five concept lessons go deeper on each cluster right before the labs that use them (`isis-reading-framing-adjacencies-lsps`, `isis-reading-broadcast-dis`, `isis-reading-levels-hierarchy`, `isis-reading-ipv6-multi-topology`, and `isis-reading-operations-security`), followed by the hands-on series:

- `isis-fundamentals-below-ip-three-way`: no IP layer, the NET and the three-way handshake.
- `isis-fundamentals-lsps-flooding-spf`: LSPs, TLVs, CSNPs, PSNPs and SPF.
- `isis-fundamentals-wide-metrics-steering` and `isis-fundamentals-interop-padding-timers`: wide metrics and padded Hellos.
- `isis-broadcast-dis-lan-dis-pseudonode` and `isis-broadcast-dis-dis-election-preemption`: the DIS and its pseudonode.
- `isis-levels-levels-and-att-bit` and `isis-levels-route-leaking`: levels, the ATT bit and leaking.
- `isis-ipv6-multi-topology-single-topology-blackhole` and `isis-ipv6-multi-topology-multi-topology-mt2`: one map or two.
- `isis-operations-convergence-overload-bit`: the overload bit.

## Reference

- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): the IS-IS standard (free download from ISO)
- [RFC 3787 §5](https://www.rfc-editor.org/rfc/rfc3787): Recommendations for Interoperable IP Networks using IS-IS
- [RFC 5305 §3, §4](https://www.rfc-editor.org/rfc/rfc5305): IS-IS Extensions for Traffic Engineering
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults such as MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s, Hello 3 s × 10, priority 64
- [FRR isisd documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR IS-IS commands
- [FRR isisd source, isis_adjacency.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_adjacency.c): a point-to-point adjacency has no SNPA; FRR fills it with spaces, printed as `2020.2020.2020`
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults

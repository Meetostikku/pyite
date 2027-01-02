# Broadcast LANs, the DIS, and pseudonodes

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol
(`isis-primer`). So far every link in this module joined exactly two routers:
`isis-reading-framing-adjacencies-lsps` and the fundamentals series, starting with
`isis-fundamentals-below-ip-three-way`, brought up point-to-point adjacencies.

**What this lesson covers.** On a point-to-point cable, two routers meet directly and know who sits on the other end. Plug five or ten routers into the same Ethernet switch, though, and every router hears every other router at once. This lesson explains three things about Intermediate System to Intermediate System (IS-IS) on such a shared Local Area Network (LAN):

- how IS-IS draws the LAN in its map without a tangle of links;
- how it elects a spokesperson for the LAN, the **Designated Intermediate System (DIS)**;
- why a link with only two routers on it is better run as point-to-point.

**Where the idea came from.** The link-state routing IS-IS was modeled on had only point-to-point
lines; IS-IS was designed for a network where many routers share one LAN. The first Part starts with
that story and the decision it led to.

**Where this lesson fits.** It comes right before the broadcast series, whose first lab,
`isis-broadcast-dis-lan-dis-pseudonode`, joins a router to a shared LAN and reads its pseudonode. The
levels reading, `isis-reading-levels-hierarchy`, comes after the series.

## Before you start

This lesson assumes the IS-IS primer and the reading on framing, adjacencies and flooding. You should know:

- how routers find each other with Hellos, and how the three-way handshake works on a point-to-point link;
- what a router's System ID is, and that its links are listed in a Link State Protocol Data Unit (LSP);
- how sequence-number packets keep the link-state databases of neighbors identical;
- how Shortest Path First (SPF) adds up link metrics.

## Why a shared LAN needs a pseudonode

**Where the pseudonode came from.** The ARPANET's link-state routing, the model for IS-IS, assumed every connection was a point-to-point line. Digital Equipment Corporation (DEC) designed IS-IS for its DECnet Phase V network, where many routers and hosts could share one LAN (Perlman, Callon and Shand, 1993, §5 and §7).
Suppose IS-IS drew a LAN as a full mesh of point-to-point links, one between every pair of nodes. Its designers
called that "extremely inefficient" (Perlman, Callon and Shand, 1993, §5 and §7). Every router's LSP would list
every other node on the LAN, and every router would have to acknowledge every LSP.

```play
zoom: next
say: >-
  First, here is where the pseudonode came from. The ARPANET's link-state routing, the model for IS-IS,
  assumed every connection was a point-to-point line. Digital Equipment Corporation designed IS-IS for its
  DECnet Phase V network, where many routers and hosts could share one LAN. Its designers called drawing a
  LAN as a full mesh of point-to-point links extremely inefficient. Every router's Link State PDU, or LSP,
  would list every other node on the LAN, and every router would have to acknowledge every LSP. Their
  answer was the pseudonode.
mark: [(none), "ARPANET: point-to-point links only", (none), "a LAN drawn as a full mesh", ["every LSP lists every node on the LAN", "every router acknowledges every LSP"], "the pseudonode: one link per router"]
```

```mermaid
flowchart LR
  A["ARPANET: point-to-point links only"] --> B["a LAN drawn as a full mesh"]
  B --> C["every LSP lists every node on the LAN"]
  B --> E["every router acknowledges every LSP"]
  C --> D["the pseudonode: one link per router"]
  E --> D
```

Their own example was five routers and 100 end systems (ISO's word for hosts) on one LAN. If every
pair counted as neighbors, each router's LSP would list the other four routers and all 100 end
systems, and every LSP would go to each router separately and be acknowledged by each one.

The designers' decision was **to draw the LAN itself as one more node, the pseudonode, and have one
elected router speak for it**. The router with the highest priority (highest MAC address on a tie),
then called the designated router and now the DIS, names the LAN by adding one byte to its own ID.
If r5 wins, it might name the LAN r5.17. Each router then lists just one neighbor, r5.17, and r5
issues a second LSP, from r5.17, that lists r1 to r5 and all 100 end systems.

On the LAN an LSP is
multicast once, with no acknowledgments, and the designated router's periodic summary, the Complete
Sequence Numbers PDU (CSNP), catches any that were lost. In this lesson's IP networks the pseudonode
lists only routers, as the rest of this Part shows.

```play
show: next
say: >-
  Here is the designers' own example: five routers and 100 end systems, which is ISO's word for hosts, on
  one LAN. If every pair counted as neighbors, each router's LSP would list the other four routers and all
  100 end systems. And every LSP would go to each router separately, and be acknowledged by each one.
  Instead, the router with the highest priority is elected the designated router, today called the DIS.
  Here that's r5, and it names the LAN by adding one byte to its own ID: r5.17. Each router now lists just
  one neighbor, r5.17. r5 then issues a second LSP, from r5.17, that lists r1 to r5 and all 100 end
  systems. On the LAN, an LSP is multicast once, with no acknowledgments, and the designated router's
  periodic summary, the Complete Sequence Numbers PDU, or CSNP, catches any that were lost. That is the
  pseudonode and DIS that IS-IS still uses, and in this lesson's IP networks the pseudonode lists only
  routers, as the rest of this Part shows.
card: [{still: 0}, 1, 2, 3, ~, ~, 4, ~, ~]
mark: [[r1, r2, r3, r4, r5, "100 end systems"], "4 routers + 100 end systems", (none), "DIS: r5", "lists r5.17", ["lists r5.17", "r5.17 only"], "r1 to r5 + 100 end systems", ~, (none)]
```

```show
title: Five routers and 100 end systems on one LAN
text: The example from IS-IS's designers, first as a full mesh, then with a pseudonode.
simplifies: The 100 end systems are drawn as one node, and only a few of the LSPs and acknowledgments are shown; the election itself is in Part 3.
stage:
  nodes:
    sw1: {at: [250, 130], kind: switch, label: the LAN}
    r1: {at: [40, 40]}
    r2: {at: [250, 10]}
    r3: {at: [460, 40]}
    r4: {at: [40, 230]}
    r5: {at: [460, 230]}
    hosts: {at: [250, 260], kind: host, label: 100 end systems}
  links: [r1-sw1, r2-sw1, r3-sw1, r4-sw1, r5-sw1, hosts-sw1]
tables:
  "What each LSP lists":
    columns: [LSP, neighbors listed]
    rows:
      - ["r1 to r5, each", "-"]
simulate:
  - caption: If every pair on the LAN counted as neighbors, each router's LSP would list the other four routers and all 100 end systems.
    send: [{path: [r1, sw1, r3], label: "LSP: 4 routers + 100", color: "#2b8a3e"}]
    tables: {"What each LSP lists": {set: [["r1 to r5, each", "4 routers + 100 end systems"]]}}
  - caption: And every LSP would go to each router separately and be acknowledged by each one.
    send:
      - {path: [r1, sw1, r2], label: LSP, color: "#2b8a3e"}
      - {path: [r1, sw1, r5], label: LSP, color: "#2b8a3e", at: 0.3}
      - {path: [r2, sw1, r1], label: ack, color: "#868e96", at: 1.2}
      - {path: [r5, sw1, r1], label: ack, color: "#868e96", at: 1.5}
  - caption: Instead, r5, the router with the highest priority, is elected designated router (today's DIS) and names the LAN r5.17 by adding one byte to its own ID. Each router now lists one neighbor, r5.17.
    ports:
      r1:sw1: {text: lists r5.17, tone: ok}
      r2:sw1: {text: lists r5.17, tone: ok}
      r3:sw1: {text: lists r5.17, tone: ok}
      r4:sw1: {text: lists r5.17, tone: ok}
      r5:sw1: {text: lists r5.17, tone: ok}
      sw1:r5: {text: "DIS: r5", tone: info}
    tables: {"What each LSP lists": {set: [["r1 to r5, each", "r5.17 only"]]}}
  - caption: r5 issues a second LSP, from r5.17, listing r1 to r5 and all 100 end systems. It is multicast once with no acknowledgments; r5's periodic CSNP catches any LSP that was lost.
    send: [{from: r5, to: sw1, label: "LSP from r5.17", color: "#2b8a3e"}]
    tables: {"What each LSP lists": {set: [["r5.17 (sent by r5)", "r1 to r5 + 100 end systems"]]}}
```

Suppose ten routers share one Ethernet Virtual LAN (VLAN). Each router lists its neighbors in a Type-Length-Value (TLV) 22 entry, one edge per neighbor. If every router listed all nine peers, that one switch would put `10 × 9 = 90` directed edges into the Link-State Database (LSDB). Add ten more routers and the count jumps to `380`. It grows with the square of the number of routers ($N(N-1)$).

```play
zoom: next
say: >-
  Plug ten routers into one Ethernet switch, and every router hears every other router at once. Each router lists its neighbors in TLV 22, one edge per
  neighbor. If every router listed all nine of its peers, that one switch would put 10 times 9, or 90,
  directed edges into the link-state database. Add ten more routers and the count jumps to 380. It grows
  with the square of the number of routers: N times N minus 1.
mark: [10 routers each list every other, (none), [10 routers each list every other, "10 × 9 = 90"], [20 routers each list every other, "20 × 19 = 380"], [N routers each list every other, "N(N − 1)"]]
```

| Routers sharing one LAN | Directed edges in the LSDB |
|---|---|
| 10 routers each list every other | `10 × 9 = 90` |
| 20 routers each list every other | `20 × 19 = 380` |
| N routers each list every other | `N(N − 1)` |

IS-IS solves this by treating the Ethernet switch itself as an imaginary router, called a **pseudonode**. The rule comes from ISO/IEC 10589 §7.2.4, the International Organization for Standardization (ISO) standard (also Request for Comments (RFC) 1142 §3.6.7). One real router on the LAN, the **DIS**, acts for the pseudonode. It originates a **pseudonode Link State Protocol Data Unit (LSP)** listing every router attached to the LAN.

```play
zoom: next
say: >-
  IS-IS solves this by treating the Ethernet switch itself as an imaginary router, called a pseudonode. One
  real router on the LAN, the Designated Intermediate System, or DIS, acts for the pseudonode. It originates
  a pseudonode Link State PDU, or LSP, that lists every router attached to the LAN. Each real router
  advertises its own outbound interface metric toward the pseudonode, here 10. And the pseudonode LSP
  advertises every attached router, the DIS included, at metric 0. That zero-cost return edge keeps the
  shortest path math exact: crossing the LAN from r1 to r3 costs 10 plus 0, which is 10, never 20.
mark: ["Pseudonode r2.01-00", "r2 (DIS)", "Pseudonode r2.01-00", "metric 10", "metric 0", [r1, r3, "metric 10", "metric 0"]]
```

```mermaid
flowchart LR
  r1["r1"] -->|"metric 10"| PN(("Pseudonode r2.01-00"))
  r2["r2 (DIS)"] -->|"metric 10"| PN
  r3["r3"] -->|"metric 10"| PN
  PN -.->|"metric 0"| r1
  PN -.->|"metric 0"| r2
  PN -.->|"metric 0"| r3
```

Now ten routers need only `10` edges into the pseudonode and `10` edges back out (`20` edges instead of `90`). Look closely at the return costs:
- Each real router advertises its configured outbound interface metric (for example, `10`) toward the pseudonode `<DIS-SysID>.<Circuit-ID>`.
- The pseudonode LSP advertises every attached router (including the DIS itself) at **metric `0`**.

That zero-cost return edge keeps the Shortest Path First (SPF) path math exact. Crossing the LAN from `r1` to `r3` costs `10 (r1 → pseudonode) + 0 (pseudonode → r3) = 10`, never `20`.

Step through the map with and without a pseudonode on a three-router LAN:

```play
show: next
say: >-
  Now step through the map on a three-router LAN, first without a pseudonode, then with one. Without a
  pseudonode, each of the three routers would list both others in TLV 22: 3 times 2, or 6 directed edges.
  Instead, r2, the DIS, originates a pseudonode LSP, r2.01-00, that stands for the LAN itself. It lists r1,
  r2 and r3, each at metric 0. Each real router lists only the pseudonode in its own TLV 22, at its
  interface metric of 10. That makes 3 edges in and 3 out, so 6 in all, the same count for just three
  routers. Now follow r1's traffic across the LAN to r3: it costs 10 to reach the pseudonode, plus 0 to
  leave it, so 10 in all, exactly as if r1 and r3 were directly connected. And with ten routers, the
  pseudonode model needs only 20 edges instead of 90.
card: [0, 1, 2, ~, 3, ~, 4, ~]
mark: [[r1, r2, r3], [every router lists every other, "3 × 2 = 6"], [r2, sw1], "0", "10", [with a pseudonode, "3 in + 3 out = 6"], [r1, r3, "10", "0"], [ten routers, "90 vs 20"]]
```

```show
title: The pseudonode replaces a full mesh of edges
text: r1, r2 and r3 share one switch, sw1. r2 is the DIS.
simplifies: The switch stands in for the pseudonode, which has no box of its own; Hellos and the election are not shown.
stage:
  nodes:
    sw1: {at: [250, 130], kind: switch, label: "pseudonode r2.01"}
    r1: {at: [40, 40]}
    r2: {at: [460, 40], label: DIS}
    r3: {at: [40, 230]}
  links: [r1-sw1, r2-sw1, r3-sw1]
tables:
  "Edges in the LSDB for this LAN":
    columns: [model, edges]
    rows:
      - [every router lists every other, "3 × 2 = 6"]
simulate:
  - caption: Without a pseudonode, each of the three routers would list both others in TLV 22. That is 6 directed edges, and with ten routers it would be 90.
  - caption: Instead, r2, the DIS, originates a pseudonode LSP, r2.01-00, that stands for the LAN itself. It lists r1, r2 and r3, each at metric 0.
    send:
      - {from: r2, to: sw1, label: "LSP r2.01-00", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.01-00"}}
    ports: {sw1:r1: {text: "0", tone: ok}, sw1:r2: {text: "0", tone: ok}, sw1:r3: {text: "0", tone: ok}}
  - caption: Each real router lists only the pseudonode in its own TLV 22, at its interface metric of 10.
    ports: {r1:sw1: "10", r2:sw1: "10", r3:sw1: "10"}
    tables: {"Edges in the LSDB for this LAN": {set: [[with a pseudonode, "3 in + 3 out = 6"]]}}
  - caption: With ten routers the pseudonode model needs 20 edges instead of 90. And crossing the LAN from r1 to r3 costs 10 + 0 = 10, exactly as if r1 and r3 were directly connected.
    tables: {"Edges in the LSDB for this LAN": {set: [[ten routers, "90 vs 20"]]}}
    send: [{path: [r1, sw1, r3], label: "cost 10 + 0", color: "#e8590c"}]
```

```quiz
question: "On a LAN with a pseudonode, why does the pseudonode LSP list every router at metric 0?"
choices:
  - text: "So crossing the LAN costs only the sender's own interface metric, not twice that"
    correct: true
    why: "The path r1 → pseudonode → r3 adds r1's metric (10) and the pseudonode's (0), which matches one real hop across the switch."
  - text: "Because the DIS doesn't know the other routers' metrics"
    why: "It doesn't need to: each router advertises its own outbound metric to the pseudonode. The 0 is a deliberate choice to keep the math right."
  - text: "So that SPF always prefers paths across the LAN"
    why: "The LAN still costs the sender's interface metric. Metric 0 on the way out just avoids counting the LAN twice."
```

## LAN Hellos and TLV 6 neighbor verification

On a broadcast circuit, IS-IS does not use Point-to-Point (P2P) Hellos or RFC 5303 TLV 240. Instead, routers multicast **Level 1 LAN Intermediate System Hello (IIH)** (PDU Type 15) to Media Access Control (MAC) address `01:80:c2:00:00:14` (*AllL1IS*) and **Level 2 LAN IIH** (PDU Type 16) to `01:80:c2:00:00:15` (*AllL2IS*).

```play
zoom: next
say: >-
  On a broadcast circuit, IS-IS routers don't send point-to-point Hellos. They multicast LAN Hellos instead.
  Level 1 LAN Intermediate System Hellos, or IIHs, are PDU type 15, and go to one multicast MAC address.
  Level 2 LAN IIHs are PDU type 16, and go to another.
mark: [(none), [Level 1 LAN IIH, Level 2 LAN IIH], [Level 1 LAN IIH, "15", "01:80:c2:00:00:14", AllL1IS], [Level 2 LAN IIH, "16", "01:80:c2:00:00:15", AllL2IS]]
```

| LAN Hello | PDU type | Multicast MAC address | Its name |
|---|---|---|---|
| Level 1 LAN IIH | 15 | `01:80:c2:00:00:14` | *AllL1IS* |
| Level 2 LAN IIH | 16 | `01:80:c2:00:00:15` | *AllL2IS* |

```play
zoom: next
say: >-
  Here is a Level 2 LAN Hello. Like every IS-IS PDU, it starts with the 8-byte common header. Then comes the
  Source ID, the System ID of the router sending it, and the Holding Time, how long a neighbor waits for the
  next Hello before declaring this router down. Two fields matter for the LAN: the Priority, used to elect
  the DIS, and the LAN ID, which names the DIS as the sender sees it. And among the TLVs that follow is TLV
  6, Intermediate System Neighbors, listing the MAC addresses this router has heard.
mark: [(none), Common Header, [Source ID, Holding Time], [Priority, LAN ID], TLVs]
```

```figure
type: header
title: "Level 2 LAN Hello (IIH), carrying TLV 6"
fields:
  - {name: "Common Header", bytes: 8, about: "The 8 fixed bytes that start every IS-IS PDU: protocol discriminator 0x83, version, ID length, PDU type"}
  - {name: "Reserved", bits: 6, value: 0, about: "Unused, sent as zero"}
  - {name: "Circuit Type", bits: 2, about: "Levels the sender runs on this link: 1 Level 1, 2 Level 2, 3 both"}
  - {name: "Source ID", bits: 48, about: "System ID of the router sending this Hello"}
  - {name: "Holding Time", bits: 16, about: "Seconds a neighbor waits for the next Hello before declaring this router down"}
  - {name: "PDU Length", bits: 16, about: "Size of the whole PDU in bytes"}
  - {name: "Reserved ", bits: 1, value: 0, about: "Unused, sent as zero"}
  - {name: "Priority", bits: 7, about: "DIS election priority, 0 to 127; highest wins"}
  - {name: "LAN ID", bits: 56, highlight: true, about: "System ID of the DIS plus its circuit ID byte, as the sender sees it"}
  - {name: "TLVs", bytes: var, about: "Includes TLV 6, IS Neighbors: the MAC addresses this router has heard"}
```

```play
zoom: next
say: >-
  TLV 6 itself is simple: a type of 6, and a length. Then come the neighbors, each one a Subnetwork Point
  of Attachment, or SNPA, which on a LAN is the 6-byte MAC address of a neighbor heard there. The field
  repeats, once for each neighbor, so the length is 6 bytes for every neighbor listed.
mark: [[Type, Length], Neighbor SNPA, [Neighbor SNPA, Length]]
```

```figure
type: header
title: "TLV 6, IS Neighbors"
note: "Layout from ISO/IEC 10589 and RFC 1142."
fields:
  - {name: "Type", bits: 8, value: "6"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow: 6 for every neighbor listed"}
  - {name: "Neighbor SNPA", bytes: var, highlight: true, about: "Subnetwork Point of Attachment: the 6-byte MAC address of a neighbor heard on this LAN; repeats"}
```

How does a router check that it and a neighbor can hear each other on a shared switch? Every LAN IIH carries **TLV 6 (*IS Neighbors*)**. It lists the 6-byte MAC address of every neighbor the router has recently heard a LAN Hello from (RFC 1142 §8.4). IS-IS calls that address the **Subnetwork Point of Attachment (SNPA)**.
1. When `r2` joins the LAN, it sends an L2 LAN IIH with an empty TLV 6.
2. `r1` and `r3` hear `r2`, add `r2`'s MAC address to their own TLV 6 lists, and multicast their next LAN IIHs.
3. As soon as `r2` sees its own MAC address inside `r1`'s TLV 6 and `r3`'s TLV 6, `r2` brings both adjacencies to `Up`.

Step through `r2` joining, with each router's TLV 6 list:

```play
show: next
say: >-
  Step through r2 joining a LAN where r1 and r3 are already Up with each other. To keep it readable, each
  MAC address is shortened to its router's name. The table shows the TLV 6 list in each router's Hellos: r1
  has heard r3, and r3 has heard r1. r2 joins and multicasts a Level 2 LAN Hello. It has heard nobody yet,
  so its TLV 6 is empty. r1 and r3 hear r2, add r2's MAC address to their TLV 6 lists, and multicast their
  next Hellos to the LAN. r2 sees its own MAC address in both lists, which proves that both of them can
  hear it, so r2 brings both adjacencies Up. Then r2's own next Hello lists r1 and r3, and when they see
  themselves in it, they bring their adjacencies to r2 Up too. Now every router is Up with every other one,
  a full mesh, whichever of them becomes DIS. That's a big difference from OSPF, where two routers that are
  neither DR nor BDR stop at two-way.
card: [0, ~, ~, 1, ~, 2, 3, 4, 5, ~]
mark: [["Up: r3", "Up: r1"], (none), [r1, r3], r2, [r2, "-"], [r1, "r3, r2", r3, "r1, r2"], "Up: r1, r3", [r2, "r1, r3", "Up: r2, r3", "Up: r1, r2"], ["Up: r1, r3", "Up: r2, r3", "Up: r1, r2"], ~]
```

```show
title: r2 joins the LAN and finds itself in TLV 6
text: r1 and r3 are already Up with each other. Each router's Hellos list the MAC addresses it has heard.
simplifies: MAC addresses shortened to the router's name; Hellos shown only when a list changes.
stage:
  nodes:
    sw1: {at: [250, 130], kind: switch, label: the LAN}
    r1: {at: [40, 40]}
    r2: {at: [460, 40]}
    r3: {at: [40, 230]}
  links: [r1-sw1, r2-sw1, r3-sw1]
start:
  ports:
    r1:sw1: {text: "Up: r3", tone: ok}
    r3:sw1: {text: "Up: r1", tone: ok}
tables:
  "TLV 6 in each router's Hellos":
    columns: [router, MAC addresses heard]
    rows:
      - [r1, "r3"]
      - [r2, "-"]
      - [r3, "r1"]
simulate:
  - caption: r2 joins and multicasts a Level 2 LAN Hello to 01:80:c2:00:00:15. It has heard nobody yet, so its TLV 6 is empty.
    send: [{from: r2, to: sw1, label: "L2 LAN IIH, TLV 6: -", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "IS Neighbors": "-"}}]
  - caption: r1 and r3 hear r2 and add r2's MAC address to the TLV 6 lists in their next Hellos.
    send:
      - {from: r1, to: sw1, label: "TLV 6: r3, r2", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "IS Neighbors": "r3, r2"}}
      - {from: r3, to: sw1, label: "TLV 6: r1, r2", color: "#1c7ed6", at: 1.0, pdu: {proto: "IS-IS LAN IIH", "IS Neighbors": "r1, r2"}}
    tables: {"TLV 6 in each router's Hellos": {set: [[r1, "r3, r2"], [r3, "r1, r2"]]}}
  - caption: r2 sees its own MAC address in both lists, which proves both can hear it, so it brings both adjacencies Up.
    ports: {r2:sw1: {text: "Up: r1, r3", tone: ok}}
  - caption: r2's own next Hello lists r1 and r3, and they bring their adjacencies to r2 Up too.
    send: [{from: r2, to: sw1, label: "TLV 6: r1, r3", color: "#2b8a3e", pdu: {proto: "IS-IS LAN IIH", "IS Neighbors": "r1, r3"}}]
    ports: {r1:sw1: {text: "Up: r2, r3", tone: ok}, r3:sw1: {text: "Up: r1, r2", tone: ok}}
    tables: {"TLV 6 in each router's Hellos": {set: [[r2, "r1, r3"]]}}
  - caption: Every router is Up with every other one, a full mesh, whichever of them becomes DIS. That is a big difference from Open Shortest Path First (OSPF), where two routers that are neither Designated Router (DR) nor Backup Designated Router (BDR) stop at 2-Way.
```
```quiz
question: "r2 is the DIS on a LAN with r1 and r3. What adjacency state do r1 and r3 hold for each other?"
choices:
  - text: "Up: every router on an IS-IS LAN is adjacent to every other"
    correct: true
    why: "IS-IS forms a full mesh of Up adjacencies on a LAN. The DIS only speaks for the LAN in the map and sends the periodic Complete Sequence Numbers PDUs (CSNPs)."
  - text: "2-Way, because neither is the DIS"
    why: "That's OSPF's rule for routers that aren't DR or BDR. IS-IS has no such limited state."
  - text: "None: non-DIS routers only talk to the DIS"
    why: "Every router hears every Hello on the LAN and lists the others in TLV 6, so they all become Up with each other."
```

<details class="deeper"><summary>Going deeper: a LAN Hello field by field, and the two LAN adjacency states</summary>

A LAN Hello's fixed header is 27 bytes (ISO/IEC 10589 §9.5–9.6): the 8-byte common header, then
Circuit Type (1 byte), Source ID (6), Holding Time (2), PDU Length (2), Priority (1 byte, 7 bits used)
and LAN ID (7 bytes: the DIS's System ID plus its 1-byte circuit number). The TLVs after it are the
same as on a point-to-point Hello, except that TLV 6 replaces TLV 240: Area Addresses (1), Protocols
Supported (129), IPv4 Interface Address (132), IS Neighbors (6) and Padding (8).

A LAN adjacency has only two working states, **Initializing** and **Up** (plus Down when it is
gone). A router moves a neighbor to Initializing the moment it hears its Hello, and to Up once that
neighbor's TLV 6 lists the router's own MAC address. Why MAC addresses and not System IDs? On a LAN
the receiver needs proof that *its own frames* reach the neighbor, and the frames are addressed by
MAC.

TLV 6 is limited like any TLV to 255 bytes, so one copy holds at most 42 six-byte MAC addresses. A
router on a larger LAN repeats the TLV.

Every Hello also carries the full Holding Time of the
*sender*, and the DIS stamps a shorter one: its Hellos go out three times as often (ISO/IEC 10589 dRISISHelloTimer), so its neighbors give up on a dead DIS in a third of the usual time. Implementations differ here: SR Linux divides its Hello interval by 3 while it is DIS, but FRR 10.4 keeps its configured interval (`isis-broadcast-dis-dis-election-preemption`).

</details>

Keep this in mind for the rest of the lesson: **every router on a broadcast LAN is `Up` with every other router**, not just with the DIS. In Open Shortest Path First (OSPF), routers that are not the Designated Router (DR) stop at `2-Way` with each other and never become `Full`.

## DIS election, pre-emption, and handover

Every LAN IIH carries two fields for the election. The 7-bit **Priority** runs `0–127`, default `64`. The 7-byte **LAN ID** names the router the sender currently thinks is DIS (`<System-ID>.<1-byte-Circuit-ID>`). The election rules (RFC 1142 §8.4.4) are deliberately simple:

1. **Highest Priority wins** (`127` beats `100`, which beats `64`). Unlike OSPF, **`priority 0` is still eligible**: a router with priority `0` still becomes DIS if every neighbor has priority `0` or goes down.
2. **Tie-breaker: highest MAC address (SNPA)** on that interface (not highest Internet Protocol (IP) address or System ID).
3. **No backup DIS:** there is no Backup Designated Router (BDR) equivalent.
4. **Strictly pre-emptive:** if a new router joins the LAN with a higher priority (or higher MAC at equal priority), it takes over the DIS role immediately.

```play
zoom: next
say: >-
  Every LAN Hello carries two fields for the election: a 7-bit Priority, and a 7-byte LAN ID that names the
  router the sender currently thinks is DIS. The rules are deliberately simple. First, the highest priority
  wins. Priority runs from 0 to 127, and the default is 64. Unlike OSPF, priority 0 is still eligible: a
  router with priority 0 still becomes DIS if every neighbor has priority 0 or goes down. If priorities
  tie, the highest MAC address on that interface wins, its SNPA, not the highest IP address or System ID.
  There is no backup DIS. And the election is strictly pre-emptive: if a router joins with a higher
  priority, or a higher MAC address at equal priority, it takes over the DIS role immediately.
mark: [[Every LAN Hello carries, "a 7-bit Priority and a 7-byte LAN ID"], (none), [Highest Priority wins, "0–127, default 64"], ~, [Priority 0 is still eligible, "a router with priority 0 still becomes DIS if every neighbor has priority 0 or goes down"], [Tie-breaker, "highest MAC address (SNPA) on that interface, not highest IP address or System ID"], [No backup DIS, no BDR equivalent], [Strictly pre-emptive, "a router that joins with a higher priority (or higher MAC at equal priority) takes over at once"]]
```

| Rule | What it means |
|---|---|
| Every LAN Hello carries | a 7-bit Priority and a 7-byte LAN ID |
| Highest Priority wins | `0–127`, default `64` |
| Priority 0 is still eligible | a router with priority 0 still becomes DIS if every neighbor has priority 0 or goes down |
| Tie-breaker | highest MAC address (SNPA) on that interface, not highest IP address or System ID |
| No backup DIS | no BDR equivalent |
| Strictly pre-emptive | a router that joins with a higher priority (or higher MAC at equal priority) takes over at once |

Step through an election where two routers tie on priority:

```play
show: next
say: >-
  Step through an election where two routers tie on priority. Each router's label shows its priority and
  a shortened MAC address: r1 and r2 both have priority 64, and r3 will join later with priority 100.
  First, r1 and r2 each send LAN Hellos onto the LAN, and both of them carry priority 64. The priorities tie, so the higher MAC address on the
  LAN wins, and r2's is the higher one, so r2 becomes DIS. Not the IP address, and not the System ID. Now
  r3 joins with priority 100. Its MAC address is the lowest of the three, but priority is compared first.
  So r3 takes over at once. There's no backup DIS and no waiting; the old DIS simply steps aside.
card: [0, ~, 1, 2, ~, 3, ~, 4, ~]
mark: [(none), [r1, r2, r3], [r1, r2], [DIS, r2, why, "tie on 64, higher MAC"], ~, r3, ~, [DIS, r3, why, "priority 100 > 64"], ~]
```

```show
title: Priority first, then highest MAC, and pre-emption
text: r1 and r2 both have priority 64; r3 joins later with priority 100.
simplifies: MAC addresses shortened; Hellos shown once per router, and pseudonode LSPs are not shown.
stage:
  nodes:
    sw1: {at: [250, 130], kind: switch, label: the LAN}
    r1: {at: [40, 40], label: "64 · 02:aa:…:01"}
    r2: {at: [460, 40], label: "64 · 02:bb:…:02"}
    r3: {at: [40, 230], label: "100 · 02:00:…:03"}
  links: [r1-sw1, r2-sw1, r3-sw1]
start:
  links: {r3:sw1: down}
tables:
  "Election":
    columns: [item, value]
    rows:
      - [DIS, none yet]
      - [why, "-"]
simulate:
  - caption: r1 and r2 send LAN Hellos carrying priority 64.
    send:
      - {from: r1, to: sw1, label: "IIH prio 64", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0001", Priority: "64"}}
      - {from: r2, to: sw1, label: "IIH prio 64", color: "#1c7ed6", at: 1.0, pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0002", Priority: "64"}}
  - caption: The priorities tie, so the higher MAC address (SNPA) on the LAN wins. 02:bb… beats 02:aa…, so r2 becomes DIS. Not the IP address, not the System ID.
    ports: {r2:sw1: {text: DIS, tone: ok}}
    tables: {"Election": {set: [[DIS, r2], [why, "tie on 64, higher MAC"]]}}
  - caption: r3 joins with priority 100. Its MAC address is the lowest of the three, but priority is compared first.
    links: {r3:sw1: up}
    send: [{from: r3, to: sw1, label: "IIH prio 100", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0003", Priority: "100"}}]
  - caption: r3 takes over at once. There's no backup DIS and no waiting; the old DIS simply steps aside.
    ports: {r2:sw1: null, r3:sw1: {text: DIS, tone: ok}}
    tables: {"Election": {set: [[DIS, r3], [why, "priority 100 > 64"]]}}
```

```quiz
question: "Three routers on a LAN all have priority 0. Who becomes DIS?"
choices:
  - text: "The one with the highest MAC address: priority 0 is still eligible in IS-IS"
    correct: true
    why: "IS-IS never disqualifies a router for priority 0. With all priorities equal, the highest SNPA wins."
  - text: "Nobody: priority 0 means the router can't be elected"
    why: "That's OSPF's rule for DR elections. In IS-IS, priority 0 is just the lowest priority."
  - text: "The one with the highest System ID"
    why: "The tie-breaker is the MAC address on that interface, not the System ID."
```

<details class="deeper"><summary>Going deeper: one DIS per level, who may stand, and when the election runs</summary>

**Two elections, not one.** Level 1 and Level 2 each elect their own DIS on a LAN, from the Level 1
and Level 2 Hellos respectively, and each originates its own pseudonode LSP into its own level's
database. With a per-level priority (FRR: `isis priority 100 level-2`) the two can be different
routers. On a Level 1/2 LAN you may find
`r2.01` in the Level 1 database and `r3.02` in the Level 2 one.

**Who stands.** Only routers with an **Up** adjacency are candidates, plus the router itself. A
router still in Initializing can't win, so a one-way problem can't make a deaf router DIS.

**When it runs.** ISO/IEC 10589 §8.4.4 has a router wait two Hello intervals after its interface comes up before electing, so it has heard everyone first. After that, the election reruns every time the router sends or receives a LAN Hello, so a newcomer or a priority change takes effect at once.

Because it pre-empts, a router
that reboots with the top priority takes the DIS role back as soon as its adjacencies are Up, and
every router changes its own LSP twice (to the interim DIS and back). That churn is the reason to choose the DIS deliberately.

**What the pseudonode LSP carries.** Essentially just TLV 22 entries, one per attached router (the DIS included), each at metric 0; FRR's pseudonode LSPs carry nothing else. The LAN's IP subnet is not in it: every router advertises the subnet
in its own LSP, in TLV 135, at its own interface metric.

</details>

```play
zoom: next
say: >-
  Side by side with OSPF's Designated Router and Backup, the DIS differs on every row of this table. OSPF
  keeps a backup and never pre-empts. IS-IS has no backup, and pre-empts at once. Why can IS-IS do that
  without breaking the LAN?
think: 4
wait: 1
mark: [[Backup coordinator, Pre-emption, Priority 0, Tie-breaker, Non-DR/DIS peering, LAN representation], [Backup coordinator, Yes (BDR), Pre-emption, Non-preemptive], [Backup coordinator, None, Pre-emption, Pre-emptive], (none)]
```

| Property | OSPF DR / BDR | IS-IS DIS |
|---|---|---|
| **Backup coordinator** | Yes (BDR) | None |
| **Pre-emption** | Non-preemptive | Pre-emptive |
| **Priority 0** | Disqualified | Still eligible |
| **Tie-breaker** | Highest IPv4 Router ID | Highest MAC address (SNPA) |
| **Non-DR/DIS peering** | Stops at `2-Way` | Full mesh of `Up` adjacencies |
| **LAN representation** | Type 2 Network Link-State Advertisement (LSA) | Pseudonode LSP `<DIS>.<cid>-00` |

```play
zoom: same
say: >-
  First, every router is already Up with every other router, so a new DIS rebuilds no adjacencies. It only
  changes who originates the pseudonode LSP.
mark: [[Non-DR/DIS peering, Stops at 2-Way, Full mesh of Up adjacencies], [LAN representation, Type 2 Network Link-State Advertisement (LSA), "Pseudonode LSP <DIS>.<cid>-00"]]
```

Why can IS-IS skip a backup DIS and allow pre-emption without breaking the LAN? First, every router is *already* `Up` with every other router, so a new DIS rebuilds no adjacencies. Second, ISO/IEC 10589 §8.4.3 has the DIS send LAN Hellos on its own, shorter timer: **three times as often** as other routers by default (every `1 s` instead of every `3 s`). A dead DIS is noticed quickly, and the next highest router steps in right away. (Implementations differ on that timer: see the fold "a LAN Hello field by field" above.)

```play
zoom: next
say: >-
  Second, the standard has the DIS send its LAN Hellos three times as often as the other routers: by
  default every second, instead of every 3 seconds. So a dead DIS is noticed quickly, and the next highest
  router steps in right away. Implementations differ here: SR Linux divides its Hello interval by 3 while
  it is DIS, but FRR 10.4 keeps its configured interval.
mark: [["DIS, ISO/IEC 10589 default", "1 s, three times as often", every other router, "3 s"], ["DIS, ISO/IEC 10589 default", "1 s, three times as often"], [SR Linux while it is DIS, its Hello interval divided by 3, FRR 10.4 while it is DIS, "its configured interval, unchanged"]]
```

| Router on the LAN | Sends LAN Hellos every |
|---|---|
| DIS, ISO/IEC 10589 default | 1 s, three times as often |
| every other router | 3 s |
| SR Linux while it is DIS | its Hello interval divided by 3 |
| FRR 10.4 while it is DIS | its configured interval, unchanged |

### What happens during a DIS handover

When `r2` raises its priority to `100` and pre-empts `r3`:
1. `r2` stamps `Priority = 100` and `LAN ID = r2.<cid>` in its next L2 LAN IIH.
2. `r1` and `r3` immediately recognize `r2` as the new DIS.
3. `r2` originates a brand-new pseudonode LSP (`r2.<cid>-00`) listing `r1`, `r2`, and `r3` at metric `0`.
4. All three routers update their own `.00-00` LSPs so TLV 22 points to `r2.<cid>` instead of `r3.<old-cid>`.
5. The old DIS (`r3`) **purges** its old pseudonode LSP by flooding `r3.<old-cid>-00` with `Remaining Lifetime = 0` and no TLVs. ISO has every router hold that purged header in its LSDB for **ZeroAgeLifetime (`60 s`)**, which only has to be long enough for the purge to reach every neighbor ([RFC 1142 §7.3.21](https://www.rfc-editor.org/rfc/rfc1142.html)).
   - Implementations may hold it longer. FRR's ZeroAgeLifetime is 60 s, but FRR holds its *own* purged LSPs for a full `max-lsp-lifetime` (see "Seen in a running lab" below). SR Linux 25.10 kept one for about 1,200 s (`isis-broadcast-dis-dis-election-preemption`).

Step through those five steps, watching the LSDB they change:

```play
show: next
say: >-
  Now watch a DIS handover, and the database entries it changes. At first r3 is DIS: all three priorities
  tie at 64, and r3 has the highest MAC address. Its pseudonode LSP, r3.01-00, lists r1, r2 and r3 at
  metric 0, and every router's own LSP points its TLV 22 at r3.01. Then r2 raises its priority to 100.
  Its next Hello carries priority 100 and LAN ID r2.02, naming itself as DIS. r1 and r3 accept r2 as the
  new DIS straight away. r2 originates a new pseudonode LSP, r2.02-00, listing r1, r2 and r3 at metric 0.
  Next, each of the three routers re-originates its own LSP and floods it onto the LAN, one after another:
  first r1, then r3, and then r2 itself. In all three, TLV 22 now points at r2.02 instead of r3.01.
  Finally, r3 purges its old pseudonode LSP. It floods that LSP with a Remaining Lifetime of 0 and no TLVs. The
  standard has every router keep that empty header for the ZeroAgeLifetime, 60 seconds, so a delayed copy
  can't bring it back.
card: [0, ~, ~, 1, ~, 2, 3, 4, ~, 5, ~, ~]
mark: [(none), [DIS, r3], [r3.01-00, "lists r1 r2 r3 at 0", "r1, r2, r3 .00-00", "TLV 22 → r3.01"], r2, [r2, "prio 100"], [DIS, r2], [r2.02-00, "new: lists r1 r2 r3 at 0"], [r1, r3, r2], ["r1, r2, r3 .00-00", "TLV 22 → r2.02"], r3, [r3, r3.01-00, "purged: lifetime 0, no TLVs, held 60 s"], [r3.01-00, "purged: lifetime 0, no TLVs, held 60 s"]]
```

```show
title: Handover from r3 to r2
text: "r3 is DIS: all priorities tie at 64 and r3 has the highest MAC. Then r2 raises its priority to 100."
simplifies: Circuit IDs shown as .01 and .02; all routers' LSDBs are shown as one table because they end up identical.
stage:
  nodes:
    sw1: {at: [250, 130], kind: switch, label: the LAN}
    r1: {at: [40, 40]}
    r2: {at: [460, 40]}
    r3: {at: [40, 230]}
  links: [r1-sw1, r2-sw1, r3-sw1]
start:
  ports: {r3:sw1: {text: DIS, tone: ok}}
tables:
  "LSDB, LAN entries":
    columns: [LSP, state]
    rows:
      - [r3.01-00, "lists r1 r2 r3 at 0"]
      - [r2.02-00, "-"]
      - ["r1, r2, r3 .00-00", "TLV 22 → r3.01"]
simulate:
  - caption: r2's next Hello carries Priority 100 and LAN ID r2.02, naming itself as DIS.
    send: [{from: r2, to: sw1, label: "IIH prio 100, LAN ID r2.02", color: "#1c7ed6"}]
    ports: {r2:sw1: {text: prio 100}}
  - caption: r1 and r3 accept r2 as the new DIS straight away.
    ports: {r3:sw1: null, r2:sw1: {text: DIS, tone: ok}}
  - caption: r2 originates a new pseudonode LSP, r2.02-00, listing r1, r2 and r3 at metric 0.
    send: [{from: r2, to: sw1, label: "LSP r2.02-00", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.02-00"}}]
    tables: {"LSDB, LAN entries": {set: [[r2.02-00, "new: lists r1 r2 r3 at 0"]]}}
  - caption: All three routers re-originate their own LSPs so their TLV 22 points at r2.02 instead of r3.01.
    send:
      - {from: r1, to: sw1, label: "LSP r1.00-00", color: "#2b8a3e"}
      - {from: r3, to: sw1, label: "LSP r3.00-00", color: "#2b8a3e", at: 1.0}
      - {from: r2, to: sw1, label: "LSP r2.00-00", color: "#2b8a3e", at: 2.0}
    tables: {"LSDB, LAN entries": {set: [["r1, r2, r3 .00-00", "TLV 22 → r2.02"]]}}
  - caption: r3 purges its old pseudonode LSP by flooding it with Remaining Lifetime 0. The standard has every router keep the empty header for ZeroAgeLifetime, 60 s, long enough for the purge to reach every neighbor.
    send: [{from: r3, to: sw1, label: "r3.01-00 lifetime 0", color: "#c92a2a"}]
    tables: {"LSDB, LAN entries": {set: [[r3.01-00, "purged: lifetime 0, no TLVs, held 60 s"]]}}
```

In a real run the result is in the database. Here is `r3`'s copy of the LAN's entries in
`isis-broadcast-dis-dis-election-preemption`, about 90 seconds after `r2` took over:

```play
show: next
say: >-
  In a real run, the result is in the database. Here is r3's copy of the LAN's pseudonode LSPs in the
  election lab, about 90 seconds after r2 took over. The first is the LAN's new pseudonode, on r2's circuit
  a3. It is 62 bytes, sequence 1, and lists r2, r3 and r1 at metric 0. The second is the LAN's old
  pseudonode from when r3 was DIS, on r3's circuit 9d. It is just 27 bytes, a bare header, and the
  Holdtime in parentheses means its lifetime is 0. Because r3 purged its own LSP, FRR keeps that header
  for one maximum lifetime. The third is a pseudonode for r3's eth2, the direct cable to r1, on circuit
  9f. That two-router cable is still a broadcast circuit, so r3 is DIS there too: the waste that
  point-to-point mode removes.
card: [0, ~, 1, ~, 2, ~, ~, 3, ~]
mark: [(none), ~, [r2.a3-00, new LAN node (pseudonode)], ["62", "0x00000001"], [r3.9d-00, "old LAN node, purged"], ["27", "(1104)"], ~, [r3.9f-00, "r1–r3 cable, r3 is DIS"], ~]
```

```show
title: After the handover, in r3's database
text: r3 (FRR) about 90 s after Task 1 gave r2 priority 100; one LSP is revealed per step.
simplifies: Only the pseudonode LSPs; the three router LSPs are left out. Circuit IDs are FRR's own (0x9d, 0x9f, 0xa3).
scene:
  type: table
  from: "isis-broadcast-dis-dis-election-preemption, show isis database on r3 (FRR 10.4)"
tables:
  "r3's pseudonode LSPs":
    columns: [LSP ID, PduLen, seq, Holdtime, what it is]
    rows: []
simulate:
  - caption: r2.a3-00 is the LAN's new pseudonode, r2's circuit 0xa3. It is 62 bytes, sequence 1, and lists r2, r3 and r1 at metric 0.
    tables: {"r3's pseudonode LSPs": {set: [[r2.a3-00, "62", "0x00000001", "1094", "new LAN node (pseudonode)"]]}}
    mark: {"r3's pseudonode LSPs": {r2.a3-00: ok}}
  - caption: r3.9d-00 is the LAN's old pseudonode from when r3 was DIS. It is 27 bytes, a bare header, and the Holdtime in parentheses means its lifetime is 0. r3 purged its own LSP, so it keeps the header for one maximum lifetime.
    tables: {"r3's pseudonode LSPs": {set: [[r3.9d-00, "27", "0x00000002", "(1104)", "old LAN node, purged"]]}}
    mark: {"r3's pseudonode LSPs": {r3.9d-00: bad}}
  - caption: r3.9f-00 is a third pseudonode, for r3's eth2 to r1. That two-router cable is still a broadcast circuit, so r3 is DIS there, the waste point-to-point mode removes.
    tables: {"r3's pseudonode LSPs": {set: [[r3.9f-00, "51", "0x00000001", "1088", "r1–r3 cable, r3 is DIS"]]}}
    mark: {"r3's pseudonode LSPs": {r3.9f-00: warn}}
```

```quiz
question: "Why can IS-IS let a new DIS pre-empt the old one at once, when OSPF avoids that for its DR?"
choices:
  - text: "Every router is already Up with every other, so a new DIS only changes who originates the pseudonode LSP"
    correct: true
    why: "No adjacencies have to be rebuilt. The handover is a few LSPs: one new pseudonode LSP, updated router LSPs, and a purge."
  - text: "IS-IS keeps a backup DIS ready to take over"
    why: "IS-IS has no backup DIS. It doesn't need one, because nothing about the adjacencies depends on who the DIS is."
  - text: "The old DIS keeps its pseudonode LSP alive until the new one is ready"
    why: "The old DIS purges its pseudonode LSP as soon as it loses the role."
```

## How the DIS keeps the LAN in sync: periodic CSNPs

On a point-to-point link, every LSP gets an immediate Partial Sequence Numbers PDU (PSNP) acknowledgment. On a 10-router LAN, that would mean 9 PSNP frames for every LSP flooded: an acknowledgment storm.

```play
zoom: next
say: >-
  On a point-to-point link, every LSP gets an immediate acknowledgment, a Partial Sequence Numbers PDU, or
  PSNP. On a 10-router LAN, that would mean 9 PSNP frames for every LSP flooded: an acknowledgment storm.
  So on a broadcast LAN, nobody sends an immediate PSNP when a router floods a new LSP. Instead, the DIS
  runs a periodic roll call.
mark: [[Point-to-point link, an immediate PSNP], [10-router LAN acknowledging the same way, "9 PSNP frames for every LSP: an acknowledgment storm"], [Broadcast LAN, "no immediate PSNP; the DIS runs a periodic roll call"], ~]
```

| Link | How each flooded LSP is acknowledged |
|---|---|
| Point-to-point link | an immediate PSNP |
| 10-router LAN acknowledging the same way | 9 PSNP frames for every LSP: an acknowledgment storm |
| Broadcast LAN | no immediate PSNP; the DIS runs a periodic roll call |

Instead, broadcast LANs use a **periodic roll call** run **only by the DIS** (RFC 1142 §7.3.15 & §7.3.17):
- When any router floods a new LSP onto the LAN, nobody sends an immediate PSNP.
- Every **CSNP interval**, **only the DIS** multicasts a CSNP listing every LSP in its LSDB. The interval defaults to `10 s`, jittered by up to 25% so several DISs don't fall into step. Non-DIS routers send **zero** CSNPs.
- Each non-DIS router compares the DIS's CSNP against its own LSDB:
  - If the DIS lists an LSP that the router is missing (or a newer sequence number), the router sends a **PSNP** requesting it, and the DIS retransmits the LSP.
  - If the router holds a *newer* LSP than the DIS's CSNP, the router multicasts that newer LSP onto the LAN so the DIS and all peers catch up.

```play
zoom: next
say: >-
  Every CSNP interval, only the DIS multicasts a Complete Sequence Numbers PDU, or CSNP, listing every LSP
  in its database. The interval defaults to 10 seconds, jittered by up to 25 percent, so several DISs
  don't fall into step. The routers that aren't DIS send no CSNPs at all. Each of them compares the DIS's
  CSNP against its own database. Here r1 is missing r3's LSP, sequence 5, so it sends a PSNP requesting it.
  And the DIS sends that LSP onto the LAN, where every router receives it.
mark: ["L2 CSNP (every 10 s: full LSDB list)", ~, ["r1 (Non-DIS)", "r3 (Non-DIS)"], ~, ["Missing LSP r3.00-00 seq 5", "L2 PSNP (request r3.00-00)"], "L2 LSP r3.00-00 (Seq 5)"]
```

```mermaid
sequenceDiagram
  participant r1 as r1 (Non-DIS)
  participant r2 as r2 (DIS)
  participant r3 as r3 (Non-DIS)
  r2->>r1: L2 CSNP (every 10 s: full LSDB list)
  r2->>r3: L2 CSNP (every 10 s: full LSDB list)
  Note over r1: Missing LSP r3.00-00 seq 5
  r1->>r2: L2 PSNP (request r3.00-00)
  r2->>r1: L2 LSP r3.00-00 (Seq 5)
  r2->>r3: L2 LSP r3.00-00 (Seq 5)
```

```play
zoom: next
say: >-
  So each router that isn't DIS compares the CSNP with its own database, and there are two cases. If the
  DIS lists an LSP the router is missing, or a newer sequence number, the router sends a PSNP requesting
  it, and the DIS retransmits the LSP. If the router holds a newer LSP than the DIS's CSNP lists, it
  multicasts that newer LSP onto the LAN, so the DIS and all its peers catch up.
mark: [["an LSP it is missing, or a newer sequence number", an older copy than it holds], ["an LSP it is missing, or a newer sequence number", "sends a PSNP; the DIS retransmits the LSP"], [an older copy than it holds, multicasts its newer LSP onto the LAN]]
```

| The DIS's CSNP lists | The router that isn't DIS |
|---|---|
| an LSP it is missing, or a newer sequence number | sends a PSNP; the DIS retransmits the LSP |
| an older copy than it holds | multicasts its newer LSP onto the LAN |

<details class="deeper"><summary>Going deeper: how a CSNP describes a large database</summary>

A CSNP's fixed header names a range: **Start LSP ID** and **End LSP ID** (8 bytes each). The CSNP
promises "I have listed every LSP I hold between these two IDs". Each entry is 16 bytes (Remaining
Lifetime 2, LSP ID 8, Sequence Number 4, Checksum 2), and TLV 9 (LSP Entries) holds at most 15 of
them, so a full database needs many TLVs and, once the entries no longer fit in one PDU, several CSNPs (a 1492-byte CSNP has room for six full TLVs: (1492 − 33) ÷ 242 = 6, so 90 entries).

The first
starts at `0000.0000.0000.00-00`, the last ends at `ffff.ffff.ffff.ff-ff`, and the ranges in between
join up with no gaps.

The range matters because absence is information. If an LSP falls inside the range but isn't listed,
the DIS doesn't have it, so a router that does holds something newer and floods it onto the LAN.
That is how the roll call repairs gaps in both directions.

Requests are batched: a router that finds several stale entries sends one PSNP listing them all at
its next PSNP interval (FRR default 2 s), and the DIS then floods the requested LSPs to the LAN
multicast address, so every router that missed them catches up at once.

</details>

**What goes wrong:** Notice the built-in recovery delay. Say a switch microburst drops one multicast LSP on its way to `r1`. `r1` doesn't know it missed anything until the DIS's next CSNP arrives, up to one full CSNP interval later (`10 s` by default).

Step through a lost LSP on the LAN and the roll call that finds it:

```play
show: next
say: >-
  Notice the built-in recovery delay, and step through a lost LSP. r2 is DIS, and r1 and r2 both hold
  r3's LSP at sequence 4. r3 multicasts its new LSP, sequence 5. r2's copy arrives, but a switch
  microburst drops r1's copy on the way. Nobody sends a PSNP to acknowledge it; on a LAN, that would be a
  storm of acknowledgments. r1 has no idea it missed anything. It runs on the old copy, sequence 4, until
  the DIS's next CSNP, up to 10 seconds later. Now the DIS multicasts its CSNP, listing every LSP it
  holds, including r3's at sequence 5. The other routers send no CSNPs at all. r1 sees sequence 5 listed
  against its own 4, and asks for it with a PSNP. The DIS answers by sending the LSP back across the LAN
  to r1, and r1 is in sync again, at sequence 5.
card: [0, ~, 1, ~, ~, 2, ~, 3, ~, 4, ~]
mark: [(none), [r1, r2, "4"], r3, [r2, "5"], ~, [r1, stale], [r1, "4", stale], [r2, "5"], r2, [r1, r2, "5"], [r1, "5, in sync"]]
```

```show
title: The DIS's CSNP roll call repairs a lost LSP
text: r2 is DIS. r3 floods a new LSP, sequence 5, but r1's copy is lost.
simplifies: The ten-second CSNP interval is squeezed into one step; the multicast LSP is drawn per router.
stage:
  nodes:
    sw1: {at: [250, 130], kind: switch, label: the LAN}
    r1: {at: [40, 40]}
    r2: {at: [460, 40], label: DIS}
    r3: {at: [40, 230]}
  links: [r1-sw1, r2-sw1, r3-sw1]
tables:
  "r3.00-00 sequence held":
    columns: [router, sequence]
    rows:
      - [r1, "4"]
      - [r2, "4"]
simulate:
  - caption: r3 multicasts its new LSP, sequence 5. Nobody sends a PSNP to acknowledge it; on a LAN that would be a storm of acknowledgments.
    send:
      - {path: [r3, sw1, r2], label: "LSP r3 seq 5", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00", Sequence: "5"}}
      - {path: [r3, sw1, r1], label: "LSP r3 seq 5", color: "#2b8a3e", drop: "microburst", at: 1.0, pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00", Sequence: "5"}}
    tables: {"r3.00-00 sequence held": {set: [[r2, "5"]]}}
  - caption: r1 has no idea it missed anything. It runs on the old copy until the DIS's next CSNP, up to 10 s later.
    ports: {r1:sw1: {text: stale, tone: warn}}
  - caption: The DIS multicasts its CSNP listing every LSP it holds. The other routers send no CSNPs at all.
    send: [{from: r2, to: sw1, label: "CSNP: … r3 seq 5", color: "#1c7ed6", pdu: {proto: "IS-IS CSNP", "Source ID": "0000.0000.0002.00", Entries: "… r3 seq 5"}}]
  - caption: r1 sees sequence 5 listed against its own 4 and asks for it with a PSNP. The DIS sends the LSP and r1 is in sync again.
    send:
      - {path: [r1, sw1, r2], label: "PSNP: request r3", color: "#1c7ed6", pdu: {proto: "IS-IS PSNP", "Source ID": "0000.0000.0001.00", Purpose: "request r3"}}
      - {path: [r2, sw1, r1], label: "LSP r3 seq 5", color: "#2b8a3e", at: 2.0, pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00", Sequence: "5"}}
    ports: {r1:sw1: null}
    tables: {"r3.00-00 sequence held": {set: [[r1, "5, in sync"]]}}
```

```quiz
question: "On a broadcast LAN, a non-DIS router misses one multicast LSP. When does it find out?"
choices:
  - text: "When the DIS's next periodic CSNP lists a newer copy than it holds"
    correct: true
    why: "LANs don't acknowledge each LSP. The DIS's roll call every CSNP interval is what catches the gap, so recovery can take up to that interval."
  - text: "Immediately, because the sender waits for its PSNP acknowledgment"
    why: "That's how point-to-point links work. On a LAN, nobody acknowledges each LSP with a PSNP."
  - text: "When it next sends its own CSNP"
    why: "Non-DIS routers send no CSNPs on a LAN; only the DIS does."
```

## Why point-to-point beats broadcast on two-router links

FRRouting (FRR) treats an interface as broadcast by default ([FRR IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html)), and the Nokia Service Router Linux (SR Linux) guide's example output lists `broadcast` circuits too, so a `/31` cable between just two routers can end up as a LAN. Leaving such a link in `broadcast` mode costs three things:
- **Unnecessary pseudonode LSPs:** a 200-router backbone with 300 two-router Ethernet links creates 300 extra pseudonode LSPs and 300 extra vertices for SPF to traverse.
- **Slower loss recovery:** a dropped LSP waits up to `10 s` for the DIS's periodic CSNP instead of triggering an immediate P2P PSNP acknowledgment and retransmission.
- **No RFC 5303 protection:** broadcast links use TLV 6 instead of TLV 240, and remain exposed to DIS pre-emption churn.

```play
zoom: next
say: >-
  Every Ethernet interface defaults to broadcast in FRR, even when a /31 cable connects
  just two routers. Leaving such a link in broadcast mode costs three things. First, unnecessary
  pseudonode LSPs: a 200-router backbone with 300 two-router Ethernet links creates 300 extra pseudonode
  LSPs, and 300 extra vertices for SPF to traverse. Second, slower loss recovery: a dropped LSP waits up to
  10 seconds for the DIS's CSNP, instead of an immediate PSNP acknowledgment and retransmission. Third, no
  RFC 5303 protection: broadcast links use TLV 6 instead of TLV 240, and remain exposed to DIS pre-emption
  churn. RFC 5309 describes how to run such a link as point-to-point instead, and both ends must agree.
mark: [[Default in FRR, "broadcast, even on a /31 cable between just two routers"], [Unnecessary pseudonode LSPs, Slower loss recovery, No RFC 5303 protection], [Unnecessary pseudonode LSPs, "300 two-router links in a 200-router backbone: 300 extra pseudonode LSPs and 300 extra SPF vertices"], [Slower loss recovery, "a dropped LSP waits up to 10 s for the DIS's CSNP instead of an immediate PSNP"], [No RFC 5303 protection, "TLV 6 instead of TLV 240, and exposed to DIS pre-emption churn"], [RFC 5309 requires, "both ends of the link to agree; there is no fallback if they differ"]]
```

| Broadcast mode on a two-router link | What it means |
|---|---|
| Default in FRR | broadcast, even on a /31 cable between just two routers |
| Unnecessary pseudonode LSPs | 300 two-router links in a 200-router backbone: 300 extra pseudonode LSPs and 300 extra SPF vertices |
| Slower loss recovery | a dropped LSP waits up to 10 s for the DIS's CSNP instead of an immediate PSNP |
| No RFC 5303 protection | TLV 6 instead of TLV 240, and exposed to DIS pre-emption churn |
| RFC 5309 requires | both ends of the link to agree; there is no fallback if they differ |

**RFC 5309** (*Point-to-Point Operation over LAN in Link State Routing Protocols*) describes how to configure a two-router Ethernet link as `point-to-point` instead. Switch both ends together. If one end sends P2P Hellos (`09:00:2b:00:00:05`) while the other sends L2 LAN Hellos (`01:80:c2:00:00:15`), the adjacency never forms, and there is no fallback except a manual configuration change ([RFC 5309 §7](https://www.rfc-editor.org/rfc/rfc5309.html#section-7)).

**Where two-router LANs come from.** RFC 5309 lists three cases: Ethernet used as a long-haul link between two routers, a physical LAN with only two routers on it, and a VLAN with only two. Left alone, a link-state protocol treats all three as broadcast. It then pays for running a LAN without getting the benefits, which are less routing information and better flooding ([RFC 5309 §2](https://www.rfc-editor.org/rfc/rfc5309.html#section-2)).

<details class="deeper"><summary>Going deeper: who wrote RFC 5309</summary>

Naiming Shen and Alex Zinin edited [RFC 5309](https://www.rfc-editor.org/rfc/rfc5309.html), published in October 2008.

</details>

Step through converting a two-router link one end at a time:

```play
show: next
say: >-
  Step through converting a two-router link, one end at a time. r1 and r2 share one /31 Ethernet cable,
  both in the default broadcast mode, with r2 as DIS. In broadcast mode the cable gets a DIS, a pseudonode
  LSP and LAN Hellos, all for just two routers. Now r1 alone is switched to point-to-point. It sends
  point-to-point Hellos, which r2's broadcast state machine doesn't accept, and r1 ignores r2's LAN Hellos
  too. Each end ignores the other's Hellos, so the adjacency goes down when the Holding Time runs out, and
  stays down. Then r2 is switched to point-to-point as well, so both ends now send the same kind of Hello.
  Both use point-to-point Hellos with TLV 240, and the three-way handshake brings the adjacency Up. With no
  LAN, there is no DIS, so r2 purges its pseudonode LSP, r2.01-00. That's one fewer LSP and one fewer SPF
  vertex, and lost LSPs are now resent after a PSNP timeout instead of waiting for a CSNP.
card: [0, ~, 1, 2, ~, ~, 3, 4, 5, ~]
mark: [(none), [broadcast, "broadcast · DIS"], [r2.01-00 pseudonode, "yes"], p2p, r1, ~, [r2, p2p], [r1, r2, p2p], [r2, r2.01-00 pseudonode], [r2.01-00 pseudonode, purged]]
```

```show
title: Switching a two-router link to point-to-point
text: r1 and r2 share one /31 Ethernet cable, both in the default broadcast mode with r2 as DIS.
simplifies: One link; the two routers' other links and the SPF runs are not shown.
stage:
  nodes:
    r1: {at: [80, 130]}
    r2: {at: [480, 130]}
  links: [r1-r2]
start:
  ports: {r1:r2: broadcast, r2:r1: "broadcast · DIS"}
tables:
  "LSDB entries for this link":
    columns: [LSP, present]
    rows:
      - [r2.01-00 pseudonode, "yes"]
simulate:
  - caption: In broadcast mode the cable gets a DIS, a pseudonode LSP and LAN Hellos to 01:80:c2:00:00:15, all for just two routers.
    send:
      - {from: r1, to: r2, label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0001"}}
      - {from: r2, to: r1, label: "L2 LAN IIH", color: "#1c7ed6", at: 1.0, pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002"}}
  - caption: r1 alone is switched to point-to-point. It now sends point-to-point Hellos to 09:00:2b:00:00:05, which r2's broadcast state machine doesn't accept, and r1 ignores r2's LAN Hellos too. The adjacency drops.
    ports: {r1:r2: {text: p2p, tone: warn}}
    send: [{from: r1, to: r2, label: "P2P IIH", color: "#c92a2a", drop: "wrong Hello type", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0001"}}]
  - caption: r2 is switched to point-to-point as well, so both ends now send the same kind of Hello.
    ports: {r2:r1: {text: p2p, tone: warn}}
  - caption: Both now use point-to-point Hellos with TLV 240, and the three-way handshake brings the adjacency Up.
    ports: {r2:r1: {text: p2p, tone: ok}, r1:r2: {text: p2p, tone: ok}}
    send:
      - {from: r1, to: r2, label: "P2P IIH", color: "#2b8a3e", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0001"}}
      - {from: r2, to: r1, label: "P2P IIH", color: "#2b8a3e", at: 1.0, pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0002"}}
  - caption: With no LAN there is no DIS, so r2 purges r2.01-00. One fewer LSP and one fewer SPF vertex, and lost LSPs are now resent after a PSNP timeout instead of waiting for a CSNP.
    send: [{from: r2, to: r1, label: "r2.01-00 lifetime 0", color: "#c92a2a", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.01-00", Lifetime: "0 s", TLVs: "none (header only)"}}]
    tables: {"LSDB entries for this link": {set: [[r2.01-00 pseudonode, "purged"]]}}
```

```quiz
question: "Why do operators set two-router Ethernet links to point-to-point?"
choices:
  - text: "It removes a pointless DIS and pseudonode LSP, and gives explicit PSNP acknowledgments and TLV 240"
    correct: true
    why: "With only two routers there's nothing to summarize. Point-to-point mode shrinks the LSDB, recovers lost LSPs faster and protects against one-way links."
  - text: "Broadcast mode can't carry IPv4 routes on a /31"
    why: "Broadcast mode carries routes fine on a /31. It just adds overhead that two routers don't need."
  - text: "Point-to-point mode doesn't need Hellos"
    why: "Point-to-point links still exchange Hellos; they use a different Hello type with TLV 240."
```

## Seen in a running lab

In `isis-broadcast-dis-dis-election-preemption`, Task 1 raises `r2`'s priority on the LAN to 100 and
it takes the DIS role from `r3`. About 90 seconds later, on `r3` (FRR):

```play
zoom: next
say: >-
  In the election lab, Task 1 raises r2's priority on the LAN to 100, and r2 takes the DIS role from r3.
  About 90 seconds later, here is r3's neighbor table. On a LAN every router is Up with every other one:
  r3 lists both r2 and r1 on eth1. The SNPA column now holds each neighbor's real MAC address, because LAN
  Hellos list neighbors by MAC, in TLV 6. And eth2, the direct cable from r3 to r1, is still a broadcast
  circuit too, so it shows a MAC address as well.
mark: [(none), "r3# show isis neighbor", ["r2                  eth1        2  Up            29       aac1.ab61.0731", "r1                  eth1        2  Up            20       1a26.02ff.0001"], [SNPA, aac1.ab61.0731, 1a26.02ff.0001, 1a26.02ff.0002], "r1                  eth2        2  Up            20       1a26.02ff.0002"]
```

```text
r3# show isis neighbor
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r2                  eth1        2  Up            29       aac1.ab61.0731
 r1                  eth1        2  Up            20       1a26.02ff.0001
 r1                  eth2        2  Up            20       1a26.02ff.0002
```

On a LAN every router is `Up` with every other one: r3 lists both r2 and r1 on `eth1`. The SNPA
column now holds each neighbor's real MAC address, because LAN
Hellos list neighbors by MAC (TLV 6). `eth2`, the direct r1–r3 cable, is still a broadcast circuit
too, so it shows a MAC as well.

```play
zoom: next
say: >-
  Next, r3's interface detail. On eth1, the LAN, r3's own priority is 80, below r2's 100, so r3 is not DIS
  there. Its circuit ID, 9d, is the byte r3 would use as the pseudonode ID on that circuit. And the CSNP
  interval is 10 seconds; FRR spells it CNSP in this output.
mark: ["r3# show isis interface detail", "LAN Priority: 80, is not DIS", "Circuit Id: 0x9d", "CNSP interval: 10"]
```

```text
r3# show isis interface detail
Area core:
  Interface: eth1, State: Up, Active, Circuit Id: 0x9d
    Type: lan, Level: L2, SNPA: aac1.ab74.dae5
    Level-2 Information:
      Metric: 10, Active neighbors: 2
      Hello interval: 3, Holddown count: 10, Padding: no
      CNSP interval: 10, PSNP interval: 2
      LAN Priority: 80, is not DIS
...
```

```play
zoom: next
say: >-
  On eth2, the two-router link to r1, r3's circuit ID is 9f, and r3 is DIS: the waste that point-to-point
  mode removes.
mark: [["Circuit Id: 0x9f", "LAN Priority: 64, is DIS"]]
```

```text
  Interface: eth2, State: Up, Active, Circuit Id: 0x9f
    Type: lan, Level: L2, SNPA: aac1.abc1.147f
    Level-2 Information:
      Metric: 20, Active neighbors: 1
      Hello interval: 3, Holddown count: 10, Padding: no
      CNSP interval: 10, PSNP interval: 2
      LAN Priority: 64, is DIS
...
```

r3's own priority on the LAN is 80, below r2's 100, so it `is not DIS` there. On the two-router
`eth2` link it is DIS: the waste that `point-to-point` mode removes (previous section). The `Circuit Id` is the byte r3 would use as the pseudonode ID on that circuit.
(FRR spells the CSNP interval `CNSP` in this output.)

```play
zoom: next
say: >-
  In r3's database, three LSPs have a non-zero pseudonode byte. r2's LSP on circuit a3 is the LAN's
  pseudonode now that r2 is DIS. r3's LSP on circuit 9f is r3's pseudonode for the eth2 link. And r3's
  LSP on circuit 9d is the LAN's old pseudonode from when r3 was DIS: 27 bytes, a bare header, because it
  has been purged. FRR prints a purged LSP's holding time in parentheses: its remaining lifetime is 0.
  Because this is r3's own purged LSP, FRR keeps the header for one maximum lifetime before deleting it.
mark: [[r2.a3-00, r3.9d-00, r3.9f-00], r2.a3-00, r3.9f-00, "r3.9d-00             *     27", "(1104)", ~]
```

```text
r3# show isis database
Area core:
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  133   0x00000006  0x0e8e    1105    0/0/0
r2.00-00                   91   0x00000003  0xad73    1123    0/0/0
r2.a3-00                   62   0x00000001  0x74a4    1094    0/0/0
r3.00-00             *    119   0x00000002  0x4a32    1089    0/0/0
r3.9d-00             *     27   0x00000002  0x97c2   (1104)   0/0/0
r3.9f-00             *     51   0x00000001  0x29ff    1088    0/0/0
    6 LSPs
```

Three LSPs have a non-zero pseudonode byte. `r2.a3-00` is the LAN's pseudonode now that r2 is DIS.
`r3.9f-00` is r3's pseudonode for the `eth2` link (circuit `0x9f`). `r3.9d-00` is the LAN's old
pseudonode from when r3 was DIS (circuit `0x9d`): 27 bytes, a bare header, because it has been
purged. FRR prints a purged LSP's holding time in parentheses: its remaining lifetime is 0. Because
this is r3's own purged LSP, FRR keeps the header for one maximum lifetime before deleting it. The new pseudonode's contents:

```play
zoom: next
say: >-
  And here are the new pseudonode's contents: one edge to each router on the LAN, every one at metric 0.
  So the pseudonode adds nothing to a path's cost; the real cost is each router's own metric toward the
  pseudonode.
mark: ["(Metric: 0)", ~]
```

```text
r3# show isis database detail r2.a3-00
...
r2.a3-00                   62   0x00000001  0x74a4    1093    0/0/0
  Extended Reachability: 0000.0000.0002.00 (Metric: 0)
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
```

One edge to each router on the LAN, every one at metric 0, so the pseudonode adds nothing to a path's
cost; the real cost is each router's own metric towards the pseudonode.

Step through r3's view after the handover, one command at a time:

```show
title: r3 on the LAN after the handover
text: r3 (FRR) in isis-broadcast-dis-dis-election-preemption, about 90 s after Task 1.
simplifies: The outputs above, trimmed to the lines this lesson reads.
scene: {type: terminal, host: "r3 (FRR 10.4)", prompt: "r3#", from: "isis-broadcast-dis-dis-election-preemption, FRR 10.4 on pyite/frr (README output)"}
simulate:
  - caption: On a LAN every router is Up with every other. r3 lists r2 and r1 on eth1, each with its real MAC address in SNPA, because LAN Hellos name neighbors by MAC.
    run:
      cmd: show isis neighbor
      out: |
         System Id           Interface   L  State         Holdtime SNPA
         r2                  eth1        2  Up            29       aac1.ab61.0731
         r1                  eth1        2  Up            20       1a26.02ff.0001
         r1                  eth2        2  Up            20       1a26.02ff.0002
      hl: {"aac1.ab61.0731": info, "1a26.02ff.0001": info}
  - caption: r3's priority on the LAN is 80, below r2's 100, so r3 is not DIS there. Circuit Id 0x9d is the byte its pseudonode used when it was.
    run:
      cmd: show isis interface detail
      out: |
          Interface: eth1, State: Up, Active, Circuit Id: 0x9d
            Type: lan, Level: L2, SNPA: aac1.ab74.dae5
              Metric: 10, Active neighbors: 2
              LAN Priority: 80, is not DIS
      hl: {"LAN Priority: 80, is not DIS": warn, "0x9d": info}
  - caption: The LAN's new pseudonode, r2.a3-00, has one edge to each router on the LAN, every one at metric 0, so it adds nothing to a path's cost.
    run:
      cmd: show isis database detail r2.a3-00
      out: |
        r2.a3-00                   62   0x00000001  0x74a4    1093    0/0/0
          Extended Reachability: 0000.0000.0002.00 (Metric: 0)
          Extended Reachability: 0000.0000.0003.00 (Metric: 0)
          Extended Reachability: 0000.0000.0001.00 (Metric: 0)
      hl: {"(Metric: 0)": ok}
```

## Summary

- IS-IS draws a shared LAN as one extra node, the pseudonode. Ten routers then need 20 directed edges instead of 90.
- Each router lists the pseudonode at its own interface metric, and the pseudonode lists every router at metric 0, so crossing the LAN costs one metric.
- On a LAN a router brings a neighbor Up when it finds its own MAC address in TLV 6 of that neighbor's Hello. Every router becomes Up with every other one.
- The highest priority wins the DIS election and the highest MAC address breaks a tie. Priority 0 can still win, there is no backup, and a better router takes over at once.
- In a handover the new DIS originates a new pseudonode LSP, every router points its own LSP at it, and the old DIS purges the old one.
- LSPs on a LAN are not acknowledged one by one. The DIS multicasts a CSNP every 10 seconds by default, and routers use it to find and repair gaps.
- A link with only two routers is better run as point-to-point. That removes the pseudonode and gives faster loss recovery, but both ends must be switched.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pseudonode | A node in the map that stands for the LAN itself | Why a shared LAN needs a pseudonode |
| Designated Intermediate System (DIS) | The elected router that acts for the pseudonode | Why a shared LAN needs a pseudonode |
| Pseudonode LSP | The LSP that lists every router on the LAN at metric 0 | Why a shared LAN needs a pseudonode |
| LAN Hello | The Hello multicast on a broadcast circuit, with a separate type for each level | LAN Hellos and TLV 6 neighbor verification |
| IS Neighbors (TLV 6) | The Hello field that lists the MAC addresses the sender has recently heard | LAN Hellos and TLV 6 neighbor verification |
| Subnetwork Point of Attachment (SNPA) | IS-IS's name for an interface's MAC address on a LAN | LAN Hellos and TLV 6 neighbor verification |
| LAN ID | The Hello field that names the router the sender thinks is DIS | DIS election, pre-emption, and handover |
| Pre-emption | The rule that a router with a higher priority takes the DIS role at once | DIS election, pre-emption, and handover |
| Purge | An LSP header flooded with a lifetime of 0 to withdraw the LSP | What happens during a DIS handover |
| Periodic CSNP | The DIS's regular list of every LSP it holds | How the DIS keeps the LAN in sync: periodic CSNPs |
| CSNP interval | How often the DIS sends that list, 10 seconds by default | How the DIS keeps the LAN in sync: periodic CSNPs |
| Point-to-point over LAN | Running a two-router Ethernet link as a point-to-point circuit (RFC 5309) | Why point-to-point beats broadcast on two-router links |

## Check your understanding

1. Four routers share a broadcast LAN with default interface metric `10`. What is the total IS-IS path cost from `r1` to `r4` across the pseudonode, and why is it not `20`?

   <details class="deeper"><summary>Answer</summary>

   `10`. `r1` advertises metric `10` to the pseudonode, and the pseudonode LSP advertises metric `0` back to every attached router (`r1`, `r2`, `r3`, `r4`), so `10 + 0 = 10`.

   </details>

2. On a shared LAN, `r1` has priority `64` and MAC `02:aa:00:00:00:01`; `r2` has priority `64` and MAC `02:bb:00:00:00:02`; `r3` joins later with priority `100` and MAC `02:00:00:00:00:03`. Who is DIS before and after `r3` joins?

   <details class="deeper"><summary>Answer</summary>

   Before `r3` joins, `r2` is DIS (tied at priority `64`, higher MAC wins). As soon as `r3` joins, `r3` pre-empts `r2` immediately because priority `100 > 64`, even though `r3`'s MAC is lower.

   </details>

3. On a broadcast LAN where `r2` is DIS, `r1` and `r3` show `CSNP sent = 0` on their LAN interfaces. Is something broken?

   <details class="deeper"><summary>Answer</summary>

   No — that is normal broadcast behavior. Only the DIS sends periodic CSNPs on a LAN; non-DIS routers only receive CSNPs and send PSNPs if they are missing an LSP.

   </details>

4. Why does configuring `point-to-point` on only one end of a two-router Ethernet link break the adjacency?

   <details class="deeper"><summary>Answer</summary>

   The `point-to-point` end sends P2P IIHs (PDU Type 17) to `09:00:2b:00:00:05`, while the `broadcast` end sends LAN IIHs (PDU Type 15/16) to `01:80:c2:00:00:14` or `15`. The two PDU types and state machines do not interoperate.

   </details>

## Where you'll see this

- `isis-broadcast-dis-lan-dis-pseudonode`: joining a three-router Ethernet bridge, full-mesh `Up` adjacencies, and inspecting a pseudonode LSP.
- `isis-broadcast-dis-dis-election-preemption`: deterministic DIS priority `100`, immediate pre-emption, and purged pseudonode headers (`ZeroAgeLifetime`).
- `isis-broadcast-dis-dis-csnp-sync`: tuning the DIS CSNP interval to `5 s` and confirming non-DIS routers send zero CSNPs.
- `isis-broadcast-dis-p2p-over-lan`: converting a two-router Ethernet cable to RFC 5309 point-to-point and eliminating its redundant pseudonode.

## Reference

- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: the ARPANET method assumed point-to-point links and a full-mesh LAN would be extremely inefficient; the pseudonode, the designated router elected by priority then data-link address, the five-router, 100-end-system example (r5.17), multicast flooding without acknowledgments and the periodic CSNP (§5, §7)
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): the IS-IS standard (free download from ISO)
- [RFC 1142 §3.6.7, §7.3.15, §7.3.21, §8.4, §8.4.3, §8.4.4](https://www.rfc-editor.org/rfc/rfc1142.html): OSI IS-IS Intra-domain Routing Protocol (the ISO/IEC 10589 text)
- [RFC 5303](https://www.rfc-editor.org/rfc/rfc5303.html): Three-Way Handshake for IS-IS Point-to-Point Adjacencies
- [RFC 5309](https://www.rfc-editor.org/rfc/rfc5309.html): Point-to-Point Operation over LAN in Link State Routing Protocols; the three two-router cases, and LAN overhead without the benefits (§2); both ends must agree (§7)
- [FRR IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): interfaces are broadcast by default
- [FRR isisd source, isis_lsp.c `lsp_purge()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lsp.c): FRR purges by clearing the LSP body and setting Remaining Lifetime to 0 (adding POI and hostname TLVs when `purge-originator` is on); `lsp_pack_pdu()` then computes a fresh checksum, so FRR purges carry a non-zero checksum
- [FRR isisd source, isis_lsp.c `lsp_print_vty()` and `lsp_purge()`](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_lsp.c): `show isis database` prints an LSP whose Remaining Lifetime is 0 with its hold time in parentheses; FRR holds its own purged LSPs for `max-lsp-lifetime` before deleting them
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults such as MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s, Hello 3 s × 10, priority 64
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults
- [FRR isisd source, isis_pdu.c and isis_dr.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_dr.c): FRR keeps its configured Hello interval and Holding Time while DIS, and a new DIS purges the previous DIS's pseudonode LSP
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled

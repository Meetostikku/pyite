# IS-IS hierarchy: levels, areas, ATT bit, leaking, and summarization

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol: every
router floods a description of its links and computes its own paths over the shared map
(`isis-primer`). The readings and labs so far ran one flat map.

**What this lesson covers.** In a flat link-state network, every link flap anywhere floods a Link State Protocol Data Unit (LSP) to every router, and every router reruns Shortest Path First (SPF). To grow past one flooding domain, Intermediate System to Intermediate System (IS-IS) splits the network into two tiers: **Level 1 (L1)** local areas, joined by a **Level 2 (L2)** backbone (Request for Comments (RFC) 1195 [§1.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.2) and [§3.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-3.2)).

**Where the idea came from.** Two levels were part of IS-IS from the start: its designers at Digital
Equipment Corporation (DEC) built them in for networks too big for one map. The first Part starts with
their reasons. Route leaking between the levels came later, and its Part says why.

**Where this lesson fits.** It comes right before the levels series, whose first lab,
`isis-levels-levels-and-att-bit`, builds the border between an area and the backbone. The IPv6
reading, `isis-reading-ipv6-multi-topology`, follows the series.

## Before you start

This lesson assumes the earlier IS-IS readings. You should know:

- the parts of a Network Entity Title, above all the area address;
- how routers form adjacencies and flood LSPs, and how SPF adds up metrics;
- that TLV 135 in an LSP lists IPv4 prefixes with their metrics;
- longest-prefix match and default routes;
- OSPF areas and Area Border Routers, for comparison.

## Two levels and link-based area borders

Why two levels at all? Picture a router with a fixed amount of memory, in a
network that keeps growing. Digital Equipment Corporation (DEC), which designed IS-IS for its DECnet
Phase V network, listed four ways growth overloads a link-state protocol (Perlman, Callon and Shand, 1993, §6): the database no longer fits
in memory, computing routes takes too much processor time, keeping every database up to date takes
too much bandwidth, and with so many links, something is always changing somewhere.

Their decision was **to partition the network into areas: Level 1 routers keep track of every node
and link in their own area, and Level 2 routers keep track only of where the areas are**. Every
address starts with its area, so a Level 1 router that sees a destination in another area just sends
the packet toward a Level 2 router, without knowing anything about the area inside. The designers
compared it to country codes in phone numbers, which let a call reach another country without knowing
how that country's phone network is built.

```play
zoom: next
say: >-
  Why two levels at all? Picture a router with a fixed amount of memory, in a network
  that keeps growing. Digital Equipment Corporation, which designed IS-IS for its DECnet Phase V network,
  listed four ways growth overloads a link-state protocol. The database no longer fits in memory. Computing
  routes takes too much processor time. Keeping every database up to date takes too much bandwidth. And with
  so many links, something is always changing somewhere.
mark: [(none), (none), (none), "the database no longer fits in memory", "computing routes takes too much processor time", "keeping every database up to date takes too much bandwidth", "something is always changing somewhere"]
```

```mermaid
flowchart LR
  G["a network that keeps growing"] --> M["the database no longer fits in memory"]
  G --> C["computing routes takes too much processor time"]
  G --> B["keeping every database up to date takes too much bandwidth"]
  G --> U["something is always changing somewhere"]
```

```play
show: next
say: >-
  Here is a small network, still flat. A link flaps at r4, and the change floods to every router, so r1
  stores it too and reruns its calculation. The designers' answer was to split the network into areas. r1 and
  r2 are in area 49.0001, and r3 and r4 in area 49.0002. Level 1 routers keep track of every node and link in
  their own area, and Level 2 routers keep track only of where the areas are. Now the same flap floods only
  inside area 49.0002, and r1 hears nothing about it. When r1 has a packet for area 49.0002, it just sends it
  toward a Level 2 router, without knowing anything about the area inside. The designers compared it to
  country codes in phone numbers, which let a call reach another country without knowing how that
  country's phone network is built.
card: [{still: 0}, 1, 2, ~, ~, 3, 4, ~]
mark: [[r1, r2, r3, r4], ["every router and link", "flap"], ["area 49.0001", "area 49.0002"], ~, ["area 49.0001 only", "area 49.0002 only", "area 49.0001 + where areas are", "area 49.0002 + where areas are"], ["flap", "area 49.0001 only"], "toward Level 2", ~]
```

```show
title: One flat network, then two levels
text: Four routers in a row, first in one flat network, then split into two areas.
simplifies: Four routers stand for a network too big for one database; the Level 2 LSPs and the Attached bit, which tells r1 where Level 2 is, are left for the next Part.
stage:
  nodes:
    r1: {at: [40, 130]}
    r2: {at: [260, 30]}
    r3: {at: [480, 30]}
    r4: {at: [700, 130]}
  links: [r1-r2, r2-r3, r3-r4]
tables:
  "What each router keeps":
    columns: [router, keeps]
    rows:
      - [r1, "-"]
      - [r2, "-"]
      - [r3, "-"]
      - [r4, "-"]
simulate:
  - caption: A flat network. A link at r4 flaps, and the change floods to every router, so r1 stores it too and reruns SPF.
    send: [{path: [r4, r3, r2, r1], label: LSP, color: "#2b8a3e"}]
    ports: {r3:r4: {text: flap, tone: bad}}
    tables: {"What each router keeps": {set: [[r1, every router and link], [r2, every router and link], [r3, every router and link], [r4, every router and link]]}}
  - caption: Split into areas, r1 and r2 in area 49.0001, r3 and r4 in area 49.0002. Level 1 keeps every node and link of its own area; Level 2, on r2 and r3, keeps only where the areas are.
    ports: {r3:r4: null, r1:r2: {text: area 49.0001, tone: info}, r4:r3: {text: area 49.0002, tone: info}, r2:r3: {text: Level 2, tone: ok}, r3:r2: {text: Level 2, tone: ok}}
    tables: {"What each router keeps": {set: [[r1, area 49.0001 only], [r2, area 49.0001 + where areas are], [r3, area 49.0002 + where areas are], [r4, area 49.0002 only]]}}
  - caption: The same link flaps again. Its Level 1 LSP floods only inside area 49.0002, and r1 hears nothing about it.
    send: [{from: r4, to: r3, label: L1 LSP, color: "#2b8a3e"}]
    ports: {r3:r4: {text: flap, tone: bad}}
  - caption: r1 has a packet for area 49.0002. The area doesn't match its own, so r1 sends it toward Level 2, and r2 carries it on, like a country code on a phone number.
    send: [{path: [r1, r2, r3, r4], label: dst area 49.0002, color: "#e8590c"}]
    ports: {r2:r1: {text: toward Level 2, tone: ok}}
```

The standard stops at two levels, which its designers judged enough even for very large domains (see the fold below).

<details class="deeper"><summary>Going deeper: why stop at two levels?</summary>

The 1990 text of the standard gives its designers' reasons. Router memory was cheap enough that large areas were quite feasible, and they judged two levels of routing enough for very large domains. They thought it unlikely that one organization would want to run a domain much larger than that. Past a certain size, they added, administrative boundaries often become the main concern. And more levels would mean more address parts to assign by hand, with more room for mistakes ([RFC 1142 §B.2.1.3](https://www.rfc-editor.org/rfc/rfc1142.html#appendix-B.2.1.3)).

</details>

In Open Shortest Path First (OSPF), area borders run *through* an Area Border Router (ABR): one interface belongs to Area 0 and another to Area 1. IS-IS works differently. Every router's **Network Entity Title (NET)** puts the *entire router* in one Area Address (for example, `49.0001`). So **area borders sit on the links between routers**, not inside a router.

Each IS-IS router operates in one of three roles:
- **Level 1 (L1) router:** routes strictly inside its own area. It maintains only an L1 Link-State Database (LSDB) and knows nothing about other areas.
- **Level 2 (L2) router:** forms the inter-area backbone. It maintains only an L2 LSDB and learns routes from every area.
- **Level 1/Level 2 (L1/L2) border router:** runs **two completely separate LSDBs and two independent SPF runs** — one for its local L1 area and one for the L2 backbone.

```play
zoom: next
say: >-
  To grow past one flooding domain, IS-IS splits
  the network into two tiers: Level 1 local areas, joined by a Level 2 backbone. In OSPF, an area border runs
  through a router, with one interface in each area. IS-IS works differently. Every router's Network Entity
  Title puts the entire router in one area address: here r1, r2 and r3 are all in area 49.0001. So in IS-IS,
  the area border sits on the links between routers, here the two border links to r4. Each IS-IS router has
  one of three roles. A Level 1 router, like r1, routes only inside its own area. It keeps only a Level 1
  link-state database, and knows nothing about other areas. A Level 2 router, like r4, forms the backbone
  between areas. It keeps only a Level 2 database, and learns routes from every area. And a border router
  that runs both levels, like r2 and r3, keeps two completely separate databases and runs two independent
  SPF calculations: one for its own area, and one for the backbone. Just like OSPF Area 0, the Level 2
  backbone, here r2, r3 and r4, must stay in one piece.
mark: [["Area 49.0001 (L1)", "Area 49.0002 (L2)"], (none), ~, ["r1 (L1)", "r2 (L1/L2)", "r3 (L1/L2)"], ["L2 m100 (border link)", "L2 m10 (border link)"], ["r1 (L1)", "r2 (L1/L2)", "r3 (L1/L2)", "r4 (L2)"], "r1 (L1)", ~, "r4 (L2)", ~, ["r2 (L1/L2)", "r3 (L1/L2)"], ["r2 (L1/L2)", "r3 (L1/L2)", "r4 (L2)", "L2 m100 (border link)", "L2 m10 (border link)"]]
```

```mermaid
flowchart LR
  subgraph A1["Area 49.0001 (L1)"]
    r1["r1 (L1)"] ---|"L1 m10"| r2["r2 (L1/L2)"]
    r1 ---|"L1 m20"| r3["r3 (L1/L2)"]
  end
  subgraph A2["Area 49.0002 (L2)"]
    r4["r4 (L2)"]
  end
  r2 ---|"L2 m100 (border link)"| r4
  r3 ---|"L2 m10 (border link)"| r4
```

Which adjacencies form depends on both the routers' levels and whether their Area Addresses match:

```play
zoom: next
say: >-
  Which adjacencies form depends on two things: the levels the two routers run, and whether their area
  addresses match. A Level 1 router and another Level 1 router, or a border, must share the area address, and
  form a Level 1 adjacency only. A Level 2 router meets a Level 2 router or a border at Level 2 only, and the
  area doesn't matter. Two border routers in the same area form both a Level 1 and a Level 2 adjacency,
  unless an interface is restricted to one level. Two border routers in different areas form Level 2 only.
  And a Level 1 router cabled to a Level 2 router forms no adjacency at all, because they share no level. So
  the key rule is this: Level 1 requires a matching area address, and Level 2 ignores area addresses, which
  lets the backbone stitch different areas together.
mark: [["Must match", "Not required", "Yes (same area)", "No (different areas)", "Any"], ["L1 or L1/L2", "Must match", "Level 1 only"], ["L2 or L1/L2", "Not required", "Level 2 only"], ["Yes (same area)", "Both L1 and L2 (unless restricted per interface)"], ["No (different areas)", "Level 2 only (no Level 1)"], ["Any", "None (incompatible levels)"], ["Must match", "Not required"]]
```

| Router A | Router B | Area Addresses match? | Adjacency formed |
|---|---|---|---|
| L1 | L1 or L1/L2 | **Must match** | Level 1 only |
| L2 | L2 or L1/L2 | Not required | Level 2 only |
| L1/L2 | L1/L2 | Yes (same area) | Both L1 and L2 (unless restricted per interface) |
| L1/L2 | L1/L2 | No (different areas) | Level 2 only (no Level 1) |
| L1 | L2 | Any | **None** (incompatible levels) |

<details class="deeper"><summary>Going deeper: two databases, the IS Type bits, and areas with more than one address</summary>

**Truly separate.** An L1/L2 router keeps two databases, floods Level 1 LSPs (PDU Type 18) only on
Level 1 adjacencies and Level 2 LSPs (PDU Type 20) only on Level 2 ones, and runs SPF twice. A link
that carries both levels carries both sets of Hellos (on a shared Local Area Network (LAN)) or one Hello listing both levels (on
point-to-point), and has two metrics, one per level.

Nothing learned at one level enters the other
except through the two explicit rules below: automatic L1→L2 propagation, and the Attached (ATT) bit or leaking coming down.

**IS Type.** The last two bits of every LSP's flags byte say what the originator is: 1 for a Level 1
router, 3 for a router that also runs Level 2. Its main use is the Level 1 SPF: a router that
receives an L1 LSP with IS Type 3 knows the sender is a border.

**Partition repair, the "P" bit.** The International Organization for Standardization (ISO) standard ISO/IEC 10589 includes a way for two halves of a split Level 1
area to repair themselves through Level 2 (a virtual link). It is optional (§7.2.10), and the routers in this module don't advertise it (the P in every `ATT/P/OL` you'll see is 0), so here a split Level 1 area stays split: design areas with two paths
between their borders.

**An area with three addresses.** A router may hold several area addresses, three by default (Type-Length-Value (TLV) 1 in its LSPs),
and every Level 1 router computes the area's address set as the union of all of them. Two Level 1
routers become neighbors if they share *any* one. RFC 1195 gives changing an area's address as one reason
for this ([RFC 1195 §1.2](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.2)).

</details>

Notice the key rule: **Level 1 requires a matching Area Address; Level 2 ignores Area Addresses**, so the backbone can stitch different areas together. Just like OSPF Area 0, the L2 backbone must stay in one piece. Every L2 and L1/L2 router must be able to reach every other L2 router without crossing an L1-only router.

Step through which adjacencies the diagram's four routers form, and the databases each one ends up
holding:

```play
show: next
say: >-
  Now step through the four routers. r1, r2 and r3 are in area 49.0001, and r4 is a Level 2 router in area
  49.0002. r1 is Level 1 only, and it shares area 49.0001 with r2 and r3, so it sends Level 1 Hellos on both
  of its links, and two Level 1 adjacencies come up. r1 holds a single database, the Level 1 one for its area.
  Next, r2 and r3 send Level 2 Hellos to r4. r4 is in a different area, but that doesn't matter at Level 2, so
  both border links come up at Level 2. r4 holds only the backbone database. Now r2 and r3 each hold two
  separate databases, one for the area and one for the backbone, and they run SPF twice. So the area border is
  on the r2 to r4 and r3 to r4 links, not inside a router. What if r1 had been put in area 49.0002 by
  mistake? Its Level 1 Hellos would then carry area 49.0002, which no longer matches r2's and r3's area, so
  both border routers drop them, and r1 would have no adjacencies at all.
card: [{still: 0}, ~, 1, ~, 2, ~, ~, 3, ~, ~, 4]
mark: [(none), ["L1 · 49.0001", "L1/L2 · 49.0001", "L2 · 49.0002"], "L1 Up", [r1, "area 49.0001"], ["L2 m100", "L2 m10"], "L2 Up", r4, [r2, r3], ["L2 m100", "L2 m10"], (none), ["area mismatch", "no adjacency"]]
```

```show
title: Two levels on four routers
text: Area 49.0001 holds r1, r2 and r3; r4 is a Level 2 router in area 49.0002.
simplifies: One Hello per adjacency; LSP flooding is summed up in the table.
stage:
  nodes:
    r1: {at: [40, 130], label: "L1 · 49.0001"}
    r2: {at: [260, 30], label: "L1/L2 · 49.0001"}
    r3: {at: [260, 230], label: "L1/L2 · 49.0001"}
    r4: {at: [480, 130], label: "L2 · 49.0002"}
  links: [{r1-r2: L1 m10}, {r1-r3: L1 m20}, {r2-r4: L2 m100}, {r3-r4: L2 m10}]
tables:
  "LSDBs held":
    columns: [router, Level 1 LSDB, Level 2 LSDB]
    rows:
      - [r1, "-", "-"]
      - [r2, "-", "-"]
      - [r3, "-", "-"]
      - [r4, "-", "-"]
simulate:
  - caption: r1 is Level 1 only. It shares area 49.0001 with r2 and r3, so Level 1 adjacencies form on both its links.
    send:
      - {from: r1, to: r2, label: "L1 IIH 49.0001", color: "#1c7ed6", pdu: {proto: "IS-IS L1 IIH", "Source ID": "0000.0000.0001", Area: "49.0001"}}
      - {from: r1, to: r3, label: "L1 IIH 49.0001", at: 0.8, color: "#1c7ed6", pdu: {proto: "IS-IS L1 IIH", "Source ID": "0000.0000.0001", Area: "49.0001"}}
    ports: {r1:r2: {text: L1 Up, tone: ok}, r1:r3: {text: L1 Up, tone: ok}}
    tables: {"LSDBs held": {set: [[r1, "area 49.0001", none]]}}
  - caption: r2 and r3 meet r4 on Level 2. r4 is in area 49.0002, which doesn't matter at Level 2, so both border links come Up as Level 2.
    send:
      - {from: r2, to: r4, label: "L2 IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 IIH", "Source ID": "0000.0000.0002"}}
      - {from: r3, to: r4, label: "L2 IIH", at: 0.8, color: "#1c7ed6", pdu: {proto: "IS-IS L2 IIH", "Source ID": "0000.0000.0003"}}
    ports: {r4:r2: {text: L2 Up, tone: ok}, r4:r3: {text: L2 Up, tone: ok}}
    tables: {"LSDBs held": {set: [[r4, none, backbone]]}}
  - caption: r2 and r3 now hold two separate databases and run two separate SPFs, one for the area and one for the backbone. The area border is on the r2–r4 and r3–r4 links, not inside a router.
    tables: {"LSDBs held": {set: [[r2, "area 49.0001", backbone], [r3, "area 49.0001", backbone]]}}
  - caption: Had r1 been put in area 49.0002 by mistake, its Level 1 Hellos would no longer match r2's and r3's area, and r1 would have no adjacencies at all.
    send:
      - {from: r1, to: r2, label: "L1 IIH 49.0002", color: "#c92a2a", drop: "area mismatch", pdu: {proto: "IS-IS L1 IIH", "Source ID": "0000.0000.0001", Area: "49.0002"}}
      - {from: r1, to: r3, at: 0.8, color: "#c92a2a", drop: "area mismatch"}
    ports: {r1:r2: {text: no adjacency, tone: bad}, r1:r3: {text: no adjacency, tone: bad}}
```

```quiz
question: "An L1-only router and an L2-only router are cabled together. What adjacency forms?"
choices:
  - text: "None: they share no level"
    correct: true
    why: "An adjacency forms per level, and needs both ends to run that level. Level 1 and Level 2 alone have nothing in common."
  - text: "Level 2, because Level 2 ignores areas"
    why: "Level 2 ignores areas, but the L1-only router doesn't run Level 2 at all."
  - text: "Level 1, if their areas match"
    why: "The L2-only router doesn't run Level 1, so the area never gets compared."
```

## Automatic L1→L2 propagation and the Attached (ATT) bit

By default, prefix flow across levels is one-way:
- **L1 → L2 is automatic:** an L1/L2 border takes every Internet Protocol (IP) prefix in its L1 LSDB and advertises it in its L2 LSP (Type-Length-Value (TLV) 135), with its total L1 metric. So backbone routers like `r4` know every L1 subnet and its exact cost through each border.
- **L2 → L1 does NOT happen by default:** a Level 1 router keeps only its own area's topology and sends everything else to the nearest Level 2 router ([RFC 1195 §1.3](https://www.rfc-editor.org/rfc/rfc1195.html#section-1.3)). An L1 router like `r1` never receives individual L2 prefixes.

```play
show: "Prefixes go up; the ATT bit comes down"
say: >-
  By default, prefixes cross the levels in one direction only. The table tracks two prefixes: r1's own
  192.168.1.0/24, which r4 should learn, and r4's own 192.168.2.0/24, which r1 should learn. r1 floods its Level 1 LSP, carrying its own prefix, to both borders, r2 and r3. Level 1 to
  Level 2 is automatic: each border takes every IP prefix in its Level 1 database, and advertises it in its own
  Level 2 LSP, in TLV 135, with its total Level 1 metric. So a backbone router like r4 knows every Level 1
  subnet, and its exact cost through each border. Level 2 to Level 1 does not happen by default. A Level 1 router like
  r1 sends traffic for other areas to the nearest Level 2 router: by default it never receives individual
  Level 2 prefixes, so it never learns 192.168.2.0/24.
card: [{still: 0}, ~, 1, 2, ~, ~, ~]
mark: [(none), [r4, r1], (none), (none), r4, r1, r1]
```

How, then, does `r1` reach destinations outside Area `49.0001`? International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.2.9 (RFC 1142 §7.2.9) defines the **Attached (ATT) bit** in the flags byte of every Level 1 LSP header (`P | ATT | Overload (OL) | IS Type`).

```play
zoom: next
say: >-
  So how does r1 reach destinations outside area 49.0001? The ISO standard for IS-IS defines the Attached bit,
  or ATT bit, in the flags byte of every Level 1 LSP header. The byte starts with the partition repair bit, P.
  Then come four attached bits, one for each of the standard's four metric types. Then the overload bit, OL,
  and two bits that give the originating router's level. IP routers use only one of the four attached bits:
  ATT Default, attached through the default metric. Here it is set to 1, as in a Level 1 LSP from an attached
  router.
mark: [(none), [a, b, c, d], P, [a, b, c, d], [OL, IS Type], d, d]
```

```figure
type: header
title: "LSP flags byte, in a Level 1 LSP from an attached router"
note: "Layout from ISO/IEC 10589."
width: 8
fields:
  - {name: "Partition Repair", short: "P", bits: 1, about: "Whether the router supports repairing a partitioned Level 1 area"}
  - {name: "ATT Error", bits: 1, about: "Attached via the error metric; IP routers do not use it"}
  - {name: "ATT Expense", bits: 1, about: "Attached via the expense metric; IP routers do not use it"}
  - {name: "ATT Delay", bits: 1, about: "Attached via the delay metric; IP routers do not use it"}
  - {name: "ATT Default", bits: 1, value: 1, highlight: true, about: "Attached via the default metric: this router reaches other areas through Level 2"}
  - {name: "LSP Database Overload", short: "OL", bits: 1, about: "Overload: other routers must not send transit traffic through this router"}
  - {name: "IS Type", bits: 2, about: "Level of the originating router: 1 means Level 1, 3 means Level 2"}
```

```play
show: "Prefixes go up; the ATT bit comes down"
say: >-
  A border router sets the ATT bit to 1 in its Level 1 LSP when its Level 2 SPF finds it can reach at least one
  other area. Here r2 and r3 are both up at Level 2 with r4, a router in another area, 49.0002, so both send
  their Level 1 LSPs to r1 with the ATT bit set. In practice the border needs a working Level 2 path to some
  router whose area address differs from its own. A Level 2 neighbor in the same area, with nothing beyond it,
  is not enough. And r1 still has no route for 192.168.2.0/24. When r1 runs its Level 1 SPF and sees LSPs with
  the ATT bit set, it will install a default route toward its nearest border with the bit set, by Level 1
  cost. r2 is 10 away and r3 is 20, so which border does the default point at?
card: [{still: 2}, 3, ~, ~, ~, ~, ~]
mark: [(none), "ATT=1", ~, ~, "none (no L2 routes)", "ATT=1", ["L1 m10", "L1 m20"]]
think: 4
wait: 1
```

```play
show: "Prefixes go up; the ATT bit comes down"
say: >-
  r2, because 10 is less than 20. r1 installs the default route, 0.0.0.0/0, via r2, and sends everything
  outside its area there, with no view of the backbone beyond it.
card: [4, ~]
mark: [[r1, "0.0.0.0/0", "r2 (cost 10)"], ~]
```

An L1/L2 router sets `ATT = 1` in its L1 LSP **when its Level 2 SPF finds it can reach at least one other area** (ISO/IEC 10589 §7.2.9.2). Strictly, this is the Default-metric ATT bit, `attached-default`. In practice it needs a working Level 2 path to some router whose Area Address differs from its own. A Level 2 neighbor in the same area, with nothing beyond it, is not enough. Check how your own routers decide.

On the receiving side: when `r1` runs L1 SPF and sees one or more L1 LSPs with `ATT = 1`, it installs a default route (`0.0.0.0/0`). The default points to its **nearest `ATT = 1` border router**, by L1 cost.

Step through both directions: area prefixes going up automatically, and only a default coming down:

```show
title: Prefixes go up; the ATT bit comes down
text: r1 has 192.168.1.0/24 attached; r4 has 192.168.2.0/24.
simplifies: Prefix metrics are left out; one LSP per router stands for each flood.
stage:
  nodes:
    r1: {at: [40, 130], label: "L1 · 49.0001"}
    r2: {at: [260, 30], label: "L1/L2 · 49.0001"}
    r3: {at: [260, 230], label: "L1/L2 · 49.0001"}
    r4: {at: [480, 130], label: "L2 · 49.0002"}
  links: [{r1-r2: L1 m10}, {r1-r3: L1 m20}, {r2-r4: L2 m100}, {r3-r4: L2 m10}]
tables:
  "Routes learned":
    columns: [router, prefix, via]
    rows:
      - [r4, 192.168.1.0/24, "-"]
      - [r1, 192.168.2.0/24, "-"]
simulate:
  - caption: r1 floods its Level 1 LSP with 192.168.1.0/24 to r2 and r3.
    send:
      - {from: r1, to: r2, label: "L1 LSP: 192.168.1/24", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r1.00-00", "IP Reach": "192.168.1/24"}}
      - {from: r1, to: r3, label: "L1 LSP: 192.168.1/24", at: 0.8, color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r1.00-00", "IP Reach": "192.168.1/24"}}
  - caption: Level 1 to Level 2 is automatic. r2 and r3 copy every Level 1 prefix into their Level 2 LSPs with its Level 1 cost, so r4 learns 192.168.1.0/24 through both borders.
    send:
      - {from: r2, to: r4, label: "L2 LSP: 192.168.1/24", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.1/24"}}
      - {from: r3, to: r4, label: "L2 LSP: 192.168.1/24", at: 0.8, color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.1/24"}}
    tables: {"Routes learned": {set: [[r4, 192.168.1.0/24, "r2 or r3, by cost"]]}}
  - caption: Level 2 to Level 1 does not happen by default, so r1 never learns 192.168.2.0/24. Instead r2 and r3, each Up at Level 2 with a router in another area, set ATT = 1 in their Level 1 LSPs.
    send:
      - {from: r2, to: r1, label: "L1 LSP, ATT=1", color: "#1c7ed6", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r2.00-00", "ATT bit": "1"}}
      - {from: r3, to: r1, label: "L1 LSP, ATT=1", at: 0.8, color: "#1c7ed6", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "ATT bit": "1"}}
    ports: {r2:r1: {text: ATT=1, tone: ok}, r3:r1: {text: ATT=1, tone: ok}}
    tables: {"Routes learned": {set: [[r1, 192.168.2.0/24, "none (no L2 routes)"]]}}
  - caption: r1 installs 0.0.0.0/0 toward the nearest router with ATT set. r2 is 10 away and r3 is 20, so the default points at r2.
    tables: {"Routes learned": {set: [[r1, "0.0.0.0/0", "r2 (cost 10)"]]}}
```

```quiz
question: "r2 is L1/L2 in area 49.0001. Its only Level 2 neighbor is r3, also in 49.0001, and r3 has no Level 2 path to any other area. Does r2 set the ATT bit?"
choices:
  - text: "No: ATT needs a Level 2 path to a different area"
    correct: true
    why: "ATT says 'I can reach other areas', and r2's Level 2 SPF finds none. A Level 2 neighbor in the same area proves nothing unless the backbone beyond it reaches another area."
  - text: "Yes: any Level 2 adjacency is enough"
    why: "Then L1 routers could send outside traffic to a router with no way out of the area."
  - text: "Yes, but only if r3 also sets it"
    why: "Each router decides alone, from its own Level 2 adjacencies; it never copies a neighbor's ATT bit."
```

### The suboptimal exit problem

Relying solely on the ATT bit is like taking whichever highway on-ramp is closest to your house without checking whether that highway is backed up for ten miles. Look at our diagram above.

Inside Area `49.0001`, `r2` is closer to `r1` (`L1 metric 10`) than `r3` (`L1 metric 20`). Both `r2` and `r3` have L2 adjacencies to `r4` (Area `49.0002`), so both set `ATT = 1`. `r1` installs `0.0.0.0/0` via `r2` because `10 < 20`, with **no visibility** into the L2 backbone metrics beyond `r2` and `r3`.

On the backbone, however, `r2–r4` is a slow backup Wide Area Network (WAN) link (`L2 metric 100`), while `r3–r4` is fast fiber (`L2 metric 10`). Outbound traffic `r1 → r4` takes the slow north path (`10 + 100 + 10 = 120`). Return traffic `r4 → r1` sees the exact L1→L2 metrics, so it takes the fast south path (`10 + 20 + 10 = 40`).

That asymmetric, suboptimal exit can happen in any L1 area with more than one exit that relies on the ATT bit alone.

Step through the round trip between `r1` and `r4`:

```play
show: next
say: >-
  Relying on the ATT bit alone is like taking whichever highway on-ramp is closest to your house, without
  checking whether that highway is backed up for ten miles. Inside the area, r2 is closer to r1, at metric 10,
  than r3, at metric 20. Both borders reach r4, so both set the ATT bit, and r1 sends traffic for r4 to r2,
  with no view of the backbone metrics beyond. But on the backbone, r2 to r4 is a slow backup WAN link, at metric
  100, while r3 to r4 is fast fiber, at metric 10. So outbound traffic from r1 to r4 takes the slow north path:
  10 plus 100 plus 10, a cost of 120. Return traffic from r4 to r1 sees the exact Level 1 metrics through both
  borders, so it takes the fast south path: 10 plus 20 plus 10, a cost of 40. The flow is both suboptimal and
  asymmetric, and that can happen in any Level 1 area with more than one exit that relies on the ATT bit alone.
card: [{still: 0}, ~, 1, ~, ~, 2, 3]
mark: [(none), ["L1 m10", "L1 m20"], (none), ["slow · 100", "L2 m10"], ["r1 r2 r4", "10 + 100 + 10 = 120"], ["r4 r3 r1", "10 + 20 + 10 = 40"], ["10 + 100 + 10 = 120", "10 + 20 + 10 = 40"]]
```

```show
title: Nearest exit out, best path back
text: r1 follows its default route to the nearest ATT router; r4 sees the real costs.
simplifies: Only the loopback-to-loopback flow is shown, with the costs from the text.
stage:
  nodes:
    r1: {at: [40, 130], label: "L1 · 49.0001"}
    r2: {at: [260, 30], label: "L1/L2 · 49.0001"}
    r3: {at: [260, 230], label: "L1/L2 · 49.0001"}
    r4: {at: [480, 130], label: "L2 · 49.0002"}
  links: [{r1-r2: L1 m10}, {r1-r3: L1 m20}, {r2-r4: L2 m100}, {r3-r4: L2 m10}]
tables:
  "Path chosen":
    columns: [direction, path, cost]
    rows:
      - [r1 to r4, "-", "-"]
      - [r4 to r1, "-", "-"]
simulate:
  - caption: r1 has only its default route, pointing at r2 because r2 is nearest in the area. It can't see the slow r2–r4 link behind r2.
    send: [{path: [r1, r2, r4], label: "dst r4", color: "#e8590c"}]
    ports: {r2:r4: {text: slow · 100, tone: bad}}
    tables: {"Path chosen": {set: [[r1 to r4, "r1 r2 r4", "10 + 100 + 10 = 120"]]}}
  - caption: r4 knows r1's prefixes through both borders with their real costs, so it picks r3 at 40.
    send: [{path: [r4, r3, r1], label: "dst r1", color: "#c2255c"}]
    tables: {"Path chosen": {set: [[r4 to r1, "r4 r3 r1", "10 + 20 + 10 = 40"]]}}
  - caption: Outbound traffic crawls over the slow link and the return comes back the fast way. The flow is both suboptimal and asymmetric, purely because r1 can't see past the nearest exit.
```

```quiz
question: "In the example, why does r1 send its traffic for r4 over the slow r2–r4 link?"
choices:
  - text: "r1 only has a default route to the nearest ATT router, r2, and can't see the backbone costs"
    correct: true
    why: "An L1 router knows nothing beyond its area. It picks the exit by Level 1 cost alone: r2 at 10 beats r3 at 20."
  - text: "r2 has the higher priority on the backbone"
    why: "Priority is for Designated Intermediate System (DIS) elections on shared LANs; it has no part in choosing an exit."
  - text: "r4 tells r1 to use r2"
    why: "r4 is Level 2 only and never sends anything into r1's Level 1 area."
```

## Fixing suboptimal exits: RFC 5302 L2→L1 route leaking

How can `r1` see the true end-to-end costs without flooding the whole backbone into L1? **RFC 5302** (*Domain-Wide Prefix Distribution with Two-Level IS-IS*) lets L1/L2 border routers **leak** selected L2 prefixes down into Level 1. Each leaked prefix rides in TLV 135 and carries its real total L2 metric.

Worked example for prefix `192.168.2.0/24` (metric `10` on `r4`):
- `r2` learns `192.168.2.0/24` in L2 at cost `100 + 10 = 110`, and leaks it into L1 with `metric = 110`.
- `r3` learns `192.168.2.0/24` in L2 at cost `10 + 10 = 20`, and leaks it into L1 with `metric = 20`.
- `r1` computes two L1 paths to `192.168.2.0/24`: via `r2` (`10 + 110 = 120`) vs via `r3` (`20 + 20 = 40`).
- Longest-prefix match prefers the leaked `/24` over the ATT-bit `0.0.0.0/0`, and L1 SPF picks `r3` (cost `40`). Forward and return paths are now both optimal and symmetric.

Step through the leak:

```play
show: next
say: >-
  How can r1 see the true end-to-end costs, without flooding the whole backbone into Level 1? RFC 5302 lets
  border routers leak selected Level 2 prefixes down into Level 1. Each leaked prefix rides in TLV 135, and
  carries its real total Level 2 metric. Right now, r1 has only its default route, via r2, at cost 10. r4's
  prefix, 192.168.2.0/24, has metric 10 on r4, and r2 learns it in Level 2 at 100 plus 10, a cost of 110. r2
  leaks it into Level 1 with metric 110, and with the up-down bit set to 1. So r1 now has a path via r2, at
  10 plus 110, a cost of 120. r3 learns the same prefix at 10 plus 10, a cost of 20, and leaks it with metric
  20, also with the up-down bit set to 1. Via r3, r1's cost is 20 plus 20, just 40. A packet for 192.168.2.10
  matches both the default route via r2 and the /24 via r3. Which one does it use?
card: [{still: 0}, ~, ~, ~, ~, 1, ~, 2, ~, ~, ~]
mark: [(none), ~, ~, "0.0.0.0/0", (none), ~, "192.168.2.0/24 via r2", (none), "192.168.2.0/24 via r3", ["0.0.0.0/0", "192.168.2.0/24 via r3"], ~]
think: 4
wait: 1
```

```show
title: Leaking 192.168.2.0/24 into the area
text: r2 and r3 both leak r4's prefix into Level 1 with their real Level 2 costs.
simplifies: The prefix sits on r4 with metric 10; Level 1 LSP floods are drawn once per border.
stage:
  nodes:
    r1: {at: [40, 130], label: "L1 · 49.0001"}
    r2: {at: [260, 30], label: "L1/L2 · 49.0001"}
    r3: {at: [260, 230], label: "L1/L2 · 49.0001"}
    r4: {at: [480, 130], label: "L2 · 49.0002"}
  links: [{r1-r2: L1 m10}, {r1-r3: L1 m20}, {r2-r4: L2 m100}, {r3-r4: L2 m10}]
tables:
  "r1's routes for 192.168.2.10":
    columns: [prefix, via, cost]
    rows:
      - ["0.0.0.0/0", r2, "10"]
simulate:
  - caption: r2 knows 192.168.2.0/24 at 100 + 10 = 110 and leaks it into Level 1 with that metric and Up/Down = 1.
    send: [{from: r2, to: r1, label: "L1: 192.168.2/24 m110 U/D=1", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.2/24 m110", "Up/Down": "1"}}]
    tables: {"r1's routes for 192.168.2.10": {set: [["192.168.2.0/24 via r2", r2, "10 + 110 = 120"]]}}
  - caption: r3 knows it at 10 + 10 = 20 and leaks it with metric 20 and Up/Down = 1.
    send: [{from: r3, to: r1, label: "L1: 192.168.2/24 m20 U/D=1", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.2/24 m20", "Up/Down": "1"}}]
    tables: {"r1's routes for 192.168.2.10": {set: [["192.168.2.0/24 via r3", r3, "20 + 20 = 40"]]}}
  - caption: The /24 beats the default by longest-prefix match, and SPF picks r3 at 40. Traffic now leaves through the fast exit, the same way the return traffic comes in.
    send: [{path: [r1, r3, r4], label: "dst 192.168.2.10", color: "#e8590c"}]
```

```play
show: Leaking 192.168.2.0/24 into the area
say: >-
  The /24 via r3. Longest-prefix match prefers the leaked /24 over the default route, whatever the costs, and
  among the two leaked copies, Level 1 SPF picks r3, at 40. Now traffic leaves through the fast exit, the same
  way the return traffic comes in, so the forward and return paths are both optimal and symmetric.
card: [{still: 2}, 3, ~]
mark: ["192.168.2.0/24 via r3", ["0.0.0.0/0", "192.168.2.0/24 via r2", "192.168.2.0/24 via r3"], "192.168.2.0/24 via r3"]
```

```quiz
question: "After leaking, r1 has both a default route via r2 and 192.168.2.0/24 via r3. Which does a packet for 192.168.2.10 use?"
choices:
  - text: "192.168.2.0/24 via r3: the longer prefix always wins"
    correct: true
    why: "Forwarding picks the longest matching prefix first; metrics only compare routes for the same prefix."
  - text: "The default via r2, because r2 is nearer"
    why: "Nearness decides between equal prefixes. A /24 beats a /0 whatever the costs."
  - text: "Both, shared equally"
    why: "They are different prefixes, so they never share traffic; the /24 takes it all."
```

The price of leaking is more prefixes, so more memory, transmission and computation. LSPs still stay inside their own area ([RFC 5302 §1.2](https://www.rfc-editor.org/rfc/rfc5302.html#section-1.2)).

<details class="deeper"><summary>Going deeper: why leaking was added</summary>

Better paths were one reason of three. Tony Li, Tony Przygienda and Henk Smit first described leaking in October 2000, in RFC 2966. The other two reasons involve Border Gateway Protocol (BGP), which compares Interior Gateway Protocol (IGP) costs to pick the nearest exit from a network. Operators also copied the IS-IS metric into the Multi-Exit Discriminator, the hint that tells a neighboring network the best way in. A Level 1 router with only a default route knows neither cost ([RFC 5302 §1.1](https://www.rfc-editor.org/rfc/rfc5302.html#section-1.1)).

</details>

### The Up/Down bit: stopping inter-level loops

Leaking L2 routes into an area with two L1/L2 borders creates a loop hazard straight away. `r2` and `r3` share Area `49.0001`, so `r2` receives `r3`'s leaked L1 LSP for `192.168.2.0/24`. Look at `r2`'s cost comparison:
- `r2`'s direct L2 path to `r4`: `100 + 10 = 110`.
- `r2`'s L1 path through `r1` and `r3`: `10 (r2→r1) + 20 (r1→r3) + 20 (r3's leaked metric) = 50`.

Without loop prevention, `r2` would prefer the cheaper L1 route (`50 < 110`) and install it. And because L1→L2 propagation is automatic, it would re-advertise `192.168.2.0/24` **right back up into Level 2**. That risks a routing loop between the levels: if r4 then withdrew the prefix, the two borders could keep each other's stale copy alive.

**RFC 5302 §2–§3** stops this with a single flag: the **Up/Down bit**, the top bit of TLV 135's control byte ([RFC 5305 §4.1](https://www.rfc-editor.org/rfc/rfc5305.html#section-4.1)).

Step through the loop the bit prevents:

```play
show: next
say: >-
  Leaking Level 2 routes into an area with two borders creates a loop hazard straight away. r2 and r3 share
  area 49.0001, so r3's leaked LSP for 192.168.2.0/24 floods across the area, and reaches r2 through r1. r2's
  own Level 2 path to r4 costs 100 plus 10, which is 110. Its Level 1 path through r1 and r3 costs 10, plus
  20, plus r3's leaked metric of 20, which is just 50. Without loop prevention, r2 would prefer the cheaper
  Level 1 route, and because Level 1 to Level 2 propagation is automatic, it would advertise 192.168.2.0/24
  right back up into Level 2. That risks a routing loop between the levels: if r4 then withdrew
  the prefix, the two borders could keep each other's stale copy alive. RFC 5302 stops this with a single flag, the
  up-down bit. Every prefix leaked from Level 2 into Level 1 must have the up-down bit set to 1, meaning this
  route has already traveled down. And a border must never advertise a prefix with the up-down bit set back
  up into Level 2, so r2 never sends this one to r4, and the backbone stays loop-free. On top of that, r2
  keeps preferring its own Level 2 route when deciding what to advertise into Level 2.
card: [{still: 0}, 1, ~, ~, 2, ~, 3, ~, ~, ~]
mark: [(none), (none), "own Level 2 path", "via r1 and r3 in Level 1", (none), (none), (none), "via r1 and r3 in Level 1", ["via r1 and r3 in Level 1", "never (U/D = 1)"], "own Level 2 path"]
```

```show
title: The Up/Down bit stops a leak going back up
text: r2 hears r3's leaked 192.168.2.0/24 through r1, cheaper than its own Level 2 path.
simplifies: Only r2's decision is shown; r3 makes the same one for r2's leak.
stage:
  nodes:
    r1: {at: [40, 130], label: "L1 · 49.0001"}
    r2: {at: [260, 30], label: "L1/L2 · 49.0001"}
    r3: {at: [260, 230], label: "L1/L2 · 49.0001"}
    r4: {at: [480, 130], label: "L2 · 49.0002"}
  links: [{r1-r2: L1 m10}, {r1-r3: L1 m20}, {r2-r4: L2 m100}, {r3-r4: L2 m10}]
tables:
  "r2's options for 192.168.2.0/24":
    columns: [source, cost, may go into Level 2]
    rows:
      - [own Level 2 path, "100 + 10 = 110", "yes"]
simulate:
  - caption: r3's leaked prefix floods across the area and reaches r2 through r1.
    send: [{path: [r3, r1, r2], label: "L1: 192.168.2/24 U/D=1", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.2/24", "Up/Down": "1"}}]
    tables: {"r2's options for 192.168.2.0/24": {set: [[via r1 and r3 in Level 1, "10 + 20 + 20 = 50", "-"]]}}
  - caption: Without the bit, r2 would treat it like any Level 1 prefix and advertise it into Level 2. If r4 then withdrew the prefix, r2 and r3 could keep each other's stale copy alive, and traffic for it would loop between the levels.
    send: [{from: r2, to: r4, label: "L2: 192.168.2/24", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.2/24"}}]
  - caption: With Up/Down = 1 set, r2 must never advertise it into Level 2. It keeps preferring its own Level 2 route when deciding what to advertise, and the backbone stays loop-free.
    send: [{from: r2, to: r4, label: "L2: 192.168.2/24", color: "#c92a2a", drop: "Up/Down = 1", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.2/24", "Up/Down": "1"}}]
    tables: {"r2's options for 192.168.2.0/24": {set: [[via r1 and r3 in Level 1, "50", "never (U/D = 1)"]]}}
```

```quiz
question: "Why must every prefix leaked from Level 2 into Level 1 carry Up/Down = 1?"
choices:
  - text: "So no other L1/L2 router advertises it back into Level 2 and starts a loop"
    correct: true
    why: "Another border can hear the leak more cheaply than its own Level 2 path. The bit marks it 'already came down', so it never goes back up."
  - text: "So L1 routers prefer it over their default route"
    why: "Longest-prefix match already does that. The bit is purely about loops between levels."
  - text: "To tell r1 the destination is reachable"
    why: "The name is misleading: it means 'leaked down a level', not up or down in the sense of reachable."
```

```play
zoom: next
say: >-
  The bit lives in TLV 135, Extended IP Reachability, which carries one entry per prefix. Each entry starts
  with a 32-bit metric, the cost to reach the prefix. Then comes a control byte. Its top bit is the up-down
  bit, set when the prefix was leaked down from Level 2 into Level 1. Next is the sub-TLV present bit, and
  six bits of prefix length. Then the prefix itself, in just enough bytes to hold that length.
mark: [Type, Metric, (none), a, [b, c], Prefix]
```

```figure
type: header
title: "TLV 135 Extended IP Reachability, one prefix entry"
note: "Layout from RFC 5305 §4."
fields:
  - {name: "Type", bits: 8, value: "135"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the prefix entry below can repeat"}
  - {name: "Metric", bits: 32, about: "Cost to reach the prefix"}
  - {name: "Up/Down", bits: 1, highlight: true, about: "Set when the prefix was leaked down from Level 2 into Level 1"}
  - {name: "Sub-TLV Present", bits: 1, about: "Set when sub-TLVs follow the prefix"}
  - {name: "Prefix Length", bits: 6, about: "Number of bits in the prefix"}
  - {name: "Prefix", bytes: "0-4", about: "Just enough bytes to hold the prefix length"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Present only when Sub-TLV Present is 1"}
  - {name: "Sub-TLVs", bytes: var, about: "Optional extra attributes of the prefix"}
```

```play
zoom: next
say: >-
  So the rule is ironclad. Here r3 leaks 192.168.2.0/24 from Level 2 into Level 1, and sets the up-down bit
  to 1. Inside the area, r1 sees it at cost 40. r2 hears it with the up-down bit set, and RFC 5302 says it
  must never advertise that prefix back into Level 2. And when a border decides what to advertise into Level
  2, it prefers native Level 2 routes over Level 1 routes with the up-down bit set.
mark: [(none), ["L2 Backbone192.168.2.0/24", "r3 leaks L2->L1sets Up/Down = 1"], "Area 49.0001 (L1)r1 sees cost 40", ["r2 hears Up/Down = 1", "RFC 5302 Rule:NEVER re-advertiseUp/Down = 1 to L2"], ["L2 Backbone192.168.2.0/24", "r2 hears Up/Down = 1"]]
```

```mermaid
flowchart LR
  L2["L2 Backbone<br/>192.168.2.0/24"] -->|"r3 leaks L2->L1<br/>sets Up/Down = 1"| L1["Area 49.0001 (L1)<br/>r1 sees cost 40"]
  L1 -->|"r2 hears Up/Down = 1"| BLOCK["RFC 5302 Rule:<br/>NEVER re-advertise<br/>Up/Down = 1 to L2"]
```

The rule is ironclad:
1. Any prefix leaked from Level 2 down into Level 1 **MUST** have `Up/Down = 1` (meaning "this route has already traveled down"). RFC 7794 adds a second marker in a sub-TLV (see the fold below).
2. An L1/L2 router **MUST NEVER** advertise a prefix with `Up/Down = 1` back up into Level 2.
3. In addition, an L1/L2 router prefers native L2 routes over L1 `Up/Down = 1` routes when deciding what to advertise into L2.

<details class="deeper"><summary>Going deeper: the preference order that backs up the Up/Down bit</summary>

The Up/Down bit does two jobs. Besides blocking re-advertisement, it lowers the route's rank: RFC 5302 §3.2 makes a router choose between routes to the same prefix by *type first, metric second*:

1. Level 1 routes from inside the area (Up/Down = 0).
2. Level 2 routes, including area prefixes other borders propagated upward.
3. Level 2 routes leaked down into Level 1 (Up/Down = 1).
4. Routes with external metrics, in the same order.

So in the example, `r2` keeps its own Level 2 route at cost 110 over the leaked Level 1 copy at cost
50: the leaked copy ranks lower, whatever its metric. Only a router with no Level 2 route at all, like
`r1`, uses the leaked copy, and there the cheaper of the two leaked copies wins.

**Newer flags.** RFC 7794 adds a Prefix Attributes sub-TLV to TLV 135 with three flags: **X**
(external: the prefix was redistributed from another protocol), **R** (re-advertised: copied from another level,
in either direction) and **N** (node: this prefix identifies the router itself, as a loopback does).
RFC 7794 §2.1 defines R as set when a prefix has been leaked
from one level to another in either direction, so unlike Up/Down it also marks an upward leak. Its §2.2 adds
sub-TLVs that carry the router ID of the router that first advertised a leaked prefix ([RFC 7794](https://www.rfc-editor.org/rfc/rfc7794.html#section-2.1)).

**Another way to fix exits.** Without leaking, a border can originate an explicit default route into Level 1 with a metric that reflects its real distance to the outside (FRR: `default-information originate ipv4 level-1 always metric …`), so Level 1 routers compare honest costs instead of just the nearest ATT bit. The `isis-levels-route-leaking-frr` lab does this, because FRR 10.4 has no inter-level leaking. A router can also be told not to install the ATT default at all (FRR: `attached-bit receive ignore`).

</details>

## L1→L2 area summarization

One reason to run Level 1 areas is to keep local subnet churn out of the Level 2 backbone. Without summarization, every `/24` or `/30` inside Area `49.0001` is advertised individually into L2; if one access link flaps, every backbone router runs SPF.

**L1→L2 summarization** (RFC 1195 §3.2) configures an aggregate prefix (for example, `192.168.0.0/23`) on the L1/L2 border routers:
- As long as at least one matching component prefix (`192.168.1.0/24`) exists in the L1 LSDB, the border suppresses the individual `/24`s in L2 and advertises only `192.168.0.0/23`.
- RFC 1195 §3.2 has the summary's L2 metric configured by hand along with the address. Nokia Service Router Linux (SR Linux) in this module's labs instead gives the summary the **lowest L1 metric** among its active component prefixes (`20` on `r2`, `30` on `r3`), so check what your platform does.
- Backbone router `r4` compares `100 + 20 = 120` via `r2` against `10 + 30 = 40` via `r3` and still chooses the optimal path.

Step through a summary on both borders. Here `r1` has `192.168.1.0/24` attached:

```play
show: next
say: >-
  One reason to run Level 1 areas is to keep local subnet churn out of the Level 2 backbone.
  Without summarization, every prefix inside area 49.0001, including r1's 192.168.1.0/24, goes into Level 2
  one by one, and if one access link flaps, every backbone router runs SPF. Level 1 to Level 2 summarization,
  from RFC 1195, configures an aggregate prefix on the border routers, here 192.168.0.0/23. As long as at
  least one matching component prefix, here 192.168.1.0/24, exists in its Level 1 database, each border holds
  back the individual /24s in Level 2, and advertises only 192.168.0.0/23. RFC 1195 has the summary's Level 2
  metric configured by hand, but Nokia SR Linux, in this module's labs, gives it the lowest Level 1 metric
  among its active components: 20 on r2, and 30 on r3. So backbone router r4 compares 100 plus 20, which is
  120, via r2, against 10 plus 30, which is 40, via r3, and it still chooses the optimal path, through r3.
card: [{still: 0}, 1, ~, 2, ~, 3]
mark: [(none), "192.168.1.0/24", (none), ["192.168.1.0/24", "192.168.0.0/23"], "192.168.0.0/23", "192.168.0.0/23"]
```

```show
title: One /23 instead of every /24
text: r2 and r3 both summarize the area as 192.168.0.0/23.
simplifies: The component prefix's metric is chosen so the summary costs 20 at r2 and 30 at r3, as in the text.
stage:
  nodes:
    r1: {at: [40, 130], label: "L1 · 49.0001"}
    r2: {at: [260, 30], label: "L1/L2 · 49.0001"}
    r3: {at: [260, 230], label: "L1/L2 · 49.0001"}
    r4: {at: [480, 130], label: "L2 · 49.0002"}
  links: [{r1-r2: L1 m10}, {r1-r3: L1 m20}, {r2-r4: L2 m100}, {r3-r4: L2 m10}]
tables:
  "r4's routes into the area":
    columns: [prefix, via r2, via r3]
    rows:
      - [192.168.1.0/24, "-", "-"]
simulate:
  - caption: Without a summary every Level 1 prefix, including 192.168.1.0/24, goes into Level 2 one by one, and a flap on any of them makes the whole backbone run SPF.
    tables: {"r4's routes into the area": {set: [[192.168.1.0/24, "listed", "listed"]]}}
  - caption: With the summary configured, each border sees a matching component prefix in Level 1, holds back the /24s and advertises only 192.168.0.0/23, at the lowest cost of its components.
    send:
      - {from: r2, to: r4, label: "L2: 192.168.0.0/23 m20", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.0.0/23 m20"}}
      - {from: r3, to: r4, label: "L2: 192.168.0.0/23 m30", at: 0.8, color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.0.0/23 m30"}}
    tables: {"r4's routes into the area": {set: [[192.168.1.0/24, "hidden", "hidden"], [192.168.0.0/23, "100 + 20 = 120", "10 + 30 = 40"]]}}
  - caption: r4 still picks the better border, r3, because the summary carries a real cost.
    send: [{path: [r4, r3, r1], label: "dst 192.168.1.10", color: "#e8590c"}]
```

**What goes wrong with summarization:**
- **Asymmetric configuration:** If `r2` summarizes to `192.168.0.0/23` while `r3` forgets and keeps advertising `192.168.1.0/24`, longest-prefix match forces all backbone traffic through `r3` regardless of metrics. Always configure identical summaries on every border of an area.
- **Unallocated space loops:** If traffic arrives at `r2` for an unused address inside `192.168.0.0/23` (say `192.168.0.55`) and `r2` does not install a **discard (null) route** for the summary, `r2` can bounce packets back onto a default route until Time to Live (TTL) expires.
- **Partitioned L1 area:** If an L1 area splits into two disconnected halves behind `r2` and `r3` (with no direct L1 link between them), both borders may still advertise the same summary `192.168.0.0/23` into L2 — causing backbone routers to blackhole traffic sent to the wrong half. Interconnect redundant L1/L2 borders inside L1.

The first two are easy to miss, so step through them:

```play
show: next
say: >-
  Summarization can go wrong, and two of the mistakes are easy to miss. Mistake one is an asymmetric
  configuration. r2 advertises the summary, 192.168.0.0/23, but r3 forgets it, and keeps advertising
  192.168.1.0/24. For a packet to 192.168.1.10, the /24 is the longer match, so r4 sends all of that traffic to
  r3, whatever the metrics say. So always configure identical summaries on every border of an area. Mistake
  two is unallocated space. A packet for 192.168.0.55, an unused address inside the /23, arrives at r2. r2 has
  no more specific route, and without a discard route for the summary, it can bounce the packet back onto a
  default route until its Time to Live runs out. With a discard route, also called a null route, installed
  for the /23 summary, r2 drops the packet at once instead.
card: [{still: 0}, ~, 1, 2, ~, ~, 3, ~, 4]
mark: [(none), ~, ["192.168.0.0/23", "192.168.1.0/24"], ["192.168.1.0/24", "r3, longer match"], (none), (none), (none), "default route", ["discard route for the /23", "dropped at once"]]
```

```show
title: Two summary mistakes
text: First r3 forgets the summary; then a packet arrives for unused space inside the /23.
simplifies: Two separate what-ifs on the same four routers.
stage:
  nodes:
    r1: {at: [40, 130], label: "L1 · 49.0001"}
    r2: {at: [260, 30], label: "L1/L2 · 49.0001"}
    r3: {at: [260, 230], label: "L1/L2 · 49.0001"}
    r4: {at: [480, 130], label: "L2 · 49.0002"}
  links: [{r1-r2: L1 m10}, {r1-r3: L1 m20}, {r2-r4: L2 m100}, {r3-r4: L2 m10}]
tables:
  "r4's routes for 192.168.1.10":
    columns: [prefix, via]
    rows:
      - [192.168.0.0/23, "-"]
      - [192.168.1.0/24, "-"]
  "r2 and a packet for 192.168.0.55":
    columns: [route on r2, packet]
    rows:
      - [default route, "-"]
      - [discard route for the /23, "-"]
simulate:
  - caption: Mistake one. r2 advertises 192.168.0.0/23 but r3 still advertises 192.168.1.0/24.
    send:
      - {from: r2, to: r4, label: "L2: 192.168.0.0/23", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.0.0/23"}}
      - {from: r3, to: r4, label: "L2: 192.168.1.0/24", at: 0.8, color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.1.0/24"}}
    tables: {"r4's routes for 192.168.1.10": {set: [[192.168.0.0/23, r2], [192.168.1.0/24, r3]]}}
  - caption: For 192.168.1.10 the /24 is the longer match, so r4 sends everything to r3, whatever the metrics say.
    send: [{path: [r4, r3, r1], label: "dst 192.168.1.10", color: "#e8590c"}]
    tables: {"r4's routes for 192.168.1.10": {set: [[192.168.1.0/24, "r3, longer match"]]}}
  - caption: Mistake two. A packet for 192.168.0.55, an unused address inside the /23, reaches r2. r2 has no more specific route, and without a discard route it would follow its default and bounce the packet until its Time to Live (TTL) runs out.
    send: [{from: r4, to: r2, label: "dst 192.168.0.55", color: "#e8590c"}]
    tables: {"r2 and a packet for 192.168.0.55": {set: [[default route, "bounces until TTL runs out"]]}}
  - caption: With a discard route for 192.168.0.0/23 installed, r2 drops the packet at once instead.
    send: [{from: r4, to: r2, label: "dst 192.168.0.55", color: "#c92a2a", drop: "discard route"}]
    tables: {"r2 and a packet for 192.168.0.55": {set: [[discard route for the /23, dropped at once]]}}
```

```quiz
question: "r2 summarizes the area as 192.168.0.0/23 but r3 advertises 192.168.1.0/24. Which border does r4 use for 192.168.1.10?"
choices:
  - text: "r3, because the /24 is a longer match than the /23"
    correct: true
    why: "Longest-prefix match beats any metric. That's why every border of an area should advertise the same summaries."
  - text: "Whichever has the lower metric"
    why: "Metrics only compare routes to the same prefix. A /24 and a /23 are different prefixes."
  - text: "Both, shared equally"
    why: "Only equal prefixes with equal cost share traffic. Here the /24 wins outright."
```

## Seen in a running lab

The FRRouting (FRR) version of the first levels lab, `isis-levels-levels-and-att-bit-frr`, has the same topology
as `isis-levels-levels-and-att-bit` with FRR on every router. After both tasks, border router `r2`
holds two separate databases, one per level:

```text
r2# show isis database
Area core:
IS-IS Level-1 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  120   0x00000002  0x16b9    1170    0/0/0
r2.00-00             *    101   0x00000002  0xb471    1167    1/0/0
r3.00-00                  101   0x00000002  0xb9aa    1174    1/0/0
    3 LSPs

IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r2.00-00             *    101   0x00000002  0xd9f6    1155    0/0/0
r3.00-00                  101   0x00000002  0x93df    1121    0/0/0
r4.00-00                  120   0x00000002  0xc153    1130    0/0/0
    3 LSPs
```

r2 originates an LSP in each level (`r2.00-00` twice, with different checksums because the contents
differ). Its L1 LSP has ATT = 1: r2 reaches another area (r4's `49.0002`) through Level 2, and so does
r3. r4 appears only in the Level 2 database, so `r1` never learns r4's topology. What r1 does with
the ATT bits:

```text
r1# show ip route isis
...
IPv4 unicast VRF default:
I>* 0.0.0.0/0 [115/10] via 10.0.1.1, eth1, weight 1, 00:00:24
I   10.0.1.0/31 [115/20] via 10.0.1.1, eth1 inactive, weight 1, 00:00:25
I   10.0.2.0/31 [115/40] via 10.0.2.1, eth2 inactive, weight 1, 00:00:25
I>* 10.0.3.0/31 [115/110] via 10.0.1.1, eth1, weight 1, 00:00:25
I>* 10.0.4.0/31 [115/30] via 10.0.2.1, eth2, weight 1, 00:00:25
I>* 10.255.0.2/32 [115/20] via 10.0.1.1, eth1, weight 1, 00:00:25
I>* 10.255.0.3/32 [115/30] via 10.0.2.1, eth2, weight 1, 00:00:25
```

No backbone prefix is here: no `192.168.2.0/24`, no `10.255.0.4/32`. Instead r1 installs a default
route towards the nearest router with ATT set. r2 is 10 away and r3 is 20, so the default goes
through r2, which then crosses its metric-100 WAN link to r4. That is the suboptimal exit the
leaking section of this lesson fixes. `[115/10]` is FRR's administrative distance for IS-IS, then the
metric. The two `inactive` routes are r1's own connected links, which win over IS-IS.

Step through the border router's two databases, then what r1 makes of them:

```play
show: next
say: >-
  Here is the FRR version of the first levels lab, after both tasks, with FRR on every router. Border router
  r2 holds two separate databases, one per level. Its Level 1 database holds the area's three routers, r1, r2
  and r3. r2's and r3's Level 1 LSPs carry the ATT bit set to 1, because each reaches another area, r4's
  49.0002, through Level 2. The Level 2 database is separate. r2 originates an LSP in each level, so r2.00-00
  appears twice, with different checksums, because the contents differ. r4 appears only in the Level 2
  database, so r1 never learns r4's topology. Now, r1's routes. No backbone prefix is here: no 192.168.2.0/24,
  and no 10.255.0.4/32. Instead, r1 installs a default route toward the nearest router with the ATT bit set.
  r2 is 10 away and r3 is 20, so the default goes through r2, which then crosses its metric-100 WAN link to
  r4. That is the suboptimal exit that route leaking fixes. In the brackets, 115 is FRR's administrative
  distance for IS-IS, and then comes the metric, 10.
card: [1, ~, ~, ~, 2, ~, ~, 3, ~, ~, ~, ~, ~]
mark: ["IS-IS Level-1 link-state database:", ~, [r1.00-00, r2.00-00, r3.00-00], "1/0/0", "IS-IS Level-2 link-state database:", ["r2.00-00", "0xb471", "0xd9f6"], "r4.00-00", (none), (none), "0.0.0.0/0 [115/10] via 10.0.1.1", ~, (none), "[115/10]"]
```

```show
title: Two databases on r2, a default route on r1
text: isis-levels-levels-and-att-bit-frr after both tasks, all routers FRR.
simplifies: The outputs above; the banners, LSP counts and r1's connected-link routes are left out.
scene: {type: terminal, host: "r2, then r1 (FRR 10.4)", prompt: "#", from: "isis-levels-levels-and-att-bit-frr, FRR 10.4 on pyite/frr (README output)"}
simulate:
  - caption: r2's Level 1 database holds the area's three routers. r2's and r3's L1 LSPs carry ATT = 1, because each reaches another area through Level 2.
    run:
      cmd: show isis database
      out: |
        IS-IS Level-1 link-state database:
        LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
        r1.00-00                  120   0x00000002  0x16b9    1170    0/0/0
        r2.00-00             *    101   0x00000002  0xb471    1167    1/0/0
        r3.00-00                  101   0x00000002  0xb9aa    1174    1/0/0
      hl: {"1/0/0": warn}
  - caption: The Level 2 database is separate. r2 originates a second r2.00-00 there, with a different checksum because its contents differ. r4 appears only here, so r1 never learns r4's topology.
    run:
      cmd: ""
      out: |
        IS-IS Level-2 link-state database:
        r2.00-00             *    101   0x00000002  0xd9f6    1155    0/0/0
        r3.00-00                  101   0x00000002  0x93df    1121    0/0/0
        r4.00-00                  120   0x00000002  0xc153    1130    0/0/0
      hl: {"0xd9f6": info, "r4.00-00": ok}
  - caption: r1 has no backbone prefix at all. It installs a default route towards the nearest router with ATT set, r2 at metric 10, which then crosses its metric-100 link to r4.
    run:
      cmd: show ip route isis
      out: |
        I>* 0.0.0.0/0 [115/10] via 10.0.1.1, eth1, weight 1, 00:00:24
        I>* 10.0.3.0/31 [115/110] via 10.0.1.1, eth1, weight 1, 00:00:25
        I>* 10.0.4.0/31 [115/30] via 10.0.2.1, eth2, weight 1, 00:00:25
        I>* 10.255.0.2/32 [115/20] via 10.0.1.1, eth1, weight 1, 00:00:25
        I>* 10.255.0.3/32 [115/30] via 10.0.2.1, eth2, weight 1, 00:00:25
      hl: {"0.0.0.0/0 [115/10] via 10.0.1.1": warn}
```

## Summary

- Level 1 routers keep every node and link of their own area. Level 2 routers form one unbroken backbone that joins the areas.
- An IS-IS router belongs to one area as a whole, so area borders sit on links. An L1/L2 router keeps two databases and runs two SPFs.
- Level 1 neighbors must share an Area Address; Level 2 neighbors need not.
- Level 1 prefixes go up into Level 2 automatically. Level 1 routers get only a default route, toward the nearest router that sets the ATT bit.
- The nearest exit can be a poor one, because a Level 1 router can't see metrics beyond the border.
- RFC 5302 leaking brings chosen Level 2 prefixes into Level 1 with their real cost. The price is more prefixes in the area.
- Up/Down set to 1 marks a prefix that has come down. No border may advertise it back into Level 2.
- Summaries hide area detail from the backbone. Every border needs the same summary, a discard route for it, and a Level 1 path to the other borders.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Level 1 (L1) router | A router that routes inside its own area only | Two levels and link-based area borders |
| Level 2 (L2) router | A router in the backbone between areas | Two levels and link-based area borders |
| L1/L2 border router | A router that runs both levels, with a separate database and SPF for each | Two levels and link-based area borders |
| Area Address | The part of the NET that names the area of the entire router | Two levels and link-based area borders |
| Attached (ATT) bit | The flag that says a border can reach at least one other area | Automatic L1→L2 propagation and the Attached (ATT) bit |
| Suboptimal exit | The nearest border, when another border offers a cheaper total path | The suboptimal exit problem |
| Route leaking | Advertising chosen Level 2 prefixes into Level 1 with their Level 2 metric | Fixing suboptimal exits: RFC 5302 L2→L1 route leaking |
| Up/Down bit | The TLV 135 bit that marks a prefix as already leaked down | The Up/Down bit: stopping inter-level loops |
| Area summarization | Advertising one aggregate prefix into Level 2 in place of an area's individual prefixes | L1→L2 area summarization |
| Discard route | A route that drops traffic for unused addresses inside a summary | L1→L2 area summarization |

## Check your understanding

1. Router `r1` is `L1` in Area `49.0001`, `r2` is `L1/L2` in Area `49.0001`, and `r4` is `L2` in Area `49.0002`. Which level(s) of adjacency form on `r1–r2`, `r2–r4`, and what would happen if `r1` were accidentally placed in Area `49.0002`?

   <details class="deeper"><summary>Answer</summary>

   `r1–r2` forms Level 1 only (matching Area `49.0001`). `r2–r4` forms Level 2 only (L2 ignores Area IDs). If `r1` were placed in Area `49.0002`, `r1–r2` would fail to form an adjacency because Level 1 requires matching Area Addresses.

   </details>

2. An L1/L2 router in Area `49.0001` has an active L2 adjacency to another L1/L2 router that is *also* in Area `49.0001`, and no other L2 neighbors. Will it set the ATT bit in its L1 LSP?

   <details class="deeper"><summary>Answer</summary>

   Not from that neighbor alone. ISO/IEC 10589 §7.2.9.2 has an L1/L2 router set `ATT = 1` only when its Level 2 SPF can reach a *different* area. If the same-area neighbor connects onward to another area, the answer becomes yes; if it doesn't, no.

   </details>

3. Why does RFC 5302 require setting the Up/Down bit (`1`) on every prefix leaked from L2 into L1?

   <details class="deeper"><summary>Answer</summary>

   In a multi-homed L1 area, a second L1/L2 border might hear the leaked prefix over L1 at a lower cost than its own L2 path. Without `Up/Down = 1`, automatic L1→L2 propagation would re-advertise that prefix back into L2, which could cause an inter-level routing loop once the original source withdraws the prefix.

   </details>

4. Border `r2` summarizes Area `49.0001` as `192.168.0.0/23`, while border `r3` accidentally omits the summary and advertises `192.168.1.0/24`. Which border will backbone router `r4` use for `192.168.1.10`, even if `r2` has a lower metric?

   <details class="deeper"><summary>Answer</summary>

   `r3`. Longest-prefix match always beats Interior Gateway Protocol (IGP) metric, so `192.168.1.0/24` via `r3` wins over `192.168.0.0/23` via `r2`.

   </details>

## Where you'll see this

- `isis-levels-levels-and-att-bit`: configuring L1/L2 borders, verifying the ATT-bit default route, and observing the suboptimal north exit.
- `isis-levels-route-leaking`: RFC 5302 L2→L1 leaking with `up-down true` and verifying loop prevention on the backbone.
- `isis-levels-area-summarization`: L1→L2 summarization into `192.168.0.0/23` on both borders.
- `isis-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: IS-IS was designed for DECnet Phase V; the four ways growth overloads the protocol (memory, processor time, bandwidth, frequent changes); Level 1 tracks its area, Level 2 tracks where the areas are; the area field in every address and the country-code comparison (Abstract, §4, §6)
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): the IS-IS standard (free download from ISO)
- [RFC 1142 §7.2.9](https://www.rfc-editor.org/rfc/rfc1142.html): OSI IS-IS Intra-domain Routing Protocol (the ISO/IEC 10589 text); why two levels were judged enough (Annex B.2.1.3)
- [RFC 1195 §3.2](https://www.rfc-editor.org/rfc/rfc1195.html): Use of OSI IS-IS for routing in TCP/IP and dual environments; manually configured summary addresses and their metrics
- [RFC 5302 §2, §3.2](https://www.rfc-editor.org/rfc/rfc5302.html): Domain-Wide Prefix Distribution with Two-Level IS-IS; the three motivations for leaking and its cost to scalability (§1.1–§1.2)
- [RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305.html): IS-IS Extensions for Traffic Engineering
- [RFC 7794](https://www.rfc-editor.org/rfc/rfc7794.html): IS-IS Prefix Attributes for Extended IPv4 and IPv6 Reachability
- [FRR isisd documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR IS-IS commands
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults

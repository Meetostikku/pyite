# IS-IS hierarchy: levels, areas, ATT bit, leaking, and summarization

In a flat link-state network, every link flap anywhere floods a Link State Protocol Data Unit (LSP) to every router, and every router reruns Shortest Path First (SPF). To grow past one flooding domain, Intermediate System to Intermediate System (IS-IS) splits the network into two tiers: **Level 1 (L1)** local areas, joined by a **Level 2 (L2)** backbone (Request for Comments (RFC) 1195 §3.2 and §4).

## Two levels and link-based area borders

In Open Shortest Path First (OSPF), area borders run *through* an Area Border Router (ABR): one interface belongs to Area 0 and another to Area 1. IS-IS works differently. Every router's **Network Entity Title (NET)** puts the *entire router* in one Area Address (for example, `49.0001`). So **area borders sit on the links between routers**, not inside a router.

Each IS-IS router operates in one of three roles:
- **Level 1 (L1) router:** routes strictly inside its own area. It maintains only an L1 Link-State Database (LSDB) and knows nothing about other areas.
- **Level 2 (L2) router:** forms the inter-area backbone. It maintains only an L2 LSDB and learns routes from every area.
- **Level 1/Level 2 (L1/L2) border router:** runs **two completely separate LSDBs and two independent SPF runs** — one for its local L1 area and one for the L2 backbone.

```mermaid
flowchart TD
  subgraph A1["Area 49.0001 (L1)"]
    r1["r1 (L1)"] ---|"L1 m10"| r2["r2 (L1/L2)"]
    r1 ---|"L1 m20"| r3["r3 (L1/L2)"]
  end
  subgraph A2["Area 49.0002 (L2 backbone)"]
    r4["r4 (L2)"]
  end
  r2 ---|"L2 m100 (border link)"| r4
  r3 ---|"L2 m10 (border link)"| r4
```

Which adjacencies form depends on both the routers' levels and whether their Area Addresses match:

| Router A | Router B | Area Addresses match? | Adjacency formed |
|---|---|---|---|
| L1 | L1 or L1/L2 | **Must match** | Level 1 only |
| L2 | L2 or L1/L2 | Not required | Level 2 only |
| L1/L2 | L1/L2 | Yes (same area) | Both L1 and L2 (unless restricted per interface) |
| L1/L2 | L1/L2 | No (different areas) | Level 2 only |
| L1 | L2 | Any | **None** (incompatible levels) |

<details class="deeper"><summary>Going deeper: two databases, the IS Type bits, and areas with more than one address</summary>

**Truly separate.** An L1/L2 router keeps two databases, floods Level 1 LSPs (PDU Type 18) only on
Level 1 adjacencies and Level 2 LSPs (PDU Type 20) only on Level 2 ones, and runs SPF twice. A link
that carries both levels carries both sets of Hellos (on a shared Local Area Network (LAN)) or one Hello listing both levels (on
point-to-point), and has two metrics, one per level. Nothing learned at one level enters the other
except through the two explicit rules below: automatic L1→L2 propagation, and the Attached (ATT) bit or leaking coming down.

**IS Type.** The last two bits of every LSP's flags byte say what the originator is: 1 for a Level 1
router, 3 for a router that also runs Level 2. Its main use is the Level 1 SPF: a router that
receives an L1 LSP with IS Type 3 knows the sender is a border.

**Partition repair, the "P" bit.** The International Organization for Standardization (ISO) standard ISO/IEC 10589 includes a way for two halves of a split Level 1
area to repair themselves through Level 2 (a virtual link). It is optional (§7.2.10), and the routers in this module don't advertise it (the P in every `ATT/P/OL` you'll see is 0), so here a split Level 1 area stays split: design areas with two paths
between their borders.

**An area with three addresses.** A router may hold up to three area addresses (Type-Length-Value (TLV) 1 in its LSPs),
and every Level 1 router computes the area's address set as the union of all of them. Two Level 1
routers become neighbors if they share *any* one. That is how operators merge two areas (give the
routers both addresses, then remove one) or split one, without an outage.

</details>

Notice the key rule: **Level 1 requires a matching Area Address; Level 2 ignores Area Addresses**, so the backbone can stitch different areas together. Just like OSPF Area 0, the L2 backbone must stay in one piece. Every L2 and L1/L2 router must be able to reach every other L2 router without crossing an L1-only router.

Step through which adjacencies the diagram's four routers form, and the databases each one ends up
holding:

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
      - {from: r1, to: r3, label: "L1 IIH 49.0001", color: "#1c7ed6", pdu: {proto: "IS-IS L1 IIH", "Source ID": "0000.0000.0001", Area: "49.0001"}}
    ports: {r1:r2: {text: L1 Up, tone: ok}, r1:r3: {text: L1 Up, tone: ok}}
    tables: {"LSDBs held": {set: [[r1, "area 49.0001", none]]}}
  - caption: r2 and r3 meet r4 on Level 2. r4 is in area 49.0002, which doesn't matter at Level 2, so both border links come Up as Level 2.
    send:
      - {from: r2, to: r4, label: "L2 IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 IIH", "Source ID": "0000.0000.0002"}}
      - {from: r3, to: r4, label: "L2 IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 IIH", "Source ID": "0000.0000.0003"}}
    ports: {r4:r2: {text: L2 Up, tone: ok}, r4:r3: {text: L2 Up, tone: ok}}
    tables: {"LSDBs held": {set: [[r4, none, backbone]]}}
  - caption: r2 and r3 now hold two separate databases and run two separate SPFs, one for the area and one for the backbone. The area border is on the r2–r4 and r3–r4 links, not inside a router.
    tables: {"LSDBs held": {set: [[r2, "area 49.0001", backbone], [r3, "area 49.0001", backbone]]}}
  - caption: Had r1 been put in area 49.0002 by mistake, its Level 1 Hellos would no longer match r2's and r3's area, and r1 would have no adjacencies at all.
    send: [{from: r1, to: r2, label: "L1 IIH 49.0002", color: "#c92a2a", drop: "area mismatch", pdu: {proto: "IS-IS L1 IIH", "Source ID": "0000.0000.0001", Area: "49.0002"}}]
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
- **L2 → L1 does NOT happen by default:** L1 areas behave like OSPF totally stubby areas. An L1 router like `r1` never receives individual L2 prefixes.

How, then, does `r1` reach destinations outside Area `49.0001`? International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.2.9 (RFC 1142 §7.2.9) defines the **Attached (ATT) bit** in the flags byte of every Level 1 LSP header (`P | ATT | Overload (OL) | IS Type`).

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

An L1/L2 router sets `ATT = 1` in its L1 LSP **when its Level 2 SPF finds it can reach at least one other area** (ISO/IEC 10589 §7.2.9.2). Strictly, this is the Default-metric ATT bit, `attached-default`. In practice it needs a working Level 2 path to some router whose Area Address differs from its own. A Level 2 neighbor in the same area, with nothing beyond it, is not enough. Implementations approximate the check in slightly different ways, so it is worth confirming on your own routers.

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
      - {from: r1, to: r3, label: "L1 LSP: 192.168.1/24", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r1.00-00", "IP Reach": "192.168.1/24"}}
  - caption: Level 1 to Level 2 is automatic. r2 and r3 copy every Level 1 prefix into their Level 2 LSPs with its Level 1 cost, so r4 learns 192.168.1.0/24 through both borders.
    send:
      - {from: r2, to: r4, label: "L2 LSP: 192.168.1/24", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.1/24"}}
      - {from: r3, to: r4, label: "L2 LSP: 192.168.1/24", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.1/24"}}
    tables: {"Routes learned": {set: [[r4, 192.168.1.0/24, "r2 or r3, by cost"]]}}
  - caption: Level 2 to Level 1 does not happen by default, so r1 never learns 192.168.2.0/24. Instead r2 and r3, each Up at Level 2 with a router in another area, set ATT = 1 in their Level 1 LSPs.
    send:
      - {from: r2, to: r1, label: "L1 LSP, ATT=1", color: "#1c7ed6", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r2.00-00", "ATT bit": "1"}}
      - {from: r3, to: r1, label: "L1 LSP, ATT=1", color: "#1c7ed6", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "ATT bit": "1"}}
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

### The Up/Down bit: stopping inter-level loops

Leaking L2 routes into an area with two L1/L2 borders creates a loop hazard straight away. `r2` and `r3` share Area `49.0001`, so `r2` receives `r3`'s leaked L1 LSP for `192.168.2.0/24`. Look at `r2`'s cost comparison:
- `r2`'s direct L2 path to `r4`: `100 + 10 = 110`.
- `r2`'s L1 path through `r1` and `r3`: `10 (r2→r1) + 20 (r1→r3) + 20 (r3's leaked metric) = 50`.

Without loop prevention, `r2` would prefer the cheaper L1 route (`50 < 110`) and install it. And because L1→L2 propagation is automatic, it would re-advertise `192.168.2.0/24` **right back up into Level 2**: a routing loop between the levels.

**RFC 5302 §2–§3** stops this with a single flag: the **Up/Down bit** (bit 7, the top bit of TLV 135's prefix-length/control byte).

Step through the loop the bit prevents:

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
  - caption: Without the bit, r2 would treat it like any Level 1 prefix and advertise it into Level 2. The backbone would then send traffic for 192.168.2.0/24 into the area and back out, round and round.
    send: [{from: r2, to: r4, label: "L2: 192.168.2/24", color: "#c92a2a", drop: "Up/Down = 1", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.2/24"}}]
  - caption: With Up/Down = 1 set, r2 must never advertise it into Level 2. It keeps preferring its own Level 2 route when deciding what to advertise, and the backbone stays loop-free.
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

```mermaid
flowchart LR
  L2["L2 Backbone<br/>192.168.2.0/24"] -->|"r3 leaks L2->L1<br/>sets Up/Down = 1"| L1["Area 49.0001 (L1)<br/>r1 sees cost 40"]
  L1 -->|"r2 hears Up/Down = 1"| BLOCK["RFC 5302 Rule:<br/>NEVER re-advertise<br/>Up/Down = 1 to L2"]
```

The rule is ironclad:
1. Any prefix leaked from Level 2 down into Level 1 **MUST** have `Up/Down = 1` (meaning "this route has already travelled down"). RFC 7794 adds a second marker in a sub-TLV (see the fold below).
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
The R flag records what Up/Down only half records, and Segment Routing uses N to know which prefix
labels name routers.

**Another way to fix exits.** Without leaking, a border can originate an explicit default route into Level 1 with a metric that reflects its real distance to the outside (FRR: `default-information originate ipv4 level-1 always metric …`), so Level 1 routers compare honest costs instead of just the nearest ATT bit. The `isis-levels-route-leaking-frr` lab does this, because FRR 10.4 has no inter-level leaking. Some operators also stop Level 1 routers installing the ATT default at all (FRR: `attached-bit receive ignore`).

</details>

## L1→L2 area summarization

The main reason to run Level 1 areas in the first place is to hide local subnet churn from the Level 2 backbone. Without summarization, every `/24` or `/30` inside Area `49.0001` is advertised individually into L2; if one access link flaps, every backbone router runs SPF.

**L1→L2 summarization** (RFC 1195 §3.2) configures an aggregate prefix (for example, `192.168.0.0/23`) on the L1/L2 border routers:
- As long as at least one matching component prefix (`192.168.1.0/24`) exists in the L1 LSDB, the border suppresses the individual `/24`s in L2 and advertises only `192.168.0.0/23`.
- RFC 1195 §3.2 has the summary's L2 metric configured by hand along with the address. Nokia Service Router Linux (SR Linux) in this module's labs instead gives the summary the **lowest L1 metric** among its active component prefixes (`20` on `r2`, `30` on `r3`), so check what your platform does.
- Backbone router `r4` compares `100 + 20 = 120` via `r2` against `10 + 30 = 40` via `r3` and still chooses the optimal path.

Step through a summary on both borders. Here `r1` has `192.168.1.0/24` attached:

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
      - {from: r3, to: r4, label: "L2: 192.168.0.0/23 m30", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.0.0/23 m30"}}
    tables: {"r4's routes into the area": {set: [[192.168.1.0/24, "hidden", "hidden"], [192.168.0.0/23, "100 + 20 = 120", "10 + 30 = 40"]]}}
  - caption: r4 still picks the better border, r3, because the summary carries a real cost.
    send: [{path: [r4, r3, r1], label: "dst 192.168.1.10", color: "#e8590c"}]
```

**What goes wrong with summarization:**
- **Asymmetric configuration:** If `r2` summarizes to `192.168.0.0/23` while `r3` forgets and keeps advertising `192.168.1.0/24`, longest-prefix match forces all backbone traffic through `r3` regardless of metrics. Always configure identical summaries on every border of an area.
- **Unallocated space loops:** If traffic arrives at `r2` for an unused address inside `192.168.0.0/23` (say `192.168.0.55`) and `r2` does not install a **discard (null) route** for the summary, `r2` can bounce packets back onto a default route until Time to Live (TTL) expires.
- **Partitioned L1 area:** If an L1 area splits into two disconnected halves behind `r2` and `r3` (with no direct L1 link between them), both borders may still advertise the same summary `192.168.0.0/23` into L2 — causing backbone routers to blackhole traffic sent to the wrong half. Production designs always interconnect redundant L1/L2 borders inside L1.

The first two are easy to miss, so step through them:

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
simulate:
  - caption: Mistake one. r2 advertises 192.168.0.0/23 but r3 still advertises 192.168.1.0/24. For 192.168.1.10 the /24 is the longer match, so r4 sends everything to r3, whatever the metrics say.
    send:
      - {from: r2, to: r4, label: "L2: 192.168.0.0/23", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.0.0/23"}}
      - {from: r3, to: r4, label: "L2: 192.168.1.0/24", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.1.0/24"}}
      - {path: [r4, r3, r1], label: "dst 192.168.1.10", color: "#e8590c", at: 0.9}
  - caption: Mistake two. A packet for 192.168.0.55, an unused address inside the /23, reaches r2. r2 has no more specific route, and without a discard route it would follow its default and bounce the packet until its Time to Live (TTL) runs out.
    send: [{from: r4, to: r2, label: "dst 192.168.0.55", color: "#e8590c"}]
  - caption: With a discard route for 192.168.0.0/23 installed, r2 drops the packet at once instead.
    send: [{from: r4, to: r2, label: "dst 192.168.0.55", color: "#c92a2a", drop: "discard route"}]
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

   In a multi-homed L1 area, a second L1/L2 border might hear the leaked prefix over L1 at a lower cost than its own L2 path. Without `Up/Down = 1`, automatic L1→L2 propagation would re-advertise that prefix back into L2, causing an inter-level routing loop.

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

- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): the IS-IS standard (free download from ISO)
- [RFC 1142 §7.2.9](https://www.rfc-editor.org/rfc/rfc1142): OSI IS-IS Intra-domain Routing Protocol (the ISO/IEC 10589 text)
- [RFC 1195 §3.2](https://www.rfc-editor.org/rfc/rfc1195): Use of OSI IS-IS for routing in TCP/IP and dual environments; manually configured summary addresses and their metrics
- [RFC 5302 §2, §3.2](https://www.rfc-editor.org/rfc/rfc5302): Domain-Wide Prefix Distribution with Two-Level IS-IS
- [RFC 5305 §4](https://www.rfc-editor.org/rfc/rfc5305): IS-IS Extensions for Traffic Engineering
- [RFC 7794](https://www.rfc-editor.org/rfc/rfc7794): IS-IS Prefix Attributes for Extended IPv4 and IPv6 Reachability
- [FRR isisd documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR IS-IS commands
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults

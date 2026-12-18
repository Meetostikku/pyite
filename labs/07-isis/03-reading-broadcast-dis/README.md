# Broadcast LANs, the DIS, and pseudonodes

On a point-to-point cable, two routers meet directly and know who sits on the other end. Plug five or ten routers into the same Ethernet switch, though, and every router hears every other router at once. This lesson explains three things about Intermediate System to Intermediate System (IS-IS) on such a shared Local Area Network (LAN):

- how IS-IS draws the LAN in its map without a tangle of links;
- how it elects a spokesperson for the LAN, the **Designated Intermediate System (DIS)**;
- why operators still turn broadcast mode off whenever only two routers share a wire.

## Why a shared LAN needs a pseudonode

Suppose ten routers share one Ethernet Virtual LAN (VLAN). Each router lists its neighbors in a Type-Length-Value (TLV) 22 entry, one edge per neighbor. If every router listed all nine peers, that one switch would put `10 × 9 = 90` directed edges into the Link-State Database (LSDB). Add ten more routers and the count jumps to `380`. It grows with the square of the number of routers ($N(N-1)$).

IS-IS solves this by treating the Ethernet switch itself as an imaginary router, called a **pseudonode**. The rule comes from ISO/IEC 10589 §7.2.4, the International Organization for Standardization (ISO) standard (also Request for Comments (RFC) 1142 §3.6.7). One real router on the LAN, the **DIS**, acts for the pseudonode. It originates a **pseudonode Link State Protocol Data Unit (LSP)** listing every router attached to the LAN.

```mermaid
flowchart TD
  r1["r1"] -->|"metric 10"| PN(("Pseudonode<br/>r2.01-00"))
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

```show
title: r2 joins the LAN and finds itself in TLV 6
text: r1 and r3 are already Up with each other. Each router's Hellos list the MAC addresses it has heard.
simplifies: MAC addresses shortened to the router's name; Hellos shown only when a list changes.
stage:
  nodes:
    sw1: {at: [250, 130], kind: switch, label: the LAN}
    r1: {at: [40, 40]}
    r2: {at: [460, 40], label: joining}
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
    send: [{from: r2, to: sw1, label: "L2 LAN IIH, TLV 6: -", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", "IS Neighbors": "-"}}]
    ports: {r2:sw1: {text: Initializing, tone: warn}}
  - caption: r1 and r3 hear r2 and add r2's MAC address to the TLV 6 lists in their next Hellos.
    send:
      - {from: r1, to: sw1, label: "TLV 6: r3, r2", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0001", "IS Neighbors": "r3, r2"}}
      - {from: r3, to: sw1, label: "TLV 6: r1, r2", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0003", "IS Neighbors": "r1, r2"}}
    tables: {"TLV 6 in each router's Hellos": {set: [[r1, "r3, r2"], [r3, "r1, r2"]]}}
  - caption: r2 sees its own MAC address in both lists, which proves both can hear it, so it brings both adjacencies Up. Its own next Hello lists r1 and r3, and they bring their adjacencies to r2 Up too.
    send: [{from: r2, to: sw1, label: "TLV 6: r1, r3", color: "#2b8a3e", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0002", "IS Neighbors": "r1, r3"}}]
    ports: {r2:sw1: {text: "Up: r1, r3", tone: ok}, r1:sw1: {text: "Up: r2, r3", tone: ok}, r3:sw1: {text: "Up: r1, r2", tone: ok}}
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
router on a larger LAN repeats the TLV. Every Hello also carries the full Holding Time of the
*sender*, and the DIS stamps a shorter one: its Hellos go out three times as often (ISO/IEC 10589 dRISISHelloTimer), so its neighbors give up on a dead DIS in a third of the usual time. Implementations differ here: SR Linux divides its Hello interval by 3 while it is DIS, but FRR 10.4 keeps its configured interval (`isis-broadcast-dis-dis-election-preemption`).

</details>

Keep this in mind for the rest of the lesson: **every router on a broadcast LAN is `Up` with every other router**, not just with the DIS. In Open Shortest Path First (OSPF), routers that are not the Designated Router (DR) stop at `2-Way` with each other and never become `Full`.

## DIS election, pre-emption, and handover

Every LAN IIH carries two fields for the election. The 7-bit **Priority** runs `0–127`, default `64`. The 7-byte **LAN ID** names the router the sender currently thinks is DIS (`<System-ID>.<1-byte-Circuit-ID>`). The election rules (RFC 1142 §8.4.4) are deliberately simple:

1. **Highest Priority wins** (`127` beats `100`, which beats `64`). Unlike OSPF, **`priority 0` is still eligible**: a router with priority `0` still becomes DIS if every neighbor has priority `0` or goes down.
2. **Tie-breaker: highest MAC address (SNPA)** on that interface (not highest Internet Protocol (IP) address or System ID).
3. **No backup DIS:** there is no Backup Designated Router (BDR) equivalent.
4. **Strictly pre-emptive:** if a new router joins the LAN with a higher priority (or higher MAC at equal priority), it takes over the DIS role immediately.

Step through an election where two routers tie on priority:

```show
title: Priority first, then highest MAC, and pre-emption
text: r1 and r2 both have priority 64; r3 joins later with priority 100.
simplifies: MAC addresses shortened; Hellos shown once per router, and pseudonode LSPs are only named in the table.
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
      - {from: r2, to: sw1, label: "IIH prio 64", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0002", Priority: "64"}}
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
routers. Most networks run Level 2 only, so this rarely shows, but on a Level 1/2 LAN you may find
`r2.01` in the Level 1 database and `r3.02` in the Level 2 one.

**Who stands.** Only routers with an **Up** adjacency are candidates, plus the router itself. A
router still in Initializing can't win, so a one-way problem can't make a deaf router DIS.

**When it runs.** ISO/IEC 10589 §8.4.4 has a router wait two Hello intervals after its interface comes up before electing, so it has heard everyone first. After that, the election reruns every time the router sends or receives a LAN Hello, so a newcomer or a priority change takes effect at once. Because it pre-empts, a router
that reboots with the top priority takes the DIS role back as soon as its adjacencies are Up, and
every router changes its own LSP twice (to the interim DIS and back). That churn is the reason to choose the DIS deliberately.

**What the pseudonode LSP carries.** Essentially just TLV 22 entries, one per attached router (the DIS included), each at metric 0; FRR's pseudonode LSPs carry nothing else. The LAN's IP subnet is not in it: every router advertises the subnet
in its own LSP, in TLV 135, at its own interface metric.

</details>

| Property | OSPF DR / BDR | IS-IS DIS |
|---|---|---|
| **Backup coordinator** | Yes (BDR) | None |
| **Pre-emption** | Non-preemptive | Pre-emptive |
| **Priority 0** | Disqualified | Still eligible |
| **Tie-breaker** | Highest IPv4 Router ID | Highest MAC address (SNPA) |
| **Non-DR/DIS peering** | Stops at `2-Way` | Full mesh of `Up` adjacencies |
| **LAN representation** | Type 2 Network Link-State Advertisement (LSA) | Pseudonode LSP `<DIS>.<cid>-00` |

Why can IS-IS skip a backup DIS and allow pre-emption without breaking the LAN? First, every router is *already* `Up` with every other router, so a new DIS rebuilds no adjacencies. Second, ISO/IEC 10589 §8.4.3 has the DIS send LAN Hellos on its own, shorter timer: **three times as often** as other routers by default (every `1 s` instead of every `3 s`). A dead DIS is noticed quickly, and the next highest router steps in right away. (Implementations differ on that timer: see the fold "a LAN Hello field by field" above.)

### What happens during a DIS handover

When `r2` raises its priority to `100` and pre-empts `r3`:
1. `r2` stamps `Priority = 100` and `LAN ID = r2.<cid>` in its next L2 LAN IIH.
2. `r1` and `r3` immediately recognize `r2` as the new DIS.
3. `r2` originates a brand-new pseudonode LSP (`r2.<cid>-00`) listing `r1`, `r2`, and `r3` at metric `0`.
4. All three routers update their own `.00-00` LSPs so TLV 22 points to `r2.<cid>` instead of `r3.<old-cid>`.
5. The old DIS (`r3`) **purges** its old pseudonode LSP by flooding `r3.<old-cid>-00` with `Remaining Lifetime = 0` and no TLVs. ISO has every router hold that purged header in its LSDB for **ZeroAgeLifetime (`60 s`, RFC 1142 §7.3.16)**, so a delayed copy still in the network cannot bring it back. Implementations hold it longer. FRR's ZeroAgeLifetime is 60 s, but FRR holds its *own* purged LSPs for a full `max-lsp-lifetime` (see "Seen in a running lab" below). SR Linux 25.10 kept one for about 1,200 s (`isis-broadcast-dis-dis-election-preemption`).

Step through those five steps, watching the LSDB they change:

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
    send: [{from: r2, to: sw1, label: "IIH prio 100, LAN ID r2.02", color: "#1c7ed6", pdu: {proto: "IS-IS LAN IIH", "Source ID": "0000.0000.0002", Priority: "100", "LAN ID": "0000.0000.0002.02"}}]
  - caption: r1 and r3 accept r2 as the new DIS straight away.
    ports: {r3:sw1: null, r2:sw1: {text: DIS, tone: ok}}
  - caption: r2 originates a new pseudonode LSP, r2.02-00, listing r1, r2 and r3 at metric 0.
    send: [{from: r2, to: sw1, label: "LSP r2.02-00", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.02-00"}}]
    tables: {"LSDB, LAN entries": {set: [[r2.02-00, "lists r1 r2 r3 at 0"]]}}
  - caption: All three routers re-originate their own LSPs so their TLV 22 points at r2.02 instead of r3.01.
    send:
      - {from: r1, to: sw1, label: "LSP r1.00-00", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00"}}
      - {from: r3, to: sw1, label: "LSP r3.00-00", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00"}}
    tables: {"LSDB, LAN entries": {set: [["r1, r2, r3 .00-00", "TLV 22 → r2.02"]]}}
  - caption: r3 purges its old pseudonode LSP by flooding it with Remaining Lifetime 0. The standard has every router keep the empty header for ZeroAgeLifetime, 60 s, so a late copy can't bring it back.
    send: [{from: r3, to: sw1, label: "r3.01-00 lifetime 0", color: "#c92a2a", pdu: {proto: "IS-IS LSP", "LSP ID": "r3.01-00", Lifetime: "0 s", TLVs: "none (header only)"}}]
    tables: {"LSDB, LAN entries": {set: [[r3.01-00, "purged, held 60 s"]]}}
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

Instead, broadcast LANs use a **periodic roll call** run **only by the DIS** (RFC 1142 §7.3.15 & §7.3.17):
- When any router floods a new LSP onto the LAN, nobody sends an immediate PSNP.
- Every **CSNP interval**, **only the DIS** multicasts a CSNP listing every LSP in its LSDB. The interval defaults to `10 s`, jittered by up to 25% so several DISs don't fall into step. Non-DIS routers send **zero** CSNPs.
- Each non-DIS router compares the DIS's CSNP against its own LSDB:
  - If the DIS lists an LSP that the router is missing (or a newer sequence number), the router sends a **PSNP** requesting it, and the DIS retransmits the LSP.
  - If the router holds a *newer* LSP than the DIS's CSNP, the router multicasts that newer LSP onto the LAN so the DIS and all peers catch up.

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

<details class="deeper"><summary>Going deeper: how a CSNP describes a large database</summary>

A CSNP's fixed header names a range: **Start LSP ID** and **End LSP ID** (8 bytes each). The CSNP
promises "I have listed every LSP I hold between these two IDs". Each entry is 16 bytes (Remaining
Lifetime 2, LSP ID 8, Sequence Number 4, Checksum 2), and TLV 9 (LSP Entries) holds at most 15 of
them, so a full database needs many TLVs and, once the entries no longer fit in one PDU, several CSNPs (a 1492-byte CSNP has room for six full TLVs: (1492 − 33) ÷ 242 = 6, so 90 entries). The first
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
      - {path: [r3, sw1, r1], label: "LSP r3 seq 5", color: "#2b8a3e", drop: "microburst", pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00", Sequence: "5"}}
    tables: {"r3.00-00 sequence held": {set: [[r2, "5"]]}}
  - caption: r1 has no idea it missed anything. It runs on the old copy until the DIS's next CSNP, up to 10 s later.
    ports: {r1:sw1: {text: stale, tone: warn}}
  - caption: The DIS multicasts its CSNP listing every LSP it holds. The other routers send no CSNPs at all.
    send: [{from: r2, to: sw1, label: "CSNP: … r3 seq 5", color: "#1c7ed6", pdu: {proto: "IS-IS CSNP", "Source ID": "0000.0000.0002.00", Entries: "… r3 seq 5"}}]
  - caption: r1 sees sequence 5 listed against its own 4 and asks for it with a PSNP. The DIS sends the LSP and r1 is in sync again.
    send:
      - {path: [r1, sw1, r2], label: "PSNP: request r3", color: "#1c7ed6", pdu: {proto: "IS-IS PSNP", "Source ID": "0000.0000.0001.00", Purpose: "request r3"}}
      - {path: [r2, sw1, r1], label: "LSP r3 seq 5", color: "#2b8a3e", at: 0.9, pdu: {proto: "IS-IS LSP", "LSP ID": "r3.00-00", Sequence: "5"}}
    ports: {r1:sw1: null}
    tables: {"r3.00-00 sequence held": {set: [[r1, "5"]]}}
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

Every Ethernet interface defaults to `broadcast` in both Nokia Service Router Linux (SR Linux) and FRRouting (FRR), even when a `/31` cable connects just two routers. Leaving such a link in `broadcast` mode costs three things:
- **Unnecessary pseudonode LSPs:** a 200-router backbone with 300 two-router Ethernet links creates 300 extra pseudonode LSPs and 300 extra vertices for SPF to traverse.
- **Slower loss recovery:** a dropped LSP waits up to `10 s` for the DIS's periodic CSNP instead of triggering an immediate P2P PSNP acknowledgment and retransmission.
- **No RFC 5303 protection:** broadcast links use TLV 6 instead of TLV 240, and remain exposed to DIS pre-emption churn.

**RFC 5309** (*Point-to-Point Operation over LAN in Link State Routing Protocols*) therefore recommends configuring every two-router Ethernet link as `point-to-point`. Switch both ends together. If one end sends P2P Hellos (`09:00:2b:00:00:05`) while the other sends L2 LAN Hellos (`01:80:c2:00:00:15`), each end ignores the other's Hellos. The adjacency goes down when the Holding Time runs out, and stays down.

Step through converting a two-router link one end at a time:

```show
title: Switching a two-router link to point-to-point
text: r1 and r2 share one /31 Ethernet cable, both in the default broadcast mode with r2 as DIS.
simplifies: One link; the two routers' other links and the SPF runs are not shown.
stage:
  nodes:
    r1: {at: [80, 130]}
    r2: {at: [480, 130], label: DIS}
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
      - {from: r2, to: r1, label: "L2 LAN IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002"}}
  - caption: r1 alone is switched to point-to-point. It now sends point-to-point Hellos to 09:00:2b:00:00:05, which r2's broadcast state machine doesn't accept, and r1 ignores r2's LAN Hellos too. The adjacency drops.
    ports: {r1:r2: {text: p2p, tone: warn}}
    send: [{from: r1, to: r2, label: "P2P IIH", color: "#c92a2a", drop: "wrong Hello type", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0001"}}]
  - caption: r2 is switched to point-to-point as well. Both now use point-to-point Hellos with TLV 240, and the three-way handshake brings the adjacency Up.
    ports: {r2:r1: {text: p2p, tone: ok}, r1:r2: {text: p2p, tone: ok}}
    send:
      - {from: r1, to: r2, label: "P2P IIH", color: "#2b8a3e", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0001"}}
      - {from: r2, to: r1, label: "P2P IIH", color: "#2b8a3e", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0002"}}
  - caption: With no LAN there is no DIS, so r2 purges r2.01-00. One fewer LSP and one fewer SPF vertex, and lost LSPs are now resent after a PSNP timeout instead of waiting for a CSNP.
    send: [{from: r2, to: r1, label: "r2.01-00 lifetime 0", color: "#c92a2a", pdu: {proto: "IS-IS LSP", "LSP ID": "r2.01-00", Lifetime: "0 s", TLVs: "none (header only)"}}]
    tables: {"LSDB entries for this link": {set: [[r2.01-00 pseudonode, "purged"]]}}
```

```quiz
question: "Why do operators set two-router Ethernet links to point-to-point?"
choices:
  - text: "It removes a pointless DIS and pseudonode LSP, and gives explicit PSNP acknowledgments and TLV 240"
    correct: true
    why: "With only two routers there's nothing to summarise. Point-to-point mode shrinks the LSDB, recovers lost LSPs faster and protects against one-way links."
  - text: "Broadcast mode can't carry IPv4 routes on a /31"
    why: "Broadcast mode carries routes fine on a /31. It just adds overhead that two routers don't need."
  - text: "Point-to-point mode doesn't need Hellos"
    why: "Point-to-point links still exchange Hellos; they use a different Hello type with TLV 240."
```

## Seen in a running lab

In `isis-broadcast-dis-dis-election-preemption`, Task 1 raises `r2`'s priority on the LAN to 100 and
it takes the DIS role from `r3`. About 90 seconds later, on `r3` (FRR):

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

- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): the IS-IS standard (free download from ISO)
- [RFC 1142 §3.6.7, §7.3.15, §7.3.16, §8.4, §8.4.3, §8.4.4](https://www.rfc-editor.org/rfc/rfc1142): OSI IS-IS Intra-domain Routing Protocol (the ISO/IEC 10589 text)
- [RFC 5303](https://www.rfc-editor.org/rfc/rfc5303): Three-Way Handshake for IS-IS Point-to-Point Adjacencies
- [RFC 5309](https://www.rfc-editor.org/rfc/rfc5309): Point-to-Point Operation over LAN in Link State Routing Protocols
- [FRR isisd source, isis_lsp.c `lsp_purge()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lsp.c): FRR purges by clearing the LSP body and setting Remaining Lifetime to 0 (adding POI and hostname TLVs when `purge-originator` is on); `lsp_pack_pdu()` then computes a fresh checksum, so FRR purges carry a non-zero checksum
- [FRR isisd source, isis_lsp.c `lsp_print_vty()` and `lsp_purge()`](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_lsp.c): `show isis database` prints an LSP whose Remaining Lifetime is 0 with its hold time in parentheses; FRR holds its own purged LSPs for `max-lsp-lifetime` before deleting them
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults such as MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s, Hello 3 s × 10, priority 64
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults
- [FRR isisd source, isis_pdu.c and isis_dr.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_dr.c): FRR keeps its configured Hello interval and Holding Time while DIS, and a new DIS purges the previous DIS's pseudonode LSP
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled

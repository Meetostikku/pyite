# LSPs, TLVs, flooding, and Shortest Path First (SPF)

## Introduction

**Recap.** Intermediate System to Intermediate System (IS-IS) is a link-state routing protocol:
every router describes its own links and floods that description to every other router
(`isis-primer`). The first two labs of this series, `below-ip-three-way` and `interop-padding-timers`,
brought up the adjacencies. Now the routers have to share the map itself.

**The problem this lab is about.** A link-state protocol only works if every router ends up with the
same, current copy of every router's description, and no old copy ever beats a newer one. IS-IS
descends from the link-state routing of the Advanced Research Projects Agency Network (ARPANET), built by Bolt Beranek and Newman (BBN), whose
flooding was unstable in rare circumstances; IS-IS was designed with flooding that stabilizes itself
(Perlman, Callon and Shand, 1993, §5). `isis-reading-framing-adjacencies-lsps` tells the 1980 ARPANET
outage behind that lesson. Here you watch the IS-IS version work: one Link State Protocol Data Unit
(LSP) per router, flooded hop by hop and checked with sequence-number lists, and then the Shortest
Path First (SPF) calculation every router runs over the result.

**Where this lab fits.** This is the third of four labs in the IS-IS fundamentals series. It closes
the diamond built in the first two labs, and `wide-metrics-steering` comes next, using metrics to move
traffic across the same map.

## Before you start

- `isis-reading-framing-adjacencies-lsps`: Link State Protocol Data Unit (LSP) headers; Type-Length-Value (TLV) blocks 22, 135 and 137; flooding with the Complete Sequence Numbers PDU (CSNP) and the Partial Sequence Numbers PDU (PSNP); and Shortest Path First (SPF).
<!-- only: srl -->
- `isis-fundamentals-interop-padding-timers`: SR Linux ↔ FRR hello padding, Maximum Transmission Unit (MTU), and asymmetric timers.
<!-- /only -->
<!-- only: frr -->
- `isis-fundamentals-interop-padding-timers-frr`: hello padding, Maximum Transmission Unit (MTU), and asymmetric timers.
<!-- /only -->

## Scenario

<!-- only: srl -->
Three of the four routers (`r1`, `r2`, and `r3`) are now running Level 2 Intermediate System to Intermediate System (IS-IS) across both Nokia Service Router Linux (SR Linux) and FRRouting (FRR). Only `r4` (FRR) is still silent, leaving the diamond open on the east side. In this lab you bring `r4` online, watch its LSP flood both halves of the ring, and compare how SR Linux and FRR build their routing tables from the exact same database.
<!-- /only -->
<!-- only: frr -->
Three of the four FRRouting (FRR) routers (`r1`, `r2`, and `r3`) are now running Level 2 Intermediate System to Intermediate System (IS-IS). Only `r4` is still silent, leaving the diamond open on the east side. In this lab you bring `r4` online, watch its LSP flood both halves of the ring, and read how every router builds its own routing table from the exact same database.
<!-- /only -->

| Node | Platform | Loopback | NET (Network Entity Title) | Transit interfaces |
|------|----------|----------|-----|--------------------|
<!-- only: srl -->
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3 |
<!-- /only -->
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
<!-- only: srl -->
| `r3` | SR Linux | `10.255.0.3/32` (`system0`) | `49.0001.0000.0000.0003.00` | `e1-1` `10.0.2.1/31` → r1, `e1-2` `10.0.4.0/31` → r4 |
<!-- /only -->
<!-- only: frr -->
| `r3` | FRR | `10.255.0.3/32` (`lo`) | `49.0001.0000.0000.0003.00` | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
<!-- /only -->
| `r4` | FRR | `10.255.0.4/32` (`lo`) | `49.0001.0000.0000.0004.00` | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3 |

## Concepts for this lab

<!-- only: srl -->
In the first two labs you brought up point-to-point adjacencies across SR Linux and FRR (`isis-fundamentals-below-ip-three-way`, `isis-fundamentals-interop-padding-timers`, and the reading lesson `isis-reading-framing-adjacencies-lsps`). This lab opens up the **Link-State Database (LSDB)**, reliable flooding, and the SPF calculation.
<!-- /only -->
<!-- only: frr -->
In the first two labs you brought up point-to-point adjacencies (`isis-fundamentals-below-ip-three-way-frr`, `isis-fundamentals-interop-padding-timers-frr`, and the reading lesson `isis-reading-framing-adjacencies-lsps`). This lab opens up the **Link-State Database (LSDB)**, reliable flooding, and the SPF calculation.
<!-- /only -->

<!-- only: srl -->
**One extensible LSP per router.** Open Shortest Path First (OSPF) splits topology and prefixes into separate, fixed Link-State Advertisement (LSA) types (Type 1, 2, 3, 5). IS-IS does it differently. Each router gets one extensible container per level, its **LSP**, and packs self-describing **TLV** records inside it. An LSP is named `<System-ID>.<Pseudonode-ID>-<Fragment>`. In `r4.00-00`:
<!-- /only -->
<!-- only: frr -->
**One extensible LSP per router.** Open Shortest Path First (OSPF) splits topology and prefixes into separate, fixed Link State Advertisement (LSA) types (Type 1, 2, 3, 5). IS-IS does it differently. Each router gets one extensible container per level, its **LSP**, and packs self-describing **TLV** records inside it. An LSP is named `<System-ID>.<Pseudonode-ID>-<Fragment>`. In `r4.00-00`:
<!-- /only -->

- `.00` marks a normal router LSP. Nonzero values like `.01` belong to pseudonodes. A pseudonode is a virtual router that stands for a shared Local Area Network ([Request for Comments (RFC) 1142 §3.6.7](https://www.rfc-editor.org/rfc/rfc1142.html#section-3.6.7)).
- `-00` is fragment zero. If a router has more TLVs than fit in one ~1492-byte PDU, it spills the overflow into `-01`, `-02`, and so on.
<!-- only: frr -->

FRR prints the hostname in place of the System ID (`r4.00-00` rather than `0000.0000.0004.00-00`).
<!-- /only -->

Every LSP header carries three fields that let routers tell an old copy from a new one:

- a 32-bit `SeqNumber` that goes up by `1` on each update;
- a 16-bit `Holdtime` (Remaining Lifetime) that counts **down** from `1200 s` toward `0`. That is the opposite of OSPF's Age, which counts up;
- a 16-bit Fletcher `Chksum` that verifies the content is intact.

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

**Why the owner does the splitting.** A big LSP could have been cut up for each link and put back together at every router along the way. IS-IS avoids that. The router that writes the LSP splits it once, and gives each fragment its own ID and sequence number. Other routers flood each fragment independently, and only the route calculation treats the fragments as one router's description (Perlman, Callon and Shand, 1993, §9; see Reference).

<!-- only: srl -->
Three TLVs form the heart of every IPv4 LSP you inspect in this lab. Each is defined in a Request for Comments (RFC):
<!-- /only -->
<!-- only: frr -->
Three TLVs form the heart of every IPv4 LSP you inspect in this lab. Each is defined in a Request for Comments (RFC). Here they are with real lines from `r1.00-00`:
<!-- /only -->
- **TLV 137 — Dynamic Hostname (RFC 5301 §3):** *"What is this router's human name?"* Resolves System IDs in `show` output (`Hostname: r1`).
- **TLV 22 — Extended IS Reachability (RFC 5305 §3):** *"Which neighbors can I reach directly, and at what 24-bit outbound cost?"* SPF builds its router-to-router graph strictly from TLV 22 (`Extended Reachability: 0000.0000.0003.00 (Metric: 10)`).
<!-- only: srl -->
- **TLV 135 — Extended IP Reachability (RFC 5305 §4):** *"Which Internet Protocol version 4 (IPv4) subnets are attached to me?"* SPF hangs these prefixes as leaves off each router vertex (`Extended IP Reachability: 10.255.0.1/32 (Metric: 0)`).
<!-- /only -->
<!-- only: frr -->
- **TLV 135 — Extended IP Reachability (RFC 5305 §4):** *"Which Internet Protocol version 4 (IPv4) subnets are attached to me?"* SPF hangs these prefixes as leaves off each router vertex (`Extended IP Reachability: 10.255.0.1/32 (Metric: 10)`).
<!-- /only -->

<!-- only: srl -->
Here is what `r4` will put in its one LSP once Task 1 is in, and what each box is used for:
<!-- /only -->
<!-- only: frr -->
Here is what `r4` will put in its one LSP once Task 1 is in, and what each box is used for. It is
the second version, sequence `2`: the first, built the moment you configure `r4`, has no neighbors
in it yet (Task 1 shows why).
<!-- /only -->

<!-- only: srl -->
```show
title: Inside r4.00-00
text: r4's LSP as r2 holds it a few seconds after Task 1, one box at a time.
simplifies: Two TLVs FRR adds, TE Router ID and Router Capability, are left out; this lab doesn't use them.
scene:
  type: tree
  from: "isis-fundamentals-lsps-flooding-spf, show isis database detail r4.00-00 on r2, FRR 10.4"
  nodes:
    - {id: lsp, label: "r4.00-00 seq 0x00000002"}
    - {id: t129, parent: lsp, label: "speaks IPv4 (TLV 129)"}
    - {id: t1, parent: lsp, label: "area 49.0001 (TLV 1)"}
    - {id: t137, parent: lsp, label: "name: r4 (TLV 137)"}
    - {id: t22, parent: lsp, label: "neighbors (TLV 22)", hidden: true}
    - {id: n2, parent: t22, label: "0000.0000.0002.00 m10", hidden: true}
    - {id: n3, parent: t22, label: "0000.0000.0003.00 m10", hidden: true}
    - {id: t132, parent: lsp, label: "address 10.255.0.4 (132)", hidden: true}
    - {id: t135, parent: lsp, label: "prefixes (TLV 135)", hidden: true}
    - {id: p1, parent: t135, label: "10.0.3.0/31 m10", hidden: true}
    - {id: p2, parent: t135, label: "10.255.0.4/32 m10", hidden: true}
    - {id: p3, parent: t135, label: "10.0.4.0/31 m10", hidden: true}
simulate:
  - caption: "The header line names the LSP: r4.00-00, 112 bytes, sequence 2 (r4 has rebuilt it once since starting) and 1153 of its 1200 s left. The first boxes describe r4 itself. TLV 137 maps System ID 0000.0000.0004 to the name r4, so show commands print a name."
    mark: {t137: {text: show output, tone: info}}
  - caption: TLV 22 lists r4's two neighbors by System ID, r2 and r3, each with r4's own outbound metric. These are the edges SPF builds the graph from.
    add: [t22, n2, n3]
    mark: {t22: {text: SPF graph edges, tone: ok}}
  - caption: TLV 132 is r4's interface address. TLV 135 lists r4's prefixes, its loopback and its two link subnets. They hang as leaves off r4 once SPF has found a path to r4.
    add: [t132, t135, p1, p2, p3]
    mark: {t135: {text: leaves on r4, tone: ok}}
  - caption: r4 floods the LSP out both interfaces. r2 holds this exact copy, and so do r1 and r3, which is what lets every router run SPF on the same map.
    mark: {lsp: {text: same copy everywhere, tone: info}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Inside r4.00-00
text: r4's LSP as r2 holds it 17 s and 49 s after Task 1, one box at a time.
simplifies: Two TLVs FRR adds to sequence 2, TE Router ID and Router Capability, are left out; this lab doesn't use them.
scene:
  type: tree
  from: "isis-fundamentals-lsps-flooding-spf-frr, show isis database detail r4.00-00 on r2, pyite/frr image"
  nodes:
    - {id: lsp, label: "r4.00-00 seq 0x00000001"}
    - {id: t129, parent: lsp, label: "speaks IPv4 (TLV 129)"}
    - {id: t1, parent: lsp, label: "area 49.0001 (TLV 1)"}
    - {id: t137, parent: lsp, label: "name: r4 (TLV 137)"}
    - {id: t22, parent: lsp, label: "neighbors (TLV 22)", hidden: true}
    - {id: n2, parent: t22, label: "0000.0000.0002.00 m10", hidden: true}
    - {id: n3, parent: t22, label: "0000.0000.0003.00 m10", hidden: true}
    - {id: t132, parent: lsp, label: "address 10.255.0.4 (132)", hidden: true}
    - {id: t135, parent: lsp, label: "prefixes (TLV 135)"}
    - {id: p1, parent: t135, label: "10.0.3.0/31 m10"}
    - {id: p2, parent: t135, label: "10.255.0.4/32 m10"}
    - {id: p3, parent: t135, label: "10.0.4.0/31 m10"}
simulate:
  - caption: "17 s after Task 1, r2 holds r4.00-00 at sequence 1, 69 bytes, with 1130 s left. TLV 137 maps System ID 0000.0000.0004 to the name r4, so show commands print a name. TLV 135 already lists r4's loopback and two link subnets, each at metric 10."
    mark: {t137: {text: show output, tone: info}, lsp: {text: "69 bytes", tone: muted}}
  - caption: "But there is no TLV 22. r4 built sequence 1 before its adjacencies were Up, so it names no neighbor, and SPF can't reach r4 or its prefixes yet."
    mark: {t135: {text: no path to r4 yet, tone: warn}}
  - caption: "49 s after Task 1, r2 holds sequence 2, 112 bytes. TLV 22 now lists r4's two neighbors by System ID, r2 and r3, each with r4's own outbound metric 10. These are the edges SPF builds the graph from."
    add: [t22, n2, n3]
    mark: {lsp: {text: "seq 2, 112 bytes", tone: ok}, t22: {text: SPF graph edges, tone: ok}}
  - caption: "TLV 132 gives r4's address 10.255.0.4. The prefixes in TLV 135 now hang as leaves off r4, because SPF has found a path to r4. r2's database lists r1, r2, r3 and r4 all at sequence 2."
    add: [t132]
    mark: {t135: {text: leaves on r4, tone: ok}}
```
<!-- /only -->

**Reliable flooding with PSNPs and CSNPs.** When `r4` joins the ring, it originates `r4.00-00` and floods it to `r2` and `r3`. Each receiver compares the LSP's `(Sequence Number, Remaining Lifetime, Checksum)` with the copy in its LSDB, and acts on what it finds:
- **Newer LSP:** install it. Send a **PSNP** back as an explicit receipt on the point-to-point link. Then flood the LSP out every other IS-IS interface, toward `r1`.
- **Same LSP:** acknowledge it with a PSNP, and flood it no further, so frames don't loop around the diamond.
- **Older LSP:** send our newer copy back to bring the neighbor up to date.

Follow `r4.00-00` around the diamond. Each router applies the three rules above, and the flood stops
by itself when the two copies meet at `r1`:

<!-- only: srl -->
```show
title: r4's LSP floods both halves of the diamond
text: Watch each router's copy of r4.00-00 and the decisions it makes.
simplifies: One LSP, slowed down; acknowledgments are drawn as single PSNPs and timing is approximate.
tables:
  "Copy of r4.00-00":
    columns: [router, sequence, decision]
    rows:
      - [r1, none, "-"]
      - [r2, none, "-"]
      - [r3, none, "-"]
simulate:
  - caption: r4 floods its new LSP out eth1 and eth2.
    send:
      - {from: r4, to: r2, label: "LSP r4 seq 1", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00", Sequence: "1"}}
      - {from: r4, to: r3, label: "LSP r4 seq 1", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00", Sequence: "1"}}
  - caption: For r2 and r3 the LSP is newer than anything they hold. Each installs it, acknowledges it with a PSNP, and floods it out every other interface, toward r1.
    send:
      - {from: r2, to: r4, label: PSNP ack, color: "#1c7ed6", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0002.00", Purpose: "acknowledge"}}
      - {from: r3, to: r4, label: PSNP ack, color: "#1c7ed6", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0003.00", Purpose: "acknowledge"}}
      - {from: r2, to: r1, label: "LSP r4 seq 1", color: "#2b8a3e", at: 0.5, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00", Sequence: "1"}}
      - {from: r3, to: r1, label: "LSP r4 seq 1", color: "#2b8a3e", at: 0.6, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00", Sequence: "1"}}
    tables: {"Copy of r4.00-00": {set: [[r2, "1", "newer: install, flood"], [r3, "1", "newer: install, flood"]]}}
  - caption: r1 gets r2's copy first. It is newer, so r1 installs it, acknowledges, and would flood it on toward r3.
    send: [{from: r1, to: r2, label: PSNP ack, color: "#1c7ed6", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0001.00", Purpose: "acknowledge"}}]
    tables: {"Copy of r4.00-00": {set: [[r1, "1", "newer: install"]]}}
  - caption: r3's copy reaches r1 a moment later. It has the same sequence number, so it is the same LSP. r1 acknowledges it and floods it nowhere, and r1 doesn't send it on to r3, which already has it. The flood dies out instead of circling the ring.
    send: [{from: r1, to: r3, label: PSNP ack, color: "#1c7ed6", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0001.00", Purpose: "acknowledge"}}]
    tables: {"Copy of r4.00-00": {set: [[r1, "1", "same: ack, stop"]]}}
  - caption: "Every few seconds each router also sends a CSNP on every point-to-point link (the interval is 10 s, but both vendors send early: 7.5–9.9 s apart on SR Linux, 9 s on FRR, in our captures). Here r1's list matches r3's LSDB, so nothing needs requesting. If a frame had been lost, this is where it would be noticed."
    send: [{from: r1, to: r3, label: "CSNP: r1..r4", color: "#1c7ed6", pdu: {proto: "IS-IS L2 CSNP", "Source ID": "0000.0000.0001.00", Entries: "r1..r4"}}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: r4's LSP floods both halves of the diamond
text: Watch each router's copy of r4.00-00 and the decisions it makes.
simplifies: One LSP, slowed down; acknowledgments are drawn as single PSNPs and timing is approximate.
tables:
  "Copy of r4.00-00":
    columns: [router, sequence, decision]
    rows:
      - [r1, none, "-"]
      - [r2, none, "-"]
      - [r3, none, "-"]
simulate:
  - caption: r4 floods its new LSP out eth1 and eth2.
    send:
      - {from: r4, to: r2, label: "LSP r4 seq 1", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Sequence: "0x00000001"}}
      - {from: r4, to: r3, label: "LSP r4 seq 1", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Sequence: "0x00000001"}}
  - caption: For r2 and r3 the LSP is newer than anything they hold. Each installs it, acknowledges it with a PSNP, and floods it out every other interface, toward r1.
    send:
      - {from: r2, to: r4, label: PSNP ack, color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, LSP ID: r4.00-00, Sequence: "0x00000001"}}
      - {from: r3, to: r4, label: PSNP ack, color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, LSP ID: r4.00-00, Sequence: "0x00000001"}}
      - {from: r2, to: r1, label: "LSP r4 seq 1", color: "#2b8a3e", at: 0.5, pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Sequence: "0x00000001"}}
      - {from: r3, to: r1, label: "LSP r4 seq 1", color: "#2b8a3e", at: 0.6, pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Sequence: "0x00000001"}}
    tables: {"Copy of r4.00-00": {set: [[r2, "1", "newer: install, flood"], [r3, "1", "newer: install, flood"]]}}
  - caption: r1 gets r2's copy first. It is newer, so r1 installs it, acknowledges, and would flood it on toward r3.
    send: [{from: r1, to: r2, label: PSNP ack, color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, LSP ID: r4.00-00, Sequence: "0x00000001"}}]
    tables: {"Copy of r4.00-00": {set: [[r1, "1", "newer: install"]]}}
  - caption: r3's copy reaches r1 a moment later. It has the same sequence number, so it is the same LSP. r1 acknowledges it and floods it nowhere, and r1 doesn't send it on to r3, which already has it. The flood dies out instead of circling the ring.
    send: [{from: r1, to: r3, label: PSNP ack, color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, LSP ID: r4.00-00, Sequence: "0x00000001"}}]
    tables: {"Copy of r4.00-00": {set: [[r1, "1", "same: ack, stop"]]}}
  - caption: About every 9 s (a 10 s timer, shortened by FRR's jitter) each router also sends a CSNP on every point-to-point link. Here r1's list matches r3's LSDB, so nothing needs requesting. If a frame had been lost, this is where it would be noticed.
    send: [{from: r1, to: r3, label: "CSNP: r1..r4", color: "#1c7ed6", pdu: {proto: IS-IS L2 CSNP, Source: r1, Start LSP: 0000.0000.0000.00-00, End LSP: ffff.ffff.ffff.ff-ff, Entries: "r1, r2, r3, r4 .00-00"}}]
```
<!-- /only -->

<!-- only: srl -->
As a safety net against silently dropped frames, both vendors also exchange a **CSNP** on point-to-point links. A CSNP is a full table of contents of the sender's LSDB. Both use a configured interval of `10 s`, and both send a little early. In a 65-second capture, SR Linux's CSNPs on `r1–r3` came 7.5–9.9 s apart (the timer is jittered), and FRR's on `r2–r4` exactly 9 s apart. Any router that spots a missing or newer entry requests it with a PSNP.
<!-- /only -->
<!-- only: frr -->
As a safety net against silently dropped frames, FRR also sends a **CSNP** on point-to-point links. A CSNP is a full table of contents of the sender's LSDB. The timer is `10 s` (`CNSP interval: 10` in `show isis interface`). But FRR shortens each interval by a random amount of up to 10% (`CSNP_JITTER`). The International Organization for Standardization (ISO) standard ISO/IEC 10589 asks this of periodic timers, so routers don't fall into step.
<!-- /only -->

<!-- only: srl -->
**SPF and vendor defaults.** Every router runs Dijkstra's SPF over the exact same database. Yet two vendor defaults produce different routing tables:
<!-- /only -->
<!-- only: frr -->
Measured on FRR 10.4 in this lab, consecutive CSNPs left a router exactly `9 s` apart. Any router that spots a missing or newer entry requests it with a PSNP.
<!-- /only -->

<!-- only: srl -->
- SR Linux advertises its passive loopback (`system0.0`) at metric `0`, and defaults to `max-ecmp-paths 1`.
- FRR advertises `lo` at metric `10`, and installs all Equal-Cost Multi-Path (ECMP) next hops automatically.
<!-- /only -->
<!-- only: frr -->
**SPF and FRR's defaults.** Every router runs Dijkstra's SPF over the exact same database. Two FRR defaults shape the routing table you will read:
<!-- /only -->

<!-- only: srl -->
Keep both in mind when you make the Predict before Task 1.
<!-- /only -->
<!-- only: frr -->
- FRR advertises every IS-IS interface at metric `10`, the passive `lo` included. So the cost to a remote loopback counts the loopback's own `10` too.
- FRR installs every Equal-Cost Multi-Path (ECMP) next hop it finds (up to the build's multipath limit). So where two paths tie, both stay in the table.
<!-- /only -->

<details class="deeper"><summary>Going deeper: the checksum, fragment zero, and the delays between a change and a new route</summary>

**Why the checksum survives aging.** Every router lowers the Remaining Lifetime in its copy each
second, yet the checksum never needs recomputing. The Fletcher checksum covers the LSP from the LSP
<!-- only: srl -->
ID to the end and deliberately skips the Remaining Lifetime field (International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.3.11). So the
<!-- /only -->
<!-- only: frr -->
ID to the end and deliberately skips the Remaining Lifetime field (ISO/IEC 10589 §7.3.11). So the
<!-- /only -->
same LSP carries the same checksum in every router's database, which is why `Chksum` is a quick way
to compare two routers' copies: same LSP ID, sequence number and checksum means the same content.

**Fragment zero is special.** When a router's TLVs spill into `-01`, `-02` and so on, the header
values that describe the *router* (the Overload bit, the IS Type field with the level bits, and the Area Addresses) are only read from fragment 0 (ISO/IEC 10589 §7.2.5).
SPF ignores the other fragments of a router whose fragment 0 is missing. A router that loses
fragment 0 to a bug or a full buffer drops out of everyone's topology even if its other fragments
are present.

**From change to route, three waits.** A link goes down; how long until every router routes around
it?

1. **Detection:** the Holding Time (seconds) or Bidirectional Forwarding Detection, BFD (milliseconds).
2. **LSP generation:** the router doesn't rebuild its LSP the instant something changes. It waits a
   little, then batches every change. FRR's `lsp-gen-interval` (default 30 s) is the *minimum*
   gap between two versions of the same LSP. The first change after a quiet period goes out quickly.
3. **SPF scheduling:** each receiver waits before running SPF so one failure (which changes two LSPs,
   one from each end) costs one run, not two. FRR's default `spf-interval` is 1 s; RFC 8405 replaces
   it with a back-off timer (`isis-operations-convergence-spf-backoff-throttling`).

Flooding doesn't wait for SPF: each router passes a newer LSP on as soon as it has accepted it (ISO/IEC 10589 §7.3.15.1), independently of its own SPF run.

**Equal-cost tie-breaks.** When two paths tie, a router that installs only one (SR Linux with
`max-ecmp-paths 1`) still needs a deterministic choice so the result doesn't change on every SPF
run. The choice is implementation-specific.
Two vendors in the same network may pick different paths for the same tie, which is one cause of
asymmetric traffic.

</details>

## Closing the diamond and inspecting the LSDB

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: full TLV inventory and SR Linux vs FRR defaults</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: full TLV inventory and FRR defaults</summary>
<!-- /only -->

| TLV | Name | RFC | Purpose |
|---|---|---|---|
| **1** | Area Addresses | ISO/IEC 10589 (RFC 1142 §9.5) | Lists local area IDs (`49.0001`) |
| **129** | Protocols Supported | RFC 1195 §5.3.1 | Lists supported Network Layer Protocol Identifiers (NLPIDs): `0xcc` IPv4, `0x8e` IPv6 |
| **132** | IPv4 Interface Address | RFC 1195 §5.3.1 | Local IPv4 interface addresses |
| **137** | Dynamic Hostname | RFC 5301 §3 | Maps System ID to hostname |
| **22** | Extended IS Reachability | RFC 5305 §3 | Adjacent neighbor System ID + 24-bit outbound metric |
| **135** | Extended IP Reachability | RFC 5305 §4 | Local IPv4 prefixes + 32-bit metric + up/down bit |

<!-- only: srl -->
Vendor defaults you will observe in this lab:
<!-- /only -->
<!-- only: frr -->
FRR defaults you will observe in this lab:
<!-- /only -->

<!-- only: srl -->
| Behavior | Nokia SR Linux 25.10 | FRRouting 10.4 |
|---|---|---|
| **Passive loopback metric** | `0` in TLV 135 (`system0.0`) | `10` in TLV 135 (`lo`) |
| **Equal-Cost Multi-Path (ECMP) default** | `max-ecmp-paths 1` | Installs all equal-cost paths automatically |
| **Route preference / Administrative Distance (AD)** | `18` (L2 internal), `165` (L2 external) | `115` in the Routing Information Base (RIB) |
| **NLPID TLV 129** | Advertises IPv4 and IPv6 by default | Advertises IPv4 only until `ipv6 router isis` is configured |
| **Periodic CSNP on P2P (Point-to-Point)** | Enabled (`enable-csnp-on-p2p-links true`, `csnp-interval 10`; sent 7.5–9.9 s apart in our capture) | Enabled (`csnp-interval 10`; sent 9 s apart in our capture) |
<!-- /only -->
<!-- only: frr -->
| Behavior | FRR 10.4 |
|---|---|
| **Passive loopback metric** | `10` in TLV 135 (`lo`), like any other interface. |
| **Equal-Cost Multi-Path (ECMP)** | Installs every equal-cost path, up to the build's multipath limit |
| **Administrative Distance (AD)** | `115` in the Routing Information Base (RIB) |
| **NLPID TLV 129** | Advertises IPv4 only until `ipv6 router isis` is configured |
| **Periodic CSNP on P2P (Point-to-Point)** | Enabled (`csnp-interval 10`; jitter makes it about every `9 s`) |
<!-- /only -->

</details>

<!-- only: srl -->
When Task 1 brings `r4` up, its first LSP floods around the ring by the same rules. Step through it here, and use Live mode on `r2`–`r4` to watch the real frames:
<!-- /only -->
<!-- only: frr -->
Task 1 brings up `r4` and closes the diamond. Step through `r4`'s first LSP flooding around both halves:
<!-- /only -->

<!-- only: srl -->
```show
title: LSP flooding and PSNP acknowledgment across the ring
text: After Task 1, Live mode animates real CSNPs and LSPs on r2–r4. Simulate steps through r4's LSP flooding around both halves of the diamond and the PSNPs that acknowledge it.
live: {link: "r2:eth2", filter: "isis", match: "LSP|CSNP|PSNP", label: "CSNP / LSP", color: "#2b8a3e"}
simulate:
  - caption: "r4 builds its LSP, r4.00-00, with its hostname, its two neighbors and its prefixes, and floods it out eth1 to r2 and eth2 to r3."
    send:
      - {from: r4, to: r2, label: "L2 LSP r4.00-00", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00"}}
      - {from: r4, to: r3, label: "L2 LSP r4.00-00", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00"}}
  - caption: "On a point-to-point link every LSP must be acknowledged. r2 and r3 install the new LSP and each sends r4 a Partial Sequence Numbers PDU (PSNP) naming it, so r4 stops resending."
    send:
      - {from: r2, to: r4, label: "L2 PSNP", color: "#1c7ed6", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0002.00", Acks: "r4.00-00"}}
      - {from: r3, to: r4, label: "L2 PSNP", color: "#1c7ed6", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0003.00", Acks: "r4.00-00"}}
  - caption: "r2 and r3 flood the LSP on out every other interface, so both copies head for r1."
    send:
      - {from: r2, to: r1, label: "L2 LSP r4.00-00", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00"}}
      - {from: r3, to: r1, label: "L2 LSP r4.00-00", color: "#2b8a3e", at: 0.1, pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r4.00-00"}}
  - caption: "r1 installs the first copy and acknowledges both. The second has the same sequence number, so r1 floods neither copy any further: the flood ends at r1. All four routers now hold the same four LSPs and run SPF."
    send:
      - {from: r1, to: r2, label: "L2 PSNP", color: "#1c7ed6", pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0001.00", Acks: "r4.00-00"}}
      - {from: r1, to: r3, label: "L2 PSNP", color: "#1c7ed6", at: 0.1, pdu: {proto: "IS-IS L2 PSNP", "Source ID": "0000.0000.0001.00", Acks: "r4.00-00"}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: LSP flooding and PSNP acknowledgment across the ring
text: Simulate shows r4's LSP flooding around both halves of the diamond. After Task 1, Live mode animates real CSNPs and LSPs on r2–r4.
live: {link: "r2:eth2", filter: "isis", match: "LSP|CSNP|PSNP", label: "CSNP / LSP", color: "#2b8a3e"}
simulate:
  - caption: r4's adjacencies come Up, so r4 floods its new LSP out eth1 toward r2 and eth2 toward r3.
    send:
      - {from: r4, to: r2, label: "L2 LSP r4.00-00", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Hostname: r4, Neighbors: "r2, r3", Prefix: 10.255.0.4/32}}
      - {from: r4, to: r3, label: "L2 LSP r4.00-00", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Hostname: r4, Neighbors: "r2, r3", Prefix: 10.255.0.4/32}}
  - caption: On a point-to-point link every LSP is acknowledged. r2 and r3 each send r4 a PSNP for r4.00-00, so r4 stops resending it.
    send:
      - {from: r2, to: r4, label: "L2 PSNP", color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0002, Acks: r4.00-00}}
      - {from: r3, to: r4, label: "L2 PSNP", color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0003, Acks: r4.00-00}}
  - caption: The LSP is new to r2 and r3, so each floods it out every other interface. Both copies head for r1.
    send:
      - {from: r2, to: r1, label: "L2 LSP r4.00-00", color: "#2b8a3e"}
      - {from: r3, to: r1, label: "L2 LSP r4.00-00", color: "#2b8a3e"}
  - caption: r1 installs the first copy and acknowledges both with PSNPs. The second copy has the same sequence number, so r1 doesn't flood it again, and the flood stops.
    send:
      - {from: r1, to: r2, label: "L2 PSNP", color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001, Acks: r4.00-00}}
      - {from: r1, to: r3, label: "L2 PSNP", color: "#1c7ed6", pdu: {proto: IS-IS L2 PSNP, Source ID: 0000.0000.0001, Acks: r4.00-00}}
```
<!-- /only -->

**Predict.** Before configuring `r4`, predict three things. How many LSPs will appear in the Level 2 LSDB? Will `r1 → r4` and `r4 → r1` have the same total metric? And will both `r1` and `r4` install two ECMP next hops across the diamond?

**Task 1.** On `r4` (FRR), configure IS-IS Level 2 (`router isis core`) with NET `49.0001.0000.0000.0004.00` to close the diamond:

<!-- only: srl -->
```on:r4
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
 no isis hello padding
exit
interface eth2
 ip router isis core
 isis network point-to-point
 no isis hello padding
exit
router isis core
 net 49.0001.0000.0000.0004.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```
<!-- /only -->
<!-- only: frr -->
```on:r4
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
exit
interface eth2
 ip router isis core
 isis network point-to-point
exit
router isis core
 net 49.0001.0000.0000.0004.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```
<!-- /only -->

<!-- only: srl -->
Inspect the synchronized Level 2 LSDB and routing tables on both vendors:
<!-- /only -->
<!-- only: frr -->
Give it about 40 seconds before you read the routes. The adjacencies come up within a few
seconds, and the LSDB fills just as fast. But `r1` has no route to `r4`'s loopback yet. `r4`'s first
LSP was built before its adjacencies were `Up`, so it names no neighbor, and SPF can't reach `r4`
through it. FRR rebuilds an LSP at most once per `lsp-gen-interval` (30 seconds by default). So the
LSP that lists `r2` and `r3` (sequence `2`) follows about 30 seconds after you configured `r4`.
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default protocols isis database
show network-instance default route-table ipv4-unicast summary
```
<!-- /only -->
<!-- only: frr -->
When we measured it in three runs, the adjacencies were `Up` 5 to 9 seconds after the configuration.
`r1` reached `10.255.0.4` 34 to 36 seconds after it. The lab's checks wait that long for you, so
**Check** passes even if you click it straight away.
<!-- /only -->

<!-- only: srl -->
```on:r4
show isis database
show isis database detail
show ip route isis
```
<!-- /only -->
<!-- only: frr -->
Inspect the synchronized Level 2 LSDB and routing tables at both ends of the diamond:

```on:r1
show isis database
show ip route isis
```

```on:r4
show isis database detail
show ip route isis
```
<!-- /only -->

```vendors
ios-xe:
  cmd: show isis database detail
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-l1.html
junos:
  cmd: show isis database detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-isis-database.html
eos:
  cmd: show isis database detail
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

<!-- only: srl -->
The summary output of `show isis database` on `r4` looks like this:

```text
Area core:
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  134   0x00000003  0x5b6b    1183    0/0/0
r2.00-00                  112   0x00000003  0x2b43    1173    0/0/0
r3.00-00                  134   0x00000003  0xdfd1    1164    0/0/0
r4.00-00             *    112   0x00000003  0x7ce2    1191    0/0/0
    4 LSPs
```
<!-- /only -->
<!-- only: frr -->
```text
Area core:
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  112   0x00000003  0x0f66    1095    0/0/0
  Protocols Supported: IPv4
  Area Address: 49.0001
  Hostname: r1
  TE Router ID: 10.255.0.1
  Router Capability: 10.255.0.1 , D:0, S:0
  Extended Reachability: 0000.0000.0002.00 (Metric: 10)
  Extended Reachability: 0000.0000.0003.00 (Metric: 10)
  IPv4 Interface Address: 10.255.0.1
  Extended IP Reachability: 10.0.1.0/31 (Metric: 10)
  Extended IP Reachability: 10.255.0.1/32 (Metric: 10)
  Extended IP Reachability: 10.0.2.0/31 (Metric: 10)
...
r4.00-00             *    112   0x00000002  0x75ea    1174    0/0/0
...
    4 LSPs
```
<!-- /only -->

How to read every column of `show isis database`:
- **`LSP ID`:** `<hostname>.<pseudonode>-<fragment>`. The `*` next to `r4.00-00` marks the router's own self-originated LSP; `.00` means non-pseudonode (router LSP) and `-00` is fragment 0.
<!-- only: srl -->
- **`PduLen`:** total LSP length in bytes (SR Linux is slightly larger because it advertises IPv6 in TLV 129 by default).
<!-- /only -->
<!-- only: frr -->
- **`PduLen`:** total LSP length in bytes. Every router here advertises the same number of TLVs, so all four are `112`.
<!-- /only -->
- **`SeqNumber`:** 32-bit version counter (`0x00000003`); increments by 1 on every regeneration. Higher wins.
- **`Chksum`:** 16-bit Fletcher checksum verifying LSP integrity. FRR keeps a real checksum even on a purge: a purged LSP shows as a 27-byte header with a bracketed `Holdtime`.
<!-- only: srl -->
- **`Holdtime`:** remaining lifetime counting **down** from `1200 s` toward `0`.
<!-- /only -->
<!-- only: frr -->
- **`Holdtime`:** remaining lifetime counting **down** from `1200 s` toward `0`. Each router refreshes its own LSP well before it reaches zero.
<!-- /only -->
- **`ATT/P/OL`:** the three LSP header flags — Attached (L1/L2 border), Partition Repair (unused), and Overload (transit drain). `0/0/0` is normal flat L2 operation.
<!-- only: frr -->

In the detail lines, `TE Router ID` and `Router Capability` are TLVs FRR adds by default for traffic engineering and Segment Routing; this lab does not use them. `IPv4 Interface Address` is TLV 132, which FRR fills with the loopback address.

And the routes on `r4`: every loopback and link, with two next hops to `r1`'s loopback:

```text
IPv4 unicast VRF default:
I>* 10.0.1.0/31 [115/20] via 10.0.3.0, eth1, weight 1, 00:00:12
I>* 10.0.2.0/31 [115/20] via 10.0.4.0, eth2, weight 1, 00:00:12
I   10.0.3.0/31 [115/20] via 10.0.3.0, eth1 inactive, weight 1, 00:00:12
I   10.0.4.0/31 [115/20] via 10.0.4.0, eth2 inactive, weight 1, 00:00:12
I>* 10.255.0.1/32 [115/30] via 10.0.3.0, eth1, weight 1, 00:00:12
  *                        via 10.0.4.0, eth2, weight 1, 00:00:12
I>* 10.255.0.2/32 [115/20] via 10.0.3.0, eth1, weight 1, 00:00:12
I>* 10.255.0.3/32 [115/20] via 10.0.4.0, eth2, weight 1, 00:00:12
```

To watch flooding as numbers rather than frames, count the PDUs `r4` has sent and received since it started IS-IS:

```on:r4
show isis summary
```

```text
Area core:
  Net: 49.0001.0000.0000.0004.00
  TX counters per PDU type:
    P2P IIH: 26
     L2 LSP: 6
    L2 CSNP: 8
    L2 PSNP: 3
   LSP RXMT: 0
  RX counters per PDU type:
    P2P IIH: 26
     L2 LSP: 3
    L2 CSNP: 8
    L2 PSNP: 5
...
  Level-2:
    LSP0 regenerated: 2
...
    IPv4 route computation:
      last run elapsed  : 00:00:04 ago
      last run duration : 275 usec
      run count         : 2
```

`L2 LSP` sent and received shows `r4.00-00` going out on both links and the three other routers' LSPs coming in. `L2 CSNP` climbs on both sides about every `9 s` per link (the `10 s` timer minus FRR's jitter), and `L2 PSNP` counts the receipts. `LSP RXMT: 0` means no LSP had to be retransmitted for lack of a PSNP. `run count` is how many times SPF has run; on four routers it takes well under a millisecond (`275 usec`).
<!-- /only -->

Verify end-to-end reachability from `r1` to `r4`, or run **Traceroute r1 → r4 (loopback)** in **Tests**:

<!-- only: srl -->
```on:r1
ping -c 3 -I 10.255.0.1 network-instance default 10.255.0.4
```
<!-- /only -->
<!-- only: frr -->
```on:r1
ping -c 3 -I 10.255.0.1 10.255.0.4
```
<!-- /only -->

### What happened

<!-- only: srl -->
Every router converged on the exact same four LSPs: one per router, and no pseudonodes, because all four links are `point-to-point`. Two vendor defaults stood out in the routing tables. SR Linux advertises `system0.0` at metric `0`, while FRR advertises `lo` at metric `10`. That makes `r4 → r1` cost `10 + 10 + 0 = 20`, while `r1 → r4` costs `10 + 10 + 10 = 30`.
<!-- /only -->
<!-- only: frr -->
Every router converged on the exact same four LSPs: one per router, and no pseudonodes, because all four links are `point-to-point`. FRR advertises a passive `lo` at metric `10`. So `r1 → r4` costs `10 + 10 + 10 = 30` both north and south, and so does `r4 → r1`.
<!-- /only -->

<!-- only: srl -->
And FRR installed both equal-cost next hops (`10.0.3.0` and `10.0.4.0`), whereas SR Linux defaults to `max-ecmp-paths 1` and picked one tie-broken path.
<!-- /only -->
<!-- only: frr -->
Because the two halves of the diamond tie, SPF keeps both paths. `r1` installs two next hops (`10.0.1.1` via `eth1` and `10.0.2.1` via `eth2`), and `r4` installs two (`10.0.3.0` and `10.0.4.0`). The kernel spreads flows across them (ECMP).
<!-- /only -->

<!-- only: srl -->
Step through both SPF results on the same database:
<!-- /only -->
<!-- only: frr -->
Step through r1's SPF run over the shared database:
<!-- /only -->

<!-- only: srl -->
```show
title: Same LSDB, two vendors, two answers
text: r1 (SR Linux) and r4 (FRR) each run SPF over the same four LSPs.
simplifies: Only loopback-to-loopback routes are shown; the tie on r1 is broken by SR Linux's own rule, shown here as r2.
tables:
  "Loopback routes":
    columns: [router, destination, cost, next hops]
    rows:
      - [r1, 10.255.0.4/32, "-", "-"]
      - [r4, 10.255.0.1/32, "-", "-"]
simulate:
  - caption: r1 reaches r4 through r2 (10 + 10) or r3 (10 + 10), then adds the metric r4 advertises for its FRR loopback, 10. Both paths cost 30.
    tables: {"Loopback routes": {set: [[r1, 10.255.0.4/32, "30", "-"]]}}
  - caption: SR Linux defaults to one path (max-ecmp-paths 1), so r1 installs only one of the two equal paths.
    send: [{path: [r1, r2, r4], label: "dst 10.255.0.4", color: "#e8590c"}]
    tables: {"Loopback routes": {set: [[r1, 10.255.0.4/32, "30", "1 (tie broken)"]]}}
  - caption: r4 reaches r1 through r2 or r3 at 20, then adds the metric r1 advertises for its SR Linux system0, which is 0. Both paths cost 20.
    tables: {"Loopback routes": {set: [[r4, 10.255.0.1/32, "20", "-"]]}}
  - caption: FRR installs every equal-cost next hop, so r4 spreads its traffic for r1 over both r2 and r3.
    send:
      - {path: [r4, r2, r1], label: "dst 10.255.0.1", color: "#c2255c"}
      - {path: [r4, r3, r1], label: "dst 10.255.0.1", color: "#c2255c"}
    tables: {"Loopback routes": {set: [[r4, 10.255.0.1/32, "20", "2 (ECMP)"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: r1 runs SPF and keeps both halves of the diamond
text: Dijkstra from r1's point of view, ending with the route to r4's loopback.
simplifies: Only the route to 10.255.0.4/32 is shown; r4 runs the same steps toward 10.255.0.1/32 and gets the mirror result.
tables:
  "r1 SPF tree":
    columns: [vertex, cost, via]
    rows:
      - [r1, "0", self]
simulate:
  - caption: r1 reads its own TLV 22. r2 and r3 are each one metric-10 hop away.
    ports: {r1:eth1: {text: "10", tone: info}, r1:eth2: {text: "10", tone: info}}
    tables: {"r1 SPF tree": {set: [[r2, "10", eth1], [r3, "10", eth2]]}}
  - caption: r1 reads r2's and r3's LSPs. Both list r4 at metric 10, so r4 is reachable at 20 two ways, and the two ties are both kept.
    tables: {"r1 SPF tree": {set: [[r4, "20", "eth1 and eth2"]]}}
  - caption: Now the leaves. r4's TLV 135 lists 10.255.0.4/32 at metric 10 (FRR's lo default), so the prefix costs 20 + 10 = 30.
    tables: {"r1 SPF tree": {set: [[10.255.0.4/32, "30", "eth1 and eth2"]]}}
  - caption: FRR installs both equal-cost next hops. Flows toward 10.255.0.4 are hashed across egress interfaces eth1 (next hop 10.0.1.1) and eth2 (next hop 10.0.2.1).
    send:
      - {path: [r1, r2, r4], label: "dst 10.255.0.4", color: "#e8590c"}
      - {path: [r1, r3, r4], label: "dst 10.255.0.4", color: "#e8590c"}
```
<!-- /only -->

> **Think about it:** Why are there zero pseudonode LSPs (such as `r2.01-00`) in `show isis database`? What would change if `r2–r4` were left at the default broadcast network type?

```quiz
question: "r1 receives `r4.00-00` sequence 0x00000003 through r2, then the same sequence through r3. What does r1 do with the second copy?"
choices:
  - text: "Acknowledges it with a PSNP and floods it nowhere"
    correct: true
    why: "Same sequence number means the same LSP r1 already holds. Acknowledging stops r3 resending, and not flooding it is what keeps LSPs from circling the diamond."
  - text: "Installs it and floods it toward r2"
    why: "Only a newer LSP is installed and flooded on. r2 already sent r1 this very copy."
  - text: "Sends its own copy back to r3"
    why: "That's the reply to an older LSP. Here both copies are the same age."
```

<!-- only: srl -->
```quiz
question: "Why does r4 → r1 cost 20 while r1 → r4 costs 30, over the same links?"
choices:
  - text: "SR Linux advertises r1's loopback at metric 0, while FRR advertises r4's loopback at metric 10"
    correct: true
    why: "Both paths cross two metric-10 links. The last piece is the prefix metric the destination advertises in TLV 135, which differs by vendor."
  - text: "r4 uses two equal paths, so their costs are added differently"
    why: "ECMP changes how many next hops are installed, not the cost of each path."
  - text: "SR Linux and FRR run different SPF algorithms"
    why: "Both run Dijkstra over the same LSPs. The difference is in what the LSPs say, not in how they're used."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "r1's route to 10.255.0.4/32 shows metric 30, though only two metric-10 links separate r1 and r4. Where does the extra 10 come from?"
choices:
  - text: "r4 advertises its lo prefix at metric 10 in TLV 135, and SPF adds it on top of the path cost"
    correct: true
    why: "FRR gives every IS-IS interface metric 10, the passive lo included. The prefix metric is the last term in the sum: 10 + 10 + 10."
  - text: "r1 counts its own lo as a hop"
    why: "The source's own interfaces add nothing. Path cost starts at 0 on r1 and only egress links and the destination's prefix metric add to it."
  - text: "The two equal paths are added together"
    why: "ECMP changes how many next hops are installed, not the cost of each path. Each path costs 30 on its own."
```
<!-- /only -->

```quiz
question: "Which TLV does SPF use to decide which routers are connected to which?"
choices:
  - text: "TLV 22, Extended IS Reachability"
    correct: true
    why: "TLV 22 lists each neighbor and the outbound metric to it. Those are the edges of the graph SPF walks."
  - text: "TLV 135, Extended IP Reachability"
    why: "TLV 135 lists prefixes. They are hung on the routers as leaves after the graph is built; they aren't edges."
  - text: "TLV 137, Dynamic Hostname"
    why: "TLV 137 only gives System IDs a readable name. SPF would work the same without it."
```

## Summary

- Each router describes itself in one LSP per level, made of TLVs. An LSP that is too big is split into fragments
  by the router that writes it.
- The LSP ID holds the System ID, a pseudonode byte and a fragment number. A pseudonode byte of 00 means a real
  router.
- The sequence number, the Remaining Lifetime and the checksum tell a router which of two copies is newer.
- TLV 137 carries the hostname, TLV 22 the neighbors and their metrics, and TLV 135 the IPv4 prefixes.
- A router installs, acknowledges and floods a newer LSP. It acknowledges a copy it already has and floods it no
  further. It answers an older one with its own newer copy.
- PSNPs acknowledge each LSP on a point-to-point link. Periodic CSNPs catch anything that was still lost.
- You brought up r4 and closed the diamond. All four routers then held the same four LSPs, with no pseudonodes.
<!-- only: srl -->
- The same database gave different routes. r4 reached r1's loopback at 20 over two paths, and r1 reached r4's at 30
  over one, because the two vendors' defaults differ.
<!-- /only -->
<!-- only: frr -->
- r1 and r4 reach each other's loopbacks at metric 30 over two equal paths, and FRR installs both. The routes took
  about 35 seconds, because r4's first LSP named no neighbors.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link State PDU (LSP) | The one container in which a router describes itself at one level | Concepts for this lab |
| LSP ID | The System ID, the pseudonode byte and the fragment number that name an LSP | Concepts for this lab |
| Fragment | A numbered part of an LSP that doesn't fit in one PDU | Concepts for this lab |
| Sequence number | The 32-bit version counter of an LSP; the higher one is newer | Concepts for this lab |
| Remaining Lifetime | The LSP field that counts down from 1200 seconds | Concepts for this lab |
| Extended IS Reachability (TLV 22) | A router's neighbors, each with a 24-bit outbound metric | Concepts for this lab |
| Extended IP Reachability (TLV 135) | A router's IPv4 prefixes, each with a metric | Concepts for this lab |
| Partial Sequence Numbers PDU (PSNP) | The receipt for an LSP on a point-to-point link, also used to request one | Concepts for this lab |
| Complete Sequence Numbers PDU (CSNP) | A table of contents of the sender's whole database | Concepts for this lab |
| Equal-Cost Multi-Path (ECMP) | Installing several next hops whose total cost is the same | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check isis-fundamentals-lsps-flooding-spf
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check isis-fundamentals-lsps-flooding-spf-frr
```
<!-- /only -->

Then continue with **Next lab ▶**.

## Security lens

- Every router floods LSPs unconditionally across the domain. So a single compromised router can inject a forged LSP, with a higher sequence number or a bogus TLV 135 prefix, and hijack traffic across the entire backbone.
- An attacker can also flood rapid LSP updates (or spoof a zero-lifetime purge) to force continuous SPF recalculations and starve router Central Processing Units (CPUs).
<!-- only: srl -->
- Notice it: `show isis database` on FRR or `show network-instance default protocols isis database` on SR Linux shows unexpected LSP IDs, rapidly climbing `SeqNumber`, or unexpected prefixes in `show isis database detail`.
- Stop it: enable domain-wide LSP authentication (RFC 5304, covered in `isis-operations-convergence`) and use RFC 6232 Purge Originator Identification to trace purges.
<!-- /only -->
<!-- only: frr -->
- Notice it: `show isis database` shows unexpected LSP IDs, rapidly climbing `SeqNumber`, or unexpected prefixes in `show isis database detail`.
- Stop it: enable domain-wide LSP authentication (RFC 5304, covered in `isis-operations-convergence-frr`) and use RFC 6232 Purge Originator Identification to trace purges.
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. Every router in the diamond holds the exact same four LSPs, yet `r1` and `r4` compute different total metrics (`30` vs `20`) and different next-hop counts (`1` vs `2`). When would those vendor default differences cause a real operational surprise?
2. International Organization for Standardization (ISO) 10589 only requires an initial CSNP when a point-to-point link comes up, yet both SR Linux and FRR send periodic CSNPs about every `10 s` by default. What failure mode does periodic CSNP exchange catch that PSNP acknowledgments alone might miss?
<!-- /only -->
<!-- only: frr -->
1. Every router holds the exact same four LSPs, yet each one computes its own routes. Some vendors advertise loopbacks at metric `0` and install only one path by default. In a network that mixes such a router with FRR, what would `r1 → r4` and `r4 → r1` cost, and when would that difference cause a real operational surprise?
2. ISO 10589 only requires an initial CSNP when a point-to-point link comes up, yet FRR sends periodic CSNPs by default (a `10 s` timer, about every `9 s` after jitter). What failure mode does periodic CSNP exchange catch that PSNP acknowledgments alone might miss?
<!-- /only -->

## Reference

<!-- only: srl -->
- Live captures from this lab (SR Linux 25.10.1, FRR 10.4.1, Dec 9 2026): CSNPs on `r1:e1-2` for 65 s and on `r2:eth2` for 45 s; SR Linux `info from state` shows `csnp-interval 10`, `lsp-lifetime 1200`, route preference `internal 18` / `external 165`
<!-- /only -->
- [RFC 1195 §5.3.1](https://www.rfc-editor.org/rfc/rfc1195.html#section-5.3.1): Protocols Supported (TLV 129) and IPv4 Interface Address (TLV 132)
- [RFC 1142 §9.5](https://www.rfc-editor.org/rfc/rfc1142.html#section-9.5): Area Addresses (TLV 1), from the ISO/IEC 10589 text
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301.html#section-3): Dynamic Hostname TLV 137
- [RFC 5305 §3–§4](https://www.rfc-editor.org/rfc/rfc5305.html#section-3): Extended IS Reachability (TLV 22) and Extended IP Reachability (TLV 135)
<!-- only: srl -->
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `max-ecmp-paths 1` and passive loopback metric 0
<!-- /only -->
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR interface metric defaults and LSDB inspection
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip) §7.2.5, §7.3.11, §7.3.15–7.3.16: fragment zero, LSP checksum, flooding flags and which copy is newer
- [RFC 8405](https://www.rfc-editor.org/rfc/rfc8405.html): SPF back-off (Going deeper fold)
<!-- only: frr -->
- [FRR isisd source, isis_constants.h, isis_pdu.c and isis_lsp.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_CSNP_INTERVAL` 10, `CSNP_JITTER` 10, and the CSNP timer re-armed with `isis_jitter(csnp_interval, CSNP_JITTER)`; `DEFAULT_MIN_LSP_GEN_INTERVAL 30`, and `_lsp_regenerate_schedule()` waiting out that interval since the last generation; RFC 1142 §10.1 (ISO/IEC 10589) on jittering periodic timers
- Live output from this lab (FRR 10.4.1, Dec 11 2026): checks polled every 1-2 s after Task 1's configuration in three runs (adjacencies `Up` after 5-9 s, `r1` reaches `10.255.0.4` after 34-36 s), and a capture on `r2:eth2`: `r4.00-00` sequence 1 without TLV 22, sequence 2 with `r2` and `r3` 28 s after the configuration
<!-- /only -->
- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: LSP fragments with their own IDs and sequence numbers, flooded independently (§9); IS-IS was based on BBN's ARPANET link-state routing, whose flooding was unstable in rare circumstances, and uses a self-stabilizing one (§5; Introduction)

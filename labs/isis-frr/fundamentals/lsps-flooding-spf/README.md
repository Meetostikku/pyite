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
- `isis-fundamentals-interop-padding-timers-frr`: hello padding, Maximum Transmission Unit (MTU), and asymmetric timers.

## Scenario

Three of the four FRRouting (FRR) routers (`r1`, `r2`, and `r3`) are now running Level 2 Intermediate System to Intermediate System (IS-IS). Only `r4` is still silent, leaving the diamond open on the east side. In this lab you bring `r4` online, watch its LSP flood both halves of the ring, and read how every router builds its own routing table from the exact same database.

| Node | Platform | Loopback | NET (Network Entity Title) | Transit interfaces |
|------|----------|----------|-----|--------------------|
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r3` | FRR | `10.255.0.3/32` (`lo`) | `49.0001.0000.0000.0003.00` | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
| `r4` | FRR | `10.255.0.4/32` (`lo`) | `49.0001.0000.0000.0004.00` | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3 |

## Concepts for this lab

In the first two labs you brought up point-to-point adjacencies (`isis-fundamentals-below-ip-three-way-frr`, `isis-fundamentals-interop-padding-timers-frr`, and the reading lesson `isis-reading-framing-adjacencies-lsps`). This lab opens up the **Link-State Database (LSDB)**, reliable flooding, and the SPF calculation.

**One extensible LSP per router.** Open Shortest Path First (OSPF) splits topology and prefixes into separate, fixed Link State Advertisement (LSA) types (Type 1, 2, 3, 5). IS-IS does it differently. Each router gets one extensible container per level, its **LSP**, and packs self-describing **TLV** records inside it. An LSP is named `<System-ID>.<Pseudonode-ID>-<Fragment>`. In `r4.00-00`:

- `.00` marks a normal router LSP. Nonzero values like `.01` belong to pseudonodes. A pseudonode is a virtual router that stands for a shared Local Area Network ([Request for Comments (RFC) 1142 §3.6.7](https://www.rfc-editor.org/rfc/rfc1142.html#section-3.6.7)).
- `-00` is fragment zero. If a router has more TLVs than fit in one ~1492-byte PDU, it spills the overflow into `-01`, `-02`, and so on.

FRR prints the hostname in place of the System ID (`r4.00-00` rather than `0000.0000.0004.00-00`).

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

Three TLVs form the heart of every IPv4 LSP you inspect in this lab. Each is defined in a Request for Comments (RFC). Here they are with real lines from `r1.00-00`:
- **TLV 137 — Dynamic Hostname (RFC 5301 §3):** *"What is this router's human name?"* Resolves System IDs in `show` output (`Hostname: r1`).
- **TLV 22 — Extended IS Reachability (RFC 5305 §3):** *"Which neighbors can I reach directly, and at what 24-bit outbound cost?"* SPF builds its router-to-router graph strictly from TLV 22 (`Extended Reachability: 0000.0000.0003.00 (Metric: 10)`).
- **TLV 135 — Extended IP Reachability (RFC 5305 §4):** *"Which Internet Protocol version 4 (IPv4) subnets are attached to me?"* SPF hangs these prefixes as leaves off each router vertex (`Extended IP Reachability: 10.255.0.1/32 (Metric: 10)`).

Here is what `r4` will put in its one LSP once Task 1 is in, and what each box is used for. It is
the second version, sequence `2`: the first, built the moment you configure `r4`, has no neighbors
in it yet (Task 1 shows why).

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

**Reliable flooding with PSNPs and CSNPs.** When `r4` joins the ring, it originates `r4.00-00` and floods it to `r2` and `r3`. Each receiver compares the LSP's `(Sequence Number, Remaining Lifetime, Checksum)` with the copy in its LSDB, and acts on what it finds:
- **Newer LSP:** install it. Send a **PSNP** back as an explicit receipt on the point-to-point link. Then flood the LSP out every other IS-IS interface, toward `r1`.
- **Same LSP:** acknowledge it with a PSNP, and flood it no further, so frames don't loop around the diamond.
- **Older LSP:** send our newer copy back to bring the neighbor up to date.

Follow `r4.00-00` around the diamond. Each router applies the three rules above, and the flood stops
by itself when the two copies meet at `r1`:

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

As a safety net against silently dropped frames, FRR also sends a **CSNP** on point-to-point links. A CSNP is a full table of contents of the sender's LSDB. The timer is `10 s` (`CNSP interval: 10` in `show isis interface`). But FRR shortens each interval by a random amount of up to 10% (`CSNP_JITTER`). The International Organization for Standardization (ISO) standard ISO/IEC 10589 asks this of periodic timers, so routers don't fall into step.

Measured on FRR 10.4 in this lab, consecutive CSNPs left a router exactly `9 s` apart. Any router that spots a missing or newer entry requests it with a PSNP.

**SPF and FRR's defaults.** Every router runs Dijkstra's SPF over the exact same database. Two FRR defaults shape the routing table you will read:

- FRR advertises every IS-IS interface at metric `10`, the passive `lo` included. So the cost to a remote loopback counts the loopback's own `10` too.
- FRR installs every Equal-Cost Multi-Path (ECMP) next hop it finds (up to the build's multipath limit). So where two paths tie, both stay in the table.

<details class="deeper"><summary>Going deeper: the checksum, fragment zero, and the delays between a change and a new route</summary>

**Why the checksum survives aging.** Every router lowers the Remaining Lifetime in its copy each
second, yet the checksum never needs recomputing. The Fletcher checksum covers the LSP from the LSP
ID to the end and deliberately skips the Remaining Lifetime field (ISO/IEC 10589 §7.3.11). So the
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

<details class="deeper"><summary>Going deeper: full TLV inventory and FRR defaults</summary>

| TLV | Name | RFC | Purpose |
|---|---|---|---|
| **1** | Area Addresses | ISO/IEC 10589 (RFC 1142 §9.5) | Lists local area IDs (`49.0001`) |
| **129** | Protocols Supported | RFC 1195 §5.3.1 | Lists supported Network Layer Protocol Identifiers (NLPIDs): `0xcc` IPv4, `0x8e` IPv6 |
| **132** | IPv4 Interface Address | RFC 1195 §5.3.1 | Local IPv4 interface addresses |
| **137** | Dynamic Hostname | RFC 5301 §3 | Maps System ID to hostname |
| **22** | Extended IS Reachability | RFC 5305 §3 | Adjacent neighbor System ID + 24-bit outbound metric |
| **135** | Extended IP Reachability | RFC 5305 §4 | Local IPv4 prefixes + 32-bit metric + up/down bit |

FRR defaults you will observe in this lab:

| Behavior | FRR 10.4 |
|---|---|
| **Passive loopback metric** | `10` in TLV 135 (`lo`), like any other interface. |
| **Equal-Cost Multi-Path (ECMP)** | Installs every equal-cost path, up to the build's multipath limit |
| **Administrative Distance (AD)** | `115` in the Routing Information Base (RIB) |
| **NLPID TLV 129** | Advertises IPv4 only until `ipv6 router isis` is configured |
| **Periodic CSNP on P2P (Point-to-Point)** | Enabled (`csnp-interval 10`; jitter makes it about every `9 s`) |

</details>

Task 1 brings up `r4` and closes the diamond. Step through `r4`'s first LSP flooding around both halves:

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

**Predict.** Before configuring `r4`, predict three things. How many LSPs will appear in the Level 2 LSDB? Will `r1 → r4` and `r4 → r1` have the same total metric? And will both `r1` and `r4` install two ECMP next hops across the diamond?

**Task 1.** On `r4` (FRR), configure IS-IS Level 2 (`router isis core`) with NET `49.0001.0000.0000.0004.00` to close the diamond:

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

Give it about 40 seconds before you read the routes. The adjacencies come up within a few
seconds, and the LSDB fills just as fast. But `r1` has no route to `r4`'s loopback yet. `r4`'s first
LSP was built before its adjacencies were `Up`, so it names no neighbor, and SPF can't reach `r4`
through it. FRR rebuilds an LSP at most once per `lsp-gen-interval` (30 seconds by default). So the
LSP that lists `r2` and `r3` (sequence `2`) follows about 30 seconds after you configured `r4`.

When we measured it in three runs, the adjacencies were `Up` 5 to 9 seconds after the configuration.
`r1` reached `10.255.0.4` 34 to 36 seconds after it. The lab's checks wait that long for you, so
**Check** passes even if you click it straight away.

Inspect the synchronized Level 2 LSDB and routing tables at both ends of the diamond:

```on:r1
show isis database
show ip route isis
```

```on:r4
show isis database detail
show ip route isis
```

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

How to read every column of `show isis database`:
- **`LSP ID`:** `<hostname>.<pseudonode>-<fragment>`. The `*` next to `r4.00-00` marks the router's own self-originated LSP; `.00` means non-pseudonode (router LSP) and `-00` is fragment 0.
- **`PduLen`:** total LSP length in bytes. Every router here advertises the same number of TLVs, so all four are `112`.
- **`SeqNumber`:** 32-bit version counter (`0x00000003`); increments by 1 on every regeneration. Higher wins.
- **`Chksum`:** 16-bit Fletcher checksum verifying LSP integrity. FRR keeps a real checksum even on a purge: a purged LSP shows as a 27-byte header with a bracketed `Holdtime`.
- **`Holdtime`:** remaining lifetime counting **down** from `1200 s` toward `0`. Each router refreshes its own LSP well before it reaches zero.
- **`ATT/P/OL`:** the three LSP header flags — Attached (L1/L2 border), Partition Repair (unused), and Overload (transit drain). `0/0/0` is normal flat L2 operation.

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

Verify end-to-end reachability from `r1` to `r4`, or run **Traceroute r1 → r4 (loopback)** in **Tests**:

```on:r1
ping -c 3 -I 10.255.0.1 10.255.0.4
```

### What happened

Every router converged on the exact same four LSPs: one per router, and no pseudonodes, because all four links are `point-to-point`. FRR advertises a passive `lo` at metric `10`. So `r1 → r4` costs `10 + 10 + 10 = 30` both north and south, and so does `r4 → r1`.

Because the two halves of the diamond tie, SPF keeps both paths. `r1` installs two next hops (`10.0.1.1` via `eth1` and `10.0.2.1` via `eth2`), and `r4` installs two (`10.0.3.0` and `10.0.4.0`). The kernel spreads flows across them (ECMP).

Step through r1's SPF run over the shared database:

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
- r1 and r4 reach each other's loopbacks at metric 30 over two equal paths, and FRR installs both. The routes took
  about 35 seconds, because r4's first LSP named no neighbors.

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

```console
labctl check isis-fundamentals-lsps-flooding-spf-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Every router floods LSPs unconditionally across the domain. So a single compromised router can inject a forged LSP, with a higher sequence number or a bogus TLV 135 prefix, and hijack traffic across the entire backbone.
- An attacker can also flood rapid LSP updates (or spoof a zero-lifetime purge) to force continuous SPF recalculations and starve router Central Processing Units (CPUs).
- Notice it: `show isis database` shows unexpected LSP IDs, rapidly climbing `SeqNumber`, or unexpected prefixes in `show isis database detail`.
- Stop it: enable domain-wide LSP authentication (RFC 5304, covered in `isis-operations-convergence-frr`) and use RFC 6232 Purge Originator Identification to trace purges.

## Further consideration

1. Every router holds the exact same four LSPs, yet each one computes its own routes. Some vendors advertise loopbacks at metric `0` and install only one path by default. In a network that mixes such a router with FRR, what would `r1 → r4` and `r4 → r1` cost, and when would that difference cause a real operational surprise?
2. ISO 10589 only requires an initial CSNP when a point-to-point link comes up, yet FRR sends periodic CSNPs by default (a `10 s` timer, about every `9 s` after jitter). What failure mode does periodic CSNP exchange catch that PSNP acknowledgments alone might miss?

## Reference

- [RFC 1195 §5.3.1](https://www.rfc-editor.org/rfc/rfc1195.html#section-5.3.1): Protocols Supported (TLV 129) and IPv4 Interface Address (TLV 132)
- [RFC 1142 §9.5](https://www.rfc-editor.org/rfc/rfc1142.html#section-9.5): Area Addresses (TLV 1), from the ISO/IEC 10589 text
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301.html#section-3): Dynamic Hostname TLV 137
- [RFC 5305 §3–§4](https://www.rfc-editor.org/rfc/rfc5305.html#section-3): Extended IS Reachability (TLV 22) and Extended IP Reachability (TLV 135)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR interface metric defaults and LSDB inspection
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip) §7.2.5, §7.3.11, §7.3.15–7.3.16: fragment zero, LSP checksum, flooding flags and which copy is newer
- [RFC 8405](https://www.rfc-editor.org/rfc/rfc8405.html): SPF back-off (Going deeper fold)
- [FRR isisd source, isis_constants.h, isis_pdu.c and isis_lsp.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_CSNP_INTERVAL` 10, `CSNP_JITTER` 10, and the CSNP timer re-armed with `isis_jitter(csnp_interval, CSNP_JITTER)`; `DEFAULT_MIN_LSP_GEN_INTERVAL 30`, and `_lsp_regenerate_schedule()` waiting out that interval since the last generation; RFC 1142 §10.1 (ISO/IEC 10589) on jittering periodic timers
- Live output from this lab (FRR 10.4.1, Dec 11 2026): checks polled every 1-2 s after Task 1's configuration in three runs (adjacencies `Up` after 5-9 s, `r1` reaches `10.255.0.4` after 34-36 s), and a capture on `r2:eth2`: `r4.00-00` sequence 1 without TLV 22, sequence 2 with `r2` and `r3` 28 s after the configuration
- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: LSP fragments with their own IDs and sequence numbers, flooded independently (§9); IS-IS was based on BBN's ARPANET link-state routing, whose flooding was unstable in rare circumstances, and uses a self-stabilizing one (§5; Introduction)

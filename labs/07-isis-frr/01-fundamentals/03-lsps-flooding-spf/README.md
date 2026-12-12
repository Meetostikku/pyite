# LSPs, TLVs, flooding, and Shortest Path First (SPF)

## Scenario

Three of the four FRRouting (FRR) routers (`r1`, `r2`, and `r3`) are now running Level 2 Intermediate System to Intermediate System (IS-IS). Only `r4` is still silent, leaving the diamond open on the east side. In this lab you bring `r4` online, watch its Link State Protocol Data Unit (LSP) flood both halves of the ring, and read how every router builds its own routing table from the exact same database.

| Node | Platform | Loopback | NET (Network Entity Title) | Transit interfaces |
|------|----------|----------|-----|--------------------|
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r3` | FRR | `10.255.0.3/32` (`lo`) | `49.0001.0000.0000.0003.00` | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
| `r4` | FRR | `10.255.0.4/32` (`lo`) | `49.0001.0000.0000.0004.00` | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3 |

## Concepts for this lab

In the first two labs (`isis-fundamentals-below-ip-three-way-frr`, `isis-fundamentals-interop-padding-timers-frr`, and reading lesson `isis-reading-framing-adjacencies-lsps`), you brought up point-to-point adjacencies. This lab opens up the **Link-State Database (LSDB)**, reliable flooding, and the Shortest Path First (SPF) calculation.

**One extensible LSP per router.** Open Shortest Path First (OSPF) splits topology and prefixes into separate fixed Link State Advertisement (LSA) types (Type 1, 2, 3, 5). IS-IS instead gives each router one extensible container per level — a **Link State Protocol Data Unit (LSP)** named `<System-ID>.<Pseudonode-ID>-<Fragment>` — and packs self-describing **Type-Length-Value (TLV)** records inside it. In `r4.00-00`, `.00` identifies a normal router LSP (nonzero values like `.01` belong to broadcast pseudonodes), and `-00` is fragment zero; if a router has more TLVs than fit in one ~1492-byte PDU, it spills the overflow into `-01`, `-02`, and so on. FRR prints the hostname in place of the System ID (`r4.00-00` rather than `0000.0000.0004.00-00`).

Every LSP header carries three fields that let routers tell old from new: a 32-bit `SeqNumber` that increments by `1` on each update, a 16-bit `Holdtime` (Remaining Lifetime) that counts **down** from `1200 s` toward `0` (the opposite of OSPF's Age counting up), and a 16-bit Fletcher `Chksum` that verifies integrity.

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

Three TLVs form the heart of every IPv4 LSP you inspect in this lab, shown here with real lines from `r1.00-00`:
- **TLV 137 — Dynamic Hostname (Request for Comments, RFC 5301 §3):** *"What is this router's human name?"* Resolves System IDs in `show` output (`Hostname: r1`).
- **TLV 22 — Extended IS Reachability (RFC 5305 §3):** *"Which neighbors can I reach directly, and at what 24-bit outbound cost?"* SPF builds its router-to-router graph strictly from TLV 22 (`Extended Reachability: 0000.0000.0003.00 (Metric: 10)`).
- **TLV 135 — Extended IP Reachability (RFC 5305 §4):** *"Which Internet Protocol version 4 (IPv4) subnets are attached to me?"* SPF hangs these prefixes as leaves off each router vertex (`Extended IP Reachability: 10.255.0.1/32 (Metric: 10)`).

Here is what `r4` will put in its one LSP once Task 1 is in, and what each box is used for. It is
the second version, sequence `2`: the first, built the moment you configure `r4`, has no neighbors
in it yet (Task 1 shows why).

```show
title: Inside r4.00-00
text: Step through r4's LSP being packed and sent to its two neighbors.
simplifies: Only the three TLVs this lab inspects are shown; the real LSP also carries TLVs 1, 129 and 132.
tables:
  "r4.00-00, sequence 0x00000002":
    columns: [TLV, contents, used for]
    rows:
      - ["137 Hostname", "-", "-"]
      - ["22 IS Reach", "-", "-"]
      - ["135 IP Reach", "-", "-"]
simulate:
  - caption: r4 names itself. TLV 137 maps System ID 0000.0000.0004 to the hostname r4, so show commands print a name instead of hex.
    tables: {"r4.00-00, sequence 0x00000002": {set: [["137 Hostname", r4, show output]]}}
  - caption: r4 lists the neighbors it has an Up adjacency with. Its first LSP, sequence 1, went out before the adjacencies were Up and had no TLV 22; this one, sequence 2, follows about 30 s later. r4 lists each neighbor with r4's own outbound metric. These are the edges SPF builds the graph from.
    ports: {r4:eth1: {text: "to r2: 10", tone: info}, r4:eth2: {text: "to r3: 10", tone: info}}
    tables: {"r4.00-00, sequence 0x00000002": {set: [["22 IS Reach", "r2 10, r3 10", SPF graph edges]]}}
  - caption: r4 lists its attached prefixes, each with a metric. FRR gives the passive lo the same metric 10 as any other interface. These hang as leaves off r4 once SPF has found a path to r4.
    tables: {"r4.00-00, sequence 0x00000002": {set: [["135 IP Reach", "10.255.0.4/32 (10), 10.0.3.0/31, 10.0.4.0/31", "leaves on r4"]]}}
  - caption: The LSP is sealed with a checksum and a Remaining Lifetime of 1200 s, and flooded out both interfaces.
    send:
      - {from: r4, to: r2, label: "LSP r4.00-00 seq 2", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Sequence: "0x00000002", Lifetime: 1200 s, IS Reach: "r2 10, r3 10", IP Reach: "10.255.0.4/32 m10"}, tag: [LSP ID, Sequence]}
      - {from: r4, to: r3, label: "LSP r4.00-00 seq 2", color: "#2b8a3e", pdu: {proto: IS-IS L2 LSP, LSP ID: r4.00-00, Sequence: "0x00000002", Lifetime: 1200 s, IS Reach: "r2 10, r3 10", IP Reach: "10.255.0.4/32 m10"}, tag: [LSP ID, Sequence]}
```

**Reliable flooding: Complete Sequence Numbers PDU (CSNP) and Partial Sequence Numbers PDU (PSNP).** When `r4` joins the ring, it originates `r4.00-00` and floods it to `r2` and `r3`. Each receiver compares `(Sequence Number, Remaining Lifetime, Checksum)` against its LSDB:
- **Newer LSP:** install it, send a **Partial Sequence Numbers Protocol Data Unit (PSNP)** back as an explicit receipt on the point-to-point link, and flood the LSP out every other IS-IS interface toward `r1`.
- **Same LSP:** acknowledge with a PSNP and stop flooding so frames do not loop around the diamond.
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

As a safety net against silently dropped frames, FRR also sends a **Complete Sequence Numbers PDU (CSNP)** — a full table of contents of its LSDB — on point-to-point links. The timer is `10 s` (`CNSP interval: 10` in `show isis interface`), but FRR shortens each interval by a random amount of up to 10% (`CSNP_JITTER`), as the International Organization for Standardization (ISO) standard ISO/IEC 10589 asks for periodic timers so routers don't fall into step; measured on FRR 10.4 in this lab, consecutive CSNPs left a router exactly `9 s` apart. Any router that spots a missing or newer entry requests it via PSNP.

**SPF and FRR's defaults.** Every router runs Dijkstra's SPF over the exact same four-LSP database. Two FRR defaults shape the routing table you will read. First, FRR advertises every IS-IS interface at metric `10`, the passive `lo` included, so the cost to a remote loopback counts the loopback's own `10` too: `r1 → r4` totals `10 + 10 + 10 = 30`. Second, FRR installs every Equal-Cost Multi-Path (ECMP) next hop it finds (up to the build's multipath limit), so where the north and south halves of the diamond tie, both stay in the table.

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

<details class="deeper"><summary>Going deeper: the checksum, fragment zero, and the delays between a change and a new route</summary>

**Why the checksum survives aging.** Every router lowers the Remaining Lifetime in its copy each
second, yet the checksum never needs recomputing. The Fletcher checksum covers the LSP from the LSP
ID to the end and deliberately skips the Remaining Lifetime field (International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.3.11). So the
same LSP carries the same checksum in every router's database, which is why `Chksum` is a quick way
to compare two routers' copies: same LSP ID, sequence number and checksum means the same content.

**Fragment zero is special.** When a router's TLVs spill into `-01`, `-02` and so on, the header
flags that describe the *router* (Attached, Overload, the level bits) are only read from fragment 0,
and SPF ignores the other fragments of a router whose fragment 0 is missing. A router that loses
fragment 0 to a bug or a full buffer drops out of everyone's topology even if its other fragments
are present.

**From change to route, three waits.** A link goes down; how long until every router routes around
it?

1. **Detection:** the Holding Time (seconds) or Bidirectional Forwarding Detection, BFD (milliseconds).
2. **LSP generation:** the router doesn't rebuild its LSP the instant something changes; it waits a
   little and then batches every change. FRR's `lsp-gen-interval` (default 30 s) is the *minimum*
   gap between two versions of the same LSP; the first change after a quiet period goes out quickly.
3. **SPF scheduling:** each receiver waits before running SPF so one failure (which changes two LSPs,
   one from each end) costs one run, not two. FRR's default `spf-interval` is 1 s; RFC 8405 replaces
   it with a back-off timer (`isis-operations-convergence-spf-backoff-throttling`).

Flooding doesn't wait for SPF: each router passes a newer LSP on as soon as it has accepted it (ISO/IEC 10589 §7.3.15.1), independently of its own SPF run.

**Equal-cost tie-breaks.** When two paths tie, a router that installs only one (SR Linux with
`max-ecmp-paths 1`) still needs a deterministic choice so the result doesn't change on every SPF
run. The choice is implementation-specific, typically the lowest neighbor System ID or interface;
two vendors in the same network may pick different paths for the same tie, which is one cause of
asymmetric traffic.

</details>

## Before you start

- `isis-reading-framing-adjacencies-lsps`: LSP headers, TLVs 22/135/137, CSNP/PSNP flooding, and SPF.
- `isis-fundamentals-interop-padding-timers-frr`: hello padding, Maximum Transmission Unit (MTU), and asymmetric timers.

## Closing the diamond and inspecting the LSDB

<details class="deeper"><summary>Going deeper: full TLV inventory and FRR defaults</summary>

| TLV | Name | RFC | Purpose |
|---|---|---|---|
| **1** | Area Addresses | RFC 1195 §5.1 | Lists local area IDs (`49.0001`) |
| **129** | Protocols Supported | RFC 1195 §5.3.1 | Lists supported Network Layer Protocol Identifiers (NLPIDs): `0xcc` IPv4, `0x8e` IPv6 |
| **132** | IPv4 Interface Address | RFC 1195 §5.3.2 | Local IPv4 interface addresses |
| **137** | Dynamic Hostname | RFC 5301 §3 | Maps System ID to hostname |
| **22** | Extended IS Reachability | RFC 5305 §3 | Adjacent neighbor System ID + 24-bit outbound metric |
| **135** | Extended IP Reachability | RFC 5305 §4 | Local IPv4 prefixes + 32-bit metric + up/down bit |

FRR defaults you will observe in this lab:

| Behaviour | FRR 10.4 |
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

**Predict.** Before configuring `r4`, predict how many LSPs will appear in the Level 2 LSDB, whether `r1 → r4` and `r4 → r1` will have the same total metric, and whether both `r1` and `r4` will install two Equal-Cost Multipath (ECMP) next hops across the diamond.

**Task 1.** On `r4` (FRR), configure IS-IS Level 2 (`router isis core`) with Network Entity Title (NET) `49.0001.0000.0000.0004.00` to close the diamond:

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
seconds and the LSDB fills just as fast, but `r1` has no route to `r4`'s loopback yet: `r4`'s first
LSP was built before its adjacencies were `Up`, so it names no neighbor and SPF can't reach `r4`
through it. FRR rebuilds an LSP at most once per `lsp-gen-interval` (30 seconds by default), so the
LSP that lists `r2` and `r3` (sequence `2`) follows about 30 seconds after you configured `r4`. When
we measured it, the adjacencies were `Up` 5 to 9 seconds after the configuration and `r1` reached
`10.255.0.4` 34 to 36 seconds after it, in three runs. The lab's checks wait that long for you, so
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

Every router converged on the exact same four LSPs — one per router, with zero pseudonodes because all four links are `point-to-point`. FRR advertises a passive `lo` at metric `10`, so `r1 → r4` costs `10 + 10 + 10 = 30` both north and south, and so does `r4 → r1`. Because the two halves of the diamond tie, SPF keeps both paths: `r1` installs two next hops (`10.0.1.1` via `eth1` and `10.0.2.1` via `eth2`) and `r4` installs two (`10.0.3.0` and `10.0.4.0`), and the kernel spreads flows across them (ECMP).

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-fundamentals-lsps-flooding-spf-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Because every router floods LSPs unconditionally across the domain, a single compromised router can inject a forged LSP with a higher sequence number or bogus TLV 135 prefix to hijack traffic across the entire backbone.
- An attacker can also flood rapid LSP updates (or spoof a zero-lifetime purge) to force continuous SPF recalculations and starve router CPUs (Central Processing Units).
- Notice it: `show isis database` shows unexpected LSP IDs, rapidly climbing `SeqNumber`, or unexpected prefixes in `show isis database detail`.
- Stop it: enable domain-wide LSP authentication (RFC 5304, covered in `isis-operations-convergence-frr`) and use RFC 6232 Purge Originator Identification to trace purges.

## Further consideration

1. Every router holds the exact same four LSPs, yet each one computes its own routes. Some vendors advertise loopbacks at metric `0` and install only one path by default. In a network that mixes such a router with FRR, what would `r1 → r4` and `r4 → r1` cost, and when would that difference cause a real operational surprise?
2. ISO 10589 only requires an initial CSNP when a point-to-point link comes up, yet FRR sends periodic CSNPs by default (a `10 s` timer, about every `9 s` after jitter). What failure mode does periodic CSNP exchange catch that PSNP acknowledgments alone might miss?

## Reference

- [RFC 1195 §5](https://www.rfc-editor.org/rfc/rfc1195#section-5): Area Addresses (TLV 1), Protocols Supported (TLV 129), and IPv4 Interface Address (TLV 132)
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301#section-3): Dynamic Hostname TLV 137
- [RFC 5305 §3–§4](https://www.rfc-editor.org/rfc/rfc5305#section-3): Extended IS Reachability (TLV 22) and Extended IP Reachability (TLV 135)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR interface metric defaults and LSDB inspection
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip) §7.2.5, §7.3.11, §7.3.15–7.3.16: fragment zero, LSP checksum, flooding flags and which copy is newer
- [RFC 8405](https://www.rfc-editor.org/rfc/rfc8405): SPF back-off (Going deeper fold)
- [FRR isisd source, isis_constants.h and isis_pdu.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_CSNP_INTERVAL` 10, `CSNP_JITTER` 10, and the CSNP timer re-armed with `isis_jitter(csnp_interval, CSNP_JITTER)`; RFC 1142 §10.1 (ISO/IEC 10589) on jittering periodic timers
- Live output from this lab (FRR 10.4.1, Dec 11 2026): checks polled every 1-2 s after Task 1's configuration in three runs (adjacencies `Up` after 5-9 s, `r1` reaches `10.255.0.4` after 34-36 s), and a capture on `r2:eth2`: `r4.00-00` sequence 1 without TLV 22, sequence 2 with `r2` and `r3` 28 s after the configuration
- [FRR isisd source, isis_constants.h and isis_lsp.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_MIN_LSP_GEN_INTERVAL 30`, and `_lsp_regenerate_schedule()` waiting out that interval since the last generation

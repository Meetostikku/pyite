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

**What goes wrong:** If two routers share the same 6-byte System ID, both originate Link State PDUs (LSPs) with the exact same LSP ID. Each router sees the other's LSP as a stale copy of its own, increments its sequence number, and re-floods — triggering a continuous sequence-number race (a "LSP storm") and oscillating routes across the domain.

## Point-to-point adjacencies and the three-way handshake

Routers discover neighbors by sending **Intermediate System Hello (IIH)** PDUs out of every non-passive IS-IS interface. On a two-router link configured as `point-to-point` (P2P), both ends exchange **P2P IIH** frames (PDU Type 17).

Original ISO/IEC 10589 P2P Hellos carried no neighbor list. That created a subtle failure mode: if a fiber pair broke in only one direction — say `r1` could still hear `r3`, while `r3` heard nothing from `r1` — then `r1` declared its adjacency `Up` and forwarded user traffic straight into a dead fiber.

**RFC 5303** closed this hole by adding **Type-Length-Value (TLV) 240 (*Point-to-Point Three-Way Adjacency*)** to every P2P Hello. TLV 240 works like a two-way radio check: you do not start sending traffic until the far end reads your callsign back to you.

```figure
type: header
title: "TLV 240, point-to-point three-way adjacency (RFC 5303 §3.2)"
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
  Down --> Initializing: Receive IIH without our SysID
  Down --> Up: Receive IIH echoing our SysID (State=Init or Up)
  Initializing --> Up: Receive IIH echoing our SysID (State=Init or Up)
  Up --> Down: Hold timer expires or IIH shows State=Down
  Initializing --> Down: Hold timer expires
```

Watch the three-frame exchange between `r1` and `r3`:
1. `r1` sends a P2P IIH with TLV 240 `State = Down (2)` and no neighbor fields ("I hear nobody").
2. `r3` receives it, transitions to `Initializing`, and replies with TLV 240 `State = Initializing (1)` listing `r1`'s System ID and Circuit ID ("I hear `r1`").
3. `r1` sees its own System ID echoed back, transitions straight to `Up`, and sends TLV 240 `State = Up (0)` listing `r3`. When `r3` sees its own System ID echoed back, `r3` transitions to `Up` too.

### Hello padding, MTU, and asymmetric timers

Unlike OSPF — which checks Maximum Transmission Unit (MTU) by comparing a 2-byte number in its Database Description packets — IS-IS tests the physical link directly. By default, ISO/IEC 10589 stuffs every Hello with zero-filled **Padding TLVs (TLV 8)** up to the interface MTU (RFC 3787 §2).

If `r2` has a 9500-byte interface MTU and pads its Hello to 9514 bytes on the wire, while `r1`'s physical port MTU is 9232 bytes, `r1` drops `r2`'s oversized frame at the port hardware before the IS-IS process ever sees it. Meanwhile, if `r1` sends unpadded 53-byte Hellos, `r2` hears `r1` fine and gets stuck in `Initializing` while `r1` reports zero neighbors. That asymmetric stuck state — `Initializing` on one side, nothing on the other, plus rising port ingress errors — is the classic signature of an IS-IS MTU or padding mismatch.

One surprise for engineers coming from OSPF: **IS-IS hello timers do not need to match**. Every IIH stamps the sender's own **Holding Time** (in seconds) in its header. If `r1` sends Hellos every `9 s` with a `27 s` Holding Time and `r2` sends Hellos every `3 s` with a `30 s` Holding Time, `r1` simply waits up to `30 s` for `r2`, and `r2` waits up to `27 s` for `r1`. Both sides stay `Up` cleanly.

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
title: "IS-IS LSP header (ISO/IEC 10589; RFC 1142)"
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
- **Checksum (16-bit Fletcher checksum):** verifies integrity across the LSP body; `0x0000` with `Remaining Lifetime = 0` marks a **purge**.
- **Flags byte (`P | ATT | OL | IS Type`):** carries the **Attached (ATT)** bit (for L1/L2 borders) and the **Overload (OL)** bit (to drain transit traffic).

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

## Wide metrics and Dijkstra's SPF

Original ISO/IEC 10589 gave each link a **6-bit narrow metric** (`1–63`) and capped total path cost at `1023`. In a modern network mixing 1G, 10G, 100G, and 400G links, 63 steps cannot express the speed ratio between links, nor can narrow TLVs carry Traffic Engineering or Segment Routing sub-TLVs.

**RFC 5305** introduced **wide metrics**:
- **TLV 22** (*Extended IS Reachability*) expands link metrics to **24 bits** (`0` to `16,777,215`, with `16,777,215` meaning unreachable/maximum).
- **TLV 135** (*Extended IP Reachability*) expands prefix metrics to **32 bits** and reserves a bit for L2→L1 loop prevention.

Every router runs **Dijkstra's Shortest Path First (SPF)** algorithm independently over the shared LSDB:
1. Place itself at the root of the tree with cost `0`.
2. Build the router-to-router graph using **TLV 22** edges. Crucially, each router advertises only its **outbound** link metric, so SPF sums outbound metrics in the direction traffic travels.
3. Hang **TLV 135** IPv4 prefixes as leaves off each router vertex, adding the leaf's prefix metric to the vertex's path cost.

**Worked example:** Suppose `r1` and `r4` sit at opposite corners of a diamond (`r1–r2–r4` north, `r1–r3–r4` south), every transit link has default metric `10`, `r1` advertises its passive loopback at metric `0`, and `r4` advertises its passive loopback at metric `10`.
- From `r1` to `r4`'s loopback: `10 (r1→r2) + 10 (r2→r4) + 10 (r4 lo) = 30` (and `30` via `r3` — a tie!).
- From `r4` to `r1`'s loopback: `10 (r4→r2) + 10 (r2→r1) + 0 (r1 lo) = 20`.
- If you raise `r1–r2` to metric `50` on **`r1` only**, `r1 → r4` moves south (`30 < 70`), while `r4 → r1` still sees `20` on both paths (asymmetric routing). Raising **both** ends of `r1–r2` to `50` steers both directions cleanly onto `r1–r3–r4`.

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
- `isis-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.

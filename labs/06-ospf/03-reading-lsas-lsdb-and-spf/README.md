# LSAs, reliable flooding and Dijkstra's SPF

Once Open Shortest Path First (OSPF) neighbors reach `Full`, the real work begins: building an identical map of the area on every router and running Shortest Path First (SPF) to turn that map into forwarding routes. This lesson opens the hood on the Link-State Advertisement (LSA) header, shows how Type 1 and Type 2 LSAs represent links and subnets, traces how flooding stays reliable without Transmission Control Protocol (TCP), and walks through Dijkstra's algorithm by hand.

## The Link-State Database: facts, not rumors

Older distance-vector protocols like Routing Information Protocol (RIP) work by rumor: each router tells its neighbors *"I can reach subnet X in 3 hops"*, without explaining *how*. If a link fails, rumors can bounce in circles until hop counts hit infinity.

OSPF takes the opposite approach. Every router writes a short fact sheet describing **only its own directly attached links and subnets** — a **Link-State Advertisement (LSA)** — and floods it unchanged to every router in the area. Every router stores the exact same set of LSAs in its **Link-State Database (LSDB)**. Think of building a subway map: every station posts its own list of direct tunnels, everyone copies every station's sheet into one binder, and each station plots its own shortest route.

## The 20-byte LSA header and freshness rules

Every LSA in Open Shortest Path First version 2 (OSPFv2) starts with the same **20-byte header** (Request for Comments (RFC) 2328 §12.1). Three fields act as the LSA's unique primary key, and three decide which copy is newest.

```figure
type: header
title: OSPFv2 LSA header (RFC 2328 Appendix A.4.1), for the Router-LSA of r4
fields:
  - {name: LS Age, bits: 16, value: 29, about: "Seconds since the LSA was originated"}
  - {name: "DN", bits: 1, value: 0, about: "Down bit: loop prevention for VPN routes"}
  - {name: "O", bits: 1, value: 0, about: "Opaque LSAs supported"}
  - {name: "DC", bits: 1, value: 0, about: "Demand circuits supported"}
  - {name: "L", bits: 1, value: 0, about: "Link-local signalling data follows"}
  - {name: "N/P", bits: 1, value: 0, about: "NSSA: this LSA is a Type 7 to translate"}
  - {name: "MC", bits: 1, value: 0, about: "Multicast extensions supported"}
  - {name: "E", bits: 1, value: 1, about: "External routing capable"}
  - {name: "MT", bits: 1, value: 0, about: "Multi-topology routing supported"}
  - {name: LS Type, bits: 8, value: 1, about: "LSA format: 1 Router, 2 Network, 3 Summary, 4 ASBR-Summary, 5 External, 7 NSSA"}
  - {name: Link State ID, bits: 32, value: "10.255.0.4", about: "What the LSA describes; for a Router-LSA, the Router ID"}
  - {name: Advertising Router, short: Adv. Router, bits: 32, value: "10.255.0.4", about: "Router ID of the router that originated the LSA"}
  - {name: LS Sequence Number, short: LS Seq, bits: 32, value: "0x80000009", highlight: true, about: "Version number; the higher one is newer"}
  - {name: LS Checksum, bits: 16, value: "0x1256", about: "Fletcher checksum of the LSA except LS Age"}
  - {name: Length, bits: 16, value: 72, about: "LSA length in bytes, including this header"}
```

| Field | Size | Worked example | Role |
|---|---|---|---|
| **LS Age** | 16 bits | `29` s | Seconds since origination; ticks up every second on every router up to `MaxAge` (`3600` s) |
| **Options** | 8 bits | `0x02` (`E`) | Area capabilities (`E`-bit external, `N/P`-bit Not-So-Stubby Area (NSSA), `DC`-bit demand circuit, `O`-bit opaque) |
| **LS Type** | 8 bits | `1` (Router) | Identifies the LSA format (`1` Router, `2` Network, `3` Summary, `4` Autonomous System Boundary Router (ASBR)-Summary, `5` External, `7` NSSA) |
| **Link State ID** | 32 bits | `10.255.0.4` | Identifies the object described (Router ID for Type 1, Designated Router (DR) interface Internet Protocol (IP) address for Type 2, network address for Type 3/5) |
| **Advertising Router** | 32 bits | `10.255.0.4` | The Router ID of the router that originated this LSA |
| **LS Sequence Number** | 32 bits | `0x80000009` | Monotonically increasing version number from `0x80000001` through `0x7fffffff` (signed 32-bit space) |
| **LS Checksum** | 16 bits | `0x1256` | Fletcher-16 checksum over the entire LSA **except** `LS Age` (because `LS Age` changes every second) |
| **Length** | 16 bits | `72` | Total LSA length in bytes, including this 20-byte header |

Two LSAs describe the **same** database entry when their triple `(LS Type, Link State ID, Advertising Router)` matches. When a router receives a copy of an LSA it already holds, it compares freshness in strict order (RFC 2328 §13.1):

1. **Higher LS Sequence Number wins.** Every topology change or 30-minute refresh (`LSRefreshTime = 1800` s) increments the sequence number by 1 and resets `LS Age` to `0`.
2. **Higher LS Checksum wins** if sequence numbers tie (rare, e.g., after a router restarts without remembering its last sequence number).
3. **`LS Age = MaxAge (3600 s)` wins** over a non-MaxAge copy, because setting `LS Age = 3600` is how OSPF **prematurely flushes** (withdraws) a dead LSA from every router in the area (RFC 2328 §14.1).
4. **Difference in LS Age > `MaxAgeDiff` (`900` s):** the younger copy wins; otherwise the two copies are treated as identical.

## Building an intra-area map: Type 1 and Type 2 LSAs

Inside a single area, just two LSA types build the entire topology graph:

- **Type 1 Router-LSA (RFC 2328 §12.4.1):** Originated by **every** router in the area (`Link State ID = Advertising Router = Router ID`). Its header flags mark special roles (`B` = Area Border Router (ABR), `E` = Autonomous System Boundary Router (ASBR), `V` = Virtual Link endpoint). Its body lists every active interface in the area using four link types:
  - **Link Type 1 (Point-to-Point):** names the neighbor's Router ID and the outgoing interface metric.
  - **Link Type 2 (Transit Network):** points to a broadcast Local Area Network (LAN)'s Designated Router (DR) interface IP and carries the outgoing metric to enter the LAN.
  - **Link Type 3 (Stub Network):** carries an Internet Protocol (IP) prefix and mask with no OSPF neighbor behind it — such as a loopback (`10.255.0.4/32`), a passive host LAN (`192.168.1.0/24`), or the `/31` subnet of a numbered point-to-point link! That is why a single numbered point-to-point link produces **two** records in the Router-LSA: one Type 1 link to the neighbor's Router ID, and one Type 3 stub link for the `/31` prefix itself.
  - **Link Type 4 (Virtual Link):** names the remote ABR's Router ID across a transit area.
- **Type 2 Network-LSA (RFC 2328 §12.4.2):** Originated **only by the DR** of a broadcast LAN (`Link State ID` = DR's interface IP on that LAN). It carries the LAN's subnet mask and the list of all `Full` attached Router IDs (including the DR itself). Crucially, it carries **no metric** — in SPF, edges leaving a Type 2 Network-LSA back to each attached router always cost **`0`**!

Why zero? Suppose `r3` and `r4` sit on a broadcast LAN with interface cost `15`. In the graph, `r3` has a cost-`15` edge into the Type 2 Network-LSA vertex, and the Network-LSA has a cost-`0` edge out to `r4`. Total cost `r3 → r4` is `15 + 0 = 15`, not `30`.

## Reliable flooding without TCP

Because OSPF runs directly over IP protocol 89, **RFC 2328 §13** builds hop-by-hop reliability into flooding itself:

1. **Originate and send:** When a router adds a loopback or loses a link, it builds a new LSA (`Seq + 1`, `Age = 0`), installs it in its own LSDB, and wraps it in a **Link State Update (LSU)** sent out every `Full` interface in that area (`224.0.0.5` on point-to-point, `224.0.0.6` from a DROther to the DR).
2. **Flood onward and acknowledge:** Each neighbor compares the incoming LSA against its LSDB. If it is newer, the neighbor installs it, adds it to its own outgoing flood queues on all *other* interfaces (never back out the interface it arrived on), and schedules a **delayed Link State Acknowledgment (LSAck)** roughly `1` second later (RFC 2328 §13.5) so multiple LSAs can be acknowledged in one packet.
3. **Retransmit if lost:** Until an LSAck comes back, the sender keeps the LSA on that neighbor's **Link State Retransmission List** and resends it every `RxmtInterval` (`5` seconds by default).
4. **Stop loops on rings:** In a diamond or ring, a router receives the same LSA from two paths milliseconds apart. Because the second copy has an **equal** sequence number, the router sends a direct acknowledgment (if needed) and **does not re-flood it**. Flooding terminates cleanly in one pass.

```mermaid
sequenceDiagram
  participant R4 as r4 (originator)
  participant R2 as r2 (north)
  participant R3 as r3 (south)
  participant R1 as r1 (west)
  R4->>R2: LSU (r4 Seq+1, Age 0)
  R4->>R3: LSU (r4 Seq+1, Age 0)
  R2->>R1: LSU (r4 Seq+1)
  R3->>R1: LSU (r4 Seq+1, duplicate)
  Note over R1: Equal Seq -> do not re-flood
  R2->>R4: LSAck (delayed ~1 s)
  R1->>R2: LSAck (delayed ~1 s)
  R1->>R3: LSAck
```

To prevent a flapping interface from saturating the network, RFC 2328 Appendix B also defined two guard timers: **`MinLSInterval` (`5` s)** (minimum wait before re-originating the same LSA) and **`MinLSArrival` (`1` s)** (minimum spacing before accepting another copy of the same LSA). Modern routers replace those fixed waits with millisecond exponential throttling, covered in the convergence labs.

## Interface cost and reference bandwidth

"Shortest" in OSPF means the **lowest total outgoing cost** along a path. By default, a router computes each interface's cost from its link speed:

`Cost = floor(Reference Bandwidth / Interface Bandwidth)` (with a minimum cost of `1`).

RFC 2328 originally used a `100` Mbps reference bandwidth. On modern networks that clamps 100 Mbps, 1 Gbps, 10 Gbps, and 100 Gbps links all to cost **`1`**, making a slow link look identical to a 100-gigabit trunk! Vendors raised the default — **to different numbers and in different units**:

- **FRRouting (FRR) 10.4** defaults to **`100,000` Mbps (100 Gbps)**: a 10 Gbps link costs `10`.
- **Nokia SR Linux 25.10** defaults to **`400,000,000` kbps (400 Gbps)**: a 25 Gbps link costs `16`.

Because every router computes its own outgoing interface costs independently, mixing vendor defaults without standardizing `reference-bandwidth` (or setting explicit link costs) creates unintended asymmetric routing.

## Dijkstra's two-phase SPF algorithm and Equal-Cost Multi-Path (ECMP)

Every router independently runs **Dijkstra's Shortest Path First (SPF)** algorithm (RFC 2328 §16.1) with **itself as the root** (cost `0`). It works in two phases:

1. **Phase 1 — Build the Shortest Path Tree (transit routers and networks only):**
   - Put yourself in the **SPF tree** at cost `0`.
   - Examine every transit link in the vertex just added (Type 1 Point-to-Point, Type 2 Transit Network, and Type 2 Network-LSA links). Check that the remote vertex **points back** to you (two-way connectivity check!).
   - Add or update each neighbor in the **Candidate List** with `total_cost = current_cost + outgoing_metric` and the inherited first-hop next hop.
   - If a candidate is reached at an **equal** best cost via a second next hop, **keep both next hops** — this is **Equal-Cost Multi-Path (ECMP)**.
   - Pop the lowest-cost vertex from the Candidate List, move it into the SPF tree, and repeat until the Candidate List is empty.
2. **Phase 2 — Attach Stub networks:**
   - For every router in the SPF tree, inspect its Type 3 Stub links (loopbacks, host LANs, `/31` subnets) and install each prefix at `router_cost + stub_metric` using that router's next hop(s).

Consider a diamond where `r1` reaches `r2` (cost `10`), `r2` reaches `r4` (cost `20`), `r1` reaches `r3` (cost `15`), and `r3–r4` share a broadcast LAN (cost `15`, Type 2 Network-LSA `Net`):

```mermaid
flowchart LR
  R1["r1 (root)"] -- "10" --- R2["r2"]
  R2 -- "20" --- R4["r4"]
  R1 -- "15" --- R3["r3"]
  R3 -- "15" --- N["Net (Type 2)"]
  N -- "0" --- R4
```

| Step | Popped vertex | Cost | Next hop(s) from `r1` | Newly relaxed candidates |
|---|---|---|---|---|
| 1 | `r1` | `0` | self | `(r2, 10, via r2)`, `(r3, 15, via r3)` |
| 2 | `r2` | `10` | `r2` | `(r4, 10+20=30, via r2)` |
| 3 | `r3` | `15` | `r3` | `(Net, 15+15=30, via r3)` |
| 4 | `Net` (Type 2) | `30` | `r3` | `(r4, 30+0=30, via r3)` — ties `r4` at `30`! |
| 5 | `r4` | **`30`** | **`r2` and `r3`** | — |

In Phase 2, `r4`'s stub loopback (`cost 0`) attaches at cost `30` with **both** next hops (`r2` and `r3`). Whether a router actually installs both into its **Forwarding Information Base (FIB)** is a local policy knob: FRR installs up to `64` equal-cost paths by default, whereas SR Linux defaults to `max-ecmp-paths 1` and installs only one until you raise the limit. Changing `max-ecmp-paths` is purely local and floods zero LSAs.

## What goes wrong and how you see it

- **Asymmetric routing from mismatched reference bandwidth:** One vendor's default produces cost `16` while another produces `10`, so forward and return traffic take different paths. Check outgoing metrics in each router's OSPF interface table and Router-LSA.
- **Missing two-way link in the LSDB:** If a link is listed in `r1`'s Router-LSA but not in `r2`'s (or one side lists a Transit Network while the other lists Point-to-Point), Phase 1's two-way check silently skips the edge. Both routers show `Full`, yet no routes cross the link.
- **Missing ECMP next hop on one router:** One vendor installs two next hops while the other installs only one. The LSDB and SPF cost match, so look at local multipath limits (`max-ecmp-paths` / `maximum-paths`), not the LSDB.
- **Stale or stuck LSAs:** If a router crashes without flushing its LSAs, neighbors hold them until `LS Age` reaches `MaxAge` (`3600` s), though Phase 1 stops routing through the dead router as soon as its neighbors drop it from their own Router-LSAs.

## Check your understanding

1. Router `r1` holds `r4`'s Type 1 Router-LSA with `Seq = 0x80000005`, `Age = 120 s`. A new copy arrives with `Seq = 0x80000006`, `Age = 1 s`. What does `r1` do?

   <details class="deeper"><summary>Answer</summary>

   Because `0x80000006 > 0x80000005`, `r1` replaces its copy in the LSDB, floods the new LSA out all other `Full` interfaces in the area, sends an LSAck back to the sender, and schedules an SPF run.

   </details>

2. Why is `LS Age` excluded from the 16-bit Fletcher checksum in the LSA header?

   <details class="deeper"><summary>Answer</summary>

   Every router increments `LS Age` by 1 every second while holding the LSA. If `LS Age` were included in the checksum, every router would have to recompute the checksum every second and copies on different routers would disagree.

   </details>

3. On a numbered `/31` point-to-point link between `r1` and `r2`, why does `r1`'s Type 1 Router-LSA contain **two** link entries for that single interface?

   <details class="deeper"><summary>Answer</summary>

   One Type 1 Point-to-Point link names the neighbor's Router ID (`r2`) so Phase 1 of SPF can build the router-to-router graph; a second Type 3 Stub Network link advertises the `/31` IP subnet itself so Phase 2 can install the subnet route.

   </details>

4. You raise `max-ecmp-paths` from `1` to `2` on an SR Linux router. How many new LSAs does it flood to its neighbors?

   <details class="deeper"><summary>Answer</summary>

   Zero. ECMP path selection is a purely local Forwarding Information Base (FIB) programming decision; the router's links and costs have not changed.

   </details>

## Where you'll see this

- `ospf-lsdb-spf-lsa-flooding`: inspecting synchronized Router and Network LSAs across SR Linux and FRR and watching delayed LSAcks during flooding.
- `ospf-lsdb-spf-spf-costs`: aligning reference bandwidth across vendors and verifying Dijkstra's two-phase SPF table by hand.
- `ospf-lsdb-spf-ecmp`: comparing FRR and SR Linux ECMP defaults and enabling symmetric multipath forwarding.
- `ospf-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.

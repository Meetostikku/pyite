# SR-MPLS troubleshooting

## Scenario

An overnight maintenance window on a six-router dual-plane Segment Routing over Multiprotocol Label Switching (SR-MPLS) backbone ended with an outage across both customer services. Intermediate System to Intermediate System (IS-IS) adjacencies are up and the `r1 ↔ r5` internal Border Gateway Protocol (iBGP) session in Autonomous System (AS) 65000 is `Established`, yet client **`h1`** (`192.168.1.10`) reports **100% packet loss** to both **`h2`** (`192.168.2.10`, Bulk) and **`h3`** (`192.168.3.10`, Gold).

Here is the intended design specification for the backbone:

- **Underlay SR-MPLS:** All six routers (`r1`–`r6`) run IS-IS Level 2 with a uniform **Segment Routing Global Block (SRGB)** of `16000–23999` and a unique **Node Segment Identifier (Node-SID)** index `i` (`1`–`6`) bound to `10.255.0.<i>/32` (`16001`–`16006`). Core routers `r2`, `r3`, `r4`, and `r6` form a **Border Gateway Protocol (BGP)-free core**.
- **Bulk service (`192.168.2.0/24`, `h2`):** Uncolored BGP prefix from `r5` (`10.255.0.5`). Must forward from `r1` across the **north plane** (`r1–r2–r3–r5`, metric `10` per link) using single Multiprotocol Label Switching (MPLS) label `16005` on `r1:eth1`.
- **Gold service (`192.168.3.0/24`, `h3`):** Tagged by `r5` with BGP Color `00:100`. Must steer on headend `r1` into an active **Segment Routing Traffic Engineering (SR-TE)** policy for `<color 100, endpoint 10.255.0.5>` with **Binding Segment Identifier (BSID)** `24001` across the **south plane** (`r1–r4–r6–r5`, metric `20` per link), leaving `r1:eth2` with MPLS label stack `[16006, 16005]`.

There are **three independent faults** hidden in the network. Diagnose all three using show commands and packet captures, repair each one cleanly, and verify that both Bulk and Gold services meet the design specification.

| Node | Role | Loopback | Intended Node-SID | Interfaces |
|------|------|----------|-------------------|------------|
| `h1` | Client host | — | — | `eth1` 192.168.1.10/24 → `r1` |
| `r1` | Provider Edge (PE) · Headend (AS 65000) | 10.255.0.1/32 | `1` (`16001`) | `eth1` 10.0.1.0/31 → `r2` (10), `eth2` 10.0.2.0/31 → `r4` (20), `eth3` 192.168.1.1/24 → `h1` |
| `r2` | Core (P) · North transit | 10.255.0.2/32 | `2` (`16002`) | `eth1` 10.0.1.1/31 → `r1` (10), `eth2` 10.0.3.0/31 → `r3` (10) |
| `r3` | Core (P) · North transit | 10.255.0.3/32 | `3` (`16003`) | `eth1` 10.0.3.1/31 → `r2` (10), `eth2` 10.0.4.0/31 → `r5` (10) |
| `r4` | Core (P) · South transit | 10.255.0.4/32 | `4` (`16004`) | `eth1` 10.0.2.1/31 → `r1` (20), `eth2` 10.0.5.0/31 → `r6` (20) |
| `r6` | Core (P) · South transit | 10.255.0.6/32 | `6` (`16006`) | `eth1` 10.0.5.1/31 → `r4` (20), `eth2` 10.0.6.0/31 → `r5` (20) |
| `r5` | PE · Tailend (AS 65000) | 10.255.0.5/32 | `5` (`16005`) | `eth1` 10.0.4.1/31 → `r3` (10), `eth2` 10.0.6.1/31 → `r6` (20), `eth3` 192.168.2.1/24 → `h2`, `eth4` 192.168.3.1/24 → `h3` |
| `h2` | Bulk service | — | — | `eth1` 192.168.2.10/24 → `r5` |
| `h3` | Gold service | — | — | `eth1` 192.168.3.10/24 → `r5` |

## Before you start

- `srmpls-reading-sids-and-igp`: SRGB label arithmetic, out-of-range SRGB handling, and incoming label collision tie-breaking.
- `srmpls-reading-policies-and-flex-algo`: SR Policy validation, Binding SIDs, and BGP Color Extended Community steering.
- `srmpls-traffic-engineering-color-steering`: IS-IS SR Type-Length-Value (TLV) encodings, MPLS Label Forwarding Information Bases (LFIBs), BGP color extended communities, and Free Range Routing (FRR) `pathd` SR-TE policy state.

## Concepts for this lab

**Why a BGP-free core can keep iBGP up while customer traffic drops.** In an SR-MPLS backbone, the underlay (IS-IS loopbacks and MPLS labels) and the overlay (iBGP customer prefixes) are completely decoupled. Core (`P`) routers never run BGP and hold no routes to `192.168.1.0/24`, `192.168.2.0/24`, or `192.168.3.0/24`; they forward customer packets solely by switching the outer MPLS label toward the egress PE's loopback. As a result, PE-to-PE loopback pings (`10.255.0.1` ↔ `10.255.0.5`) and the Transmission Control Protocol (TCP)-based iBGP session can stay healthy over bare Internet Protocol (IP) while customer traffic blackholes the instant MPLS encapsulation breaks on any hop along the path.

**Bottom-up fault isolation.** Troubleshooting an SR-MPLS backbone works best **bottom up**, because each layer's forwarding state depends strictly on the layer beneath it. Checking SR-TE policies or BGP routes before verifying IS-IS and the MPLS LFIB wastes time when a lower layer is broken:

```mermaid
flowchart TD
  L1["1. IGP reachability (IS-IS L2)"] --> L2["2. SR-Capabilities & SRGB (TLV 242)"]
  L2 --> L3["3. Prefix-SIDs & LFIB (TLV 135)"]
  L3 --> L4["4. BGP routes & Color (0x030b)"]
  L4 --> L5["5. SR-TE policy & recursive FIB"]
```

**Layer 1 — Interior Gateway Protocol (IGP) reachability (IS-IS Level 2, Request for Comments, RFC 5305).** Every router must bring up adjacencies, synchronize the Link-State Database (LSDB), and compute Shortest Path First (SPF) routes to all `/32` loopbacks (`10.255.0.1/32–10.255.0.6/32`). Without an IGP route to a loopback, neither MPLS labels nor recursive iBGP next hops can resolve.

**Layer 2 — SR-Capabilities and SRGB bounds (RFC 8667 §3.1; RFC 8660 §2.4).** Each router advertises its SRGB (`Base` and `Range`) inside IS-IS Router Capability TLV 242. When router `R` computes an outgoing label toward next hop `NH` for Prefix-SID index `idx`, it checks `idx < SRGB_range(NH)` and programs `SRGB_base(NH) + idx`. If `idx` falls outside `NH`'s advertised range, `R` cannot compute a valid outgoing label (`no-op.` in FRR's `show isis route prefix-sid`), and recursive BGP routes lose MPLS encapsulation.

**Layer 3 — Prefix-SIDs, PHP, and LFIB completeness (RFC 8667 §2.1; RFC 8660 §2.5–§2.7).** Every `/32` loopback carries a unique Prefix-SID index in Extended IP Reachability TLV 135, which compiles into an LFIB `Swap` entry for distant nodes or a Penultimate Hop Popping (PHP, `Pop` / `implicit-null`) entry for directly connected neighbors. If two different prefixes map to the same incoming label, RFC 8660 §2.5.1 runs a deterministic tie-breaker (address family, prefix length, numerical prefix, algorithm), installs the winning Forwarding Equivalence Class (FEC), and withholds label programming for the losing FEC (`-` in `show isis route prefix-sid`, absent from `show mpls table` domain-wide).

**Layer 4 — BGP service routes and Color Extended Communities (RFC 9012 §4.3).** Egress PEs advertise customer prefixes with their loopback as `NEXT_HOP` and optionally attach an 8-byte Color Extended Community (`0x030b`, written `Color:00:100` in FRR) to signal transport intent without per-prefix tunnel config on ingress routers.

**Layer 5 — SR-TE policy and automated steering (RFC 9256 §2–§3, §8.4).** The headend validates each `<color, endpoint>` policy by resolving its first segment in Zebra's LFIB (stripping an adjacent first hop via first-segment PHP reduction), installs the BSID in `show mpls table`, and recursively binds colored BGP prefixes to the active policy's label stack.

**Pairing control-plane tables with data-plane proof.** Always verify repairs at both planes: confirm clean state in `show isis segment-routing node`, `show isis route prefix-sid`, `show mpls table`, and `show sr-te policy detail`, then confirm the recursive label stack in `show ip route <prefix>`, test host-to-host reachability, and inspect the MPLS shim headers (label values and Bottom-of-Stack `S` bit) in packet captures. When every control-plane table looks healthy yet packets still drop in transit, MPLS Label-Switched Path (LSP) Ping and Traceroute for Segment Routing (RFC 8287) isolate silent data-plane forwarding corruption hop by hop. See `srmpls-reading-sids-and-igp` and `srmpls-reading-policies-and-flex-algo` for deeper background.

Connect with `labctl connect srmpls-troubleshooting r1`, or click any node in the topology.

## Part 1 — Bottom-up SR-MPLS fault isolation and Bulk path recovery

When traffic blackholes across a BGP-free SR-MPLS core, random config inspection wastes time. An SR-MPLS forwarding path depends on a strict five-layer chain — a break at any lower layer invalidates every layer above it:

| Layer | Mechanism | Request for Comments (RFC) | Diagnostic command on FRR |
|-------|-----------|----------------------------|---------------------------|
| 1. Interior Gateway Protocol (IGP) reachability | L2 adjacencies and loopback Shortest Path First (SPF) | RFC 5305 | `show isis neighbor`, `show ip route isis` |
| 2. SR-Capabilities | TLV 242 SRGB `[Base, Range]` per node | RFC 8667 §3.1, RFC 8660 §2.4 | `show isis segment-routing node` |
| 3. Prefix-SIDs & LFIB | TLV 135 Prefix-SID → MPLS label programming | RFC 8667 §2.1, RFC 8660 §2.5 | `show isis route prefix-sid`, `show mpls table` |
| 4. BGP service routes | Next hop and Color Extended Community | RFC 9012 §4.3 | `show bgp ipv4 unicast <prefix>` |
| 5. SR-TE policy & Forwarding Information Base (FIB) | `<color, endpoint>` policy, BSID, recursive FIB | RFC 9256 §2–§3, §8 | `show sr-te policy detail`, `show ip route <prefix>` |

Notice what happens at Layer 2 and Layer 3 under **RFC 8660 §2.4**: when router `R` computes the outgoing label toward next hop `NH` for a remote prefix with Segment Identifier (SID) index `idx`, it evaluates `SRGB_base(NH) + idx` and checks that `idx < SRGB_range(NH)`. If `idx` falls outside `NH`'s advertised SRGB, `R` **cannot** program an outgoing MPLS label (`no-op.` in FRR's `show isis route prefix-sid`). Any recursive BGP route resolving through that loopback silently loses MPLS encapsulation and drops bare Internet Protocol (IP) packets in the BGP-free core.

```show
title: Bottom-up SR-MPLS diagnostic sweep from r1
text: Check IS-IS SR-Capabilities and Prefix-SID programming before touching BGP or SR-TE. Live mode captures MPLS frames on r1–r2 once north-plane forwarding recovers.
live: {link: "r1:eth1", filter: "mpls", match: "Echo", label: "MPLS on r1–r2", color: "#e8590c"}
simulate:
  - {from: h1, to: r1, label: "1. Ping Bulk (192.168.2.10)", at: 0, color: "#e8590c"}
  - {from: r1, to: r2, label: "2. Audit SRGB & LFIB", at: 0.9, color: "#1c7ed6"}
  - {from: r2, to: r3, label: "3. Verify 16005 SWAP", at: 1.8, color: "#1c7ed6"}
  - {from: r3, to: r5, label: "4. Verify PHP → h2", at: 2.7, color: "#2b8a3e"}
```

Start by confirming the outage from `h1` and running the Layer 1–3 audit on `r1`:

```bash on:h1
ping -c 2 -W 1 192.168.2.10
ping -c 2 -W 1 192.168.3.10
```

```on:r1
show isis neighbor
show isis segment-routing node
show isis route prefix-sid
show ip route 192.168.2.0/24
```

```vendors
ios-xr:
  cmd: |
    show isis neighbors
    show isis segment-routing label table
    show isis database verbose
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

**Predict:** Look carefully at the `Label Op.` column in `show isis route prefix-sid` and compare it with every router's SRGB column in `show isis segment-routing node`. Which loopback prefix fails to receive a valid outgoing label on `r1`, and why does that break `h1 → h2` even though `r1` can ping `10.255.0.5` directly?

**Task 1.** Identify and fix the Layer 2 SR-MPLS fault blocking north-plane forwarding so every router advertises the domain SRGB `16000–23999` and `h1` can ping Bulk service `h2` (`192.168.2.10`).

After your fix, confirm all six nodes report `16000 - 23999` in `show isis segment-routing node`, confirm `10.255.0.5/32` changes to `Swap(16005, 16005)` in `show isis route prefix-sid`, and test **Ping Bulk (h1 → h2)** from **Tests** (0% loss).

### What happened

Restoring uniform SR-Capabilities across the north plane allowed `r1` and its downstream neighbor to map index `5` cleanly inside `16000–23999`. That programmed label `16005` into the LFIB and restored recursive MPLS encapsulation (`encap mpls 16005`) on `192.168.2.0/24` across the BGP-free core.

> **Think about it:** Why could `r1` still reach `10.255.0.5` over IP while `h1` could not reach `192.168.2.10`?

## Part 2 — Auditing Prefix-SIDs and LFIB completeness across the core

Even when Bulk traffic (`h1 → h2`) recovers across the north plane, an engineered path across the south plane (`r1–r4–r6–r5`) depends on every south-plane router advertising a unique, collision-free Prefix-SID and programming its peers' Node-SIDs in the LFIB.

Under **RFC 8660 §2.5 (Incoming Label Collision)**, if two different prefixes resolve to the same incoming label inside the SRGB, a router MUST NOT install ambiguous forwarding state. Instead, every router runs the same deterministic tie-breaker (RFC 8660 §2.5.1) to elect **one** winning Forwarding Equivalence Class (FEC) and withholds label programming for the losing FEC (RFC 8660 §2.6). In FRR's `show isis route prefix-sid`, a losing or unallocated prefix shows `-` in both `SID` and `Label Op.`, and its expected Node-SID label disappears from `show mpls table` across the entire domain.

```mermaid
flowchart TD
  A[Two prefixes claim one incoming label] --> B[Run RFC 8660 tie-breaker]
  B --> C[Winning FEC: program MPLS label]
  B --> D[Losing FEC: withhold label]
  D --> E[Node-SID missing from LFIB domain-wide]
```

Run a full Layer 3 audit across `r1`, `r4`, and the IS-IS Link-State Database (LSDB):

```on:r1
show isis route prefix-sid
show mpls table
show isis database detail
```

```vendors
ios-xr:
  cmd: |
    show isis segment-routing label table
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

```on:r4
show mpls table
```

**Predict:** Compare the Prefix-SID index advertised inside each router's Link State Protocol Data Unit (LSP, `r1.00-00` through `r6.00-00`) against the intended Node-SID table in **Scenario**. Which expected label in `16001`–`16006` is absent from `show mpls table` on `r1` and `r4`, and what would happen to any packet carrying that label?

**Task 2.** Locate and fix the Prefix-SID fault in the core so every remote router loopback (`10.255.0.2/32`–`10.255.0.6/32`) programs its intended Node-SID (`16002`–`16006`) in `r1`'s LFIB and `r4` programs `16006` toward `r6` (`eth2`).

Verify with `show isis route prefix-sid` and `show mpls table` on `r1` and `r4`: every remote loopback should show its matching SID index (`2`–`6`) and a valid `Pop` or `Swap` operation, with zero `-` or `no-op.` entries.

### What happened

Eliminating the Prefix-SID inconsistency removed the incoming label collision (RFC 8660 §2.5) and allowed every router in the domain to compute and install the missing global Node-SID into its LFIB — giving the south plane complete end-to-end MPLS switching state.

> **Think about it:** Suppose two routers *intentionally* share the same Prefix-SID on an anycast loopback (`10.255.0.100/32`). Why is that not an RFC 8660 §2.5 collision, whereas two different `/32` loopbacks sharing one index *is*?

## Part 3 — Restoring color-steered Gold forwarding on the south plane

Now move up to Layers 4 and 5: verify how `192.168.3.0/24` (Gold) arrives on `r1` via BGP and how `r1` resolves its `(next-hop, color)` pair against `pathd`.

Inspect BGP, the Routing Information Base (RIB), running SR-TE config, and `pathd` state on `r1` (and compare against `r5` if needed):

```on:r1
show bgp ipv4 unicast 192.168.3.0/24
show ip route 192.168.3.0/24
show sr-te policy detail
show running-config
```

```vendors
ios-xr:
  cmd: |
    show bgp ipv4 unicast 192.168.3.0/24
    show segment-routing traffic-eng policy detail
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

```show
title: Target dual-plane forwarding after all three faults are resolved
text: Once Task 3 is complete, run Steady dual-path ping in Tests and click Live to confirm Gold MPLS frames cross r1–r4 while Bulk crosses r1–r2.
live: {link: "r1:eth2", filter: "mpls", match: "Echo", label: "Gold on r1–r4", color: "#2b8a3e"}
simulate:
  - {path: [h1, r1, r2, r3, r5, h2], label: "Bulk: [16005] (north)", at: 0, color: "#e8590c"}
  - {path: [h1, r1, r4, r6, r5, h3], label: "Gold: [16006, 16005] (south)", at: 0.4, color: "#2b8a3e"}
```

**Predict:** Look at `show ip route 192.168.3.0/24` and `show sr-te policy detail` on `r1`. Does `192.168.3.0/24` carry `Color:00:100` from `r5` and `srteColor 100` in Zebra, and why is it not yet using `eth2` with `[16006, 16005]`?

<!-- leak-ok: binding-sid candidate-path 24001 (Task 3's spec: the checks grade this policy) -->
**Task 3.** Repair the Layer 5 SR-TE fault on `r1` so `<color 100, endpoint 10.255.0.5>` is `Active` with `binding-sid 24001`, steers Gold (`192.168.3.0/24`) out `eth2` with label stack `[16006, 16005]` across the south plane, keeps Bulk (`192.168.2.0/24`) on the north plane (`eth1`, `[16005]`), and passes **Ping Gold (h1 → h3)** with `0%` packet loss.

Verify on `r1` and `h1`, then run **Steady dual-path ping (h1 → h2 & h3, 30 s)** in **Tests** and confirm path separation in **Flows** and **Capture** (preset **MPLS** on `r1–r2` vs `r1–r4`):

```on:r1
show sr-te policy detail
show mpls table
show ip route 192.168.3.0/24
show ip route 192.168.2.0/24
```

### What happened

With all five layers intact — uniform SRGB, unique Node-SIDs across every router, active `<color 100, endpoint 10.255.0.5>` policy in `pathd`, and BGP color steering on `r1` — Bulk traffic (`192.168.2.0/24`) traverses `r1–r2–r3–r5` under single label `16005` while Gold traffic (`192.168.3.0/24`) traverses `r1–r4–r6–r5` under stacked labels `[16006, 16005]`.

## Implementation notes

- **FRR 10.4 `show isis route prefix-sid` diagnostics:** FRR clearly distinguishes two distinct SR-MPLS failure modes in `show isis route prefix-sid`: an out-of-range downstream SRGB displays the prefix's SID index with `Label Op.: no-op.`, whereas an unresolved or colliding Prefix-SID displays `-` in both the `SID` and `Label Op.` columns.
- **FRR 10.4 `pathd` policy `name` caveat:** As noted in `srmpls-traffic-engineering-sr-policies`, omit the optional `name <WORD>` line directly under `policy color ... endpoint ...` when configuring SR-TE policies in FRR 10.4 (candidate-path `name PRIMARY` works cleanly in both interactive and batch modes).
- **Config ordering in `frr.conf`:** In FRR integrated configs (`vtysh -b`), `segment-routing` / `traffic-eng` blocks must appear after `router bgp` and `route-map` stanzas so nested `exit` statements do not prematurely terminate configuration mode for other daemons.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-troubleshooting
```

## Further consideration

1. **Silent fallback vs hard failure in SR-MPLS:** When an SR-MPLS label fails to program (`no-op.`), why did `r1 ↔ r5` loopback pings and iBGP keep working over bare IP while customer traffic (`h1 → h2`) silently blackholed? How would you monitor for `no-op.` / unprogrammed Prefix-SIDs in production telemetry before customers notice?
2. **Preventing SRGB and SID human error at scale:** Every fault in this lab stemmed from routine manual configuration errors (block bounds, index assignment, policy provisioning). What combination of IP Address Management (IPAM)-driven automation, Yet Another Next Generation (YANG) validation, and pre-commit automated checks prevents SRGB mismatches and duplicate SIDs from ever reaching a production router?
3. **Blast radius of a duplicate Prefix-SID (RFC 8660 §2.5):** Under RFC 8660 §2.5.1, every router runs the same deterministic tie-breaker when two prefixes advertise the same SID index. Why is a *deterministic* loss of one prefix still vastly preferable to non-deterministic installation across routers? (Trace what happens if `r1` installs prefix A for `16004` while `r4` installs prefix B for `16004`!)
4. **Isolating data-plane vs control-plane MPLS drops (RFC 8287):** In this lab every fault was visible in control-plane tables (`show isis`, `show mpls table`, `show sr-te policy`). Suppose every control-plane table looked 100% clean, yet Gold traffic still dropped in the core. How do **MPLS Label-Switched Path (LSP) Ping and Traceroute for Segment Routing (RFC 8287)** localize a silent Application-Specific Integrated Circuit (ASIC) or FIB corruption along a stacked SR-TE path?

## Reference

- [RFC 8660 §2.4–§2.6](https://www.rfc-editor.org/rfc/rfc8660#section-2.4): SR-MPLS SID-to-label mapping, out-of-range SRGB handling, incoming label collision tie-breaking, and outgoing label programming (Parts 1–2)
- [RFC 8667 §2.1, §3.1](https://www.rfc-editor.org/rfc/rfc8667#section-2.1): IS-IS Prefix-SID sub-TLV 3 and SR-Capabilities sub-TLV 2 (Parts 1–2)
- [RFC 9256 §2–§3, §8](https://www.rfc-editor.org/rfc/rfc9256#section-2): SR Policy `<headend, color, endpoint>`, BSID, and BGP color steering (Part 3)
- [RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012#section-4.3): BGP Color Extended Community (`0x030b`) (Part 3)
- [RFC 8287](https://www.rfc-editor.org/rfc/rfc8287): Label Switched Path (LSP) Ping/Traceroute for Segment Routing IGP-Prefix and IGP-Adjacency SIDs (Further consideration)
- [FRR IS-IS and `pathd` documentation](https://docs.frrouting.org/en/latest/pathd.html): `show isis segment-routing node`, `show isis route prefix-sid`, `show mpls table`, and `show sr-te policy detail` (Parts 1–3)

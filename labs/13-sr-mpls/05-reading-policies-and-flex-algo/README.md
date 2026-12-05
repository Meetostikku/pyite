# SR policies, BGP color steering and Flexible Algorithm

Plain Segment Routing over Multiprotocol Label Switching (SR-MPLS) follows one Shortest Path First (SPF) tree: every router adds up the same Interior Gateway Protocol (IGP) link metrics and picks the same "best" path. Real backbones carry Border Gateway Protocol (BGP) traffic with conflicting goals — low-latency trading flows, bulk backups that should avoid expensive links, or encrypted services that must stay off third-party circuits. SR-MPLS offers two complementary ways to steer traffic off the default shortest path without keeping per-tunnel state in the core: **Segment Routing Traffic Engineering (SR-TE) Policies** (Request for Comments, RFC 9256) and **IGP Flexible Algorithm (Flex-Algo)** (RFC 9350).

## Why stateless core traffic engineering matters

Before Segment Routing, Resource Reservation Protocol - Traffic Engineering (RSVP-TE, RFC 3209) steered traffic by signaling soft-state `Path` and `Resv` messages hop by hop across every transit router. Every router along a tunnel had to store and periodically refresh state for it. In a full mesh of `N` Provider Edge (PE) routers, midpoint state grew as `O(N²)` — tens of thousands of tunnels to maintain on core routers.

SR-TE moves **100% of tunnel state to the ingress headend**. Core routers run only plain Intermediate System to Intermediate System (IS-IS) SR-MPLS. The headend encodes the desired path as a stack of Segment Identifiers (SIDs) — Node-SIDs, Adjacency-SIDs, or both — and pushes that stack onto matching packets.

## SR Policy architecture (RFC 9256)

An **SR Policy** is uniquely identified at its headend by the 3-tuple **`<Headend, Color, Endpoint>`** (RFC 9256 §2.1):

- **Headend:** the router that instantiates the policy and pushes the label stack (e.g., `r1`).
- **Color:** a 32-bit unsigned integer encoding transport intent (e.g., `100` for "low latency" or "south plane").
- **Endpoint:** the tailend Internet Protocol (IP) address where the policy terminates (e.g., `r5`, `10.255.0.5`), or `0.0.0.0` / `::` for a null-endpoint color-only policy.

SR Policies are strictly **unidirectional**: a policy from `r1` to `r5` steers `r1 → r5` traffic only. Return traffic from `r5` to `r1` follows `r5`'s own routing table unless `r5` has its own SR Policy back to `r1`.

### Candidate paths and preference selection

Inside one SR Policy live one or more **candidate paths** (RFC 9256 §2.2, §2.7), each representing either an explicit operator-configured segment list or a path dynamically computed by a Path Computation Element (PCE) or BGP SR Policy controller. Every candidate path has a 32-bit **preference**.

The headend validates each candidate path — in MPLS, by confirming that its first segment resolves in the Label Forwarding Information Base (LFIB) — and selects the single **valid** candidate path with the **highest preference** (RFC 9256 §2.9). If two valid candidate paths tie on preference, RFC 9256 §2.9 breaks the tie deterministically:

1. **Highest Protocol-Origin** (RFC 9256 §2.3 defaults: `30` = Local Configuration, `20` = BGP SR Policy, `10` = Path Computation Element Communication Protocol, PCEP).
2. **Lowest Originator** (Autonomous System Number (ASN) + IP address of the controller or router).
3. **Highest Discriminator** (32-bit tie-breaker distinguishing multiple paths from the same originator).

```mermaid
flowchart TD
  P["SR Policy<br/>(headend r1, color 100, endpoint r5)"] --> C1["Candidate path BACKUP<br/>pref 100 · VIA-NORTH"]
  P --> C2["Candidate path PRIMARY<br/>pref 200 · VIA-SOUTH"]
  C2 -->|"valid & 200 > 100"| A["Active path installed<br/>under BSID 24001"]
```

### Binding Segment Identifier (BSID) and first-segment Penultimate Hop Popping (PHP) reduction

Every active SR Policy allocates a local **Binding SID (BSID)** (RFC 9256 §3) — an MPLS label outside the Segment Routing Global Block (SRGB) and Segment Routing Local Block (SRLB), such as `24001`. The BSID acts as a stable forwarding handle in the headend's LFIB:

- Any steering rule (or another router's hierarchical segment list) can point at `24001` without knowing the policy's internal segment list.
- When `PRIMARY` (`preference 200`) preempts `BACKUP` (`preference 100`) or fails back to `BACKUP`, the headend swaps the Next Hop Label Forwarding Entry (NHLFE) behind `24001` atomically while the BSID value stays unchanged (RFC 9256 §3.1).

Notice an important optimization on the headend: **first-segment Penultimate Hop Popping (PHP) reduction**. If a segment list starts with `[16004, 16006, 16005]` and `r4` (`16004`) is directly connected to headend `r1` with default PHP (`implicit-null`), `r1` does not push `16004` only for `r4` to pop it — `r1` resolves `16004` locally to `eth2 → r4` and pushes only the remaining two labels `[16006 (S=0), 16005 (S=1)]`, saving 4 bytes per packet.

## BGP Color-based Automated Steering (RFC 9256 §8.4)

An SR Policy by itself carries no traffic; something must steer customer routes into it. **Color-based Automated Steering** connects Border Gateway Protocol (BGP) service prefixes to SR Policies through the **Color Extended Community** (RFC 9012 §4.3):

```figure
type: header
title: Color Extended Community (RFC 9012 §4.3; CO bits from RFC 9256 §8.8.1), color 100
fields:
  - {name: Type, bits: 8, value: "0x03", about: "Transitive opaque extended community"}
  - {name: Sub-Type, bits: 8, value: "0x0b", about: "0x0b means Color"}
  - {name: Color-Only bits, short: CO, bits: 2, highlight: true, about: "What to do when no SR Policy matches: 00 falls back to the IGP path"}
  - {name: Reserved flags, short: Reserved, bits: 14, about: "Sent as zero"}
  - {name: Color Value, short: Color, bits: 32, value: 100, highlight: true, about: "The intent the route asks for; matches the SR Policy's color"}
```

- **Type / Sub-Type (2 bytes):** `0x030b` (Transitive Opaque Extended Community, Color).
- **Flags (2 bytes):** The top 2 bits are the **Color-Only (CO) bits** (RFC 9256 §8.8.1); the remaining 14 bits are reserved (`0`).
- **Color Value (4 bytes):** The 32-bit color integer (e.g., `100`).

When egress PE `r5` advertises Gold prefix `192.168.3.0/24` with next hop `10.255.0.5` and `Color:00:100`, headend `r1` looks up `<endpoint 10.255.0.5, color 100>`. If that policy is active, `r1` steers Gold into its segment list (`[16006, 16005]`). Uncolored Bulk prefix `192.168.2.0/24` from the same next hop `10.255.0.5` resolves over the plain IS-IS Node-SID (`[16005]`).

If the matching `<next-hop, color>` policy goes down, the 2-bit **CO field** governs fallback (RFC 9256 §8.8.1):

| CO bits | Fallback order when `<N, C>` is unavailable | Typical use |
|---|---|---|
| `00` | Fall back directly to plain IGP shortest path to `N` | Soft intent (best-effort optimization) |
| `01` | Try null-endpoint policy `<0.0.0.0, C>` (same address family), else IGP | Catch-all or drop policy for strict Service Level Agreements (SLAs) |
| `10` | Try null-endpoint policy `<0.0.0.0, C>` (same address family), then `<::, C>` (any address family), else IGP | Dual-stack null-endpoint fallback |
| `11` | Reserved | Not used |

## Flexible Algorithm (RFC 9350)

Explicit SR-TE policies work well for a few high-value flows, but across 500 PE routers, a full mesh of per-pair policies requires up to `250,000` policies. **Flexible Algorithm (Flex-Algo, RFC 9350)** solves the same problem inside the IGP itself: every router computes one or more additional SPF trees using custom metric types and link constraints, and advertises a separate Prefix-SID per algorithm.

Algorithm numbers `0–127` are reserved for IETF-standardized algorithms (`0` is standard IGP SPF). **Flexible Algorithms use `128–255`** (RFC 9350 §4).

### Defining, electing and participating in a Flex-Algo

Every Flex-Algo runs on four building blocks:

1. **Flexible Algorithm Definition (FAD, RFC 9350 §5.1):** Advertised inside IS-IS Router Capability Type-Length-Value (TLV) 242, carrying four core fields plus optional constraint sub-TLVs:
   - **Flex-Algorithm (1 byte):** `128–255`.
   - **Metric-Type (1 byte):** `0` = IGP metric, `1` = Minimum Unidirectional Link Delay (RFC 8570), `2` = TE Default Metric.
   - **Calc-Type (1 byte):** `0` = standard SPF.
   - **Priority (1 byte):** `0–255` election priority.
   - **Sub-TLVs:** Exclude-Any, Include-Any, or Include-All Administrative Groups (RFC 9350 §6), or Exclude Shared Risk Link Groups (SRLGs).
2. **Consistent FAD election (RFC 9350 §5.3):** To guarantee loop-free forwarding, every router in the area must compute with the *exact same* FAD. Routers elect one winning FAD per algorithm by **highest Priority**, breaking ties by **highest IS-IS System ID**. Operators typically advertise the FAD from two redundant routers so the rest of the area follows automatically. If a router cannot support the winning FAD (for instance, an unsupported metric type), RFC 9350 §5.3 requires it to stop participating in that algorithm.
3. **Participation (RFC 9350 §11):** A router signals that it participates in algorithm `128` by listing `128` in its IS-IS SR-Algorithm sub-TLV (RFC 8667 §3.2). Any router that does not advertise `128` is excluded from the algorithm 128 topology.
4. **Per-algorithm Prefix-SIDs (RFC 9350 §14.1):** Each loopback advertises one Prefix-SID per algorithm (e.g., index `5` / label `16005` for Algorithm `0`, and index `105` / label `16105` for Algorithm `128`). The label itself encodes both *where* to go and *which constrained tree* to follow.

### Link attributes (ASLA) and pruning order (RFC 9350 §12–§13)

To exclude or include links, operators tag interfaces with **Extended Administrative Groups** (RFC 7308) — a bit mask of named affinities such as bit `0` = `HIGH-DELAY`. RFC 9350 §12 requires routers to advertise link attributes used by Flex-Algo inside an **Application-Specific Link Attributes (ASLA)** sub-TLV (RFC 8919) with the **Flex-Algo application bit (`0x10`, bit 3)** set, isolating Flex-Algo attributes from legacy RSVP-TE attributes.

Before running SPF for algorithm `128`, every participating router prunes the Link-State Database (LSDB) in a strict order (RFC 9350 §13):

```mermaid
flowchart LR
  LSDB[(IS-IS LSDB)] --> E1["1. Drop non-participating<br/>routers"]
  E1 --> E2["2. Drop links matching<br/>Exclude-Any"]
  E2 --> E3["3. Keep only links matching<br/>Include-Any / Include-All"]
  E3 --> SPF["4. Run SPF using<br/>FAD Metric-Type"]
```

When a destination has no surviving path in algorithm `128`, RFC 9350 §14.1 states that packets carrying an algorithm `128` label **must be dropped** rather than silently leaking onto Algorithm `0`. (If BGP resolves a service route through a policy that goes inactive when the algorithm `128` label disappears, however, BGP fallback may still send new packets over Algorithm `0` unless blocked by policy.)

## Choosing between SR-TE policies and Flex-Algo

| Criterion | Explicit SR-TE Policies (RFC 9256) | Flexible Algorithm (RFC 9350) |
|---|---|---|
| Label stack depth | Multiple labels (depends on hops pinned) | **1 label** per destination (`16105`) |
| State at scale (500 PEs) | Up to `N²` headend policies | 1 FAD + 1 extra Prefix-SID per PE |
| Path control | Exact hop-by-hop or link-by-link pinning, W-ECMP | Topology-wide constraint (low delay, avoid affinity) |
| Reroute after topology change | Headend/PCE must recompute or switch candidate path | IGP recomputes the constrained tree automatically |
| Best fit | Bandwidth-engineered flows, strict hop pinning, controller-driven TE | Domain-wide latency planes, disjoint dual-plane slices |

In practice, carriers combine both: Flex-Algo defines the domain-wide low-latency or disjoint planes with single-label forwarding, and SR-TE policies (often carrying a single Flex-Algo SID or combining a Flex-Algo SID with a waypoint) steer specific BGP colors onto them.

## What goes wrong and how you see it

- **Headend-only validation blind spot:** An explicit SR-TE candidate path stays `Active` as long as its *first* segment resolves on the headend. If a downstream link breaks while the first hop stays up, traffic can blackhole unless **Seamless Bidirectional Forwarding Detection (BFD) (S-BFD, RFC 7880)** monitors end-to-end policy liveness.
- **Unidirectional steering surprise:** Configuring a policy only on `r1` makes outbound `r1 → r5` traffic take the low-latency plane while return `r5 → r1` traffic still crosses the slow default path — cutting round-trip delay only in half.
- **Rogue high-priority FAD:** Because the highest-priority FAD wins area-wide, a single misconfigured router advertising a conflicting FAD at priority `255` immediately rewrites every router's algorithm `128` paths.
- **Untrusted BGP Color communities:** Because Color (`0x030b`) is a transitive extended community, accepting it from an external BGP (eBGP) peer lets outsiders steer their bulk traffic onto your premium tunnels unless stripped at the edge.

## Check your understanding

1. Headend `r1` has two valid candidate paths for `<color 100, endpoint 10.255.0.5>`: `BACKUP` (preference `100`, Local) and `PRIMARY` (preference `200`, PCEP). Which one becomes active, and what happens to BSID `24001`?

   <details class="deeper"><summary>Answer</summary>

   `PRIMARY` wins because preference (`200 > 100`) is evaluated before Protocol-Origin. BSID `24001` stays `24001`, while its underlying LFIB next hop and label stack switch atomically to `PRIMARY`'s segment list.

   </details>

2. Why does a router strip the first label (`16004`) from `[16004, 16006, 16005]` when `r4` is directly connected with PHP enabled?

   <details class="deeper"><summary>Answer</summary>

   `r1` is already the penultimate hop for `16004` (`r4`), whose LFIB action is `implicit-null` (pop). Stripping `16004` at `r1` sends the packet directly out the link to `r4` with `[16006, 16005]`, saving 4 bytes of MPLS header overhead.

   </details>

3. Two routers advertise a FAD for algorithm `128`: `r1` at priority `200` (excluding bit 0) and `r4` at priority `250` (no constraints). Which definition does `r6` run?

   <details class="deeper"><summary>Answer</summary>

   `r4`'s definition. Every router elects the highest-priority FAD (`250 > 200`), so the whole area drops the bit-0 exclusion and algorithm `128` reverts to the unconstrained topology.

   </details>

4. Why is Flex-Algo preferred over explicit SR-TE policies when you want every PE in a 500-router backbone to have a low-latency path to every other PE?

   <details class="deeper"><summary>Answer</summary>

   Flex-Algo requires only one FAD and one extra Prefix-SID per PE (500 labels, single-label forwarding, automatic IGP rerouting), whereas explicit SR-TE would require up to 250,000 per-pair policies.

   </details>

## Where you'll see this

- `srmpls-traffic-engineering-sr-policies`: building `<headend, color, endpoint>` policies, explicit segment lists, and BSIDs with first-segment PHP reduction.
- `srmpls-traffic-engineering-candidate-paths`: preference-based candidate-path selection and atomic BSID switchover.
- `srmpls-traffic-engineering-color-steering`: tagging prefixes with BGP Color Extended Communities (`0x030b`) and steering them on the headend.
- `srmpls-flex-algo-definitions`: FAD advertisement, election, participation, and per-algorithm Prefix-SIDs.
- `srmpls-flex-algo-constraints`: tagging links with Extended Admin Groups in ASLA and pruning links in algorithm `128`.
- `srmpls-flex-algo-low-latency`: steering Gold onto a single-label Flex-Algo SID and testing failure fallback.
- `srmpls-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.

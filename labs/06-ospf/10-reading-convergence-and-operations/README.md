# Fast convergence, maintenance and graceful restart

Getting Open Shortest Path First (OSPF) routes into the table is only half the job. In production, links fail, optics flap, routers need software upgrades, and daemons reload — all while real traffic is flowing. This lesson breaks down **convergence** into its five timed stages and explains the four operational tools engineers use to keep packet loss near zero: **Bidirectional Forwarding Detection (BFD)**, **exponential throttling**, **stub-router `max-metric`**, and **Graceful Restart**.

## The five stages of OSPF convergence

When a primary transit link fails, traffic keeps dropping until every router moves to the backup path. Total failover time is the sum of **five stages**:

```mermaid
flowchart LR
  S1["1. Failure<br/>detection"] --> S2["2. LSA<br/>origination"] --> S3["3. LSA<br/>flooding"] --> S4["4. SPF<br/>calculation"] --> S5["5. FIB<br/>update"]
```

1. **Failure detection:** noticing the neighbor is unreachable. With default OSPF timers on a silent failure (say a switch or optical transport drops frames while Ethernet carrier stays up), this takes up to **`40` seconds** (`RouterDeadInterval`).
2. **LSA origination:** waiting before generating a new Type 1 Router Link-State Advertisement (Router-LSA) without the failed link. Legacy Request for Comments (RFC) 2328 `MinLSInterval` defaults to **`5` seconds**.
3. **LSA flooding:** propagating the Link State Update (LSU) across the area (usually a few milliseconds per hop, bounded by `MinLSArrival`).
4. **SPF calculation:** waiting for the Shortest Path First (SPF) schedule delay (often `1` second by default) and running Dijkstra's algorithm (a few milliseconds).
5. **Forwarding Information Base (FIB) update:** programming the new next hops into the kernel or hardware forwarding plane.

Out of the box, stages 1, 2, and 4 add up to **40+ seconds** of avoidable waiting. Tuning convergence means shrinking stages 1, 2, and 4 safely — without destabilizing the network during a flap storm.

## Stage 1: Fast detection with BFD (RFC 5880 / 5881)

Why not just lower OSPF Hello timers to `100` ms? Because OSPF runs inside the router's control-plane Central Processing Unit (CPU) alongside database flooding and SPF. Under heavy load, a single busy second starves OSPF Hellos and tears down healthy adjacencies across the network.

**Bidirectional Forwarding Detection (BFD)** (RFC 5880) solves this by separating liveness checking from routing. Think of a smoke detector wired into a building's sprinkler system: a tiny, dedicated detector checks the wire continuously at high speed, and only wakes OSPF when packets actually stop arriving.

- Single-hop BFD sends compact **User Datagram Protocol (UDP) port `3784`** control packets with **Time to Live (TTL) = 255** (RFC 5881 §5, Generalized TTL Security Mechanism — any packet arriving with `TTL < 255` was routed from off-link and is dropped).
- Each router advertises its `Desired Min TX Interval`, `Required Min RX Interval`, and `Detect Multiplier`. The slower side sets the pace:

  `Effective TX = max(local Desired Min TX, remote Required Min RX)`

  `Detection Time = neighbor Effective TX × neighbor Detect Multiplier`

- With `300 ms` intervals and multiplier `3`, three missed packets declare the link dead in **`900 ms`** — over 44 times faster than OSPF's 40-second Dead timer. (Containerized software routers such as virtual SR Linux may enforce a `1000 ms` software floor → `3` s detection, while hardware Application-Specific Integrated Circuits (ASICs) run sub-50 ms.)
- Standard BFD registers *after* OSPF reaches `Full`. **OSPF BFD Strict-Mode (RFC 9355)** goes one step further: it holds OSPF in `Init` until BFD is already `Up`, preventing OSPF from flapping `Init → Full → Down` over a broken link.

## Stages 2 and 4: Exponential SPF and LSA throttling

Once BFD notifies OSPF in milliseconds, waiting `5,000 ms` (`MinLSInterval`) to originate a Router-LSA or `1,000 ms` to run SPF throws away the speed gain. Yet setting both delays to `0 ms` creates the opposite hazard: a faulty optic flapping 50 times per second would melt router CPUs across the entire area.

Modern OSPF solves both problems with **three-stage exponential throttling**:

- **`initial-wait` (e.g., `50 ms`):** delay before reacting to the **first** event after a quiet period — fast enough for sub-second failover on a real link cut.
- **`second-wait` (e.g., `200 ms`):** delay if a **second** event arrives before the hold timer resets.
- **`max-wait` (e.g., `5000 ms`):** each additional rapid flap doubles the wait (`400 → 800 → 1600 …`) up to this ceiling, shielding the CPU during a storm.

```mermaid
flowchart LR
  E1["1st change<br/>50 ms"] --> E2["2nd flap<br/>200 ms"] --> E3["3rd flap<br/>400 ms"] --> E4["4th flap<br/>800 ms"] --> EM["Storm cap<br/>5000 ms"]
```

Pair throttling with a matching **`lsa-arrival` (`MinLSArrival`, e.g., `100 ms`)** — the minimum spacing between accepted copies of the same LSA. Keep `lsa-arrival` **less than or equal to** your neighbor's `second-wait` (`100 ms <= 200 ms`): if a neighbor legitimately sends a second update at `200 ms` while your `lsa-arrival` is still `1000 ms`, you will silently drop its second update!

## Planned maintenance: stub-router `max-metric` (RFC 6987)

When you need to upgrade or reboot a core router, simply shutting down its interfaces drops in-flight packets while neighbors detect the cut and reconverge. Raising metrics one interface at a time across dozens of links is error-prone.

**RFC 6987** (obsoleting RFC 3137) provides a single clean switch — called **`max-metric router-lsa`** on FRRouting (FRR) and **`overload`** on SR Linux. When enabled, the draining router re-originates its Type 1 Router-LSA with:

- Every **transit link** (Point-to-Point and Transit Network) set to **`65535` (`0xffff`, `MaxLinkMetric`)** — the largest value a 16-bit Router-LSA link metric can hold.
- Every **stub link** (including its own loopback and directly attached host subnets) left at its **normal cost**.

Think of a road sign reading *"Local Traffic Only — Through Traffic Use Detour."* Neighbors keep their `Full` adjacencies, smoothly shift all **transit** traffic onto alternate paths with **zero packet loss**, and still reach the draining router's loopback for management. Importantly, `0xffff` (`65535`, `MaxLinkMetric`) is **not** `LSInfinity` (`0xffffff`, `16,777,215`, used in 24-bit summary/external metrics): if every alternate path also fails during maintenance, routers can still fall back across the draining node as a last resort!

The same mechanism prevents **BGP transit black holes** after a reboot (`on-startup` / `overload-on-boot`): OSPF holds `65535` on transit links for a configured window after boot until Border Gateway Protocol (BGP) finishes loading its full table.

## Control-plane reload: Graceful Restart (RFC 3623)

Sometimes hardware stays up and only the OSPF software daemon (`ospfd`) reloads while the kernel or hardware FIB keeps forwarding packets (**Non-Stop Forwarding**). Under normal OSPF, restarting the daemon drops adjacencies and triggers unnecessary network-wide churn.

**OSPF Graceful Restart (RFC 3623)** coordinates a silent control-plane reload between two roles:

1. **Restarting Router:** Before restarting, it sends a link-local **Grace-LSA (Type 9 Opaque LSA, RFC 5250)** out every interface. The Grace-LSA carries three Type-Length-Value (TLV) fields: **Grace Period** (`1`–`1800` seconds), **Restart Reason** (such as `1` = software restart or `2` = software reload/upgrade), and on multi-access links the router's **Internet Protocol (IP) Interface Address**.
2. **Helper Mode:** Neighbors with Helper Mode enabled keep advertising the restarting router as **`Full`** in their Router-LSAs and Network-LSAs during the grace period. The rest of the area sees zero topology change, and traffic keeps flowing through the restarting router's intact FIB.
3. **Resync and exit:** When `ospfd` comes back up, it re-establishes `Full` adjacencies, resynchronizes its Link-State Database (LSDB), and flushes its Grace-LSA (`MaxAge`). Helpers exit Helper Mode cleanly.
4. **Strict LSA Checking (RFC 3623 §3.2):** What if *another* link in the area fails while the restarting router's FIB is frozen? Forwarding through a stale FIB can create a routing loop! With **strict LSA checking** enabled, any Helper that sees *any* topology LSA change immediately aborts Helper Mode and tears down the stale adjacency so the network reconverges safely.

```mermaid
sequenceDiagram
  participant R2 as Restarting Router
  participant R1 as Helper Router
  R2->>R1: Type 9 Grace-LSA (Grace Period, Reason)
  Note over R2: ospfd reloads (FIB stays intact)
  Note over R1: Keeps R2 Full in Router-LSA
  R2->>R1: Hellos + DD resync -> flush Grace-LSA
  Note over R1: Exits Helper Mode cleanly
```

Note one subtle interaction with BFD: if BFD runs in software inside the restarting router's control plane, BFD will go `Down` during the reload and tear down OSPF anyway unless BFD advertises the **Control Plane Independent (`C`) bit** (RFC 5880 §4.1) from hardware offload.

## What goes wrong and how you see it

- **Unexpectedly slow BFD failover:** One peer enforces a higher minimum interval (e.g., `1000 ms` software floor), so negotiated detection time is `3 s` instead of `900 ms`. Inspect both local and remote negotiated timers in BFD peer state.
- **LSA arrival drops during failover:** `lsa-arrival` is higher than a neighbor's `lsa-second-wait`, causing legitimate rapid updates to be discarded until the next 5-second retransmission.
- **Forgotten `max-metric` after maintenance:** Traffic stays pinned on lower-capacity backup paths long after an upgrade finishes. Inspect the router's Type 1 Router-LSA for `TOS 0 Metric: 65535`.
- **Graceful Restart aborted or ignored:** Missing `capability opaque` (RFC 5250) prevents Grace-LSAs from being exchanged; or an unrelated link flap triggers Strict LSA Checking and aborts Helper Mode immediately.

## Check your understanding

1. Router `r1` configures BFD `300 ms / 300 ms / multiplier 3`, while containerized `r2` advertises a `1000 ms` minimum receive interval with multiplier `3`. What is the effective detection time?

   <details class="deeper"><summary>Answer</summary>

   `max(300 ms, 1000 ms) × 3 = 3000 ms` (`3` seconds). The slower side always governs the negotiated BFD transmit rate.

   </details>

2. Why should `lsa-arrival` (`100 ms`) always be less than or equal to your neighbors' `lsa-second-wait` (`200 ms`)?

   <details class="deeper"><summary>Answer</summary>

   If a neighbor legitimately sends a second LSA update `200 ms` after the first, a receiver with a larger `lsa-arrival` (say `1000 ms`) will discard it as arriving too soon, delaying convergence until the neighbor's 5-second retransmission timer fires.

   </details>

3. When you enable RFC 6987 `max-metric router-lsa` on a transit router, why can you still ping its loopback while through-traffic moves to the backup path?

   <details class="deeper"><summary>Answer</summary>

   RFC 6987 raises only **transit** links (Point-to-Point and Transit Network) in the Router-LSA to `65535` (`MaxLinkMetric`). **Stub** links — including the router's own loopback — keep their normal cost (`0`), so management traffic still reaches it directly.

   </details>

4. Why is **Strict LSA Checking** important whenever Graceful Restart Helper Mode is enabled?

   <details class="deeper"><summary>Answer</summary>

   While a restarting router's control plane is offline, its FIB is frozen. If another link in the area fails during the grace period, neighbors routing through that frozen FIB could form a forwarding loop. Strict LSA Checking aborts Helper Mode immediately on any topology LSA change.

   </details>

## Where you'll see this

- `ospf-convergence-bfd`: binding BFD to OSPF across SR Linux and FRR, comparing hardware vs software timer floors, and running a live link-failure drill.
- `ospf-convergence-throttling`: replacing legacy 5-second LSA and 1-second SPF waits with three-stage exponential throttling (`50 / 200 / 5000 ms`).
- `ospf-convergence-max-metric`: draining transit traffic off `r2` with RFC 6987 `65535` while verifying its loopback stays reachable.
- `ospf-convergence-graceful-restart`: enabling RFC 3623 Graceful Restart, Opaque LSA capability, Helper Mode, and Strict LSA Checking across SR Linux and FRR.

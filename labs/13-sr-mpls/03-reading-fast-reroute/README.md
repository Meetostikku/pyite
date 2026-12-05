# Fast reroute: LFA, P-space, Q-space and TI-LFA

When a backbone fiber is cut, a link-state Interior Gateway Protocol (IGP) such as Intermediate System to Intermediate System (IS-IS) must detect the outage, originate a new Link State Protocol Data Unit (LSP), flood it to every router in the area, run Shortest Path First (SPF) everywhere, and reprogram every Forwarding Information Base (FIB). Even on tuned routers, that network-wide loop takes hundreds of milliseconds — and if the link crosses an optical transponder that keeps physical carrier up, waiting for an IS-IS holdtime can take 30 seconds. **Internet Protocol (IP) Fast Reroute (IP-FRR)** solves this by letting the router directly next to the failed link — the **Point of Local Repair (PLR)** — pre-compute a loop-free backup path *before* anything breaks and switch to it locally the instant the failure is detected.

## Why classic LFA fails on rings

The simplest backup is a **Loop-Free Alternate (LFA, Request for Comments, RFC 5286)**: a directly connected neighbor `N` of the PLR `S` that can reach destination `D` without sending the packet back through `S`. RFC 5286 §3.1 expresses that requirement as a single distance check using the current IGP metrics:

```text
Distance(N, D)  <  Distance(N, S) + Distance(S, D)
```

Read it in plain English: neighbor `N`'s own shortest path to `D` must be strictly shorter than going from `N` back to `S` and then from `S` to `D`. If the inequality holds, `N` will never bounce the packet back to `S`, so `S` can safely forward to `N` during the failure window.

### Worked example on an asymmetric ring

Consider a six-router ring (`r1–r2–r3–r4–r5–r6–r1`) where every link has metric `10` except `r4–r5`, which has metric `100` to keep normal traffic on the north side (`r1–r2–r3`).

Suppose link `r1–r2` fails and PLR `r1` wants a backup path to `r3`. Its only alternate neighbor is `r6`:

- `Distance(r6, r1)` = `10` (direct link `r6–r1`)
- `Distance(r1, r3)` = `20` (north path `r1–r2–r3`)
- `Distance(r6, r3)` = `min(30 via r1–r2–r3, 120 via r5–r4–r3)` = `30`

Plug those numbers into the LFA inequality: `30 < 10 + 20` → `30 < 30`, which is **false**. Because `r6` has not yet heard that `r1–r2` failed, `r6`'s shortest path to `r3` still goes through `r1`. If `r1` hands packets for `r3` to `r6`, `r6` hands them right back to `r1` — a forwarding **micro-loop**. On this ring, classic LFA gives **0% loopback coverage**.

## P-space, Extended P-space, Q-space and Remote LFA

When no adjacent neighbor is loop-free, the PLR can tunnel packets deeper into the network to a router that *is* loop-free. Two sets of routers define where it is safe to tunnel (RFC 7490):

- **P-space `P(S, link S–E)`:** Every router that PLR `S` can reach via its normal shortest paths *without* crossing the failed link `S–E`.
- **Extended P-space `P'(S, link S–E)`:** P-space plus every router reachable by any neighbor `N` of `S` (other than `E`) without crossing `S–E`. Because `S` can simply hand a packet to neighbor `N` on the direct link `S–N`, any router in `N`'s P-space is reachable from `S` with one hop plus normal SPF.
- **Q-space `Q(D, link S–E)`:** Every router whose own normal shortest path to destination `D` does *not* cross the failed link `S–E`. A router computes Q-space by running a **reverse SPF** rooted at `D` (walking edges backwards from `D` and stopping at `S–E`).

Any router that belongs to **both** Extended P-space and Q-space is a **P-space and Q-space intersection (PQ) node** (`P' ∩ Q`). **Remote LFA (rLFA, RFC 7490)** builds a single-hop tunnel (using Label Distribution Protocol, LDP, or a single Segment Routing Node Segment Identifier, SID) from `S` to a PQ node: the packet travels safely through P-space to the PQ node, emerges in Q-space, and follows normal shortest-path forwarding to `D`.

On our asymmetric ring for `r1 → r3` with `r1–r2` failed:

- `Extended-P(r1, r1–r2)` = `{r6, r5}` (`r6` reaches `r5` at cost `10`; `r5` does not reach `r4` over the metric-100 link because `r5 → r6 → r1 → r2 → r3 → r4` costs `50 < 100`).
- `Q(r3, r1–r2)` = `{r2, r3, r4}` (`r4` reaches `r3` at cost `10`; `r5` does not, because `r5`'s pre-convergence path to `r3` goes north via `r6–r1–r2` at cost `40 < 110`).
- Intersection `P' ∩ Q` = `{r6, r5} ∩ {r2, r3, r4}` = **empty (`∅`)**.

Because P-space and Q-space do not overlap, no PQ node exists, and Remote LFA also gives **0% loopback coverage**.

## TI-LFA: bridging P-space to Q-space on the post-convergence path

**Topology-Independent Loop-Free Alternate (TI-LFA, RFC 9855)** removes the topology limit completely using Segment Routing over Multiprotocol Label Switching (SR-MPLS). Instead of searching for an arbitrary loop-free detour, the PLR performs three steps (RFC 9855 §4–§6):

1. **Compute the post-convergence shortest path:** Remove the failed link `r1–r2` from the Link-State Database (LSDB) and run SPF from `r1`. On our ring, the post-convergence path to `r3` is `r1 → r6 → r5 → r4 → r3`.
2. **Locate the boundary between P-space and Q-space along that path:** Walk the post-convergence path forward from `r1`. The farthest router still in Extended P-space is `r5` (the **P-node**). The first router in Q-space is `r4` (the **Q-node**).
3. **Encode a minimal repair list (RFC 9855 §5):**
   - If a direct neighbor is already in Q-space: **0 extra SIDs** (classic LFA case, §5.1).
   - If a single router is in both P-space and Q-space (a PQ node): **1 SID**, that PQ node's Node-SID (§5.2).
   - If the P-node and Q-node are adjacent (`r5` and `r4`): **2 repair SIDs** — the P-node's Node-SID (`16005`) plus the P-node's local Adjacency-SID (`Adj-SID(r5→r4)`) across the bridge link (§5.3).
   - Prepend that repair list ahead of the destination's active Node-SID (`16003`, §6.1). As the packet crosses `r6`, Penultimate Hop Popping (PHP) strips `16005` so `r5` immediately executes `Adj-SID(r5→r4)`.

```mermaid
flowchart LR
  R1["r1 (PLR)<br/>PUSH 16005 · Adj · 16003"] --> R6["r6 (P-space)<br/>PHP 16005"]
  R6 --> R5["r5 (P-node)<br/>POP Adj → eth1"]
  R5 -->|"metric 100"| R4["r4 (Q-node)<br/>PHP 16003"]
  R4 --> R3["r3 (Dest)<br/>IPv4 lookup"]
```

Notice the two huge advantages of TI-LFA:

- **100% coverage in any symmetric or asymmetric topology**, because any connected graph with a post-convergence path can be bridged with at most a short stack of Node-SIDs and Adj-SIDs.
- **Zero double-shift during convergence:** traffic moves immediately onto the exact path it will use *after* IS-IS finishes converging. When the rest of the network finally updates its FIBs, `r1` simply replaces the 3-label repair stack with the single normal label `16003` on the exact same interface (`eth2`).

## Link protection vs node protection

Link-protecting TI-LFA assumes only the cable `r1–r2` broke while router `r2` itself is still alive. If `r2` crashes or reboots, any repair path that still relies on `r2` fails. **Node protection** (RFC 9855 §4; RFC 5286 §3.2) removes the entire adjacent router `r2` and *all* of its links from both the post-convergence SPF and the Q-space computation.

There is one unavoidable exception: `r2`'s own loopback (`10.255.0.2/32`) can never be protected against `r2` dying. If you enable strict node protection alone, `r2`'s loopback becomes **unprotected** even against a simple `r1–r2` cable cut. Pairing node protection with **`link-fallback`** instructs the PLR to compute a node-protecting repair stack for every prefix *beyond* `r2`, and fall back to link protection for `r2`'s own prefixes — preserving 100% coverage.

## Triggering failover: BFD state machine and timers

Pre-computing a repair stack only helps if the PLR detects the failure quickly. On links that pass through switches, optical transponders, or virtual bridges, a failure at the far end does not drop local physical carrier, so IS-IS waits for its holdtime (`Hello interval × Holddown count`, 30 seconds by default in Free Range Routing, FRR).

**Bidirectional Forwarding Detection (BFD, RFC 5880)** solves this by exchanging tiny User Datagram Protocol (UDP) port `3784` control packets every few milliseconds. Single-hop BFD enforces **Generalized TTL Security Mechanism (GTSM, RFC 5881 §5)**: packets are sent with IP Time to Live (TTL) = `255` and any packet arriving with `TTL < 255` is dropped, preventing off-link spoofing.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Receive Down from peer
  Init --> Up: Receive Init or Up from peer
  Down --> Up: Receive Init from peer
  Up --> Down: Detection timer expires<br/>or receive Down
```

Each router advertises three timer parameters (RFC 5880 §6.8):

- **`Desired Min TX Interval`:** fastest transmit (TX) rate this router wants to send BFD packets (e.g., `100 ms`).
- **`Required Min RX Interval`:** fastest receive (RX) rate this router is willing to receive BFD packets (e.g., `100 ms`).
- **`Detect Mult`:** number of consecutive missed packets before declaring the peer dead (e.g., `3`).

The actual sending interval from `r1` to `r2` is `max(r1.Desired_Min_TX, r2.Required_Min_RX)`, and `r2`'s **Detection Time** is `r1.Detect_Mult × max(r2.Required_Min_TX, r1.Required_Min_RX)` (RFC 5880 §6.8.4). With `100 ms` TX/RX and multiplier `3` on both ends, either router detects a silent link cut in **300 ms** and immediately signals IS-IS and the forwarding plane to activate the TI-LFA backup stack. (Note that Penultimate Hop Popping (PHP) still strips `16005` at `r6` before `r5` executes the Adjacency-SID.)

## What goes wrong and how you see it

- **Maximum SID Depth (MSD) limits (RFC 8491):** A hardware line card can only push a fixed number of MPLS labels at line rate (its Base MPLS Imposition MSD). If a TI-LFA repair stack plus service labels exceeds the router's MSD, the router cannot install the backup and marks the prefix `Unprotected` in its fast-reroute summary.
- **Missing `link-fallback`:** Enabling node protection without `link-fallback` leaves every adjacent neighbor's loopback unprotected; the fast-reroute summary immediately drops below `100%`.
- **Restoration micro-loops:** TI-LFA eliminates micro-loops when a link *fails*, because the repair stack forces packets onto the post-convergence path immediately. When the failed link *comes back up*, however, `r1` may switch traffic back to `r1–r2` before `r6` and `r5` finish updating their FIBs, causing a brief transient loop unless **Segment Routing micro-loop avoidance** (a short-lived explicit detour during restoration) is also enabled.

## Check your understanding

1. On the six-router asymmetric ring, link `r1–r2` fails. Why is neighbor `r6` *not* a valid classic LFA for destination `r3`?

   <details class="deeper"><summary>Answer</summary>

   `Distance(r6, r3) = 30`, `Distance(r6, r1) = 10`, and `Distance(r1, r3) = 20`. Because `30 < 10 + 20` is false, `r6`'s pre-convergence shortest path to `r3` goes back through `r1`, which would create an `r1 ↔ r6` micro-loop.

   </details>

2. Why does `r1`'s TI-LFA repair stack for `r4` need only two labels (`[16005, Adj(r5→r4)]`) while `r3` needs three (`[16005, Adj(r5→r4), 16003]`)?

   <details class="deeper"><summary>Answer</summary>

   `Adj(r5→r4)` pops at `r5` and transmits the packet directly onto `r4`. For destination `r4`, the packet has already arrived; for destination `r3`, it still needs `16003` underneath so `r4` knows to forward it on to `r3`.

   </details>

3. Router `r1` sets `transmit-interval 100`, `receive-interval 100`, `detect-multiplier 3`; neighbor `r2` sets `transmit-interval 200`, `receive-interval 200`, `detect-multiplier 3`. How long does it take `r1` to detect that `r2` stopped sending?

   <details class="deeper"><summary>Answer</summary>

   600 ms. `r2` sends at `max(200 ms, 100 ms) = 200 ms`, and `r1` declares the session down after `3 × 200 ms = 600 ms`.

   </details>

4. Why does `node-protection` without `link-fallback` drop coverage below `100%`?

   <details class="deeper"><summary>Answer</summary>

   An adjacent neighbor's own loopback cannot be reached if that neighbor dies, so no node-protecting path exists for it. Without `link-fallback`, that loopback is left unprotected even against a simple link failure.

   </details>

## Where you'll see this

- `srmpls-ti-lfa-ti-lfa-basics`: comparing classic LFA, Remote LFA, and TI-LFA on the asymmetric ring and reading 3-label repair stacks.
- `srmpls-ti-lfa-node-protection`: upgrading to `node-protection link-fallback` and inspecting Zebra `backupNexthops`.
- `srmpls-ti-lfa-bfd-failover`: pairing BFD (`100 ms × 3 = 300 ms`) with IS-IS TI-LFA and watching live failover during a link cut.

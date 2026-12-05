# iBGP, route reflection, and best-path selection

External Border Gateway Protocol (eBGP) brings routes to the edge of your network. Once a route
arrives at one border router, every other router inside your Autonomous System (AS) needs to learn
it, verify it can actually reach the exit, and pick the exact same winner when multiple exits
exist. This lesson explains the two mechanisms that make an AS behave as one coherent network:
**Internal BGP (iBGP)** with **Route Reflection**, and the **BGP best-path decision process**.

## Why iBGP rides on top of an IGP

An Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System
to Intermediate System (IS-IS) is designed for fast topology convergence across hundreds of
internal links — not for carrying a million Internet prefixes. BGP is designed for policy and
scale, not for tracking link-by-link internal topology.

Production networks therefore split the job in two:

- **IGP (underlay):** carries only internal router loopbacks and internal infrastructure links,
  calculating the shortest path between any two routers inside the AS.
- **iBGP (overlay):** peers between those `/32` (or `/128`) **loopback addresses** to carry
  external customer and Internet prefixes across the AS.

Peering between loopbacks means a single physical link failure never tears down an iBGP
Transmission Control Protocol (TCP) session as long as the IGP finds another path to the loopback.
You must still configure the loopback as the TCP source address (`update-source`), or the router
stamps its outgoing physical interface Internet Protocol (IP) address on the TCP Synchronize (SYN)
and the peer rejects the session.

## The NEXT_HOP preservation rule and next-hop-self

When a border router (`pe1`) learns a prefix (`172.16.1.1/32`) over eBGP from a customer (`ce1` at
`172.31.1.1`) and advertises it to an internal peer (`rr1` or `pe3`), Request for Comments (RFC)
4271 §5.1.3 says `pe1` **does not change `NEXT_HOP`**. The update crosses the AS still carrying
`NEXT_HOP = 172.31.1.1`.

Before any BGP route can enter best-path selection, RFC 4271 §9.1.2.1 (Phase 2) requires that the
router's routing table have a valid route to `NEXT_HOP`. Because external customer `/31` links are
usually **not** advertised into the IGP, `rr1` and `pe3` have no route to `172.31.1.1`. They mark
the BGP path **`inaccessible`** (invalid) and refuse to install or advertise it.

```mermaid
flowchart LR
  CE1["ce1<br/>172.31.1.1"] -->|"eBGP: NH=172.31.1.1"| PE1["pe1<br/>lo 10.255.0.1"]
  PE1 -->|"without next-hop-self:<br/>NH=172.31.1.1 (unreachable)"| PE3["pe3"]
  PE1 -->|"with next-hop-self:<br/>NH=10.255.0.1 (in IGP)"| PE3
```

Operators fix this with **`next-hop-self`** on edge routers facing iBGP. `pe1` rewrites `NEXT_HOP`
to its own iBGP loopback (`10.255.0.1`), which is already in the IGP on every router. When `pe3`
installs `172.16.1.1/32` via `10.255.0.1`, it performs a **recursive lookup** in the IGP to find
the physical next hop (`pe2`) and forwards packets across the shortest internal path.

## iBGP split horizon and Route Reflection

Outside your AS, `AS_PATH` stops routing loops: if your Autonomous System Number (ASN) comes back to you, you drop the route.
Inside your AS, every router has the **same** ASN, so `AS_PATH` never grows across iBGP hops. To
prevent internal loops, RFC 4271 §9.2 imposes the **iBGP split-horizon rule**:

> A router **never** re-advertises a route learned from one iBGP peer to another iBGP peer.

That rule guarantees loop freedom, but it forces every iBGP router to peer directly with every
other iBGP router — a **full mesh** of `n × (n - 1) / 2` sessions. Four routers need 6 sessions;
20 routers need 190; 100 routers need 4,950, and adding one new router means editing 99 others.

**Route Reflection (RFC 4456)** breaks the quadratic mesh by designating one or more routers as
**Route Reflectors (RRs)** and grouping other routers as **clients**. Only the RR knows who is a
client; clients run plain iBGP with zero special configuration.

| Route learned from | RR advertises / reflects to (RFC 4456 §6) |
|---|---|
| **eBGP peer** | All clients, all non-clients, all eBGP peers |
| **RR client** | All **other** clients, all non-clients, all eBGP peers |
| **Non-client iBGP peer** | All **clients** and all eBGP peers (**never** another non-client) |

Because non-clients still cannot relay to other non-clients, multiple RRs in the backbone form a
small full mesh (or hierarchy) among themselves while each edge router peers only with its RRs.

### Stopping loops in a reflected topology

Relaxing split horizon creates a loop risk whenever multiple RRs peer with each other. RFC 4456 §8
adds two **optional, non-transitive** path attributes during reflection (and strips both at eBGP
borders):

- **`ORIGINATOR_ID` (Attribute Type `9`):** A 4-byte field set by the *first* RR to the 32-bit
  BGP Identifier (router ID) of the internal router that originated or injected the route into the
  AS. It is never overwritten by subsequent RRs. If a router receives a route whose `ORIGINATOR_ID`
  matches its own router ID, it discards it.
- **`CLUSTER_LIST` (Attribute Type `10`):** A list of 4-byte `CLUSTER_ID`s (by default, each RR's
  router ID). Every RR prepends its own `CLUSTER_ID` when reflecting a route. If an RR sees its
  own `CLUSTER_ID` already in the list, it discards the route.

### Keeping the RR out of the data plane

RFC 4456 §10 forbids an RR from modifying `NEXT_HOP` when reflecting a route. So when `rr1`
reflects `pe1`'s route (`NEXT_HOP = 10.255.0.1`) to `pe3`, `pe3` still forwards data packets
directly toward `10.255.0.1` along the shortest IGP path — never through `rr1`. Operators reinforce
this by giving `rr1`'s links high IGP metrics (or placing `rr1` completely out of band) so a
control-plane server never carries transit traffic.

## The BGP best-path decision process

When a router receives multiple valid paths for the same prefix (reachable `NEXT_HOP`, loop-free
`AS_PATH`, passed import policy), it runs a deterministic tie-breaking waterfall (RFC 4271 §9.1
plus standard extensions) and stops at the **first** step where one path wins:

```mermaid
flowchart TD
  S0["0. Highest Weight (local, FRR/Cisco)"] --> S1["1. Highest LOCAL_PREF (AS-wide)"]
  S1 --> S2["2. Locally originated"]
  S2 --> S3["3. Shortest AS_PATH"]
  S3 --> S4["4. Lowest ORIGIN (i &lt; e &lt; ?)"]
  S4 --> S5["5. Lowest MED (same neighbor AS)"]
  S5 --> S6["6. eBGP over iBGP"]
  S6 --> S7["7. Lowest IGP cost to NEXT_HOP"]
  S7 --> S8["8. Multipath (ECMP) if tied"]
  S8 --> S9["9. Oldest eBGP / Router ID / Peer IP"]
```

| Step | Criterion | Winner | Scope & RFC |
|---|---|---|---|
| `0` | **Weight** | Highest (default `0` received, `32768` local) | Single router only (Cisco/FRR; not in RFC 4271 or SR Linux) |
| `1` | **`LOCAL_PREF`** | Highest (default `100`) | Entire local AS via iBGP; stripped on eBGP (RFC 4271 §5.1.5, §9.1.1) |
| `2` | **Locally originated** | Local (`network` / aggregate) over received | Local router |
| `3` | **`AS_PATH` length** | Shortest hop count (`AS_SET` counts as `1`) | Global (RFC 4271 §9.1.2.2(a)) |
| `4` | **BGP ORIGIN Path Attribute (`ORIGIN`)** | `IGP (i)` < `EGP (e)` < `Incomplete (?)` | Global (RFC 4271 §9.1.2.2(b)) |
| `5` | **Multi-Exit Discriminator (MED)** | Lowest (default compared only within **same** neighbor AS) | Between two adjacent ASes (RFC 4271 §5.1.4, §9.1.2.2(c)) |
| `6` | **Peer type** | eBGP over iBGP | Local router (RFC 4271 §9.1.2.2(d)) |
| `7` | **IGP cost to `NEXT_HOP`** | Lowest (hot-potato routing) | Local AS (RFC 4271 §9.1.2.2(e)) |
| `8` | **Multipath** | Install up to `N` tied paths in the Forwarding Information Base (FIB) | Local router (optional Equal-Cost Multi-Path (ECMP)) |
| `9` | **Tie-breakers** | Oldest eBGP path (RFC 5004), then lowest Router ID (or `ORIGINATOR_ID`, RFC 4456 §9), shortest `CLUSTER_LIST`, lowest peer IP | Local router (RFC 4271 §9.1.2.2(f–g)) |

### Worked example: two paths to 198.51.100.0/24

Suppose `edge2` in AS `65001` has two valid paths for `198.51.100.0/24`:

- **Path A (direct eBGP from `isp2`):** `LOCAL_PREF = 100`, `AS_PATH = 65200 65300` (len 2),
  `ORIGIN = i`, `MED = 0`, peer type `eBGP`.
- **Path B (iBGP from `edge1`):** `LOCAL_PREF = 200`, `AS_PATH = 65100 65300` (len 2),
  `ORIGIN = i`, `MED = 0`, peer type `iBGP`.

Walking the waterfall: Weight ties at `0` (Step 0). At Step 1 (`LOCAL_PREF`), `200 > 100`, so
**Path B wins immediately** — even though Path A is a direct eBGP exit (Step 6). If both had
`LOCAL_PREF = 100`, Steps 1–5 would tie and **Path A would win at Step 6** (`eBGP > iBGP`).

## Outbound vs inbound steering, MED, and multipath

- **Outbound steering (`LOCAL_PREF`):** Because `LOCAL_PREF` is Step 1 and travels to every router
  in your AS over iBGP, it is the primary tool for choosing which exit your network uses.
- **Inbound steering (`AS_PATH` prepending):** Because `LOCAL_PREF` is stripped on eBGP, you
  cannot set it on a remote network. To discourage inbound traffic on a backup link, you repeat
  your own ASN extra times in `AS_PATH` (prepending). It is a polite hint, not a command: any
  remote AS that prefers the backup path via `LOCAL_PREF` ignores the extra hops.
- **Hot-potato vs cold-potato (`MED`):** By default, Step 7 (lowest IGP cost to `NEXT_HOP`)
  implements **hot-potato routing** — hand traffic off to the neighbor AS at your nearest exit.
  **Multi-Exit Discriminator (MED)** at Step 5 implements **cold-potato routing** — carry traffic
  across your own backbone to enter the neighbor AS at the link *they* prefer. By RFC 4271
  §9.1.2.2(c), MED is compared **only between paths from the same neighboring AS**, because two
  different ASes may use unrelated scales. Enabling `always-compare-med` overrides that guard, but
  must be configured identically on every router in your AS or non-transitive preferences
  (`A > B > C > A`) can cause persistent route oscillations (RFC 3345 / RFC 4451).
- **BGP Multipath (ECMP):** Normally BGP installs only one winner. Multipath (Step 8) installs up
  to `maximum-paths` routes that tie all the way through Step 7. Standard BGP requires **identical**
  `AS_PATH` sequences, not just equal lengths; load-sharing across two different Internet Service Providers (ISPs) requires
  relaxing that rule (`multipath-relax` / `allow-multiple-as`). Even with multipath active in the
  FIB, a router still advertises only its **single** overall best
  path to BGP peers unless `ADD-PATH` is enabled.

## What goes wrong and how you see it

- **Routes stuck `inaccessible` / `invalid` on iBGP peers:** Missing `next-hop-self` on the border
  router (or external `/31` links absent from the IGP).
- **Route valid on `rr1`, missing on other Provider Edge (PE) routers:** The neighbors are plain iBGP peers instead of
  `route-reflector-client`, so split horizon blocks re-advertisement.
- **Unexpected transit traffic hitting the RR:** Either `next-hop-self` was forced on the RR, or
  the RR's IGP link metrics are too low.
- **Cross-AS MED ignored:** Two paths come from different neighbor ASNs and `always-compare-med`
  is off, so the router skips Step 5 and falls through to Router ID.

## Check your understanding

1. `pe1` learns `172.16.1.1/32` from `ce1` (`172.31.1.1`) over eBGP and sends it to `rr1` over iBGP
   without `next-hop-self`. Why does `rr1` refuse to select it as best?

   <details class="deeper"><summary>Answer</summary>

   `pe1` preserves `NEXT_HOP = 172.31.1.1` across iBGP (RFC 4271 §5.1.3). Because `172.31.1.0/31`
   is not in the IGP, `rr1` fails RFC 4271 §9.1.2.1 next-hop resolvability and marks the path
   inaccessible.

   </details>

2. A Route Reflector receives an iBGP route from a **non-client** peer. May it advertise that
   route to another non-client peer? What about to a client?

   <details class="deeper"><summary>Answer</summary>

   No to another non-client (that obeys normal iBGP split horizon); yes to all clients and eBGP
   peers (RFC 4456 §6).

   </details>

3. Why does `edge1` ignore `MED 50` from AS `65200` versus `MED 200` from AS `65100` by default?

   <details class="deeper"><summary>Answer</summary>

   RFC 4271 §9.1.2.2(c) restricts MED comparison to paths from the same neighboring AS, because
   different organizations can assign MED on incompatible scales.

   </details>

4. Two eBGP paths tie on `LOCAL_PREF`, `AS_PATH` length (`2`), `ORIGIN`, and `MED`, with paths
   `[65100, 65300]` and `[65200, 65300]`. Why does turning on `maximum-paths 2` alone fail to
   install both on FRR?

   <details class="deeper"><summary>Answer</summary>

   Standard BGP multipath requires identical `AS_PATH` sequences, not just equal lengths. Sharing
   across two different upstream ASes also requires `multipath-relax` (on SR Linux,
   `allow-multiple-as true`).

   </details>

## Where you'll see this

- `bgp-ibgp-route-reflection-loopback-nexthop`: loopback iBGP sessions and seeing `inaccessible` next hops.
- `bgp-ibgp-route-reflection-next-hop-self`: fixing reachability with `next-hop-self` and hitting iBGP split horizon.
- `bgp-ibgp-route-reflection-route-reflection`: turning on route reflection, inspecting `ORIGINATOR_ID` and `CLUSTER_LIST`, and verifying out-of-band forwarding.
- `bgp-best-path-decision-localpref`: `LOCAL_PREF` overriding `eBGP > iBGP` across an AS.
- `bgp-best-path-as-path-prepending`: outbound prepending and the `ORIGIN` tie-breaker.
- `bgp-best-path-med-comparison`: cross-AS `MED` and `always-compare-med`.
- `bgp-best-path-multipath-ecmp`: 2-way cross-AS Equal-Cost Multi-Path (ECMP).

# Multiprotocol BGP, Extended Next Hop, and convergence

Modern Border Gateway Protocol (BGP) does far more than carry Internet Protocol version 4 (IPv4)
routes on a 90-second timer. One BGP session can carry IPv6, Virtual Private Network (VPN) routes,
and even IPv4 routes over an IPv6-only core — while Bidirectional Forwarding Detection (BFD),
Advertisement of Multiple Paths (`ADD-PATH`), Graceful Restart, and timer tuning cut failover from minutes to sub-second. This
lesson covers both halves: **Multiprotocol BGP (MP-BGP)** and **BGP convergence**.

## Multiprotocol BGP (RFC 4760): carrying any address family

Original BGP-4 (Request for Comments (RFC) 4271) hard-coded IPv4 into the `UPDATE` packet: the
`NEXT_HOP` attribute is fixed at 4 bytes, and the Network Layer Reachability Information (NLRI)
and Withdrawn Routes fields hold only IPv4 prefixes.

**MP-BGP (RFC 4760)** extends BGP without changing its state machine or decision process, using
three wire elements:

1. **Multiprotocol Capability (Code `1`, RFC 5492):** Carried in `OPEN`, listing each supported
   **(Address Family Identifier (AFI), Subsequent Address Family Identifier (SAFI))** pair. Common
   pairs are `(1, 1)` for IPv4 unicast, `(2, 1)` for IPv6 unicast, `(1, 128)` for Multiprotocol
   Label Switching (MPLS) VPNv4, and `(25, 70)` for Ethernet Virtual Private Network (EVPN).
2. **`MP_REACH_NLRI` (Attribute Type `14`, optional non-transitive):** Replaces both `NEXT_HOP` and
   the IPv4 NLRI section. It carries `AFI`, `SAFI`, variable-length `Next Hop`, and the list of
   reachable prefixes for that family.
3. **`MP_UNREACH_NLRI` (Attribute Type `15`, optional non-transitive):** Replaces Withdrawn Routes
   for that `(AFI, SAFI)`.

```figure
type: header
title: MP_REACH_NLRI attribute value (RFC 4760 §3)
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, about: "Which network protocol the prefixes belong to (1 IPv4, 2 IPv6)"}
  - {name: Subsequent Address Family Identifier, short: SAFI, bits: 8, about: "Which kind of routes within that family (1 unicast)"}
  - {name: Next Hop Length, bits: 8, about: "Length in bytes of the next hop address"}
  - {name: Next Hop, bits: var, highlight: true, about: "Address of the router to forward to"}
  - {name: Reserved, bits: 8, value: 0, about: "Was the SNPA count; sent as zero and ignored"}
  - {name: Network Layer Reachability Information, short: NLRI, bits: var, about: "The prefixes announced for this family"}
```

Even on an IPv6-only router with zero IPv4 interfaces, `OPEN` still requires a 32-bit **BGP
Identifier** (router ID, RFC 6286), formatted as an unsigned 32-bit integer (typically written
like `10.255.0.1`).

### RFC 2545 IPv6 next hops and RFC 8950 Extended Next Hop

On a shared IPv6 link, **RFC 2545 §3** lets an External BGP (eBGP) speaker encode a **32-byte**
Next Hop inside `MP_REACH_NLRI`: the 16-byte global unicast address **plus** the 16-byte
link-local address (`fe80::...`). Free Range Routing (FRR) sends both and installs the link-local
address in its Forwarding Information Base (FIB); Nokia SR Linux sends only the 16-byte global
address on globally addressed peers.

Now ask: what if your backbone is **IPv6-only**, yet edge customers still speak IPv4? Instead of
assigning IPv4 `/31` subnets to every core link or wrapping packets in tunnels, **RFC 8950**
(obsoleting RFC 5549) adds **Extended Next Hop Encoding (Capability Code `5`)** in `OPEN`. Peers
advertise that `(NLRI AFI=1, SAFI=1)` may carry a `(Next Hop AFI=2)` IPv6 address inside
`MP_REACH_NLRI`.

```mermaid
flowchart TD
  PKT["IPv4 packet to 192.168.2.10"] --> FIB["IPv4 FIB entry:<br/>via IPv6 next hop"]
  FIB --> ND["IPv6 Neighbor Discovery<br/>resolves next hop to MAC"]
  ND --> WIRE["Plain Ethernet (0x0800) + IPv4<br/>(no tunnel header)"]
```

There is **zero encapsulation** on the wire. The router looks up the IPv4 destination in its IPv4
FIB, gets an IPv6 next hop, uses IPv6 Neighbor Discovery (ND) instead of Address Resolution
Protocol (ARP) to learn the neighbor's Media Access Control (MAC) address, and transmits an
ordinary Ethernet (`0x0800`) + IPv4 frame. When a transit router with no IPv4 interface address
must send an Internet Control Message Protocol (ICMP) Time Exceeded or Fragmentation Needed error,
it borrows an IPv4 loopback address as the ICMP source.

## Fast failure detection: BFD for BGP

Left to itself, BGP detects a silent failure (such as a dark fiber behind an optical switch where
physical carrier stays up) only when its Hold Timer expires — 90 seconds on SR Linux, 180 seconds
on FRR `traditional`. Tightening BGP's own Transmission Control Protocol (TCP) keepalives to
sub-second intervals overloads the routing daemon's Central Processing Unit (CPU) whenever BGP is
busy processing updates.

**BFD (RFC 5880 / RFC 5882)** decouples liveness from routing. A lightweight daemon sends tiny
User Datagram Protocol (UDP) port **3784** heartbeats (with Time to Live (TTL) = `255` on single
hops to block off-link spoofing). Detection time equals `receive-interval × detect-multiplier` —
with FRR's default `300 ms × 3`, BFD notices a dead peer in **`900 ms`** and immediately tells BGP
to tear down the session and withdraw routes.

## Route-Reflector path hiding and ADD-PATH (RFC 7911)

Standard BGP (RFC 4271) identifies every route in an `UPDATE` solely by its prefix. If a Route
Reflector (RR) sends a second `UPDATE` for `192.168.2.0/24` to a client, the client overwrites the
first path. Therefore an RR can advertise **only its single best path** to each client, hiding
every backup exit. If that exit fails, clients must wait for the RR to learn of the failure,
recompute best path, and flood a new `UPDATE` — and clients can never run Equal-Cost Multi-Path
(ECMP) across hidden exits.

**`ADD-PATH` (RFC 7911)** fixes path hiding by negotiating **Capability Code `69`** in `OPEN`
(advertising send, receive, or both per AFI/SAFI) and prepending a 4-byte **Path Identifier
(`Path-ID`)** to every NLRI on the wire:

```figure
type: header
title: One ADD-PATH NLRI entry (RFC 7911 §3)
fields:
  - {name: Path Identifier, bits: 32, highlight: true, about: "Number that tells apart several paths to the same prefix"}
  - {name: Length, bits: 8, about: "Prefix length in bits"}
  - {name: Prefix, bits: var, about: "The prefix itself, padded to a whole number of bytes"}
```

```mermaid
flowchart LR
  PE2["pe2 (.2)"] -->|"192.168.2.0/24"| RR["rr1 (ADD-PATH tx)"]
  PE3["pe3 (.3)"] -->|"192.168.2.0/24"| RR
  RR -->|"Path-ID 1: NH=.2<br/>Path-ID 2: NH=.3"| PE1["pe1 (ADD-PATH rx)<br/>2-way ECMP"]
```

Because `(Path-ID 1, 192.168.2.0/24)` and `(Path-ID 2, 192.168.2.0/24)` have distinct keys, `pe1`
keeps both paths in `Adj-RIB-In`, installs both in its FIB for ECMP (or pre-programs a backup next
hop for Prefix Independent Convergence (PIC) Edge), and fails over locally the instant one exit
disappears.

## Graceful Restart (RFC 4724) and Minimum Route Advertisement Interval (MRAI)

**Graceful Restart (GR, RFC 4724)** solves planned control-plane restarts (such as a software
upgrade on a router whose hardware forwarding plane keeps forwarding packets). In `OPEN`, peers
negotiate **Capability Code `64`** carrying a 12-bit **`Restart Time`** and a per-AFI/SAFI
**Forwarding State (`F`) bit** indicating whether the forwarding table survived the restart.

When the restarting router's TCP session drops, a **helper** neighbor does **not** flush its
routes immediately. Instead, it marks them **`stale`** and keeps forwarding for up to `Restart
Time` seconds. Once BGP reconnects, the restarting router re-sends its table and finishes with an
empty `UPDATE` — the **End-of-RIB (EoR)** marker — signalling the helper to delete any stale route
that was not refreshed.

Notice the tension with BFD: BFD tears down sessions in under a second, while GR wants to keep
forwarding across a control-plane restart. **RFC 5882 §4.3** resolves this with BFD's **Control
Plane Independent (`C`) bit**: if BFD runs in hardware (`C = 1`) and stays `Up` while BGP TCP
drops, the neighbor knows the data plane is alive and honors Graceful Restart; if BFD goes `Down`,
the fiber is actually broken and the neighbor flushes routes immediately.

**Minimum Route Advertisement Interval (MRAI, RFC 4271 §9.2.1.1)** paces how frequently a router
sends updates for the same prefix to a peer. RFC 4271 §10 suggested `30` seconds for eBGP to
dampen churn, which is far too slow on modern networks. Modern routers use `0` to `5` seconds (FRR
defaults to `0` s; SR Linux defaults to `5` s) — enough to batch simultaneous changes into one TCP
segment without stalling failover.

## Route Flap Damping (RFC 2439 and RFC 7196)

A flapping optic at one edge can trigger waves of BGP updates worldwide. **Route Flap Damping
(RFD, RFC 2439)** tracks an exponentially decaying penalty per `(prefix, peer)`:

- Each withdrawal adds a fixed penalty (typically **`+1000`**).
- While the route is stable, the penalty halves every **`half-life`** minutes (default `15` min).
- Crossing the **`suppress`** threshold (classic default `2000`) marks the route suppressed (`d`)
  and withdraws it from `Loc-RIB`.
- Once the penalty decays below the **`reuse`** threshold (default `750`), the route is restored.
- A **`max-suppress-time`** (default `60` min) caps the penalty at
  `reuse × 2^(max_suppress / half_life)` — for `750`, `15`, and `60`, that cap is
  `750 × 2^4 = 12,000`.

**Why legacy defaults backfired (RFC 7196):** During a single real link failure, normal BGP **path
exploration** (trying backup paths before converging) can generate 3–4 transient updates in a few
seconds, pushing a healthy prefix past `2000` and blackholing it for up to an hour. Following
Réseaux IP Européens (RIPE) studies (`ripe-378`, `ripe-580`), **RFC 7196** recommends keeping RFD **off** on Default-Free Zone
(DFZ) transit peers, or raising the suppress threshold to **`6000`** so only genuine continuous
flapping is penalized.

## What goes wrong and how you see it

- **IPv4 packets dropped on an IPv6-only SR Linux link:** RFC 8950 advertised the IPv4 route, but
  SR Linux requires `ipv4 unnumbered` on the IPv6-only subinterface to accept incoming IPv4 packets.
- **GR stuck in `HELPER_ONLY`:** One side enabled Graceful Restart while the other left it off,
  so only one direction is protected.
- **Hidden backup paths on an RR client:** `Received Paths: 1` on a client even though two exit
  Provider Edge (PE) routers advertise the prefix to the RR — `ADD-PATH` is not negotiated.
- **Healthy prefix blackholed after a single outage:** Legacy RFD (`suppress 2000`) damped path
  exploration; check `dampened-paths`.

## Check your understanding

1. Under RFC 8950, when `r1` forwards an IPv4 packet to `r2` across an IPv6-only transit link,
   what headers appear on the Ethernet wire?

   <details class="deeper"><summary>Answer</summary>

   A plain Ethernet header (`EtherType 0x0800`) followed by the original IPv4 header and payload —
   no IPv6 header and no tunnel encapsulation. IPv6 is used only in the control plane (BGP) and
   Neighbor Discovery (to resolve `r2`'s MAC address).

   </details>

2. Why can't a standard Route Reflector without `ADD-PATH` send two paths for `192.168.2.0/24` to
   a client?

   <details class="deeper"><summary>Answer</summary>

   Standard RFC 4271 BGP keys routes solely by prefix, so a second `UPDATE` for the same prefix
   overwrites the first. `ADD-PATH` (RFC 7911) adds a 4-byte `Path-ID` so multiple paths coexist.

   </details>

3. A prefix with RFD parameters `(half-life 15 min, reuse 750, suppress 2000, max-suppress 60 min)`
   flaps three times in ten seconds, reaching penalty `3000`. Roughly how many quiet minutes pass
   before it is restored?

   <details class="deeper"><summary>Answer</summary>

   About 30 minutes: after 15 quiet minutes the penalty halves from `3000` to `1500` (still above
   `750`); after another 15 minutes it reaches `750` and is reused.

   </details>

4. During a router's BGP software restart, what tells its Graceful Restart helper that all live
   routes have been re-sent and any remaining `stale` routes may now be purged?

   <details class="deeper"><summary>Answer</summary>

   The **End-of-RIB (EoR)** marker — an empty BGP `UPDATE` sent once the restarting router finishes
   advertising its table for that address family.

   </details>

## Where you'll see this

- `bgp-ipv6-mpbgp-mpbgp-ipv6`: bringing up native IPv6 unicast MP-BGP (`AFI=2, SAFI=1`).
- `bgp-ipv6-mpbgp-extended-nexthop`: comparing RFC 2545 next hops and enabling RFC 8950 Capability 5.
- `bgp-ipv6-mpbgp-ipv4-over-ipv6-core`: unencapsulated IPv4 forwarding and loopback-sourced ICMP across an IPv6-only core.
- `bgp-convergence-bfd`: cutting failure detection from 180 s to 900 ms with BFD.
- `bgp-convergence-add-path`: eliminating RR path hiding with RFC 7911 `ADD-PATH` and 2-way iBGP ECMP.
- `bgp-convergence-graceful-restart-mrai`: bilateral Graceful Restart (`Capability 64`) and 1-second MRAI.
- `bgp-convergence-route-flap-damping`: configuring RFC 2439 RFD and evaluating RFC 7196 thresholds.

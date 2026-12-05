# Forwarding, route lookup and BFD

Every router on the Internet does the same core job billions of times a second: receive a frame, look up the destination Internet Protocol (IP) address, and send the packet one hop closer. When a link or neighbor fails, the router must notice quickly and switch to a backup before users feel an outage. This lesson explains the forwarding pipeline, how routers build and search their routing tables, and how Bidirectional Forwarding Detection (BFD) spots silent failures in milliseconds.

## Hop-by-hop forwarding: what changes and what stays

Ethernet switches forward frames using flat 48-bit Media Access Control (MAC) addresses that carry no geography. That works inside one Local Area Network (LAN), not across millions of networks. IP separates end-to-end delivery from single-link delivery: the **IP header** names the original sender and final destination from start to finish, while the **Ethernet header** is stripped and rebuilt for each individual link.

Think of a letter mailed across a country. The postal address on the envelope never changes, while each sorting depot loads the letter into a different local van. At every router along the path, the forwarding pipeline follows the same steps (Request for Comments (RFC) 791 §3.1, RFC 1812 §5.2):

1. **Receive and validate:** strip the incoming Ethernet header, verify the Ethernet frame check sequence, and check the IPv4 header checksum and total length.
2. **Decrement Time to Live (TTL):** subtract `1` from the 8-bit TTL field. If TTL reaches `0`, drop the packet and send an Internet Control Message Protocol (ICMP) Time Exceeded message back to the source. This stops routing loops from circulating packets forever and is how `traceroute` discovers each hop.
3. **Update the IPv4 header checksum:** changing TTL changes the header, so the router updates the 16-bit checksum incrementally (RFC 1624) without re-reading every byte. IPv6 removes the header checksum altogether.
4. **Look up the destination IP:** search the forwarding table for the best matching prefix to find the outgoing interface and next-hop IP address.
5. **Resolve the next-hop MAC and transmit:** find the next hop's MAC address in the Address Resolution Protocol (ARP) cache (IPv4, RFC 826) or Neighbor Discovery (ND) cache (IPv6, RFC 4861), write a fresh Ethernet header (source MAC = router's egress port, destination MAC = next hop's MAC), and transmit.

```mermaid
flowchart TD
  A["Frame arrives on ingress port"] --> B["Strip Ethernet header,<br/>verify IPv4 checksum"]
  B --> C["Decrement TTL by 1"]
  C --> D{"TTL == 0?"}
  D -->|yes| E["Drop + send ICMP<br/>Time Exceeded"]
  D -->|no| F["Update IPv4 checksum,<br/>lookup dst IP in forwarding table"]
  F --> G["Resolve next-hop MAC<br/>via ARP / ND cache"]
  G --> H["Write new Ethernet header<br/>and transmit"]
```

```figure
type: header
title: IPv4 header (RFC 791 §3.1), the fields a router reads and changes
fields:
  - {name: Version, bits: 4, value: 4, about: "IP version number"}
  - {name: IHL, bits: 4, about: "Internet Header Length: header size in 32-bit words (5 = 20 bytes)"}
  - {name: DSCP, bits: 6, about: "Differentiated Services Code Point: the packet's traffic class"}
  - {name: ECN, bits: 2, about: "Explicit Congestion Notification: lets routers signal congestion without dropping"}
  - {name: Total Length, short: Total Len, bits: 16, about: "Size of the whole packet in bytes, header included"}
  - {name: Identification, short: ID, bits: 16, about: "Same value on every fragment of one packet"}
  - {name: Reserved, short: Rsv, bits: 1, about: "Must be 0"}
  - {name: DF, bits: 1, about: "Don't Fragment: routers must not fragment this packet"}
  - {name: MF, bits: 1, about: "More Fragments: more fragments of this packet follow"}
  - {name: Fragment Offset, short: Frag Offset, bits: 13, about: "Where this fragment starts in the original packet, in 8-byte units"}
  - {name: Time to Live, short: TTL, bits: 8, highlight: true, about: "Each router subtracts 1; at 0 the packet is dropped"}
  - {name: Protocol, bits: 8, about: "What follows the header (1 ICMP, 6 TCP, 17 UDP)"}
  - {name: Header Checksum, short: Checksum, bits: 16, highlight: true, about: "Detects corruption of the header; each router recomputes it after changing TTL"}
  - {name: Source Address, short: Source IP, bits: 32, about: "Sender's IPv4 address"}
  - {name: Destination Address, short: Dest IP, bits: 32, about: "Receiver's IPv4 address; the field routers look up"}
  - {name: Options, bits: var, about: "Rarely used extras, padded to a 32-bit boundary (only when IHL is above 5)"}
```

## RIB versus FIB: planning office versus signpost

Inside a router, learning routes and forwarding packets are separated into two distinct tables:

- The **Routing Information Base (RIB)** lives in the control plane. It collects *every* candidate route from connected interfaces, static configuration, Open Shortest Path First (OSPF), Intermediate System to Intermediate System (IS-IS), and the Border Gateway Protocol (BGP). It keeps inactive backups, administrative scores, metrics, and recursive next hops.
- The **Forwarding Information Base (FIB)** lives in the data plane (often in specialized forwarding hardware or the operating system kernel). It holds *only* the winning, fully resolved entries—flattened to an outgoing interface and a next-hop MAC—so every packet is forwarded in a single fast lookup.

Think of the RIB as a transit planner's full binder of every bus, train, and detour, and the FIB as the painted signpost at the junction showing only the single fastest way out. When a primary link fails, the control plane consults the RIB, promotes a backup, and updates the FIB.

## Route selection: LPM, distance, and metric

When a packet arrives, several routes in the FIB may cover its destination address. RFC 1812 §5.2.4 defines a strict three-step decision order.

1. **Longest-Prefix Match (LPM) always wins first.** Under Classless Inter-Domain Routing (CIDR, RFC 4632), prefixes can nest inside larger summaries. A `/32` matches 32 bits of the destination; a `/24` matches 24 bits; the default route `0.0.0.0/0` matches 0 bits. The most specific prefix wins, regardless of which protocol learned it or what its administrative score is.
2. **Administrative Distance (AD) or route preference breaks ties on the exact same prefix.** If two *different* sources advertise the exact same prefix and length (for example, a static route and OSPF both offer `192.168.2.0/24`), their metrics cannot be compared. Each source has a local trustworthiness rank; the lowest number wins.
3. **Metric breaks ties within the same source.** If one protocol offers two paths to the exact same prefix, the lower protocol metric wins. If both distance and metric tie, the router can install both paths in the FIB for Equal-Cost Multi-Path (ECMP) load-sharing.

### Worked example: three routes for one destination

Suppose a router's FIB holds these four entries and a packet arrives for `192.168.2.10`:

| Prefix | Source | Distance / Preference | Next hop | Matches `192.168.2.10`? |
|---|---|---|---|---|
| `0.0.0.0/0` | static | 1 | `10.0.1.1` | Yes (0 bits) |
| `192.168.0.0/16` | OSPF | 110 | `10.0.1.1` | Yes (16 bits) |
| `192.168.2.0/24` | static | 1 | `10.0.1.1` | Yes (24 bits) |
| `192.168.2.10/32` | static | 200 | `10.0.2.1` | Yes (32 bits) — **wins** |

Even though `192.168.2.10/32` has a terrible administrative score (`200`), it matches all 32 bits of the destination. LPM picks it immediately without ever comparing `200` against `1`. Distance only matters when two entries have the **exact same** prefix and mask—which is how a **floating static route** works: give a backup static route for `192.168.2.0/24` a worse distance (such as `50` or `200`) than the primary route, and it waits quietly in the RIB until the primary disappears.

## Recursive next hops and ECMP

In large networks, pointing thousands of service prefixes at a physical link address ties every route to one cable. Instead, routers point service routes at a remote router's **loopback address** (a virtual `/32` interface that stays up as long as any path to that router exists). Because the loopback is not directly connected, the RIB performs **recursive next-hop resolution**:

1. Look up service route `10.44.0.0/24` → next hop is `10.255.0.4` (not directly connected).
2. Look up `10.255.0.4/32` in the RIB → next hop is `10.0.1.1` (directly connected on link `r1–r2`).
3. Flatten the result into the FIB: `10.44.0.0/24` exits toward `10.0.1.1`.

Recursion happens once in the control plane, never per packet. If the route to `10.255.0.4/32` later moves to a backup link—or gains a second equal-cost path—the RIB automatically re-resolves every dependent route. If the resolving route disappears, the recursive route becomes **unresolved** and is removed from the FIB. Routers cap recursion depth (often at 2) to prevent circular resolution loops where route A points to B and B points back to A.

When a prefix resolves to multiple equal-cost paths, the router uses **Equal-Cost Multi-Path (ECMP)** forwarding. Rather than alternating individual packets round-robin—which delivers Transmission Control Protocol (TCP) segments out of order, triggering duplicate acknowledgements and halving throughput—routers use **per-flow hashing** (RFC 2991 §4). The router hashes the packet's flow fields (source IP, destination IP, and ideally protocol plus source and destination ports—a 5-tuple) modulo the number of next hops. Every packet in one flow takes the same link, while many flows spread evenly across all links.

## Fast failure detection: why BFD exists

When a cable is unplugged directly from a router, the interface loses carrier and the router withdraws routes immediately. In real networks, however, routers often connect across Ethernet switches, optical transponders, or carrier circuits. If the remote router freezes or a fiber breaks on the far side of a switch, the local Ethernet link stays **up**.

Static routes have no keepalive mechanism at all, so they blackhole traffic forever. Dynamic routing protocols have hellos, but their defaults are slow—OSPF waits 40 seconds by default, and BGP waits 90 to 180 seconds—because running millisecond timers inside every routing daemon wastes processor time and risks control-plane instability.

**Bidirectional Forwarding Detection (BFD)** (RFC 5880) decouples liveness detection from routing. One lightweight heartbeat watches the forwarding path in milliseconds and notifies every subscribed client (static routes, OSPF, IS-IS, BGP, Virtual Router Redundancy Protocol (VRRP)) the instant the path fails.

## Inside BFD: packet format, state machine, and timers

Single-hop BFD for IPv4 and IPv6 (RFC 5881) runs over User Datagram Protocol (UDP) destination port **3784**, with a source port in the dynamic range `49152–65535`. Every single-hop BFD Control packet MUST be sent with `TTL = 255` (IPv4) or `Hop Limit = 255` (IPv6), and receivers drop any packet whose TTL is not `255`—the Generalized TTL Security Mechanism (GTSM)—so an off-link attacker cannot spoof a BFD teardown.

A BFD Control packet is a fixed 24-byte header (RFC 5880 §4.1):

```figure
type: header
title: BFD Control packet (RFC 5880 §4.1)
fields:
  - {name: Version, short: Vers, bits: 3, value: 1, about: "BFD version"}
  - {name: Diagnostic, short: Diag, bits: 5, highlight: true, about: "Why the session last left Up"}
  - {name: State, short: Sta, bits: 2, highlight: true, about: "Session state: 0 AdminDown, 1 Down, 2 Init, 3 Up"}
  - {name: P, bits: 1, about: "Poll: sender asks for a reply carrying Final"}
  - {name: F, bits: 1, about: "Final: reply to a Poll"}
  - {name: C, bits: 1, about: "Control Plane Independent: BFD keeps running if the control plane restarts"}
  - {name: A, bits: 1, about: "Authentication Present: an auth section follows"}
  - {name: D, bits: 1, about: "Demand mode: sender relies on demand mode instead of periodic packets"}
  - {name: M, bits: 1, about: "Multipoint: reserved for point-to-multipoint BFD, must be 0"}
  - {name: Detect Mult, bits: 8, about: "Detection Multiplier: missed packets tolerated before declaring the session down"}
  - {name: Length, bits: 8, about: "Length of the whole BFD packet in bytes (24 with no authentication)"}
  - {name: My Discriminator, short: My Disc, bits: 32, about: "Sender's non-zero session ID"}
  - {name: Your Discriminator, short: Your Disc, bits: 32, about: "Session ID learned from the peer (0 until heard)"}
  - {name: Desired Min TX Interval, short: Min TX, bits: 32, about: "Fastest rate the sender wants to transmit, in microseconds"}
  - {name: Required Min RX Interval, short: Min RX, bits: 32, about: "Fastest rate the sender can receive, in microseconds"}
  - {name: Required Min Echo RX Interval, short: Echo RX, bits: 32, about: "Fastest echo rate the sender supports (0 = no echo)"}
```

| Field | Size | Purpose |
|---|---|---|
| `Vers` / `Diag` | 3 + 5 bits | Version (`1`) and diagnostic code for the last state change (`1` = Control Detection Time Expired, `3` = Neighbor Signaled Session Down, `7` = AdminDown) |
| `Sta` | 2 bits | Session state: `0` = AdminDown, `1` = Down, `2` = Init, `3` = Up |
| Flags (`P`, `F`, `C`, `A`, `D`, `M`) | 6 bits | `P` = Poll (requesting parameter change), `F` = Final (acknowledging Poll), `C` = Control Plane Independent, `A` = Auth, `D` = Demand, `M` = Multipoint |
| `Detect Mult` | 8 bits | Number of consecutive missed packets before declaring the peer dead |
| `My Discriminator` | 32 bits | Non-zero local session ID chosen by the sender |
| `Your Discriminator` | 32 bits | Echo of the peer's discriminator (`0` if not yet learned) |
| `Desired Min TX Interval` | 32 bits | Fastest interval (in microseconds) the sender wishes to transmit |
| `Required Min RX Interval` | 32 bits | Fastest interval (in microseconds) the sender can receive |
| `Required Min Echo RX Interval` | 32 bits | Fastest Echo interval (in microseconds) the sender can loop (`0` = Echo unsupported) |

### The three-way handshake

To ensure a broken one-way fiber never brings a session up on one side, BFD runs a four-state machine (RFC 5880 §6.2):

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Receive Down from peer
  Down --> Up: Receive Init from peer
  Init --> Up: Receive Init or Up from peer
  Up --> Down: Detect timer expires or receive Down/AdminDown
```

Both peers begin in **Down** (`Your Discriminator = 0`). When router B hears A's `Down`, B records A's discriminator and moves to **Init**. When A hears B's `Init` echoing A's discriminator, A knows both directions work and moves to **Up**. When B hears A's `Up`, B moves to **Up**. **AdminDown** signals a planned shutdown so the peer knows the teardown was intentional.

### Asymmetric timer negotiation and jitter

Unlike OSPF, BFD timers do not need to match. Each direction runs at the speed of the slower router (RFC 5880 §6.8.3–§6.8.4):

- Router A's actual send interval = `max(A Desired Min TX, B Required Min RX)`.
- Router B's detection time for A = `A Detect Mult × A actual send interval`.

Notice that each router uses the **remote** router's `Detect Mult` to compute how long it waits before declaring that remote peer dead. For example, if router A advertises `TX = 100 ms, RX = 100 ms, Mult = 3` and router B advertises `TX = 300 ms, RX = 200 ms, Mult = 4`, then A sends every `max(100, 200) = 200 ms` (so B detects A dead in `3 × 200 = 600 ms`), while B sends every `max(300, 100) = 300 ms` (so A detects B dead in `4 × 300 = 1,200 ms`).

To change timers without dropping an `Up` session, a router sets the **Poll (`P`)** bit; the peer replies with **Final (`F`)** and both switch seamlessly. To prevent hundreds of sessions from synchronizing and spiking the processor, RFC 5880 §6.8.7 subtracts a random 0–25% jitter from every transmit interval (or 0–10% when `Detect Mult = 1`).

### Asynchronous mode versus Echo mode

In **Asynchronous mode**, both peers exchange Control packets on UDP `3784` through their BFD daemons. In **Echo mode** (RFC 5880 §3.2, RFC 5881 §4), a router also sends fast UDP `3785` packets addressed to *its own* IP address with the neighbor's MAC address. The neighbor's forwarding plane loops the packet straight back without touching its BFD daemon, testing the data plane directly at high speed while Control packets on UDP `3784` keep the session alive at a slower rate. Echo mode works only on single-hop links.

## What goes wrong and how you'd see it

- **Unresolved recursive next hop:** a static route appears in the running configuration, yet packets drop with Destination Net Unreachable. Checking the RIB or next-hop tracking table shows the recursive gateway is `unresolved`.
- **Silent blackhole on a static route:** a transit router freezes behind a switch while the local Ethernet interface stays `Up`. Without BFD, the primary static route remains in the FIB and the floating backup never activates.
- **L3-only ECMP imbalance:** two servers open dozens of parallel TCP flows between the same IP pair, yet one link sits idle because the router hashes only source and destination IP instead of the 5-tuple.
- **Over-aggressive BFD timers:** setting 10 ms intervals on a software router causes brief processor pauses to trigger false `Control Detection Time Expired` flaps, destabilizing every routing protocol subscribed to BFD.

## Check your understanding

1. A router has `10.20.0.0/16` (static, distance 1) and `10.20.5.0/24` (OSPF, distance 110). Which route does a packet to `10.20.5.9` take, and why?

   <details class="deeper"><summary>Answer</summary>

   `10.20.5.0/24` via OSPF. Longest-prefix match (`/24` vs `/16`) is always evaluated before administrative distance. Distance only breaks ties between routes for the exact same prefix and length.

   </details>

2. Why do routers flatten recursive next hops in the control plane (RIB) instead of resolving them in the data plane (FIB) for each packet?

   <details class="deeper"><summary>Answer</summary>

   Flattening in the RIB keeps data-plane forwarding to a single fast lookup per packet at line rate. If the underlying loopback route moves, the control plane updates the flattened FIB pointer once for all dependent routes.

   </details>

3. Router A configures BFD with `TX = 100 ms, RX = 100 ms, Mult = 3`. Router B configures `TX = 250 ms, RX = 200 ms, Mult = 5`. How often does B send packets to A, and how long does A wait before declaring B dead?

   <details class="deeper"><summary>Answer</summary>

   B sends at `max(B TX 250 ms, A RX 100 ms) = 250 ms`. A uses B's multiplier (`5`), so A detects B dead in `5 × 250 ms = 1,250 ms`.

   </details>

4. Why does single-hop BFD require `TTL = 255` on every Control packet?

   <details class="deeper"><summary>Answer</summary>

   Each router hop decrements TTL by 1, so only a directly attached neighbor can deliver a packet with TTL still equal to 255. That prevents remote attackers multiple hops away from forging BFD packets to tear down a session.

   </details>

## Where you'll see this

- `routing-static`: RIB vs FIB, ARP vs ND, longest-prefix match, recursive next hops, floating statics and ECMP.
- `routing-bfd`: BFD three-way handshake, asymmetric timers, static-route failover and Echo mode.
- `routing-route-selection`: administrative distance and vendor defaults across SR Linux and FRR.
- `routing-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.

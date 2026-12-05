# PIM sparse mode, RPF and source-specific multicast

The Internet Group Management Protocol (IGMP) and Multicast Listener Discovery (MLD) only tell a
router that a host on its directly attached Local Area Network (LAN) wants a group. Moving packets
across a multi-hop network of routers is the job of **Protocol Independent Multicast — Sparse Mode
(PIM-SM)** (Request for Comments (RFC) 7761).

This lesson explains why multicast routing cannot use ordinary destination lookups, how Reverse Path
Forwarding (RPF) breaks loops, how PIM-SM builds shared and shortest-path trees through a Rendezvous
Point (RP), and how Source-Specific Multicast (SSM) strips away the RP when receivers already know
their source.

## Why multicast needs Reverse Path Forwarding (RPF)

A unicast router looks up a packet's *destination* address and forwards one copy out of one interface.
A multicast router cannot do that: the destination is a group address shared by receivers scattered
across the topology, and a single incoming packet may be replicated out of several outgoing interfaces
at once.

In any network with redundant links (a ring or triangle), uncontrolled replication is catastrophic. One
packet replicated around a loop doubles on every pass until every link saturates. Unicast routing
avoids loops because every router agrees on the shortest path *toward the destination*; multicast
avoids loops by agreeing on the shortest path **back toward the source**.

That rule is the **Reverse Path Forwarding (RPF) check** (RFC 7761 §4.2):

1. Look up the packet's **source Internet Protocol (IP) address** (or the RP's address, on a shared tree) in the unicast
   Routing Information Base (RIB) — or a dedicated Multicast Routing Information Base (MRIB) if one is
   configured.
2. Identify the outgoing interface that unicast routing would use to reach that address. This is the
   **RPF interface**, and the next-hop router on it is the **RPF neighbor**.
3. **Data plane:** Accept a multicast packet *only* if it arrived on the RPF interface. If it arrived on
   any other interface, silently drop it.
4. **Control plane:** Send PIM Join and Prune messages *only* out of the RPF interface, toward the RPF
   neighbor.

```mermaid
flowchart TD
  P["Multicast packet from source S arrives on interface X"] --> L["Look up S in unicast RIB:<br/>best path uses interface Y"]
  L --> C{"Does X == Y?"}
  C -->|Yes| F["RPF pass:<br/>replicate to every interface in OIL"]
  C -->|No| D["RPF fail:<br/>drop packet silently"]
```

This is why PIM is called **protocol independent**: it runs no link-state database and no shortest-path
algorithm of its own. Whether your unicast routes come from Open Shortest Path First (OSPF),
Intermediate System to Intermediate System (IS-IS), Border Gateway Protocol (BGP), or static routes,
PIM borrows them. The catch is equally sharp: if the unicast best path to a source points out of an
interface that does **not** run PIM, the RPF neighbor lookup fails and PIM cannot build a tree along
that path — even though unicast pings work fine.

## PIMv2 on the wire: header, messages and roles

PIM version 2 runs directly over Internet Protocol (IP) using **protocol number 103** (no Transmission
Control Protocol (TCP) or User Datagram Protocol (UDP) header). Link-local control messages are sent to
the `ALL-PIM-ROUTERS` multicast address: `224.0.0.13` in IPv4 and `ff02::d` in IPv6, with Time to Live
(TTL) / Hop Limit `1`.

```figure
type: header
title: "PIMv2 common header (RFC 7761 §4.9)"
fields:
  - {name: "PIM Version", short: "Ver", bits: 4, value: 2, about: "Always 2 for PIMv2"}
  - {name: "Type", bits: 4, highlight: true, about: "Message type: 0 Hello, 1 Register, 2 Register-Stop, 3 Join/Prune, 4 Bootstrap, 5 Assert, 8 C-RP-Adv"}
  - {name: "Reserved", bits: 8, value: 0, about: "Set to 0 on transmission, ignored on receipt"}
  - {name: "Checksum", bits: 16, about: "16-bit one's complement checksum over the PIM message (first 8 bytes only for Register)"}
```

Every PIMv2 packet starts with a 4-byte common header (4-bit version `2`, 4-bit message type, 8-bit
reserved, 16-bit checksum). The message types used in PIM-SM (RFC 7761 §4.9.1) are:

| Type | Message | Destination | Purpose |
|---|---|---|---|
| `0` | **Hello** | `224.0.0.13` / `ff02::d` | Discover PIM neighbors every `30 s` (Holdtime `105 s`), elect Designated Router (DR) |
| `1` | **Register** | Unicast to RP | First-Hop Router (FHR) encapsulates native multicast packets from a local source to the RP |
| `2` | **Register-Stop** | Unicast to FHR | RP tells the FHR to stop encapsulating packets for `(S,G)` |
| `3` | **Join/Prune** | `224.0.0.13` / `ff02::d` | Build, refresh (every `60 s`, Holdtime `210 s`), or tear down `(*,G)` and `(S,G)` branches |
| `4` | **Bootstrap** | `224.0.0.13` / `ff02::d` | Flood the dynamic RP-set from the Bootstrap Router (BSR) (RFC 5059) |
| `5` | **Assert** | `224.0.0.13` / `ff02::d` | Elect one forwarder when two routers on a multi-access LAN both transmit the same stream |
| `8` | **Candidate-RP-Adv** | Unicast to BSR | Candidate RP advertises its group ranges to the BSR (RFC 5059) |

### Router roles on a LAN: DR and Assert

When two PIM routers sit on the same LAN, they must not both register a local source or both forward
duplicate streams to local receivers:

- **Designated Router (DR):** Elected via PIM Hellos (highest **DR Priority**, default `1`; highest IP
  address breaks ties, RFC 7761 §4.3.2). On a source LAN, only the DR sends Register messages to the RP.
  On a receiver LAN, only the DR sends PIM Joins upstream on behalf of local IGMP/MLD receivers.
- **Assert:** If two routers somehow forward the same `(S,G)` onto a shared LAN, both see the
  duplicate and send a **PIM Assert** (type `5`) carrying their unicast administrative distance and
  metric back to the source. The router with the better administrative distance, then lower metric,
  then highest IP address wins; the loser prunes that interface (RFC 7761 §4.6).

## Any-Source Multicast (ASM): the shared tree and registration

In **Any-Source Multicast (ASM)**, a receiver asks only for a group `G` — it does not know which
sources exist or where they are. PIM-SM solves discovery with a **Rendezvous Point (RP)**: a router
address that every router in the domain agrees serves group `G`.

The tree forms in two independent halves that meet at the RP:

1. **Receiver side — building the shared tree `(*,G)`:** When the **Last-Hop Router (LHR)** hears an
   IGMP/MLD report for group `G`, it looks up the RP for `G`, finds its RPF interface toward the RP, and
   sends a PIM **Join `(*,G)`** upstream. In the Join/Prune packet, a `(*,G)` entry encodes the RP's IP
   address with three flags set: **S** (Sparse), **W** (Wildcard), and **R** (RPT-bit), written `(SWR)`
   in packet captures. Each router along the path adds the downstream interface to its **Outgoing
   Interface List (OIL)** for `(*,G)` and forwards the Join toward the RP. The resulting tree rooted at
   the RP is the **Rendezvous Point Tree (RPT)**, or **shared tree**.
2. **Source side — Register and Register-Stop:** When a source `S` begins transmitting to `G`, the
   **First-Hop Router (FHR)** encapsulates each native multicast packet inside a unicast **PIM Register**
   (type `1`) addressed to the RP (RFC 7761 §4.4).
   - If the RP has **no** receivers for `G`, it immediately replies with a **Register-Stop** (type `2`).
     The FHR starts its **Register-Suppression Timer** (`60 s` default) and stops encapsulating. Five
     seconds before that timer expires (`Register_Probe_Time = 5 s`), the FHR sends a **Null-Register**
     (a Register packet with no inner data payload) to ask if receivers have appeared.
   - If the RP **does** have `(*,G)` receivers, it decapsulates the Register packets and forwards them
     down the shared tree. At the same time, the RP sends a native **PIM Join `(S,G)`** toward `S` so it
     can pull native multicast without unicast encapsulation overhead. Once native packets arrive at the
     RP on `(S,G)`, the RP sends a **Register-Stop** to the FHR.

```mermaid
sequenceDiagram
  participant LHR as Last-Hop Router
  participant RP as Rendezvous Point
  participant FHR as First-Hop Router
  LHR->>RP: Join (*,G) [SWR]
  FHR->>RP: Register (unicast-wrapped data)
  RP->>LHR: native multicast down (*,G)
  RP->>FHR: Join (S,G) [S]
  FHR->>RP: native multicast on (S,G)
  RP->>FHR: Register-Stop
```

## Shortest-Path Tree (SPT) switchover and `(S,G,rpt)` prunes

Routing every stream through the RP is often a detour and concentrates traffic at one router. As soon as
the LHR receives the first multicast packet down the shared tree, it learns the source's IP address `S`
from the packet header. If its local policy (`SwitchToSptDesired`, RFC 7761 §4.2.1 — immediately on the
first packet in Free Range Routing (FRR) and most modern routers) says to switch, it moves to a
**Shortest-Path Tree (SPT)** directly to `S`:

1. **Join `(S,G)` toward `S`:** The LHR looks up its RPF interface toward `S` and sends a PIM Join
   `(S,G)` (flag `S` only) hop by hop to the FHR.
2. **Brief overlap:** For a moment, packets arrive on both the shared tree (from the RP) and the new
   SPT (directly from the source). Once packets arrive on the SPT's incoming interface, the LHR sets the
   **SPT-bit (`T` flag)** on its `(S,G)` entry.
3. **Prune `(S,G,rpt)` toward the RP:** To stop duplicate traffic flowing down the shared tree, the LHR
   sends a special **Prune `(S,G,rpt)`** (flags `SR`) toward the RP inside its Join/Prune message while
   *keeping* `(*,G)` joined. That tells the RP: "keep sending me any *other* sources for group `G`, but
   stop sending me `S`." If no other receivers remain on the shared tree for `S`, the RP prunes its own
   `(S,G)` branch back toward the FHR.

```mermaid
stateDiagram-v2
  [*] --> SharedTree: LHR joins (*,G)
  SharedTree --> Switching: first packet from S arrives;<br/>LHR joins (S,G) toward S
  Switching --> ShortestPath: native (S,G) arrives (SPT-bit set);<br/>LHR sends Prune (S,G,rpt) to RP
  ShortestPath --> SharedTree: (S,G) expires or policy blocks switch
```

Sometimes operators deliberately **disable SPT switchover** (setting the switchover threshold to
infinity) for groups with thousands of low-rate sources, trading a slightly longer path through the RP
to avoid filling every router's forwarding table with thousands of `(S,G)` entries.

## Reading multicast state: `(*,G)` and `(S,G)`

Every multicast router stores forwarding state in its multicast routing table (`mroute`). Each entry
names an **Incoming Interface (IIF)** — chosen by the RPF check — and an **Outgoing Interface List
(OIL)** — populated by downstream PIM Joins or local IGMP/MLD reports:

| Entry | IIF points toward | OIL populated by | Role |
|---|---|---|---|
| `(*, 239.1.1.1)` | RP (`10.255.0.2`) | Downstream `(*,G)` Joins or local IGMP/MLD | Shared tree for any source in `239.1.1.1` |
| `(192.168.1.10, 239.1.1.1)` | Source (`192.168.1.10`) | Downstream `(S,G)` Joins or inherited from `(*,G)` | Shortest-path tree for one specific source |

Joins are soft-state: every router refreshes its upstream Joins every **60 seconds** (`t_periodic`),
carrying a **210-second** (`3.5 × 60 s`) Holdtime (RFC 7761 §4.11). If a downstream router crashes, its
upstream neighbor stops forwarding after 3.5 minutes unless an explicit Prune arrives sooner.

## Source-Specific Multicast (SSM): skipping the RP

Every complex piece of ASM — the RP, `(*,G)` state, Register encapsulation, Register-Stop, SPT
switchover, `(S,G,rpt)` prunes, and inter-RP discovery — exists for one reason: the receiver did not
know the source address in advance.

In **Source-Specific Multicast (SSM)** (RFC 4607), the receiver application already knows the source
(from a channel guide, web page, or configuration) and uses **IGMPv3** or **MLDv2** `INCLUDE (S,G)` to
name both the source and the group. The LHR skips `(*,G)` completely and immediately sends a PIM
**Join `(S,G)`** directly along the RPF path to `S` (RFC 7761 §4.8):

- **No RP** is configured or consulted.
- **No `(*,G)` state** is created anywhere in the network.
- **No Register or Register-Stop** messages are ever sent.
- **Built-in source security:** A channel is the pair `(S,G)`, not `G` alone. A rogue sender
  transmitting to the same group `G` cannot inject traffic into receivers watching `(S,G)` because no
  router has joined `(rogue, G)`.

Because every router along the path must know not to look up an RP for an SSM group, standards reserve
dedicated ranges: **`232.0.0.0/8`** in IPv4, and **`ff3x::/32`** in IPv6 (with current group IDs
assigned from `ff3x::/96`, where bits 32–95 are zero, RFC 4607 §1, RFC 3306 §6). Organisations may also
map private ranges (such as a slice of `239.0.0.0/8`) to SSM, provided **every router in the domain
agrees** on the same prefix list.

| Dimension | Any-Source Multicast (ASM) | Source-Specific Multicast (SSM) |
|---|---|---|
| Receiver signals | Group `G` only (IGMPv2/v3, MLDv1/v2) | Pair `(S,G)` (requires IGMPv3 / MLDv2) |
| Rendezvous Point | Required | None |
| Trees built | `(*,G)` shared tree, then `(S,G)` SPT | `(S,G)` SPT only, from packet one |
| Unauthorized sender to `G` | Delivered to all group members via RP | Dropped at first hop unless explicitly joined |
| Best fit | Many-to-many discovery (conferencing, dynamic feeds) | One-to-many known sources (Internet Protocol Television (IPTV), market data, software distribution) |

## What goes wrong and how you'd see it

- **Missing PIM on the RPF interface:** Unicast routing prefers a new direct link, but PIM is not
  enabled on it. The router's RPF lookup returns no PIM neighbor (`Iif Unknown`), so `(S,G)` stays
  unjoined and traffic either stays stuck on the suboptimal shared tree or stops completely.
- **Missing or mismatched RP mapping:** A router has an IGMP report for an ASM group, but no RP entry
  covers that prefix. No `(*,G)` Join is sent and `mroute` remains empty.
- **Mismatched SSM range:** The LHR treats `239.232.1.1` as SSM and sends an `(S,G)` Join, but a core
  router still treats it as ASM, looks for an RP, and fails to forward the Join.
- **IGMPv2 host trying to join SSM:** Because IGMPv2 cannot carry a source address, an IGMPv2 report for
  `232.1.1.1` is ignored by an SSM router (RFC 4604 §2) and no `(S,G)` Join is generated.

## Check your understanding

1. A router receives a multicast packet from `192.168.1.10` on `eth1`, while its unicast routing table
   points to `192.168.1.0/24` out of `eth2`. What does the router do with the packet, and why?

   <details class="deeper"><summary>Answer</summary>

   It silently drops the packet because it failed the RPF check (`eth1 != eth2`). Accepting a source's
   packets on only one interface — the one leading back to the source — guarantees that replicated
   multicast packets can never loop around redundant links.

   </details>

2. After an LHR switches from the shared tree to the shortest-path tree for `(S,G)`, why does it send a
   `Prune (S,G,rpt)` toward the RP instead of pruning `(*,G)`?

   <details class="deeper"><summary>Answer</summary>

   Pruning `(*,G)` would cut the LHR off from any *other* sources that might start sending to group `G`
   in the future. `Prune (S,G,rpt)` stops only source `S` from arriving down the shared tree while
   keeping `(*,G)` alive.

   </details>

3. What happens on an FHR after the RP replies with a `Register-Stop`? Does the FHR forget about the RP
   forever?

   <details class="deeper"><summary>Answer</summary>

   No. The FHR starts its Register-Suppression Timer (default `60 s`) and stops encapsulating data
   packets. Five seconds before the timer expires, it sends a Null-Register probe to check whether the
   RP still wants it suppressed (for example, if the RP still has no receivers or is still receiving
   native multicast).

   </details>

4. Why can a rogue sender on `232.1.1.1` not reach receivers in SSM, whereas a rogue sender on
   `239.1.1.1` can reach receivers in ASM?

   <details class="deeper"><summary>Answer</summary>

   In SSM, routers only build `(S,G)` trees for the exact source each receiver named in its IGMPv3/MLDv2
   `INCLUDE` report; nobody joined `(rogue, 232.1.1.1)`. In ASM, receivers join `(*, 239.1.1.1)` at the
   RP, which forwards packets from *any* source that registers to that group.

   </details>

## Where you'll see this

- `mcast-pim-sm`: configuring the RP, tracing Register/Join/Register-Stop, observing an RPF failure on a
  link without PIM, watching SPT switchover, and pinning a group to the shared tree.
- `mcast-pim-ssm`: building RP-free `(S,G)` trees in IPv4 and IPv6, customising the SSM prefix list, and
  verifying that a rogue sender is dropped.
- `mcast-anycast-rp-msdp`: making the ASM rendezvous point redundant across multiple routers.
- `mcast-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.

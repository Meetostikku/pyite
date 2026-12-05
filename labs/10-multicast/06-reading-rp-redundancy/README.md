# RP redundancy: anycast RP, MSDP and BSR

In Any-Source Multicast (ASM), every new receiver and every new source meets at the **Rendezvous
Point (RP)**. Once a receiver's router switches to the Shortest-Path Tree (SPT), an active stream no
longer crosses the RP — but if that single RP fails, no new receiver can join and no new source can
register.

This lesson explains the three mechanisms production networks combine to eliminate that single point of
failure and remove static RP configuration: **Anycast RP**, the **Multicast Source Discovery Protocol
(MSDP)**, and the **Bootstrap Router (BSR)** mechanism.

## Anycast RP: two routers, one RP address

You cannot make an RP redundant simply by configuring two different RP Internet Protocol (IP) addresses for the same group
range: Protocol Independent Multicast — Sparse Mode (PIM-SM) requires every router in the domain to
agree on *one* RP address per group. If a single RP dies, failing over to a second IP address requires
a dynamic RP-discovery timeout (often 130–150 seconds) before routers switch.

**Anycast RP** (Request for Comments (RFC) 3446 §3.1) solves both failover speed and load sharing
using plain unicast routing:

1. **Shared RP loopback:** Configure the *same* `/32` IPv4 address (for example `10.255.0.100/32`) on a
   loopback interface of two or more RP routers and advertise it into the Interior Gateway Protocol
   (IGP), such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System
   (IS-IS).
2. **Unique router loopbacks:** Keep a distinct `/32` loopback on each RP (for example `10.255.0.2` and
   `10.255.0.3`) for its IGP router ID and for inter-RP peering. Never use the shared anycast address
   as an OSPF or Border Gateway Protocol (BGP) router ID.
3. **Nearest-RP routing:** Every PIM router maps the group range to `10.255.0.100`. The IGP routes each
   First-Hop Router (FHR) and Last-Hop Router (LHR) to whichever RP is topologically closest. If one RP
   fails, the IGP withdraws its `/32` route and reconverges onto the surviving RP in less than a second
   — with zero PIM RP-mapping changes.

### The split-brain catch

Anycast RP immediately creates a new problem: **split-brain source discovery**. Because unicast routing
sends each edge router to its *nearest* RP, a source's FHR may register with `RP-A` while a viewer's
LHR sends its `(*,G)` Join to `RP-B`. Neither RP knows what happened at the other. `RP-B` holds an
empty shared tree with no source, and the viewer sees a black screen.

```mermaid
flowchart LR
  S["Source + FHR"] -->|"Register (closest RP)"| RPA["RP-A (10.255.0.100)<br/>knows source S"]
  R["Viewer + LHR"] -->|"Join (*,G) (closest RP)"| RPB["RP-B (10.255.0.100)<br/>knows receiver"]
  RPA <-.->|"MSDP SA:<br/>shares active (S,G)"| RPB
```

Anycast RPs therefore need a way to share their active source lists. There are two standards for that:
**MSDP** (RFC 3446 / RFC 3618, IPv4 only) and **PIM Anycast RP** (RFC 4610, where an RP forwards
received PIM Register packets to the other RPs in the anycast set, supporting both IPv4 and IPv6).
Because Free Range Routing (FRR) implements MSDP, this module uses MSDP.

## MSDP: sharing active sources between RPs

Originally designed to let RPs in *different* Autonomous Systems (ASes) discover each other's sources,
**MSDP** (RFC 3618) is reused inside a single domain to synchronise Anycast RPs.

### Sessions and message framing

Two MSDP peers establish a **Transmission Control Protocol (TCP)** connection on **port 639** between
their unique loopback addresses (RFC 3618 §11). To avoid two simultaneous connections:

- The peer with the **lower IPv4 address** is **active** and initiates the TCP connection.
- The peer with the **higher IPv4 address** is **passive** and listens on TCP port 639.

Every MSDP message uses a simple **Type-Length-Value (TLV)** header: a 1-byte `Type` field and a
2-byte `Length` field (RFC 3618 §12.2):

```figure
type: header
title: "MSDP IPv4 Source-Active TLV (RFC 3618 §12.2.1)"
fields:
  - {name: "Type", bits: 8, value: 1, about: "1 = IPv4 Source-Active (SA) TLV"}
  - {name: "Length", bits: 16, about: "Total TLV length in bytes, including Type and Length"}
  - {name: "Entry Count", short: "Count", bits: 8, about: "Number of 12-byte (S,G) entries that follow"}
  - {name: "RP Address", bits: 32, highlight: true, about: "Originating RP's unique loopback (originator-id), used for Peer-RPF"}
  - {name: "Reserved", bits: 24, value: 0, about: "Zeroed on transmission, ignored on receipt (starts each entry)"}
  - {name: "Source Prefix Length", short: "Sprefix Len", bits: 8, value: 32, about: "Mask length of the source address; always 32 for an IPv4 host"}
  - {name: "Group Address", bits: 32, about: "IPv4 multicast group address (G)"}
  - {name: "Source Address", bits: 32, highlight: true, about: "IPv4 address of the active multicast source (S)"}
  - {name: "Encapsulated Data Packet", bytes: var, about: "Optional IPv4 multicast data packet for bursty sources"}
```

| TLV Type | Name | Purpose |
|---|---|---|
| `1` | **IPv4 Source-Active (SA)** | Advertises one or more active `(S,G)` pairs and the originating RP's address (optionally carrying the first encapsulated data packet for bursty sources) |
| `2` | **IPv4 SA-Request** | Explicitly asks a peer for cached SAs matching a group `G` |
| `3` | **IPv4 SA-Response** | Replies to an SA-Request with matching SA entries |
| `4` | **KeepAlive** | Empty 3-byte TLV (`Type=4, Length=3`) keeping the TCP session alive |

### How an SA builds the cross-RP tree

1. When source `S` registers with `RP-A`, `RP-A` builds an **SA message** stating: "source `S` is
   sending to group `G`, and my originating RP address is `10.255.0.2`."
2. `RP-A` sends that SA to every MSDP peer and refreshes it every **60 seconds** (`SA-Advertisement-Period`)
   while `S` remains active (RFC 3618 §5.1).
3. `RP-B` stores the SA in its **SA cache** (RFC 3618 §5.3, default state timeout at least `90 s`).
4. If `RP-B` already has `(*,G)` state for group `G` — or receives a `(*,G)` Join later while the SA is
   cached — `RP-B` immediately sends a native **PIM Join `(S,G)`** straight toward `S` along its own
   Reverse Path Forwarding (RPF) interface. Note that `RP-B` joins toward `S`'s FHR, *not* toward
   `RP-A`: MSDP only tells `RP-B` that `S` exists; PIM builds the native data tree.

```mermaid
sequenceDiagram
  participant FHR
  participant RPA as RP-A (10.255.0.2)
  participant RPB as RP-B (10.255.0.3)
  participant LHR
  LHR->>RPB: Join (*,G)
  FHR->>RPA: PIM Register (S,G)
  RPA->>RPB: MSDP SA (S, G, RP=10.255.0.2)
  RPB->>FHR: PIM Join (S,G) directly toward S
  FHR->>RPB: native multicast (S,G)
  RPB->>LHR: native multicast down (*,G)
```

### MSDP timers

| Timer | RFC 3618 section | Default | Purpose |
|---|---|---|---|
| **KeepAlive-Period** | §5.5 | `60 s` | Interval between KeepAlive TLVs when no SAs are sent |
| **Peer-Hold-Period** | §5.4 | `75 s` | Silence timeout before tearing down the TCP session |
| **ConnectRetry-Period** | §5.6 | `30 s` | Wait time before the active peer retries a failed TCP connect |
| **SA-Advertisement-Period** | §5.1 | `60 s` | How often an originating RP re-advertises active `(S,G)` entries |
| **SA-State-Period** | §5.3 | `≥ 90 s` | How long a peer caches an SA without a refresh |

### Peer-RPF loop prevention and `originator-id`

Because MSDP floods SAs across peers, it needs its own loop-prevention rule: **Peer-RPF** (RFC 3618
§10.1.3). When `RP-B` receives an SA whose `RP Address` field is `X`, `RP-B` accepts the SA only if it
arrived from the MSDP peer on the best unicast path toward `X` (or directly from `X` itself).

This is why **the `RP Address` inside an Anycast RP's SA must be its unique loopback (`originator-id`),
never the shared anycast address** (RFC 3446 §3.1.3). If `RP-A` put `10.255.0.100` in its SA, `RP-B`
would look up `10.255.0.100`, see that *it owns that address locally*, conclude the SA could not have
come from the RPF peer toward `10.255.0.100`, and silently drop it.

When three or more RPs form a full mesh of MSDP sessions, operators place them in an **MSDP mesh
group** (RFC 3618 §10.2): an SA received from a mesh-group member is accepted without a Peer-RPF check
and is never re-flooded to other members of the same mesh group, avoiding redundant SA copies.

## Bootstrap Router (BSR): dynamic RP discovery

Static RP configuration (`rp 10.255.0.100 239.0.0.0/8`) works in a small lab, but on a large network
adding a new group range or changing an RP address means touching every router. The **Bootstrap Router
(BSR)** mechanism (RFC 5059) is PIM's standard dynamic RP-discovery protocol (requiring no proprietary
extensions).

### How BSR works step by step

1. **Candidate-BSR (C-BSR) election:** One or more routers are configured as C-BSRs and flood
   **Bootstrap Messages (BSMs)** (PIM type `4`). Every router compares incoming BSMs and elects a single
   **Elected BSR (E-BSR)**: the **highest BSR priority** wins (`0–255`), and the **highest IP address**
   breaks ties (RFC 5059 §3.1).
2. **Candidate-RP (C-RP) advertisements:** Each router willing to serve as an RP unicasts a
   **Candidate-RP-Advertisement** (PIM type `8`) directly to the E-BSR every **60 seconds**
   (`C_RP_Adv_Period`), listing its RP address, group prefixes, RP priority (default `192`), and
   `RP_Holdtime` (`≥ 2.5 × 60 s = 150 s`, RFC 5059 §3.2, §5). With Anycast RP, both RPs advertise the
   *same* anycast IP (`10.255.0.100`), so they collapse into a single RP-set entry.
3. **Hop-by-hop BSM flooding:** Every **60 seconds** (`BS_Period`), the E-BSR compiles all valid C-RPs
   into an **RP-set** and floods it in a BSM addressed to `224.0.0.13` (`ALL-PIM-ROUTERS`) with **Time to Live (TTL) 1**
   (RFC 5059 §3.4). Every PIM router receives the BSM, verifies that it arrived on the **RPF interface
   toward the E-BSR** (dropping copies arriving from non-RPF neighbors to prevent flooding loops),
   installs the RP-set, and forwards the BSM out of all other PIM interfaces with TTL 1. If no BSM
   arrives for **130 seconds** (`BS_Timeout`), routers declare the E-BSR dead and elect a backup C-BSR.
4. **Deterministic RP selection:** Given the RP-set, every router independently maps any group `G` to
   the exact same RP address using four ordered rules (RFC 7761 §4.7.2):
   - **Longest matching group prefix** (for example `239.2.0.0/16` beats `239.0.0.0/8`).
   - **Lowest RP priority** (note the inversion: *highest* priority wins BSR election, *lowest* priority
     wins C-RP selection).
   - **Highest PIM hash value**, computed from `G` masked by the BSM's **Hash Mask Length** (default
     `30` for IPv4, so blocks of 4 consecutive groups hash to the same RP) and the RP's IP address.
   - **Highest RP IP address** to break any remaining tie.

```mermaid
flowchart TD
  CBSR["C-BSRs elect one E-BSR<br/>(highest priority, then highest IP)"] --> CRP["C-RPs unicast C-RP-Adv<br/>to E-BSR every 60 s"]
  CRP --> BSM["E-BSR floods BSM (TTL 1, 224.0.0.13)<br/>hop by hop using RPF check"]
  BSM --> SEL["Every router runs RP-set selection:<br/>longest prefix -> lowest prio -> hash -> highest IP"]
```

| BSR parameter | RFC 5059 §5 default | Role |
|---|---|---|
| `BS_Period` | `60 s` | How often the E-BSR floods a BSM |
| `BS_Timeout` | `130 s` | Wait before electing a new BSR if BSMs stop |
| `C_RP_Adv_Period` | `60 s` | How often a C-RP unicasts its advertisement to the E-BSR |
| `RP_Holdtime` | `150 s` (`2.5 × 60 s`) | Expiry time of a C-RP entry in the RP-set |
| Hash Mask Length | `30` (IPv4) / `126` (IPv6) | Masks group `G` before hashing across equal-priority C-RPs |

## What goes wrong and how you'd see it

- **Missing `originator-id` on an Anycast RP:** MSDP peers come up (`established`), but the remote RP's
  SA cache stays empty because every incoming SA carries the shared anycast IP and fails the Peer-RPF
  check.
- **Unadvertised group prefix in C-RP:** A new channel in `239.2.0.0/16` never flows because the C-RPs
  only advertised `239.1.0.0/16`. Routers show no RP mapping for `239.2.2.2` and never send `(*,G)`
  Joins or Registers.
- **BSR border leak:** Without a BSR border filter on external PIM interfaces, a rogue or neighbouring
  domain's C-BSR with a higher priority can hijack the RP-set for your entire network.
- **Static RP overriding BSR:** During migration from static RPs to BSR, routers that still carry a
  static RP entry prefer it over BSR for the same group range, hiding whether BSR actually works.

## Check your understanding

1. Two Anycast RPs share `10.255.0.100/32` and have unique loopbacks `10.255.0.2` and `10.255.0.3`.
   Why must `10.255.0.2` and `10.255.0.3` be used as the MSDP `originator-id` instead of
   `10.255.0.100`?

   <details class="deeper"><summary>Answer</summary>

   MSDP's Peer-RPF check rejects an SA if the `RP Address` inside it is not reachable via the peer that
   sent it. If an SA carried `10.255.0.100`, the receiving RP would see that it owns `10.255.0.100`
   itself and drop the SA.

   </details>

2. Between `10.255.0.2` and `10.255.0.3`, which router initiates the MSDP TCP connection on port 639?

   <details class="deeper"><summary>Answer</summary>

   `10.255.0.2`. RFC 3618 §11 specifies that the peer with the lower IPv4 address is active and opens
   the TCP connection, while the higher address listens passively.

   </details>

3. When `RP-B` receives an MSDP SA for `(192.168.1.10, 239.1.1.5)` from `RP-A` and has a local `(*,G)`
   receiver, does `RP-B` send its PIM `(S,G)` Join toward `RP-A` or toward `192.168.1.10`?

   <details class="deeper"><summary>Answer</summary>

   Toward `192.168.1.10` (the source's FHR), along `RP-B`'s own RPF interface to the source. MSDP only
   notifies `RP-B` that the source is active; PIM builds the native multicast tree directly to the
   source.

   </details>

4. In PIM BSR, which priority wins C-BSR election, and which priority wins C-RP selection?

   <details class="deeper"><summary>Answer</summary>

   They are opposite: the **highest** priority wins C-BSR election (RFC 5059 §3.1), while the
   **lowest** priority wins C-RP selection for a group (RFC 7761 §4.7.2).

   </details>

5. How does BSR prevent Bootstrap Messages from looping around a ring topology?

   <details class="deeper"><summary>Answer</summary>

   Each router sends BSMs with TTL 1 to `224.0.0.13` and runs an RPF check on every received BSM: it
   accepts and re-floods the BSM *only* if it arrived from the RPF neighbor toward the E-BSR, dropping
   copies from all other neighbors.

   </details>

## Where you'll see this

- `mcast-anycast-rp-msdp`: adding a second Anycast RP, observing split-brain registration, peering the
  RPs with MSDP, testing RP failover, and migrating from static RPs to BSR.
- `mcast-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.

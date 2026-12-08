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
agree on *one* RP address per group. If a single RP dies, failing over to a second IP address waits
for whatever discovery mechanism hands out RP addresses to notice: with the bootstrap router
mechanism described below, a dead candidate stays in the list until its holdtime expires (150 s by
default, RFC 5059).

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
   fails, the IGP withdraws its `/32` route and reconverges onto the surviving RP — with zero PIM
   RP-mapping changes. How long that takes is the IGP's convergence time, which depends on how the
   failure is detected and on the IGP's timers, not on PIM.

```show
title: One address on two RPs, and unicast picks the nearest
text: Step through anycast RP routing and an RP failure.
simplifies: FHR is closer to RP-A, LHR closer to RP-B; IGP reconvergence is folded into one step.
stage:
  nodes:
    src: {at: [40, 130], label: S 192.168.1.10, kind: host}
    fh: {at: [220, 130], label: FHR}
    rpA: {at: [420, 30], label: "RP-A .2 + .100"}
    rpB: {at: [420, 230], label: "RP-B .3 + .100"}
    lh: {at: [620, 130], label: LHR}
    rcv: {at: [800, 130], kind: host}
  links: [src-fh, fh-rpA, fh-rpB, {rpA-rpB: MSDP}, rpA-lh, rpB-lh, lh-rcv]
tables:
  "every router: RP for 239.0.0.0/8":
    columns: [field, value]
    rows:
      - [RP, 10.255.0.100]
simulate:
  - caption: Both RPs advertise 10.255.0.100/32 into the IGP. FHR's best route to it leads to RP-A, so its Register goes there.
    send:
      - {path: [src, fh, rpA], label: Register, color: "#e8590c", pdu: {proto: PIM Register, Destination: 10.255.0.100, Inner: "192.168.1.10 → 239.1.1.1"}}
  - caption: LHR's best route to the same address leads to RP-B, so its Join (*,G) goes there. Same RP address, different router.
    send:
      - {path: [rcv, lh, rpB], label: "join (*,G)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Group: 239.1.1.1, Joins: "10.255.0.100 (SWR)"}}
  - caption: RP-A fails. The IGP withdraws its copy of 10.255.0.100/32 and FHR's route moves to RP-B as soon as the IGP reconverges. No router changes its RP mapping.
    links: {fh:rpA: down, rpA:lh: down, rpA:rpB: down}
    ports: {rpA:fh: {text: failed, tone: bad}}
    send:
      - {path: [src, fh, rpB], label: Register, color: "#e8590c"}
```

```quiz
question: "Why can't you make an RP redundant by just configuring two different RP addresses for 239.0.0.0/8?"
choices:
  - text: "PIM-SM needs every router to agree on one RP address per group, and switching to another address waits for an RP-discovery timeout"
    correct: true
    why: "Anycast RP keeps one address and lets the IGP move it, as fast as the IGP reconverges, with no RP change to spread."
  - text: "FRR allows only one rp line"
    why: "It allows several for different ranges; the problem is that one group maps to one RP."
  - text: "Two RPs would form a loop"
    why: "The issue is agreement and failover time, not loops."
```

<details class="deeper"><summary>Going deeper: what an RP failure does to sources and receivers</summary>

Streams already on shortest-path trees don't cross the RP, so they keep flowing. What fails over is
the meeting function, and the two sides recover differently.

Receivers' routers simply follow the route. When the Reverse Path Forwarding (RPF) interface towards `10.255.0.100` changes,
each last-hop router sends its (\*,G) join towards the new nearest RP at once (RFC 7761 §4.5.4).

Sources are slower. A first-hop router that received a register-stop is in its suppression period
(60 s by default) and sends nothing until its next null-register, up to a minute later. Only then
does the surviving RP learn about that source by register. In an anycast set with MSDP, the
surviving RP usually knew already: the failed RP's Source-Active messages are still in its cache for
the cache timeout, and it has joined the sources its receivers need.

</details>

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

```show
title: Split brain, and MSDP to the rescue
text: Step through each RP knowing half the story.
simplifies: The MSDP session is already up between the unique loopbacks.
stage:
  nodes:
    src: {at: [40, 130], label: S 192.168.1.10, kind: host}
    fh: {at: [220, 130], label: FHR}
    rpA: {at: [420, 30], label: "RP-A .2 + .100"}
    rpB: {at: [420, 230], label: "RP-B .3 + .100"}
    lh: {at: [620, 130], label: LHR}
    rcv: {at: [800, 130], kind: host}
  links: [src-fh, fh-rpA, fh-rpB, {rpA-rpB: MSDP}, rpA-lh, rpB-lh, lh-rcv]
tables:
  "RP-B: knows":
    columns: [entry, state]
    rows:
      - ["(*,239.1.1.1)", receiver via LHR]
simulate:
  - caption: S registers with RP-A. RP-A knows the source; it has no receivers.
    send:
      - {path: [src, fh, rpA], label: Register, color: "#e8590c"}
    ports: {rpA:fh: {text: knows S, tone: info}}
  - caption: RP-B has the receiver's (*,G) but has never heard of S. The viewer sees a black screen.
    ports: {rpB:lh: {text: no source, tone: warn}}
  - caption: With MSDP, RP-A tells RP-B in a Source-Active message, and RP-B adds S to its SA cache.
    send:
      - {path: [rpA, rpB], label: "SA (S,G)", color: "#f08c00", pdu: {proto: MSDP SA, Type: "1", RP Address: 10.255.0.2, Group: 239.1.1.1, Source: 192.168.1.10}}
    tables: {"RP-B: knows": {set: [["(192.168.1.10,239.1.1.1)", "SA from 10.255.0.2"]]}}
```

```quiz
question: "With anycast RP and no MSDP, a source registers with RP-A and a viewer joins at RP-B. What happens?"
choices:
  - text: "Nothing arrives: RP-A has the source, RP-B has the receiver, and neither knows about the other"
    correct: true
    why: "That's split-brain source discovery. MSDP or PIM Anycast RP shares the active sources."
  - text: "RP-A forwards the stream to RP-B because they share an address"
    why: "Sharing an address gives no channel between them; each acts alone."
  - text: "The viewer's router re-joins at RP-A"
    why: "Its route to 10.255.0.100 still leads to RP-B."
```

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

```show
title: An SA becomes a native (S,G) tree
text: Step through RP-B joining toward the source after it learns of S.
simplifies: FHR is one hop from each RP; RP-B's RPF interface toward S is its link to FHR.
stage:
  nodes:
    src: {at: [40, 130], label: S 192.168.1.10, kind: host}
    fh: {at: [220, 130], label: FHR}
    rpA: {at: [420, 30], label: "RP-A .2 + .100"}
    rpB: {at: [420, 230], label: "RP-B .3 + .100"}
    lh: {at: [620, 130], label: LHR}
    rcv: {at: [800, 130], kind: host}
  links: [src-fh, fh-rpA, fh-rpB, {rpA-rpB: MSDP}, rpA-lh, rpB-lh, lh-rcv]
simulate:
  - caption: The LHR has joined (*,G) at RP-B, and S is registered at RP-A.
    send:
      - {path: [rcv, lh, rpB], label: "join (*,G)", color: "#7048e8"}
      - {path: [src, fh, rpA], label: Register, color: "#e8590c", at: 0.3}
  - caption: RP-A sends an SA naming its own unique loopback, 10.255.0.2, as the RP, and repeats it every 60 s while S stays active.
    send:
      - {path: [rpA, rpB], label: "SA (S,G)", color: "#f08c00", pdu: {proto: MSDP SA, Type: "1", RP Address: 10.255.0.2, Group: 239.1.1.1, Source: 192.168.1.10, Refresh: 60 s}}
  - caption: RP-B has (*,G) state, so it joins (S,G) at once, toward S along its own RPF interface, not toward RP-A.
    send:
      - {path: [rpB, fh], label: "join (S,G)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Group: 239.1.1.1, Joins: "192.168.1.10 (S)"}}
  - caption: Native multicast flows from FHR to RP-B and down the shared tree to the receiver.
    send:
      - {path: [src, fh, rpB, lh, rcv], label: native, color: "#e8590c"}
```

```show
title: The MSDP session between the RPs
text: Step through the TCP connection and what keeps it alive.
simplifies: The TCP handshake is drawn as its first segment.
stage:
  nodes:
    src: {at: [40, 130], label: S 192.168.1.10, kind: host}
    fh: {at: [220, 130], label: FHR}
    rpA: {at: [420, 30], label: "RP-A .2 + .100"}
    rpB: {at: [420, 230], label: "RP-B .3 + .100"}
    lh: {at: [620, 130], label: LHR}
    rcv: {at: [800, 130], kind: host}
  links: [src-fh, fh-rpA, fh-rpB, {rpA-rpB: MSDP}, rpA-lh, rpB-lh, lh-rcv]
simulate:
  - caption: RP-A, 10.255.0.2, has the lower address, so it is active and opens TCP to port 639 on RP-B, 10.255.0.3, which listens.
    send:
      - {path: [rpA, rpB], label: SYN to 639, color: "#1c7ed6", pdu: {proto: TCP, Source: 10.255.0.2, Destination: 10.255.0.3, Dst port: "639", Flags: SYN}}
    ports: {rpA:rpB: {text: active, tone: info}, rpB:rpA: {text: passive, tone: muted}}
  - caption: The session is up. With no SAs to send, each side sends a KeepAlive TLV every 60 s.
    send:
      - {path: [rpA, rpB], label: KeepAlive, color: "#868e96", pdu: {proto: MSDP KeepAlive, Type: "4", Length: "3"}}
      - {path: [rpB, rpA], label: KeepAlive, color: "#868e96", at: 0.4, pdu: {proto: MSDP KeepAlive, Type: "4", Length: "3"}}
    ports: {rpA:rpB: {text: established, tone: ok}, rpB:rpA: {text: established, tone: ok}}
  - caption: If 75 s pass with nothing heard, the Peer-Hold-Period runs out and the session is torn down; the active side retries every 30 s.
    links: {rpA:rpB: down}
    ports: {rpA:rpB: {text: retry in 30 s, tone: warn}}
```

<details class="deeper"><summary>Going deeper: inside a Source-Active message</summary>

An IPv4 Source-Active TLV (RFC 3618 §12.2.1) holds an entry count, the originating RP's address, then
one entry per active source: a source prefix length (always 32), the group and the source. One
message can list many (S,G) pairs, and an RP spreads its periodic advertisements across the 60 s
period rather than sending them in one burst (§5.2). An RP also sends an SA as soon as it sees a new
source, without waiting for the next period.

An SA may carry the source's first data packet after the entries. That helps sources that send a
short burst and stop (a market alert, a discovery packet): by the time the remote RP's join reaches
the source, the burst may be over, so the copy inside the SA is the only one remote receivers get.

MSDP was designed for IPv4 between domains, with BGP providing the routes for its peer-RPF check
(§10.1.3); there is no IPv6 version. IPv6 networks use PIM anycast RP (RFC 4610) or embed the RP's
address in the group address itself (RFC 3956).

</details>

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

```show
title: Why the SA must carry the unique loopback
text: Step through RP-B's Peer-RPF check on two SAs.
simplifies: Only the RP Address field matters here; the rest of the SA is the same.
stage:
  nodes:
    src: {at: [40, 130], label: S 192.168.1.10, kind: host}
    fh: {at: [220, 130], label: FHR}
    rpA: {at: [420, 30], label: "RP-A .2 + .100"}
    rpB: {at: [420, 230], label: "RP-B .3 + .100"}
    lh: {at: [620, 130], label: LHR}
    rcv: {at: [800, 130], kind: host}
  links: [src-fh, fh-rpA, fh-rpB, {rpA-rpB: MSDP}, rpA-lh, rpB-lh, lh-rcv]
simulate:
  - caption: Without originator-id, RP-A writes the shared 10.255.0.100 as the RP Address. RP-B owns that address itself, so the SA can't pass Peer-RPF, and RP-B drops it.
    send:
      - {path: [rpA, rpB], label: "SA RP=.100", color: "#c92a2a", drop: Peer-RPF fail, pdu: {proto: MSDP SA, RP Address: 10.255.0.100, Group: 239.1.1.1, Source: 192.168.1.10}}
    ports: {rpB:rpA: {text: SA cache empty, tone: bad}}
  - caption: With originator-id set to its loopback, the SA says RP Address 10.255.0.2. It arrived straight from that peer, so Peer-RPF passes and RP-B caches it.
    send:
      - {path: [rpA, rpB], label: "SA RP=.2", color: "#2b8a3e", pdu: {proto: MSDP SA, RP Address: 10.255.0.2, Group: 239.1.1.1, Source: 192.168.1.10}}
    ports: {rpB:rpA: {text: SA cached, tone: ok}}
```

```quiz
question: "RP-B has a receiver for 239.1.1.5 and gets an SA for (192.168.1.10, 239.1.1.5) from RP-A. Where does RP-B send its PIM Join?"
choices:
  - text: "Toward 192.168.1.10, along its own RPF interface to the source"
    correct: true
    why: "MSDP only says the source exists; PIM builds the native tree straight to it."
  - text: "Toward RP-A, the RP that sent the SA"
    why: "RP-A is not on the data path; joining it would add a detour for nothing."
  - text: "Nowhere; RP-A forwards the data inside MSDP"
    why: "An SA can carry the first packet for a bursty source, but the stream itself flows on a PIM tree."
```

```quiz
question: "MSDP sessions are established, but RP-B's SA cache stays empty. What is the most likely cause?"
choices:
  - text: "RP-A sends SAs with the shared anycast address as RP Address, which fails RP-B's Peer-RPF check"
    correct: true
    why: "RP-B owns 10.255.0.100 itself, so no peer can be the RPF peer toward it. originator-id fixes it."
  - text: "The TCP session is on the wrong port"
    why: "Then the session wouldn't be established at all."
  - text: "RP-B has no receivers"
    why: "An RP caches SAs whether or not it has receivers; it only joins (S,G) when it does."
```

```quiz
question: "Which of 10.255.0.2 and 10.255.0.3 opens the MSDP TCP connection?"
choices:
  - text: "10.255.0.2, the lower address, which is the active peer"
    correct: true
    why: "RFC 3618 makes the lower address active so both sides don't connect at once."
  - text: "10.255.0.3, the higher address"
    why: "The higher address is passive and listens on port 639."
  - text: "Both, and the second connection is closed"
    why: "MSDP avoids that collision by choosing the active side by address."
```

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

<details class="deeper"><summary>Going deeper: BSR start-up, scope zones and the alternatives</summary>

A router that has just started (or a new PIM neighbour) would otherwise wait up to a full
`BS_Period` for the RP-set. RFC 5059 §3.5 says a router should send its current bootstrap message to
a neighbour that has just come up, marked "No-Forward" so it goes no further (or, optionally, by
unicast), so the newcomer learns the RPs within seconds of its first hello.

A large RP-set may not fit one packet; the bootstrap router then splits it into fragments that each
carry complete group ranges (semantic fragmentation), so a router that loses one fragment keeps the other ranges.
**Administratively scoped zones** (RFC 5059) let one region of a network run its own bootstrap
router for part of `239.0.0.0/8`, while the whole domain shares another.

Before BSR was standardised, Cisco built **Auto-RP**, a proprietary scheme in which candidate RPs
announce themselves to the group 224.0.1.39 and a mapping agent sends the result to 224.0.1.40.
Some networks still run it; it does the same job with different messages, separately from BSR.

</details>

```show
title: Electing a BSR and flooding the RP-set
text: Step through two C-BSRs, a C-RP advertisement, and a BSM crossing a ring.
simplifies: The anycast RP pair is drawn as one C-RP inside r5; BSM timers are not drawn.
stage:
  nodes:
    b1: {at: [60, 40], label: "C-BSR .2, prio 100"}
    b2: {at: [460, 40], label: "C-BSR .3, prio 100"}
    r4: {at: [60, 230], label: 10.255.0.4}
    r5: {at: [460, 230], label: 10.255.0.5}
  links: [b1-b2, b2-r5, r5-r4, r4-b1]
tables:
  "RP-set (from the BSM)":
    columns: [group range, RP, priority]
    rows: []
simulate:
  - caption: Both C-BSRs flood Bootstrap Messages, PIM type 4. Priority is equal, so the higher address, 10.255.0.3, wins and b1 stops originating.
    send:
      - {path: [b1, b2], label: BSM, color: "#1c7ed6", pdu: {proto: PIM Bootstrap, Type: "4", BSR Address: 10.255.0.2, BSR Priority: "100", Hash Mask: "30"}}
      - {path: [b2, b1], label: BSM, color: "#1c7ed6", pdu: {proto: PIM Bootstrap, Type: "4", BSR Address: 10.255.0.3, BSR Priority: "100", Hash Mask: "30"}}
    ports: {b2:b1: {text: Elected BSR, tone: ok}, b1:b2: {text: candidate, tone: muted}}
  - caption: A C-RP inside r5 unicasts its Candidate-RP-Advertisement straight to the elected BSR every 60 s.
    send:
      - {path: [r5, b2], label: C-RP-Adv, color: "#f08c00", pdu: {proto: PIM C-RP-Adv, Type: "8", RP Address: 10.255.0.100, Prefix: 239.0.0.0/8, Priority: "192", Holdtime: 150 s}}
  - caption: The BSR floods the RP-set to 224.0.0.13 with TTL 1, hop by hop. Each router accepts it only from its RPF neighbor toward the BSR.
    send:
      - {path: [b2, b1, r4], label: BSM, color: "#1c7ed6", pdu: {proto: PIM Bootstrap, Type: "4", Destination: 224.0.0.13, TTL: "1", BSR Address: 10.255.0.3, RP-set: "10.255.0.100 239.0.0.0/8"}}
      - {path: [b2, r5], label: BSM, color: "#1c7ed6", at: 0.2}
    tables: {"RP-set (from the BSM)": {set: [[239.0.0.0/8, 10.255.0.100, "192"]]}}
  - caption: r5 re-floods to r4, but r4's RPF interface toward 10.255.0.3 leads to b1, so that copy is dropped and the BSM can't loop round the ring.
    send:
      - {path: [r5, r4], label: BSM copy, color: "#c92a2a", drop: not from RPF neighbor}
```

```show
title: Every router picks the same RP
text: Step through the RP selection rules on an RP-set with three entries.
simplifies: The hash step is shown as its result.
stage:
  nodes:
    b1: {at: [60, 40], label: "C-BSR .2, prio 100"}
    b2: {at: [460, 40], label: "C-BSR .3, prio 100"}
    r4: {at: [60, 230], label: 10.255.0.4}
    r5: {at: [460, 230], label: 10.255.0.5}
  links: [b1-b2, b2-r5, r5-r4, r4-b1]
tables:
  "RP-set":
    columns: [group range, RP, priority]
    rows:
      - [239.0.0.0/8, 10.255.0.100, "192"]
      - [239.2.0.0/16, 10.255.0.4, "200"]
      - [239.2.0.0/16, 10.255.0.5, "100"]
simulate:
  - caption: For 239.1.1.1 only 239.0.0.0/8 matches, so the RP is 10.255.0.100.
    ports: {r4:r5: {text: "239.1.1.1 → .100", tone: ok}}
  - caption: For 239.2.2.2 the longer prefix, 239.2.0.0/16, wins first. Two RPs remain.
    ports: {r4:r5: {text: "239.2.2.2 → /16", tone: info}}
  - caption: Lowest priority wins C-RP selection, so 10.255.0.5, priority 100, beats 10.255.0.4, priority 200. Only on a tie would the hash and then the highest address decide.
    ports: {r4:r5: {text: "239.2.2.2 → .5", tone: ok}}
```

```quiz
question: "Which priority wins BSR election, and which wins C-RP selection?"
choices:
  - text: "Highest priority wins BSR election; lowest priority wins C-RP selection"
    correct: true
    why: "The two rules run in opposite directions (RFC 5059 §3.1, RFC 7761 §4.7.2)."
  - text: "Highest wins both"
    why: "C-RP selection prefers the lowest priority value."
  - text: "Lowest wins both"
    why: "BSR election prefers the highest priority, then the highest address."
```

```quiz
question: "How does BSR keep Bootstrap Messages from looping round a ring?"
choices:
  - text: "Each router accepts a BSM only from its RPF neighbor toward the BSR and re-floods it with TTL 1"
    correct: true
    why: "Copies arriving from any other neighbor are dropped, as r4 drops r5's copy."
  - text: "The BSR unicasts the BSM to every router"
    why: "BSMs are flooded hop by hop to 224.0.0.13; C-RP advertisements are the unicast ones."
  - text: "A sequence number stops repeats"
    why: "BSMs do carry a fragment tag, but loop prevention is the RPF check."
```

## What goes wrong and how you'd see it

- **Missing `originator-id` on an Anycast RP:** MSDP peers come up (`established`), but the remote RP's
  SA cache stays empty because every incoming SA carries the shared anycast IP and fails the Peer-RPF
  check.
- **Unadvertised group prefix in C-RP:** A new channel in `239.2.0.0/16` never flows because the C-RPs
  only advertised `239.1.0.0/16`. Routers show no RP mapping for `239.2.2.2` and never send `(*,G)`
  Joins or Registers.
- **BSR border leak:** Without a BSR border filter on external PIM interfaces, a rogue or neighbouring
  domain's C-BSR with a higher priority can hijack the RP-set for your entire network.
- **Static RP overriding BSR:** During migration from static RPs to BSR, FRR routers that still carry
  a static RP entry for the same group range keep using it instead of the BSR's choice, hiding
  whether BSR actually works. (Other vendors differ: Cisco IOS prefers a dynamically learned RP
  unless the static entry has the `override` keyword.)

```show
title: A new channel outside the advertised prefix
text: Step through a source and a viewer on 239.2.2.2 when the C-RPs advertise only 239.1.0.0/16.
simplifies: The anycast RP pair is drawn as RP-A and RP-B; BSR has already flooded the RP-set.
stage:
  nodes:
    src: {at: [40, 130], label: S 192.168.1.10, kind: host}
    fh: {at: [220, 130], label: FHR}
    rpA: {at: [420, 30], label: "RP-A .2 + .100"}
    rpB: {at: [420, 230], label: "RP-B .3 + .100"}
    lh: {at: [620, 130], label: LHR}
    rcv: {at: [800, 130], kind: host}
  links: [src-fh, fh-rpA, fh-rpB, {rpA-rpB: MSDP}, rpA-lh, rpB-lh, lh-rcv]
tables:
  "LHR: RP-set":
    columns: [group range, RP]
    rows:
      - [239.1.0.0/16, 10.255.0.100]
simulate:
  - caption: The viewer reports 239.2.2.2. No RP-set entry covers it, so the LHR sends no (*,G) Join.
    send:
      - {path: [rcv, lh], label: "report 239.2.2.2", color: "#2b8a3e"}
      - {path: [lh, rpB], label: "join (*,G)", color: "#7048e8", at: 1, drop: no RP for 239.2.2.2}
  - caption: The source starts on 239.2.2.2. The FHR has no RP to register with either.
    send:
      - {path: [src, fh], label: "239.2.2.2", color: "#e8590c"}
      - {path: [fh, rpA], label: Register, color: "#e8590c", at: 1, drop: no RP for 239.2.2.2}
  - caption: Once the C-RPs advertise 239.2.0.0/16 (or 239.0.0.0/8), the next BSM carries it and both halves can reach the RP.
    tables: {"LHR: RP-set": {set: [[239.2.0.0/16, 10.255.0.100]]}}
```

```quiz
question: "A rogue router in a neighbouring domain becomes a C-BSR with a higher priority, and your RP-set changes. What was missing?"
choices:
  - text: "A BSR border on the external PIM interfaces, so outside BSMs never enter the domain"
    correct: true
    why: "Without a border, a higher-priority C-BSR wins the election and its RP-set replaces yours."
  - text: "MSDP originator-id"
    why: "That fixes SA Peer-RPF between anycast RPs, not BSR election."
  - text: "A static RP on the BSR itself"
    why: "The leak comes in from outside; a border filter stops it at the edge."
```

```quiz
question: "During a migration to BSR, everything still works. Why might that prove nothing?"
choices:
  - text: "A static RP for the same range is still configured, and routers prefer it over BSR"
    correct: true
    why: "Remove the static entry on a test router to see whether BSR alone delivers the mapping."
  - text: "BSR takes 130 s to start"
    why: "BS_Timeout is the failure timer; the issue is the static entry hiding BSR."
  - text: "BSR only works for IPv6"
    why: "BSR works for IPv4 and IPv6."
```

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

## Reference

- [RFC 5059 §3.5, §4.1.1](https://www.rfc-editor.org/rfc/rfc5059#section-3.5): Bootstrap messages to new neighbours (No-Forward, or optionally unicast); semantic fragmentation
- [RFC 5059 §5](https://www.rfc-editor.org/rfc/rfc5059#section-5): C-RP holdtime 150 s (2.5 × the 60 s advertisement period), BS_Period 60 s, BS_Timeout 130 s
- [RFC 7761 §4.4.1, §4.5.4](https://www.rfc-editor.org/rfc/rfc7761#section-4.4.1): register suppression and null-registers; (\*,G) joins when the RPF neighbour changes
- [RFC 3618 §5.2, §10.1.3, §12.2.1](https://www.rfc-editor.org/rfc/rfc3618#section-12.2.1): spreading periodic SAs, peer-RPF forwarding rules, and the IPv4-only Source-Active TLV
- [RFC 3956](https://www.rfc-editor.org/rfc/rfc3956): embedding the RP address in an IPv6 group address
- [Cisco, "PIM Auto-RP Behavior with Other RP Distribution Techniques in SM Domain"](https://www.cisco.com/c/en/us/support/docs/ip/multicast/118405-config-rp-00.html) (document 118405): Auto-RP groups 224.0.1.39 and 224.0.1.40; on Cisco IOS a dynamic RP mapping is preferred over a static RP unless `override` is set
- [FRR `pimd/pim_bsm.c` and `pim_rp.c`, stable/10.4](https://github.com/FRRouting/frr/tree/stable/10.4/pimd): a BSR-learned RP doesn't replace a static RP for the same group range

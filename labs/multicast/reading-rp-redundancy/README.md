# RP redundancy: anycast RP, MSDP and BSR

In Any-Source Multicast (ASM), every new receiver and every new source meets at the **Rendezvous
Point (RP)**. Once a receiver's router switches to the Shortest-Path Tree (SPT), an active stream no
longer crosses the RP. But if that single RP fails, no new receiver can join and no new source can
register.

This lesson explains the three mechanisms production networks combine to eliminate that single point of
failure and remove static RP configuration: **Anycast RP**, the **Multicast Source Discovery Protocol
(MSDP)**, and the **Bootstrap Router (BSR)** mechanism.

## Anycast RP: two routers, one RP address

You cannot make an RP redundant simply by configuring two different RP Internet Protocol (IP)
addresses for the same group range. Protocol Independent Multicast, Sparse Mode (PIM-SM) requires
every router in the domain to agree on *one* RP address per group. If a single RP dies, failing over
to a second IP address waits until the RP discovery mechanism notices. With the bootstrap router
mechanism described below, a dead candidate stays in the list until its holdtime expires (150 s by
default, Request for Comments (RFC) 5059).

The fix grew out of a protocol built for something else. When several providers ran PIM-SM, each
wanted to rely on its own RPs, not on a router in someone else's network. MSDP (RFC 3618) links
separate PIM-SM domains so that each keeps its own RPs and still hears about the others' sources.
It was meant as a stopgap. A later best-practice document (RFC 4611, August 2006) recalls that it
was "originally envisioned as a temporary protocol", to be replaced by whatever inter-domain
protocol the working group produced. No replacement was ever deployed, and MSDP became the de facto
inter-domain multicast protocol of the IPv4 Internet.

Inside a single domain, the one-RP rule had its own costs. RFC 3446 (January 2003; Dorian Kim,
David Meyer, Hank Kilmer and Dino Farinacci) lists them: all traffic concentrates on one router,
convergence is slow when it fails, and forwarding is inefficient when it's far away. **Its answer:
give several RPs the same address, let unicast routing send every router to the nearest, and keep
the RPs in step with MSDP.** Its two stated goals are faster failover and sharing the load of
decapsulating Register messages.

```show
title: One RP for the whole domain, then the same address on two
text: Step through a domain with a single RP, then with anycast RP and MSDP.
simplifies: Two edge routers stand for a whole domain; the IGP's reconvergence is folded into one step.
stage:
  nodes:
    fh: {at: [40, 130], label: FHR (near the source)}
    rpA: {at: [300, 30], label: RP-A}
    rpB: {at: [300, 230], label: RP-B}
    lh: {at: [560, 130], label: LHR (near a receiver)}
  links: [fh-rpA, fh-rpB, {rpA-rpB: MSDP}, rpA-lh, rpB-lh]
simulate:
  - caption: One RP, RP-A. Every Register and every Join in the domain goes to it, wherever the source and receivers sit.
    send:
      - {path: [fh, rpA], label: Register, color: "#e8590c"}
      - {path: [lh, rpA], label: "Join (*,G)", color: "#7048e8", at: 0.4}
    ports: {rpA:fh: {text: all the load, tone: warn}}
  - caption: RP-A fails. Until RP discovery notices, no new source can register and no new receiver can join.
    links: {fh:rpA: down, rpA:lh: down, rpA:rpB: down}
    ports: {rpA:fh: {text: failed, tone: bad}}
  - caption: Anycast RP (RFC 3446, 2003). RP-A and RP-B share one RP address, and unicast routing sends each router to the nearest. MSDP tells RP-B about the source that registered with RP-A.
    links: {fh:rpA: up, rpA:lh: up, rpA:rpB: up}
    send:
      - {path: [fh, rpA], label: Register, color: "#e8590c"}
      - {path: [lh, rpB], label: "Join (*,G)", color: "#7048e8", at: 0.2}
      - {path: [rpA, rpB], label: "MSDP Source-Active", color: "#2b8a3e", at: 0.6}
  - caption: If one RP fails, routing moves its routers to the other and the RP address never changes. MSDP, planned as a stopgap between domains, became the way RPs share sources, here and between providers.
    links: {fh:rpA: down, rpA:lh: down, rpA:rpB: down}
    send:
      - {path: [fh, rpB], label: Register, color: "#e8590c"}
    ports: {rpB:fh: {text: takes over, tone: ok}}
```

**Anycast RP** (RFC 3446 §3.1) solves both failover speed and load sharing
using plain unicast routing:

1. **Shared RP loopback:** Configure the *same* `/32` IPv4 address (for example `10.255.0.100/32`) on a
   loopback interface of two or more RP routers. Advertise it into the Interior Gateway Protocol
   (IGP), such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System
   (IS-IS).
2. **Unique router loopbacks:** Keep a distinct `/32` loopback on each RP (for example `10.255.0.2` and
   `10.255.0.3`) for its IGP router ID and for inter-RP peering. Never use the shared anycast address
   as an OSPF or Border Gateway Protocol (BGP) router ID.
3. **Nearest-RP routing:** Every PIM router maps the group range to `10.255.0.100`. The IGP routes each
   First-Hop Router (FHR) and Last-Hop Router (LHR) to whichever RP is topologically closest. If one RP
   fails, the IGP withdraws its `/32` route and reconverges onto the surviving RP, with zero PIM
   RP-mapping changes. How long that takes is the IGP's convergence time. It depends on how the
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

Receivers' routers simply follow the route. When the Reverse Path Forwarding (RPF) interface
towards `10.255.0.100` changes, each last-hop router sends its (\*,G) join towards the new nearest RP at once (RFC 7761 §4.5.4).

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

- **MSDP** (RFC 3446 / RFC 3618), IPv4 only.
- **PIM Anycast RP** (RFC 4610), for both IPv4 and IPv6. An RP forwards the PIM Register packets it
  receives to the other RPs in the anycast set.

Because FRRouting (FRR) implements MSDP, this module uses MSDP.

The two answers differ in what they copy. MSDP copies a *summary*: "source S is sending to group G".
The other RP then has to build its own tree towards S before any data arrives. PIM Anycast RP copies
the *Register itself*, data packet included, so the other RPs can send that packet down their shared
trees at once. MSDP was built first, for sharing sources between separate domains, and anycast RP
borrowed it. PIM Anycast RP was written later, for this one job inside a domain.

<details class="deeper"><summary>Going deeper: PIM Anycast RP (RFC 4610) step by step</summary>

PIM Anycast RP needs no second protocol. Each RP in the set is configured with the unique addresses
of all the others. The only new rule is about copying Registers (RFC 4610 §3). Take three RPs,
RP1 to RP3, all owning the anycast address, and a source S1 next to RP1:

1. S1's designated router (DR) sends its Register to the anycast address. Unicast routing delivers
   it to the nearest RP, RP1.
2. RP1 decapsulates the packet and sends it down its own shared tree, as any RP does.
3. RP1 checks who sent the Register. The source address isn't one of the RPs in its anycast set, so
   the Register came from a DR. RP1 sends a copy to RP2 and RP3, with **its own unique address as
   the source** of the copy.
4. RP1 must create (S1,G) state and may join the source tree; it sends a Register-Stop to the DR.
5. RP2 and RP3 receive the copy. Its source *is* in their anycast set, so they don't copy it
   further: that one rule is the loop prevention. Each sends the packet down its own shared tree if
   it has receivers. Each creates (S1,G) state, so a later receiver can join quickly. And each
   answers RP1 with a Register-Stop.

Some details matter in production (RFC 4610 §4). Null-Registers are the keepalives a DR sends during
register suppression. They must also be copied to every RP, or the other RPs' source state would
time out. A copied Register keeps the Time to Live (TTL) of the original, so a mistake in one RP's
list of peers can't make copies circulate forever. And the RFC itself points out a gap. The first RP
sends its Register-Stop at the same moment it sends the copies. So if a copy is lost, the other RPs
miss the source until the DR's suppression timer runs out and it registers again.

RFC 4610 works for IPv6 as well as IPv4, which MSDP doesn't. Because each RP copies data packets to
every other RP, the RFC advises keeping the anycast set small.

</details>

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
**MSDP** (RFC 3618) is reused inside a single domain to synchronize Anycast RPs.

### Sessions and message framing

Two MSDP peers establish a **Transmission Control Protocol (TCP)** connection on **port 639** between
their unique loopback addresses (RFC 3618 §11). To avoid two simultaneous connections:

- The peer with the **lower IPv4 address** is **active** and initiates the TCP connection.
- The peer with the **higher IPv4 address** is **passive** and listens on TCP port 639.

The price of this rule, as RFC 3618 §11 itself says, is that only the active side can bring the
session up. If `10.255.0.2` is slow to retry, `10.255.0.3` can do nothing but wait.

### The peer state machine

Each MSDP router keeps one small state machine per peer (RFC 3618 §11). A peer starts **Disabled**.
Once peering is configured, it compares the two addresses and becomes **Inactive** for a moment.
Then it picks its role. The lower address goes to **Connecting** and opens TCP to port 639. The
higher one goes to **Listen** and waits. When the TCP connection completes, both sides go to
**Established**, send a KeepAlive at once and start their timers.

```mermaid
stateDiagram-v2
  [*] --> Disabled
  Disabled --> Inactive: peering configured
  Inactive --> Connecting: own address lower
  Inactive --> Listen: own address higher
  Connecting --> Inactive: ConnectRetry timer (30 s) expires
  Connecting --> Established: TCP up (active side)
  Listen --> Established: TCP up (passive side)
  Established --> Disabled: hold timer expires, format error, peering removed
```

In Established, three things happen per peer. The KeepAlive timer sends a KeepAlive whenever 60 s pass
without anything sent. Any KeepAlive or SA *received* resets the hold timer to 75 s. And each SA
received runs the Peer-RPF check below, is stored in the SA cache and is handed to PIM. The session
closes and drops back to Disabled if the hold timer runs out, or if a peer sends a badly formed
Type-Length-Value (TLV). The active side then starts again. Only Established peers count in the Peer-RPF check, so a peer that is
down can't be anyone's RPF peer.

Every MSDP message uses a simple **TLV** header: a 1-byte `Type` field and a
2-byte `Length` field (RFC 3618 §12.2):

```figure
type: header
title: "MSDP IPv4 Source-Active TLV"
note: "Layout from RFC 3618 §12.2.1."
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
4. Say `RP-B` already has `(*,G)` state for group `G`, or receives a `(*,G)` Join later while the SA
   is cached. Then `RP-B` immediately sends a native **PIM Join `(S,G)`** straight toward `S`, along
   its own Reverse Path Forwarding (RPF) interface. Note that `RP-B` joins toward `S`'s FHR, *not*
   toward `RP-A`. MSDP only tells `RP-B` that `S` exists; PIM builds the native data tree.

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
text: Step through r2 and r3 in a run of mcast-anycast-rp-msdp opening their session, as a capture on r2 and r2's own view show it.
simplifies: "Bare TCP acknowledgments are left out; times count from r2's SYN, 32.1 s after the lab's Task 2."
scene:
  - type: ladder
    parties: [{r2: "RP-A r2 .2"}, {r3: "RP-B r3 .3"}]
    from: "mcast-anycast-rp-msdp Task 2, tcpdump -tt -v tcp port 639 on r2, FRR 10.4.1"
  - {type: terminal, host: r2, prompt: "r2#", from: "mcast-anycast-rp-msdp Task 2, vtysh on r2, FRR 10.4.1"}
simulate:
  - caption: Only r2 is configured so far. It has the lower address, so it is the side that connects (active), and it retries every 30 s.
    run:
      cmd: show ip msdp peer
      out: |
        Peer                       Local        State    Uptime   SaCnt
        10.255.0.3            10.255.0.2   connecting         -       0
      hl: {connecting: warn}
  - caption: Once r3 listens, r2's next try opens TCP to port 639, and r3 accepts 0.35 ms later.
    send:
      - {from: r2, to: r3, label: "open, port 639 (SYN)", time: "0 ms", pdu: {proto: TCP SYN, Source IP: 10.255.0.2, Destination IP: 10.255.0.3, Destination port: "639"}}
      - {from: r3, to: r2, label: "accept (SYN-ACK)", time: "+0.35 ms"}
  - caption: Within the same millisecond each side sends a keepalive, and r2 sends one Source-Active (SA) listing both sources it knows.
    send:
      - {from: r2, to: r3, label: "I'm here (Keepalive)", time: "+0.68 ms", pdu: {proto: MSDP Keepalive, Length: "3"}}
      - {from: r2, to: r3, label: "my sources (SA, 2 entries)", time: "+0.77 ms", pdu: {proto: MSDP SA, Entries: "2", RP Address: 10.255.0.2}, new: [Entries]}
      - {from: r3, to: r2, label: "I'm here (Keepalive)", time: "+1.36 ms"}
  - caption: The session is up (established).
    run:
      cmd: show ip msdp peer
      out: "10.255.0.3            10.255.0.2  established  00:00:13       0"
      hl: {established: ok}
  - caption: "Then the rhythm: an SA from r2 every 30 s while its sources are active, a keepalive from r3 every 60 s. r2 sends no keepalives, since each SA already shows it is alive. 75 s of silence would end the session."
    send:
      - {from: r2, to: r3, label: "my sources again (SA)", time: "+29.994 s"}
      - {from: r3, to: r2, label: "I'm here (Keepalive)", time: "+60.004 s"}
      - {from: r2, to: r3, label: "my sources again (SA)", time: "+89.994 s"}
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
never the shared anycast address** (RFC 3446 §3.1.3). Say `RP-A` put `10.255.0.100` in its SA.
`RP-B` would look up `10.255.0.100` and see that *it owns that address locally*. It would conclude
the SA could not have come from the RPF peer toward `10.255.0.100`, and silently drop it.

<details class="deeper"><summary>Going deeper: the five Peer-RPF rules</summary>

"The best unicast path toward X" is a simplification. RFC 3618 §10.1.3 gives an ordered list, and
the first rule that matches picks the one peer, N, from which an SA originated by RP R is accepted:

1. N is R itself: the receiving router peers directly with the originating RP.
2. N is the external BGP (eBGP) next hop of the route towards R.
3. N is the internal BGP (iBGP) peer that advertised the route towards R, or, for a route learned
   by a link-state IGP such as OSPF or IS-IS, the IGP next hop towards R.
4. N is in the closest Autonomous System (AS) on the best path towards R; if several MSDP peers are
   in that AS, the one with the highest address.
5. N is configured as the static RPF peer for R.

Peers that aren't Established are skipped. Inside one anycast set, rule 1 does almost all the work:
RP-B peers with `10.255.0.2` directly, so an SA naming `10.255.0.2` is accepted from it. The rules
that use BGP come from MSDP's original job between ASes, where SAs travel across chains of peers and
must not loop.

</details>

When three or more RPs form a full mesh of MSDP sessions, operators place them in an **MSDP mesh
group** (RFC 3618 §10.2). An SA received from a mesh-group member is accepted without a Peer-RPF
check. It is never re-flooded to other members of the same mesh group, which avoids redundant SA
copies.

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

Static RP configuration (`rp 10.255.0.100 239.0.0.0/8`) works in a small lab. But on a large network,
adding a new group range or changing an RP address means touching every router. The **Bootstrap Router
(BSR)** mechanism (RFC 5059) is PIM's standard dynamic RP-discovery protocol (requiring no proprietary
extensions).

### How BSR works step by step

1. **Candidate-BSR (C-BSR) election:** One or more routers are configured as C-BSRs. They flood
   **Bootstrap Messages (BSMs)** (PIM type `4`). Every router compares incoming BSMs and elects a single
   **Elected BSR (E-BSR)**. The **highest BSR priority** wins (`0–255`), and the **highest IP address**
   breaks ties (RFC 5059 §3.1).
2. **Candidate-RP (C-RP) advertisements:** Each router willing to serve as an RP unicasts a
   **Candidate-RP-Advertisement** (PIM type `8`) directly to the E-BSR every **60 seconds**
   (`C_RP_Adv_Period`), listing its RP address, group prefixes, RP priority (default `192`), and
   `RP_Holdtime` (`≥ 2.5 × 60 s = 150 s`, RFC 5059 §3.2, §5). With Anycast RP, both RPs advertise the
   *same* anycast IP (`10.255.0.100`), so they collapse into a single RP-set entry.
3. **Hop-by-hop BSM flooding:** Every **60 seconds** (`BS_Period`), the E-BSR compiles all valid C-RPs
   into an **RP-set**. It floods the set in a BSM addressed to `224.0.0.13` (`ALL-PIM-ROUTERS`), with
   **Time to Live (TTL) 1** (RFC 5059 §3.4). Every PIM router receives the BSM and checks that it
   arrived on the **RPF interface toward the E-BSR**. Copies from non-RPF neighbors are dropped, to
   prevent flooding loops. The router installs the RP-set and forwards the BSM out of all other PIM
   interfaces, with TTL 1. If no BSM arrives for **130 seconds** (`BS_Timeout`), routers declare the
   E-BSR dead and elect a backup C-BSR.
4. **Deterministic RP selection:** Given the RP-set, every router independently maps any group `G` to
   the exact same RP address. It uses four ordered rules (RFC 7761 §4.7.1, with the hash and its
   tie-break in §4.7.2):
   - **Longest matching group prefix** (for example `239.2.0.0/16` beats `239.0.0.0/8`).
   - **Lowest RP priority.** Note the inversion: the *highest* priority wins BSR election, but the
     *lowest* priority wins C-RP selection. In the RP-set, a Priority of 0 is the best (RFC 5059
     §4.1–4.2).
   - **Highest PIM hash value**, computed from `G` masked by the BSM's **Hash Mask Length**, and the
     RP's IP address. The default mask is `30` for IPv4, so blocks of 4 consecutive groups hash to
     the same RP.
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

The hash step is what spreads groups across RPs that tie on prefix and priority. It is a fixed
formula, so every router gets the same answer without talking to the others, and the mask makes
neighboring groups land on the same RP.

<details class="deeper"><summary>Going deeper: the RP hash, worked</summary>

RFC 7761 §4.7.2 defines the value every router computes for group G, hash mask M and each candidate
RP address C:

`Value(G, M, C) = (1103515245 × ((1103515245 × (G AND M) + 12345) XOR C) + 12345) mod 2^31`

The addresses are used as 32-bit numbers. The RP with the **highest** value wins; if two values tie,
the highest RP address wins. (IPv6 addresses are first folded to 32 bits by XOR-ing their four
32-bit words together.)

Suppose `10.255.0.4` and `10.255.0.5` both advertised `239.2.0.0/16` with the *same* priority, and
the mask length is the default 30. Working the formula through for a few groups gives:

| Group | Value for `10.255.0.4` | Value for `10.255.0.5` | RP |
|---|---|---|---|
| `239.2.2.0` | 54075954 | 1098044357 | `10.255.0.5` |
| `239.2.2.3` | 54075954 | 1098044357 | `10.255.0.5` |
| `239.2.2.4` | 1246173294 | 142658049 | `10.255.0.4` |
| `239.2.2.8` | 1102706042 | 2146674445 | `10.255.0.5` |
| `239.2.2.12` | 1892150198 | 788634953 | `10.255.0.4` |

`239.2.2.0` to `239.2.2.3` give identical values, because a /30 mask makes them the same number
before hashing: a block of four groups always shares an RP. The next block, from `239.2.2.4`, may
land elsewhere. Which RP gets how many blocks is whatever the formula gives: nothing makes the split
exactly even. A mask length of 32 spreads single groups instead of blocks of four. (The values above
were computed from the RFC's formula for this lesson; they are not router output.)

</details>

<details class="deeper"><summary>Going deeper: BSR start-up, scope zones and the alternatives</summary>

A router that has just started (or a new PIM neighbor) would otherwise wait up to a full
`BS_Period` for the RP-set. RFC 5059 §3.5 says a router should send its current bootstrap message to
a neighbor that has just come up. It is marked "No-Forward", so it goes no further (or, optionally,
it is sent by unicast). The newcomer learns the RPs within seconds of its first hello.

A large RP-set may not fit one packet. The bootstrap router then splits it into fragments that each
carry complete group ranges (semantic fragmentation). A router that loses one fragment keeps the
other ranges.
**Administratively scoped zones** (RFC 5059) let one region of a network run its own bootstrap
router for part of `239.0.0.0/8`, while the whole domain shares another.

Before BSR was standardized, Cisco built **Auto-RP**, a proprietary scheme in which candidate RPs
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
text: Step through a throwaway run of mcast-anycast-rp-msdp in which r2 and r3 each offer their own address as RP for 239.0.0.0/8, at the same priority.
simplifies: "The lab's two candidate RPs were changed to announce their unique loopbacks instead of the shared anycast address; holdtimes and the BSR's own lines are left out."
scene:
  type: table
  from: "mcast-anycast-rp-msdp, changed throwaway run, show ip pim bsr rp-info on r1 and r4, FRR 10.4.1"
tables:
  "RP-set from the BSR":
    columns: [candidate RP, group range, priority, hash]
    rows:
      - [10.255.0.2, 239.0.0.0/8, "192", ""]
      - [10.255.0.3, 239.0.0.0/8, "192", ""]
  "each router's choice":
    columns: [router, RP for 239.0.0.0/8, way there]
    rows: []
simulate:
  - caption: Both candidates report to the bootstrap router (BSR), r2, which floods one list to every router. So every router starts from the same list.
  - caption: "First rule: the longest group range that covers the group. Both offer 239.0.0.0/8, a tie. Second rule: the lowest priority value. Both are 192, a tie again."
    mark: {"RP-set from the BSR": {10.255.0.2: {priority: warn}, 10.255.0.3: {priority: warn}}}
  - caption: So the hash decides, from the group masked to the hash length (30 bits here) and each RP's address. The highest wins. FRR prints one hash per candidate for the whole range.
    tables: {"RP-set from the BSR": {set: [[10.255.0.2, 239.0.0.0/8, "192", "184267608"], [10.255.0.3, 239.0.0.0/8, "192", "1228236011"]]}}
    mark: {"RP-set from the BSR": {10.255.0.3: ok, 10.255.0.2: muted}}
  - caption: r4 and r1 both list 10.255.0.3 for the range (show ip pim rp-info), each by its own way there. Nobody coordinated; the same list and the same sum give the same answer.
    tables: {"each router's choice": {set: [[r4, 10.255.0.3, eth2], [r1, 10.255.0.3, eth3]]}}
    mark: {"each router's choice": {r4: ok, r1: ok}}
```

```quiz
question: "Which priority wins BSR election, and which wins C-RP selection?"
choices:
  - text: "Highest priority wins BSR election; lowest priority wins C-RP selection"
    correct: true
    why: "The two rules run in opposite directions (RFC 5059 §3.1 for the BSR, RFC 5059 §4.2 and RFC 7761 §4.7.1 for C-RPs)."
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
- **BSR border leak:** Without a BSR border filter on external PIM interfaces, a rogue or neighboring
  domain's C-BSR with a higher priority can hijack the RP-set for your entire network.
- **Static RP overriding BSR:** During migration from static RPs to BSR, some FRR routers may still
  carry a static RP entry for the same group range. They keep using it instead of the BSR's choice,
  which hides whether BSR actually works. (Other vendors differ. Cisco IOS, the Internetwork
  Operating System, prefers a dynamically learned RP unless the static entry has the `override`
  keyword.)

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
question: "A rogue router in a neighboring domain becomes a C-BSR with a higher priority, and your RP-set changes. What was missing?"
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

## Seen in a running lab

Everything in this lesson can be watched in `mcast-anycast-rp-msdp`: `r2` and `r3` are the two
anycast RPs sharing `10.255.0.100`, `r1` is the source's router and `r4` the viewer's. Three outputs
tie the lesson to the routers.

**The MSDP session.** On `r3`, the session to `r2` shows the two unique loopbacks, the state from
the state machine above and the number of SAs learned:

```text
r2# show ip msdp peer
Peer                       Local        State    Uptime   SaCnt
10.255.0.3            10.255.0.2  established  00:00:30       0

r3# show ip msdp peer
Peer                       Local        State    Uptime   SaCnt
10.255.0.2            10.255.0.3  established  00:00:31       2
```

Each side names the other's unique loopback as `Peer` and its own as `Local`; the shared anycast
address never appears. `SaCnt` counts the SAs learned from that peer: `r3` holds 2, one per channel
`src` sends, because both sources registered at `r2`. `r2` has learned none from `r3`. The table
doesn't say which side opened the TCP connection. By the rule above it was `r2`, the lower address.

**The SA cache.** On `r3`, the source registered at `r2` appears with `r2`'s unique loopback in
the RP column, the `originator-id` the Peer-RPF check needs:

```text
r3# show ip msdp sa
Source                     Group               RP  Local  SPT    Uptime
192.168.1.10           239.1.1.1       10.255.0.2      n    y  00:00:31
192.168.1.10           239.1.1.5       10.255.0.2      n    n  00:00:31

r2# show ip msdp sa
Source                     Group               RP  Local  SPT    Uptime
192.168.1.10           239.1.1.1                -      y    -  00:01:00
192.168.1.10           239.1.1.5                -      y    -  00:01:00
```

On `r3` both entries came from `r2` (`Local n`) and carry `RP 10.255.0.2`, the `originator-id` that
passes the Peer-RPF check. `SPT y` on channel 1 means `r3` has joined towards the source, because
`r4`, whose viewer watches channel 1, sent its joins to `r3`. Nobody wants channel 2, so it is only
cached. On `r2` the same two sources are local (`Local y`, RP `-`): they registered there, and `r2` originates the SAs.

**The BSR's RP-set.** On a router that isn't the BSR, the elected BSR, its priority and the RP-set
it learned:

```text
r4# show ip pim bsr
PIMv2 Bootstrap Router information
Current preferred BSR address: 10.255.0.2
Priority        Fragment-Tag       State           UpTime
  20              19058           ACCEPT_PREFERRED    00:01:26
Last BSM seen: 00:00:15

r4# show ip pim bsr rp-info
BSR Address  10.255.0.2
Group Address 239.0.0.0/8
--------------------------
 Rp Address    priority  Holdtime  Hash
 (ACTIVE)
 10.255.0.100  192       151       1196563922

(PENDING)
Pending RP count :0
Partial List is empty

r4# show ip pim rp-info
 RP address    group/prefix-list  OIF   I am RP  Source  Group-Type
 10.255.0.100  239.0.0.0/8        eth2  no       BSR     ASM
```

`r2` (BSR priority 20) beat `r3` (10), and `r4` is in `ACCEPT_PREFERRED`: it accepts bootstrap
messages from that BSR. The RP-set for `239.0.0.0/8` has a single row, because both candidate RPs
advertise the same anycast address `10.255.0.100`. The row carries the candidate's priority (lower is
preferred), the holdtime after which the entry expires unless a new bootstrap refreshes it, and the
hash value used to pick among equal-priority RPs. `rp-info` now lists the RP with `Source BSR`, after
the static lines were removed.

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
   **lowest** priority value wins C-RP selection for a group (RFC 5059 §4.2: "The highest priority
   is '0'"; RFC 7761 §4.7.1 applies it).

   </details>

5. How does BSR prevent Bootstrap Messages from looping around a ring topology?

   <details class="deeper"><summary>Answer</summary>

   Each router sends BSMs with TTL 1 to `224.0.0.13`, and runs an RPF check on every received BSM.
   It accepts and re-floods the BSM *only* if it arrived from the RPF neighbor toward the E-BSR. It
   drops copies from all other neighbors.

   </details>

## Where you'll see this

- `mcast-anycast-rp-msdp`: adding a second Anycast RP, observing split-brain registration, peering the
  RPs with MSDP, testing RP failover, and migrating from static RPs to BSR.
- `mcast-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- D. Kim, D. Meyer, H. Kilmer and D. Farinacci, ["Anycast Rendevous Point (RP) mechanism using Protocol Independent Multicast (PIM) and Multicast Source Discovery Protocol (MSDP)"](https://www.rfc-editor.org/rfc/rfc3446), RFC 3446, January 2003: one active group-to-RP mapping, its costs, and the goals of faster failover and shared register decapsulation (§1) (Part 1, Anycast RP)
- B. Fenner and D. Meyer (eds.), ["Multicast Source Discovery Protocol (MSDP)"](https://www.rfc-editor.org/rfc/rfc3618), RFC 3618, October 2003: connecting PIM-SM domains, each relying on its own RPs (abstract, §1) (Part 1)
- M. McBride, J. Meylor and D. Meyer, ["Multicast Source Discovery Protocol (MSDP) Deployment Scenarios"](https://www.rfc-editor.org/rfc/rfc4611), RFC 4611 (BCP 121), August 2006: MSDP meant as a temporary protocol, never replaced, the de facto inter-domain protocol (§1.1) (Part 1)
- [RFC 3446](https://www.rfc-editor.org/rfc/rfc3446): anycast RP using PIM and MSDP; §3.1: shared and unique loopbacks; §3.1.3: the SA's RP address must be the unique loopback
- [RFC 4610](https://www.rfc-editor.org/rfc/rfc4610): anycast RP using PIM alone; §3: copying Registers; §4: Null-Registers, TTL and the lost-copy gap
- [RFC 3618](https://www.rfc-editor.org/rfc/rfc3618): Multicast Source Discovery Protocol. §5.1–5.6: SA advertisement, SA-State, Peer-Hold, KeepAlive and ConnectRetry timers, and spreading periodic SAs (§5.2); §10.1.3: peer-RPF forwarding rules; §10.2: mesh groups; §11: TCP port 639, active and passive peers, and the peer state machine; §12.2 and §12.2.1: the TLV header and the IPv4-only Source-Active TLV
- [RFC 5059](https://www.rfc-editor.org/rfc/rfc5059): bootstrap router mechanism. §3.1, §3.2, §3.4: BSR election, Candidate-RP-Advertisements and hop-by-hop BSM flooding; §3.5, §4.1.1: Bootstrap messages to new neighbors (No-Forward, or optionally unicast), and semantic fragmentation; §4.1–4.2: the C-RP Priority field, where 0 is the highest priority; §5: C-RP holdtime 150 s (2.5 × the 60 s advertisement period), BS_Period 60 s, BS_Timeout 130 s
- [RFC 7761](https://www.rfc-editor.org/rfc/rfc7761): PIM sparse mode. §4.4.1, §4.5.4: register suppression and null-registers, and (\*,G) joins when the RPF neighbor changes; §4.7.1–4.7.2: group-to-RP mapping (longest match, priority, hash) and the hash function with its highest-address tie-break
- [RFC 3956](https://www.rfc-editor.org/rfc/rfc3956): embedding the RP address in an IPv6 group address
- [Cisco, "PIM Auto-RP Behavior with Other RP Distribution Techniques in SM Domain"](https://www.cisco.com/c/en/us/support/docs/ip/multicast/118405-config-rp-00.html) (document 118405): Auto-RP groups 224.0.1.39 and 224.0.1.40; on Cisco IOS a dynamic RP mapping is preferred over a static RP unless `override` is set
- [FRR `pimd/pim_bsm.c` and `pim_rp.c`, stable/10.4](https://github.com/FRRouting/frr/tree/stable/10.4/pimd): a BSR-learned RP doesn't replace a static RP for the same group range

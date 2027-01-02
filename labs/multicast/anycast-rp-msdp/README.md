# RP redundancy: anycast RP and MSDP

## Introduction

**What this lab is about.** In any-source multicast, every new viewer and every new source depends
on the rendezvous point (RP), the router where they meet. This lab removes that single point of
failure with three mechanisms: anycast RP, which gives two routers the same RP address (Request for
Comments (RFC) 3446); the Multicast Source Discovery Protocol (MSDP), which lets those routers tell
each other about sources (RFC 3618); and the Bootstrap Router (BSR), which tells every router where
the RPs are (RFC 5059).

**The story so far.** The module's first lesson, `mcast-primer`, tells multicast's own story, and
the reading `mcast-reading-rp-redundancy` tells where these three mechanisms came from. In short:
RFC 3446, on anycast RP, dates from January 2003. The first Protocol Independent Multicast (PIM)
sparse mode RFC, RFC 2117 of June 1997, already had an elected bootstrap router ([RFC
2117](https://www.rfc-editor.org/rfc/rfc2117.html)), and RFC 5059 is the January 2008 revision of
that mechanism.

**Where this lab fits.** This lab follows `mcast-reading-rp-redundancy` and builds on the network of
`mcast-pim-sm`. After it, `mcast-troubleshooting` closes the multicast module.

## Before you start

- `mcast-reading-rp-redundancy`: the reading lesson behind this lab, on redundant rendezvous
  points, in depth.
- `mcast-pim-sm`: the rendezvous point, registers, the shared tree, and the switch to the
  shortest-path tree. It also teaches (\*,G) and (S,G) joins, and the Reverse Path Forwarding (RPF)
  check, which this lab uses for joins and for bootstrap messages.
- `ospf-lsdb-spf-spf-costs`: link costs, the shortest path, and router IDs.

## Scenario

The company from `mcast-pim-sm` still streams two channels from `src`: channel 1, the all-hands
meeting on `239.1.1.1`, and channel 2, a training feed on `239.1.1.5`. Every new viewer and every
new source depends on one router, `r2`, the rendezvous point (RP) at `10.255.0.100`. If `r2` dies,
nobody new can tune in.

You've been given `r3` to act as a second RP. `h1`, behind `r4`, has watched channel 1 since this
morning and must not notice your work. Your job: make both routers the RP, make sure they share what
they know, and stop configuring the RP address by hand on every router.

| Node | Role | Addresses |
|---|---|---|
| `src` | the source, always sending (16 kbit/s per channel) | eth1 `192.168.1.10/24` |
| `r1` | the source's router (FRR) | lo `10.255.0.1`; eth1 `192.168.1.1/24` → src; eth2 `10.0.1.0/31` → r2; eth3 `10.0.2.0/31` → r3 (cost 20) |
| `r2` | the RP today (FRR) | lo `10.255.0.2` and `10.255.0.100`; eth1 `10.0.1.1/31` → r1; eth2 `10.0.3.0/31` → r4 |
| `r3` | the second RP (FRR) | lo `10.255.0.3`; eth1 `10.0.2.1/31` → r1; eth2 `10.0.4.0/31` → r4 |
| `r4` | the viewers' router (FRR) | lo `10.255.0.4`; eth1 `10.0.3.1/31` → r2 (cost 20); eth2 `10.0.4.1/31` → r3; eth3 `192.168.4.1/24` → h1 |
| `h1` | a viewer, tuned to channel 1 | eth1 `192.168.4.10/24` |

All four routers run FRRouting (FRR), with Open Shortest Path First (OSPF) and Protocol
Independent Multicast (PIM) sparse mode on every link. Links cost 10, except the two marked 20: `r1` is closest to `r2`, and
`r4` is closest to `r3`.

## Concepts for this lab

This lab builds on `mcast-pim-sm`. The reading lesson `mcast-reading-rp-redundancy` covers the same
ideas at more length. Everything the tasks use is summarized here, and each Part then teaches its
piece step by step.

### The problem: one meeting point

In Any-Source Multicast (ASM), the RP is where sources and viewers meet. A stream that has switched
to the Shortest-Path Tree (SPT) no longer crosses the RP. Everything new still needs it: every new
viewer's `(*,G)` Join (to the shared tree for group G), and every new source's PIM Register. If the only RP fails, new joins stall
until routers learn a new RP.

A lone RP hurts even while it works. All registers land on one router, and members far away take a
detour through it. Request for Comments (RFC) 3446 lists these costs, and names two goals for its cure:
faster failover, and sharing the work of unpacking registers ([RFC 3446 §1](https://www.rfc-editor.org/rfc/rfc3446.html#section-1)).

### Anycast RP: two routers, one address (Part 1)

Anycast RP (RFC 3446 §3.1) puts the **same `/32` RP address** on a loopback
of two or more routers, here `10.255.0.100/32`. The Interior Gateway Protocol (IGP), OSPF here,
advertises it. Every PIM router maps `239.0.0.0/8` to `10.255.0.100`, and OSPF takes each router to
the nearest copy.

If one RP fails, OSPF reconverges to the other one, and no PIM RP mapping changes. How fast that
happens depends on how OSPF detects the failure, and on its timers.

The appeal is that the other routers need nothing new: they still know one RP address, and unicast
routing already finds the nearest copy. The price is that PIM now follows unicast routing's ups and
downs. If routes flap, the RP a router uses flaps with them
([RFC 3446 §4.1.1](https://www.rfc-editor.org/rfc/rfc3446.html#section-4.1.1)).

Each RP also keeps its own **unique loopback** (`10.255.0.2`, `10.255.0.3`). It uses that address
as its OSPF router ID and to peer with the other RP.

There is a catch. A source's First-Hop Router (FHR) registers with the RP nearest to it. A viewer's
Last-Hop Router (LHR) joins at the RP nearest to *it*. Those need not be the same RP. Unless the RPs
share what they know about sources, a viewer can end up at an RP that has never heard of the
source. Part 1 lets you work out where that happens in this network.

### The RPs share their sources (Part 2)

The Multicast Source Discovery Protocol (MSDP, RFC 3618) is how the RPs share their sources. It was
designed so that separate networks could each keep their own RP and still find each other's sources
([RFC 3618 §1](https://www.rfc-editor.org/rfc/rfc3618.html#section-1)). Anycast RP borrows it for one network. Two RPs
open a Transmission Control Protocol (TCP) session on **port 639**, between their unique loopbacks.

When a source registers with one RP, that RP sends a **Source-Active (SA)** message to its peer. The
SA names the source, the group and the originating RP: `(S, G, RP)`. The peer keeps it in its SA
cache. If the peer has viewers for that group, it joins `(S,G)` with an ordinary PIM Join, along its
own Reverse Path Forwarding (RPF) path towards the source. The designers' nickname for this is
**flood-and-join**: every RP hears about every source, and ignores those nobody asked for
([RFC 3618 §3](https://www.rfc-editor.org/rfc/rfc3618.html#section-3)). It needs no central list, but it repeats everything every minute, which
limits how far it scales ([RFC 4611 §1.1](https://www.rfc-editor.org/rfc/rfc4611.html#section-1.1)).

SAs must not loop. So an RP accepts an SA only from the peer on its best path to the RP address
inside the SA: the **peer-RPF** check (RFC 3618 §10.1.3). That's why each anycast RP must put its
unique loopback in its SAs, never the shared address (RFC 3446 §3.1.3). In FRR, `msdp
originator-id` sets it.

With three or more RPs, **MSDP mesh groups** (RFC 3618 §10.2) also stop
redundant flooding.

Every MSDP message is a Type-Length-Value (TLV) record: a type number, a length, then the data
(RFC 3618 §12.1). The one this lab is about is Type 1, the IPv4 Source-Active:

```figure
type: header
title: "MSDP IPv4 Source-Active TLV"
note: "Layout from RFC 3618 §12.2.1."
fields:
  - {name: "Type", bits: 8, value: 1, about: "1 = IPv4 Source-Active (SA) TLV"}
  - {name: "Length", bits: 16, about: "Total TLV length in bytes, including Type and Length"}
  - {name: "Entry Count", short: "Count", bits: 8, about: "Number of 12-byte (S,G) entries that follow"}
  - {name: "RP Address", bits: 32, highlight: true, about: "The originating RP's unique loopback (for example 10.255.0.2), used for the peer-RPF check"}
  - {name: "Reserved", bits: 24, value: 0, about: "Zeroed on transmission, ignored on receipt (starts each entry)"}
  - {name: "Source Prefix Length", short: "Sprefix Len", bits: 8, value: 32, about: "Mask length of the source address; always 32 for an IPv4 host"}
  - {name: "Group Address", bits: 32, about: "IPv4 multicast group address (G)"}
  - {name: "Source Address", bits: 32, highlight: true, about: "IPv4 address of the active multicast source (S)"}
  - {name: "Encapsulated Data Packet", bytes: var, about: "Optional IPv4 multicast data packet, for bursty sources"}
```

<details class="deeper"><summary>Going deeper: the other MSDP messages, and the timers</summary>

Besides Type 1, RFC 3618 §12.2 defines `Type 2` SA-Request, `Type 3` SA-Response and `Type 4`
KeepAlive.

The timers, all from RFC 3618 §5, answer two questions: is my peer still there, and is this source
still there?

| Timer | Value | What it does |
|---|---|---|
| SA-Advertisement-Period (§5.1) | 60 s | an RP repeats the SA for each active source this often |
| SA-State-Period (§5.3) | more than the 60 s above; 210 s in FRR 10.4 | how long a peer keeps a cached SA it hasn't heard again |
| Peer Hold (§5.4) | 75 s | the session drops after this long without a message |
| KeepAlive (§5.5) | 60 s | a peer sends a KeepAlive if it has sent nothing else for this long |
| ConnectRetry (§5.6) | 30 s | how often a peer retries a TCP connection that hasn't opened |

For SA-State the RFC asks for at least the advertisement period plus a hold-down period, but never
says how long that hold-down is. FRR's value is from [its source code](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_msdp.h).

</details>

### Routers learn the RP by themselves (Part 3)

So far every router has the RP address typed in. The **Bootstrap Router (BSR)** mechanism
(RFC 5059) replaces those static `rp` lines. What matters most is that every router uses the *same*
mapping. Two routers with different answers would send a source and its viewers to different RPs
([RFC 5059 §1.1](https://www.rfc-editor.org/rfc/rfc5059.html#section-1.1)). So one elected router keeps the list, and everyone else copies it. It
works in four steps:

1. **Elect a BSR (§3.1).** Candidate BSRs (C-BSRs) send Bootstrap Messages (BSMs, PIM type `4`).
   The highest priority (`0–255`) wins, and the highest Internet Protocol (IP) address breaks a
   tie.
2. **Candidate RPs report to it (§3.2).** Each Candidate RP (C-RP) unicasts a candidate-RP
   advertisement (C-RP-Adv, PIM type `8`) to the elected BSR every 60 s (`C_RP_Adv_Period`). Each advertisement holds for 150 s
   (`RP_Holdtime`, 2.5 × 60 s). Both anycast RPs advertise `10.255.0.100`, so they collapse into one
   entry in the RP set.
3. **The BSR floods the RP set (§3.4, §4, §5).** Every 60 s (`BS_Period`) it sends a BSM to
   `224.0.0.13` with Time to Live (TTL) `1`. Each router accepts only the copy from its RPF neighbor
   towards the BSR, and sends it on out of every interface that has PIM neighbors. A router that hears no
   bootstrap for 130 s (`BS_Timeout`) times out that BSR.
4. **Each router picks the RP (RFC 7761 §4.7.1).** For group `G` it takes the longest matching
   prefix, then the **lowest** C-RP priority, then the highest hash value, then the highest IP
   address. The hash uses the BSM's Hash Mask Length, default `30`.

Watch the two priorities: high wins for the BSR, low wins for the RP. The RFC's only reason is
"historical" ([RFC 5059 §4.1](https://www.rfc-editor.org/rfc/rfc5059.html#section-4.1)). What you gain is a change made in one place. What you pay is
trust: any router allowed to speak here can point the whole network at the wrong RP
([RFC 5059 §6.1](https://www.rfc-editor.org/rfc/rfc5059.html#section-6.1)).

### Reading the `show` output in this lab

| Command | Column | Meaning |
|---|---|---|
| `show ip msdp peer` | `Peer` / `Local` / `State` / `SaCnt` | The remote and local unique loopbacks, the TCP session state (`connecting` / `established`), and the number of SAs learned from that peer |
| `show ip msdp sa` | `Source` / `Group` / `RP` | The active `(S,G)` pair and the originating RP's `originator-id` (`-` for SAs this RP originated) |
| | `Local` / `SPT` | `y` if this RP originated it (`n` if learned over MSDP); `y` if this RP has joined the `(S,G)` SPT |
| `show ip pim bsr` | `Priority` / `Fragment-Tag` / `State` | The elected BSR's priority, the BSM fragment identifier, and the BSR state (`ACCEPT_PREFERRED` on routers that aren't the BSR) |
| `show ip pim rp-info` | `OIF` / `I am RP` / `Source` / `Group-Type` | The outgoing RPF interface towards the RP, whether this router owns the RP address, how it was learned (`Static` or `BSR`), and `ASM` or `SSM` |

## Part 1 — Two routers, one RP address

### The idea

An RP is a meeting point: the source's router tells it "I have `src`", and the viewers' routers ask
it for the group. Once a viewer's router has seen the first packet it joins the source directly,
so a running stream no longer needs the RP. Everything *new* does: a new viewer, a new channel, a
source that restarts. One RP is a single point of failure for all of them.

A backup RP with a different address doesn't fix that by itself: every router must agree on one RP
per group, so failing over means reconfiguring every router, or a protocol to do it. Anycast RP
uses a trick from unicast routing instead (RFC 3446 §3.1).

The RFC's own example shows why "nearest" matters as well as "alive". If all the sources and viewers
are in Europe and the only RP is in the United States, packets on the shared tree cross the ocean twice
([RFC 3446 §2.2](https://www.rfc-editor.org/rfc/rfc3446.html#section-2.2)).

### How it works

Give two routers the *same* address, here `10.255.0.100/32` on a loopback, and advertise it in
the IGP, OSPF here. Every router still has one RP address in its
config. The unicast table decides which of the two that address leads to: the nearest one.

It's like a taxi company with one phone number and two call centers: the phone network connects
you to the closest one, and you never know there are two. If one burns down, the number still
works.

```mermaid
flowchart LR
  r1 -- "cost 10" --> r2["r2 · 10.255.0.100"]
  r1 -- "cost 20" --> r3["r3 · 10.255.0.100"]
  r4 -- "cost 20" --> r2
  r4 -- "cost 10" --> r3
```

Three rules come with it (RFC 3446 §3.1):

- every router maps the groups to the anycast address, not to either router's own address;
- the anycast address is never a router ID, or OSPF would see two routers with one name, and
  neighbors might never form;
- each RP keeps its own unique address (`10.255.0.2`, `10.255.0.3`) for talking to the other.

<details class="deeper"><summary>Going deeper: how a shared address can leak into a router ID</summary>

OSPF and the Border Gateway Protocol (BGP) identify routers by a 32-bit router ID. If none is configured, FRR's `zebra` picks one
automatically, preferring the highest address on a loopback interface. On an anycast RP, that may be
the shared address, and two routers with the same ID corrupt the OSPF database: each sees the other's
router advertisement as its own, out of date, and keeps overwriting it (RFC 2328 §13.4). Setting
`router-id` explicitly on every router avoids it.

The anycast address also needs to reach every router as a host route (`/32`), so that the nearest
copy is chosen per router. A summary that covered both RPs' loopbacks with one prefix would hide which
RP is nearer, and would keep attracting traffic after one RP had failed.

</details>

Look at where `r4`'s RP is now:

```on:r4
show ip pim rp-info
show ip route 10.255.0.100
```

```show
title: Anycast RP, before the RPs talk
text: Simulated. What happens once r3 also owns 10.255.0.100, and h1 tunes to a new channel.
tables:
  "Who knows src's channels":
    columns: [RP, knows src]
    rows:
      - [r2, "yes"]
simulate:
  - caption: r3 adds 10.255.0.100 to its loopback. OSPF floods it, and each router picks the nearer copy.
    send:
      - {from: r3, to: r4, label: "OSPF LSA 10.255.0.100", color: "#2b8a3e"}
      - {from: r3, to: r1, label: "OSPF LSA 10.255.0.100", color: "#2b8a3e"}
    tables: {"Who knows src's channels": {set: [[r3, "?"]]}}
  - caption: r1 is closer to r2, so src's registers still go to r2.
    send:
      - {path: [src, r1], label: "channel 2", color: "#e8590c"}
      - {from: r1, to: r2, label: "register", color: "#e8590c"}
  - caption: h1 asks for channel 2. r4 is closer to r3, so its join for (*,G) goes to r3.
    send:
      - {from: h1, to: r4, label: "IGMP report 239.1.1.5", color: "#1c7ed6"}
      - {from: r4, to: r3, label: "join (*,239.1.1.5)", color: "#1c7ed6"}
  - caption: r3 is the root of a shared tree with no source on it. Neither RP knows about the other's half.
    tables: {"Who knows src's channels": {set: [[r3, "no"]]}}
```

**Predict:** the card shows where registers and new joins go once `r3` owns `10.255.0.100` too.
What happens to channel 1, which `h1` has watched all along: does it stop, pause, or keep flowing?
Why?

**Task 1.** Make `r3` an RP: add the anycast address to its loopback. OSPF already runs on `lo`.

```on:r3
configure terminal
interface lo
 ip address 10.255.0.100/32
exit
end
```

Now ask both ends where the RP is:

```on:r4
show ip route 10.255.0.100
show ip mroute
```

```on:r1
show ip route 10.255.0.100
show ip pim upstream
```

Run **Watch channel 1 on h1 (5 s)** in **Tests**, then **New viewer: h1 tunes to 239.1.1.5 for
8 s**.

### What happened

```text
r4: * 10.0.4.0, via eth2          (the RP is r3 now)
r1: * 10.0.1.1, via eth2          (still r2)
r3:
 Source        Group      Flags  Proto  Input  Output
 *             239.1.1.5  S      PIM    lo     eth2
```

The network split in two. `r1` still registers `src` with `r2`, the RP nearest to it. `r4` now
joins towards `r3`, the RP nearest to *it*. `r3` has a (\*,G) entry for channel 2, rooted at `lo`,
and no source: nobody told it about `src`. So the new viewer sees nothing. On `r1`,
`show ip pim upstream` shows channel 2 as `NotJ,RegP`: registered, register-stopped, and nobody
joined.

Channel 1 never stopped. `r4` had already switched to the shortest-path tree, (S,G) towards `src`,
and that tree doesn't pass any RP. Anycast changed only where *new* (\*,G) joins go.

```show
title: Why channel 1 never noticed
text: Step through h1's existing stream while the RP split happens.
tables:
  "r4: mroute":
    columns: [entry, in, out]
    rows:
      - ["(*,239.1.1.1)", "eth1 (r2)", eth3]
      - ["(192.168.1.10,239.1.1.1)", "eth2 (r3)", eth3]
simulate:
  - caption: Channel 1 runs on r4's (S,G) tree, src, r1, r3, r4. r3 forwards it as an ordinary router on the path, not as an RP.
    send:
      - {path: [src, r1, r3, r4, h1], label: "channel 1", color: "#e8590c"}
  - caption: Task 1 moves r4's route to 10.255.0.100 onto eth2, so its (*,G) for channel 1 now joins r3, which knows no source.
    send:
      - {path: [r4, r3], label: "join (*,239.1.1.1)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Upstream Nbr: 10.0.4.0, Group: 239.1.1.1, Joins: "10.255.0.100 (SWR)"}}
    tables: {"r4: mroute": {set: [["(*,239.1.1.1)", "eth2 (r3)", eth3]]}}
  - caption: The (S,G) entry is unchanged, so packets keep coming. Anycast only changed where new (*,G) joins go.
    send:
      - {path: [src, r1, r3, r4, h1], label: "channel 1", color: "#e8590c"}
    ports: {r4:eth3: {text: "10 pkt/s", tone: ok}}
```

```quiz
question: "After Task 1, why does r1 still register src with r2 while r4 joins at r3?"
choices:
  - text: "Both use 10.255.0.100, and OSPF sends each to the nearer copy: r1 to r2 (cost 10), r4 to r3 (cost 10)"
    correct: true
    why: "That is anycast doing its job, and it is also what splits source and receiver between the two RPs."
  - text: "r1 still has r2's unique address configured as RP"
    why: "Every router maps 239.0.0.0/8 to the anycast address; the route decides which RP answers."
  - text: "r3 rejects Registers until MSDP is up"
    why: "r1 never sends r3 a Register; its route to 10.255.0.100 leads to r2."
```

```quiz
question: "Why must the anycast address never be an OSPF router ID?"
choices:
  - text: "Two routers would claim the same router ID, and OSPF would see one router with two sets of links"
    correct: true
    why: "Each RP keeps its own unique loopback for its router ID and for peering."
  - text: "OSPF can't advertise a /32 loopback"
    why: "It can, and does here; the problem is identity, not reachability."
  - text: "PIM would stop using it as an RP"
    why: "PIM doesn't care about router IDs; OSPF does."
```

## Part 2 — MSDP: the RPs tell each other about sources

### The idea

Each RP knows only the sources registered with it. Anycast RP needs the RPs to share that list.
MSDP does it (RFC 3618). It was built to connect RPs in
different companies' networks, so each could keep its own RP and still find the other's sources.
RFC 3446 reuses it inside one network to connect anycast RPs.

### How it works

- **A session.** Two RPs open a TCP session on port 639. The peer
  with the lower address connects; the higher one listens (RFC 3618 §11). A fixed rule avoids two
  connections crossing, but only the lower side can bring the session up. Keepalives every 60
  seconds, and the session drops after 75 seconds of silence (§5.4, §5.5).
- **Source-Active messages.** When a source registers, its RP sends an SA to its peers: "source
  `192.168.1.10` is sending to `239.1.1.5`, and I'm its RP" (§3). It repeats this every 60 seconds
  while the source is active (§5.1), and each peer keeps a cache of the SAs it has heard.
- **Acting on an SA.** If the RP receiving the SA has viewers for the group, (\*,G) state, it
  joins (S,G) towards the source, exactly as if a join had arrived for it (§3). The cache is what
  helps a viewer who tunes in later: the RP already knows the source and needn't wait for the next SA.
- **Loop prevention.** An SA can travel through several MSDP peers. Each accepts it only from the
  peer on the best path back to the originating RP: the *peer-RPF* rule (§10.1.3).
- **The originator ID.** That rule is why the RP address inside the SA must be the RP's own address. With the anycast address in it, `r3`
  would get an SA "from" an address it owns itself, and the check fails (RFC 3446 §3.1.3).
  `msdp originator-id` sets it.

```show
title: The RP Address inside an SA, with and without originator-id
text: Step through r3's peer-RPF check on two SAs from r2.
tables:
  "r3: SA cache":
    columns: [source, group, RP]
    rows: []
simulate:
  - caption: Without originator-id, r2 fills the SA's RP Address with the anycast address. r3 owns 10.255.0.100 itself, so the SA can't come from the peer toward it, and r3 drops it.
    send:
      - {path: [r2, r4, r3], label: "SA, RP 10.255.0.100", color: "#c92a2a", drop: peer-RPF fail, pdu: {proto: MSDP SA, Type: "1", RP Address: 10.255.0.100, Group: 239.1.1.5, Source: 192.168.1.10}}
  - caption: With originator-id 10.255.0.2, the SA names r2's own loopback. It came straight from that peer, so r3 accepts and caches it.
    send:
      - {path: [r2, r4, r3], label: "SA, RP 10.255.0.2", color: "#2b8a3e", pdu: {proto: MSDP SA, Type: "1", RP Address: 10.255.0.2, Group: 239.1.1.5, Source: 192.168.1.10}}
    tables: {"r3: SA cache": {set: [[192.168.1.10, 239.1.1.5, 10.255.0.2]]}}
```

The session runs between loopbacks, so its packets follow OSPF, which here goes round in a circle:
`r2` → `r4` → `r3` one way and `r3` → `r1` → `r2` the other.

**Predict:** which router opens the TCP connection? After the session comes up, which router will
`r3` join channel 2 towards, `r2` or `r1`?

Step through the session and the first SA as they will run after Task 2, or start the card and do
Task 2 to see the real packets on the r2–r4 link:

```show
title: MSDP session and Source-Active
text: Step through r2 and r3 opening their MSDP session and r2 telling r3 about channel 2's source.
live:
  link: r2:eth2
  filter: tcp port 639
simulate:
  - caption: "r2's loopback 10.255.0.2 is lower than r3's 10.255.0.3, so r2 connects and r3 listens. The SYN to port 639 follows OSPF round the circle: r2, r4, r3."
    send:
      - {path: [r2, r4, r3], label: "TCP open, port 639", color: "#1c7ed6", pdu: {proto: TCP SYN, Source IP: 10.255.0.2, Destination IP: 10.255.0.3, Destination port: 639}, tag: [Destination port]}
  - caption: "r3 accepts. Its reply takes the other way round the circle, r3, r1, r2, because that is OSPF's path back to 10.255.0.2."
    send:
      - {path: [r3, r1, r2], label: "TCP accept", color: "#1c7ed6", pdu: {proto: TCP SYN-ACK, Source IP: 10.255.0.3, Destination IP: 10.255.0.2, Source port: 639}, tag: [Source port]}
  - caption: The session is up. Keepalives every 60 seconds keep it that way; 75 seconds of silence would drop it.
    send:
      - {path: [r2, r4, r3], label: "Keepalive", color: "#1c7ed6", pdu: {proto: MSDP Keepalive, Type: "4"}}
  - caption: src's channel 2 registers with r2, so r2 sends r3 a Source-Active, with its own address 10.255.0.2 as RP Address thanks to originator-id.
    send:
      - {path: [r2, r4, r3], label: "SA: src → 239.1.1.5, RP r2", color: "#2b8a3e", pdu: {proto: MSDP SA, Type: "1", RP Address: 10.255.0.2, Group: 239.1.1.5, Source: 192.168.1.10}, tag: [Group, RP Address]}
  - caption: r3 has a viewer for 239.1.1.5, (*,G) from h1's router r4. It joins (S,G) towards the source, through r1, its RPF neighbor for 192.168.1.10.
    send:
      - {path: [r3, r1], label: "join (S,G)", color: "#1c7ed6", pdu: {proto: PIM Join/Prune, Upstream nbr: 10.0.2.0, Join: "(192.168.1.10, 239.1.1.5)"}, tag: [Join]}
  - caption: Channel 2 now flows from src through r1 and r3 down to r4 and h1. The two RPs never shared state, only one SA.
    send:
      - {path: [src, r1, r3, r4, h1], label: "channel 2", color: "#e8590c", pdu: {proto: UDP multicast, Source IP: 192.168.1.10, Destination IP: 239.1.1.5}, tag: [Destination IP]}
```

```show
title: The MSDP session, as tcpdump timed it
text: Step through what a capture on r2 saw after Task 2, between r2 and r3.
simplifies: "Bare TCP acknowledgments are left out; times count from r2's SYN, 32.1 s after Task 2."
scene:
  type: ladder
  parties: [{r2: "r2 10.255.0.2"}, {r3: "r3 10.255.0.3"}]
  from: "mcast-anycast-rp-msdp Task 2, tcpdump -tt -v tcp port 639 on r2, FRR 10.4.1"
simulate:
  - caption: r2 has the lower address, so it opens the TCP connection to port 639. It had been retrying every 30 s since Task 2, while r3 wasn't listening yet (show ip msdp peer said connecting).
    send:
      - {from: r2, to: r3, label: "open, port 639 (SYN)", time: "0 ms", pdu: {proto: TCP SYN, Source IP: 10.255.0.2, Destination IP: 10.255.0.3, Destination port: "639", Source port: "42913"}}
  - caption: r3 accepts 0.35 ms later. The reply came in on r2's eth1, the other way round the circle, as OSPF routes it.
    send:
      - {from: r3, to: r2, label: "accept (SYN-ACK)", time: "+0.35 ms", pdu: {proto: TCP SYN-ACK, Source IP: 10.255.0.3, Destination IP: 10.255.0.2, Source port: "639"}}
  - caption: "In the same millisecond r2 sends a keepalive, then one Source-Active (SA) with both sources it knows: src on 239.1.1.1 and on 239.1.1.5."
    send:
      - {from: r2, to: r3, label: "I'm here (Keepalive)", time: "+0.68 ms", pdu: {proto: MSDP Keepalive, Length: "3"}}
      - {from: r2, to: r3, label: "my sources (SA, 2 entries)", time: "+0.77 ms", pdu: {proto: MSDP SA, Length: "32", Entries: "2", RP Address: 10.255.0.2, Groups: "239.1.1.1, 239.1.1.5"}, new: [Entries, RP Address]}
    mark: {r3: {text: "SaCnt 2", tone: ok}}
  - caption: r3 answers with its own keepalive. Both sides are established.
    send:
      - {from: r3, to: r2, label: "I'm here (Keepalive)", time: "+1.36 ms"}
  - caption: "r2's next SA comes 30 s later, when its running 60 s timer fires, then one every 60 s while the sources are active. r3's keepalive comes every 60 s; r2 sends none, since its SAs already show it is alive."
    send:
      - {from: r2, to: r3, label: "my sources again (SA, 2)", time: "+29.994 s"}
      - {from: r3, to: r2, label: "I'm here (Keepalive)", time: "+60.004 s"}
      - {from: r2, to: r3, label: "my sources again (SA, 2)", time: "+89.994 s"}
```

**Task 2.** Peer `r2` and `r3` with MSDP, each from its own loopback, and give each its own address
as the originator of its SAs. On `r2`:

```on:r2
configure terminal
router pim
 msdp originator-id 10.255.0.2
 msdp peer 10.255.0.3 source 10.255.0.2
exit
end
show ip msdp peer
```

```vendors
ios-xe:
  cmd: |
    # Loopback0 holds the router's own address 10.255.0.2
    ip msdp peer 10.255.0.3 connect-source Loopback0
    ip msdp originator-id Loopback0
    show ip msdp peer
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring___msdp.html
junos:
  cmd: |
    set protocols msdp peer 10.255.0.3 local-address 10.255.0.2
    show msdp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/local-address-edit-protocols-msdp.html
sros:
  cmd: |
    /configure router "Base" msdp peer 10.255.0.3 local-address 10.255.0.2
    show router msdp peer
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/books/md-cli-command-reference/router-router_0.html#d51177
```

and the mirror image on `r3`:

```on:r3
configure terminal
router pim
 msdp originator-id 10.255.0.3
 msdp peer 10.255.0.2 source 10.255.0.3
exit
end
show ip msdp peer
show ip msdp sa
```

```vendors
ios-xe:
  cmd: |
    show ip msdp peer
    show ip msdp sa-cache
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring___msdp.html
junos:
  cmd: |
    show msdp
    show msdp source-active
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-msdp-source-active.html
sros:
  cmd: |
    show router msdp peer
    show router msdp source-active
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-s-commands-sess-2.html#ai9j784mui
```

Until `r3` is configured, `r2` shows the peer as `connecting`; it retries every 30 seconds, so the
session can take that long to come up (RFC 3618 §5.6). Start **Watch MSDP between r2 and r3 (90
s)** in **Tests** first if you'd like to see it open. Then run **New viewer: h1 tunes to 239.1.1.5
for 8 s** again.

### What happened

```text
r3# show ip msdp peer
Peer                       Local        State    Uptime   SaCnt
10.255.0.2            10.255.0.3  established  00:00:11       2
r3# show ip msdp sa
Source                     Group               RP  Local  SPT    Uptime
192.168.1.10           239.1.1.1       10.255.0.2      n    y  00:00:11
192.168.1.10           239.1.1.5       10.255.0.2      n    n  00:00:11
```

The MSDP capture shows `r2`, the lower address, opening the connection to `10.255.0.3.639`. The
first message after the Keepalive is `SA 2 entries`: both of `src`'s channels, in one message. `r3`
now lists them with RP `10.255.0.2`, the originator ID, not the anycast address.

When the new viewer tunes in, `r3` has (\*,G) for channel 2 and an SA for it. So it joins (S,G)
towards `src` out of `eth1`, to `r1`, not to `r2`. The join follows the unicast path to the source;
the SA only told `r3` that the source exists. `h1` reports `connected with 192.168.1.10`.

<details class="deeper"><summary>Going deeper: the MSDP session's life</summary>

A session that won't come up is stuck in some state, and the state says whose move it is. RFC 3618
§11 gives each peer a small state machine. The lower-address peer goes from `INACTIVE` to
`CONNECTING` and retries its TCP connection every 30 s (ConnectRetry). The higher-address peer sits in
`LISTEN`. Once the connection opens, both are `ESTABLISHED` and each sends a KeepAlive at once, so each
side knows the other is alive before any SA arrives.

Right after that, an RP should send every SA it has, not wait for the next 60 s period. That
is why the first message after the KeepAlive in the capture is `SA 2 entries` (§5.2).

After that, any MSDP
message restarts the 75 s hold timer, and each side sends a KeepAlive only when it has sent nothing
else for 60 s. If the hold timer runs out, the session closes and the state machine returns to DISABLED. Each cached SA has its own timer (§5.3) and expires unless it is heard again.

</details>

> **Think about it:** `SPT y` for channel 1 means `r3` already has that source's tree. Why did it
> have one before MSDP?

```show
title: An SA turns r3's empty shared tree into channel 2
text: Step through Task 2 and the new viewer.
simplifies: The TCP handshake is drawn as one segment; the session packets follow OSPF round the ring.
tables:
  "r3: show ip msdp sa":
    columns: [group, source, RP, SPT]
    rows: []
simulate:
  - caption: r2, 10.255.0.2, has the lower address, so it opens TCP to 10.255.0.3 port 639. Its packets follow OSPF via r4.
    send:
      - {path: [r2, r4, r3], label: "SYN to 639", color: "#1c7ed6", pdu: {proto: TCP, Source: 10.255.0.2, Destination: 10.255.0.3, Dst port: "639", Flags: SYN}}
    ports: {r3:eth2: {text: MSDP established, tone: ok}}
  - caption: r2 sends one SA with both of src's channels and its originator ID. r3 caches them.
    send:
      - {path: [r2, r4, r3], label: "SA 2 entries", color: "#f08c00", pdu: {proto: MSDP SA, Type: "1", Entry Count: "2", RP Address: 10.255.0.2, Groups: "239.1.1.1, 239.1.1.5", Source: 192.168.1.10}}
    tables: {"r3: show ip msdp sa": {set: [[239.1.1.1, 192.168.1.10, 10.255.0.2, y], [239.1.1.5, 192.168.1.10, 10.255.0.2, n]]}}
  - caption: h1 tunes to channel 2. r3 has (*,G) for it and an SA, so it joins (S,G) out of eth1 toward r1, the unicast path to src, not toward r2.
    send:
      - {path: [h1, r4, r3], label: "join (*,239.1.1.5)", color: "#7048e8"}
      - {path: [r3, r1], label: "join (S,G)", color: "#7048e8", at: 1.2, pdu: {proto: PIM Join/Prune, Type: "3", Upstream Nbr: 10.0.2.0, Group: 239.1.1.5, Joins: "192.168.1.10 (S)"}}
    tables: {"r3: show ip msdp sa": {set: [[239.1.1.5, 192.168.1.10, 10.255.0.2, y]]}}
  - caption: Channel 2 reaches h1 along r1, r3, r4.
    send:
      - {path: [src, r1, r3, r4, h1], label: "channel 2", color: "#e8590c"}
```

### What if an RP fails?

Anycast RP's failover is just an OSPF route change. Start **Channel 1 on h1, packets per second
(40 s)** in **Tests**, then pull both of `r3`'s links:

```console
labctl link mcast-anycast-rp-msdp r3:eth1 down
labctl link mcast-anycast-rp-msdp r3:eth2 down
```

```on:r4
show ip route 10.255.0.100
show ip mroute
```

When we ran it, the count stayed at about ten packets a second throughout. Within a second, OSPF
moved both `r4`'s route to the RP and its route to `src` onto `eth1`, towards `r2`. `r4` sent its
joins there, and `r2` already knew `src`, because `r1` registers with it. A new viewer works at once
too.

Pull `r2`'s links instead, and channel 1 doesn't notice at all: its tree never passed `r2`. Put
the links back (`… up`) before you go on.

```show
title: r3 fails, and OSPF is the failover
text: Step through pulling both of r3's links.
simplifies: OSPF reconvergence is folded into one step.
tables:
  "r4: routes":
    columns: [to, via]
    rows:
      - [10.255.0.100, "eth2 (r3)"]
      - [192.168.1.10, "eth2 (r3)"]
simulate:
  - caption: Channel 1 runs src, r1, r3, r4.
    send:
      - {path: [src, r1, r3, r4, h1], label: "channel 1", color: "#e8590c"}
  - caption: Both of r3's links go down. OSPF withdraws r3's copy of 10.255.0.100 and its path to src. r4's routes move to eth1, toward r2.
    links: {r3:eth1: down, r3:eth2: down}
    tables: {"r4: routes": {set: [[10.255.0.100, "eth1 (r2)"], [192.168.1.10, "eth1 (r2)"]]}}
  - caption: r4 sends its joins out of eth1. r2 already knows src because r1 registers with it, so nothing is missing.
    send:
      - {path: [r4, r2], label: "join (*,G) + (S,G)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Upstream Nbr: 10.0.3.0, Group: 239.1.1.1, Joins: "(*,G) and 192.168.1.10 (S)"}}
  - caption: Channel 1 keeps flowing at about ten packets a second, with no RP mapping changed anywhere.
    send:
      - {path: [src, r1, r2, r4, h1], label: "channel 1", color: "#e8590c"}
```

```quiz
question: "After Task 2, r3 gets an SA for (192.168.1.10, 239.1.1.5) and a viewer joins. Which way does r3 send its (S,G) join?"
choices:
  - text: "Out of eth1 to r1, along its unicast path to src"
    correct: true
    why: "The SA only says the source exists; PIM joins follow RPF toward the source, not toward the RP that sent the SA."
  - text: "To r2, which sent the SA"
    why: "r2 isn't on r3's path to src, so joining it would add a detour."
  - text: "Nowhere: the data arrives inside further SAs"
    why: "Data flows on a native PIM tree; SAs only announce sources."
```

```quiz
question: "Which router opens the MSDP TCP connection, and what does r2 show until r3 is configured?"
choices:
  - text: "r2, the lower address 10.255.0.2; it shows the peer as connecting and retries every 30 s"
    correct: true
    why: "The lower address is active; the ConnectRetry-Period is 30 s, so the session can take that long to come up."
  - text: "r3, the higher address; r2 shows established at once"
    why: "The higher address listens; nothing is established until both sides are configured."
  - text: "Whichever is configured first"
    why: "The role is fixed by address, not by order."
```

```quiz
question: "You pull r2's links instead of r3's. What happens to channel 1 on h1?"
choices:
  - text: "Nothing: its (S,G) tree runs src, r1, r3, r4 and never passed r2"
    correct: true
    why: "A running stream on the shortest-path tree doesn't need the RP; only new joins and sources do, and they now find r3."
  - text: "It stops until r2 returns"
    why: "r3 owns 10.255.0.100 too, and the stream's tree never used r2."
  - text: "It pauses for the 75 s MSDP hold time"
    why: "MSDP state doesn't carry the data; the tree is pure PIM."
```

## Part 3 — BSR: finding the RP without static config

### The idea

Every router still has `rp 10.255.0.100 239.0.0.0/8` typed in. Add a router and someone must
remember the line; move a group range and someone must change every router. PIM's BSR mechanism
lets the RPs announce themselves instead, and every router learns the mapping (RFC 5059).

It's the office noticeboard: one person is chosen to keep it, anyone who runs a service hands them
a card, and the board is copied to every floor.

RFC 5059, which defines the mechanism, names two faults
of typing the address in everywhere: that doesn't scale, and without anycast RP it can't adapt when
something fails ([RFC 5059 §1.1](https://www.rfc-editor.org/rfc/rfc5059.html#section-1.1)).

### How it works

1. **Elect a BSR.** Routers configured as *candidate BSRs* send bootstrap messages. The highest
   priority wins, and the highest address breaks a tie (RFC 5059 §3.1).
2. **Candidate RPs report to it.** Each candidate RP sends a unicast candidate-RP advertisement
   to the BSR: "I'll serve `239.0.0.0/8` at `10.255.0.100`, priority 192" (§3.2).
3. **The BSR floods the RP set.** Its bootstrap message lists every group range and its candidate
   RPs. It goes to `224.0.0.13`, all PIM routers, with TTL 1. Each router accepts it, checks it
   came from its neighbor towards the BSR, and sends it on, hop by hop (§3.4). It repeats every
   60 seconds (§5).
4. **Each router picks the RP.** For each group, the lowest priority wins; between equal
   priorities a hash of the group and RP address spreads groups across RPs (RFC 7761 §4.7.2).

```mermaid
sequenceDiagram
  participant r3 as r3 (candidate RP)
  participant r2 as r2 (BSR)
  participant r4
  participant r1
  r3->>r2: candidate-RP advertisement (unicast)
  r2->>r4: bootstrap: 239.0.0.0/8 → 10.255.0.100
  r4->>r3: bootstrap (copied on)
  r2->>r1: bootstrap
```

Both RPs advertise the same anycast address, so the RP set has one entry, and anycast still
decides which router answers. Give `r2` priority 20 and `r3` 10, so `r2` is the BSR and `r3` takes
over if it fails.

```show
title: Bootstrap messages, hop by hop
text: Step through the BSR learning the candidate RPs and flooding the RP set, or start the card and do Task 3 to see the real bootstraps on the r3–r4 link.
live:
  link: r3:eth2
  filter: pim
  match: Bootstrap
simulate:
  - caption: r2 has won the BSR election with priority 20. r3, a candidate RP, sends it a unicast candidate-RP advertisement offering 239.0.0.0/8 at the anycast address 10.255.0.100.
    send:
      - {path: [r3, r1, r2], label: "candidate-RP adv", color: "#1c7ed6", pdu: {proto: PIM Candidate-RP-Adv, Destination IP: 10.255.0.2, RP: 10.255.0.100, Group range: 239.0.0.0/8, Priority: "192"}, tag: [RP, Group range]}
  - caption: "r2 floods a bootstrap message out of every PIM interface to 224.0.0.13 with TTL 1. It lists the RP set: 239.0.0.0/8 at 10.255.0.100, one entry, since both RPs offered the same address."
    send:
      - {from: r2, to: r4, label: "bootstrap", color: "#2b8a3e", pdu: {proto: PIM Bootstrap, Destination IP: 224.0.0.13, BSR: 10.255.0.2, Group range: 239.0.0.0/8, RP: 10.255.0.100}, tag: [BSR, RP]}
      - {from: r2, to: r1, label: "bootstrap", color: "#2b8a3e", pdu: {proto: PIM Bootstrap, Destination IP: 224.0.0.13, BSR: 10.255.0.2, Group range: 239.0.0.0/8, RP: 10.255.0.100}, tag: [BSR, RP]}
  - caption: r4 and r1 each check the bootstrap arrived from their neighbor towards the BSR, keep the RP set, and send a fresh copy on hop by hop. Both copies reach r3; it keeps the one from its RPF neighbor towards 10.255.0.2.
    send:
      - {from: r4, to: r3, label: "bootstrap", color: "#2b8a3e", pdu: {proto: PIM Bootstrap, Destination IP: 224.0.0.13, BSR: 10.255.0.2, RP: 10.255.0.100}, tag: [BSR]}
      - {from: r1, to: r3, label: "bootstrap", color: "#2b8a3e", pdu: {proto: PIM Bootstrap, Destination IP: 224.0.0.13, BSR: 10.255.0.2, RP: 10.255.0.100}, tag: [BSR]}
```

**Predict:** after you add the candidates, but before you remove the static `rp` lines, which
mapping will `show ip pim rp-info` use?

**Task 3.** Make `r2` and `r3` candidate BSRs and candidate RPs, then remove the static RP from all
four routers. On `r2`:

```on:r2
configure terminal
router pim
 bsr candidate-bsr priority 20 source address 10.255.0.2
 bsr candidate-rp source address 10.255.0.100
 bsr candidate-rp group 239.0.0.0/8
exit
end
```

```vendors
ios-xe:
  cmd: |
    # Loopback0 is 10.255.0.2, Loopback1 the anycast 10.255.0.100;
    # 0 is the hash mask length, 10 an access list permitting 239.0.0.0/8
    ip pim bsr-candidate Loopback0 0 20
    ip pim rp-candidate Loopback1 group-list 10
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html
sros:
  cmd: |
    /configure router "Base" pim rp ipv4 bsr-candidate address 10.255.0.2
    /configure router "Base" pim rp ipv4 bsr-candidate priority 20
    /configure router "Base" pim rp ipv4 rp-candidate address 10.255.0.100
    /configure router "Base" pim rp ipv4 rp-candidate group-range 239.0.0.0/8
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/books/md-cli-command-reference/router-router_0.html#d52171
```

On `r3` the same, with `priority 10 source address 10.255.0.3` for the BSR. Wait for a bootstrap
message, then look on `r1` and `r4`:

```on:r4
show ip pim bsr
show ip pim bsr rp-info
show ip pim rp-info
```

```vendors
ios-xe:
  cmd: |
    show ip pim bsr-router
    show ip pim rp mapping
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html
junos:
  cmd: |
    show pim bootstrap
    show pim rps
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-pim-bootstrap.html
sros:
  cmd: |
    # the elected BSR is in show router pim status
    show router pim status
    show router pim rp
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-s-commands-stat-3.html#ai9j784m3p
```

Then, on each of `r1`, `r2`, `r3` and `r4`:

```on:r1
configure terminal
router pim
 no rp 10.255.0.100 239.0.0.0/8
exit
end
show ip pim rp-info
```

```vendors
junos:
  cmd: show pim rps
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-pim-rps.html
```

### What happened

```text
r4# show ip pim bsr
Current preferred BSR address: 10.255.0.2
Priority        Fragment-Tag       State           UpTime
  20              11565           ACCEPT_PREFERRED    00:00:40
r4# show ip pim rp-info
 RP address    group/prefix-list  OIF   I am RP  Source  Group-Type
 10.255.0.100  239.0.0.0/8        eth2  no       BSR     ASM
```

Until you removed the static line, `rp-info` still said `Static`. FRR prefers a configured RP over
one learned from the BSR, so the two can coexist during a migration.

**Watch bootstrap messages on r4 (70 s)** shows the same bootstrap crossing the `r3`–`r4` link in
both directions, a fraction of a millisecond apart:

```text
10.0.4.1 > 224.0.0.13: PIMv2, length 36
  Bootstrap, tag=2d2f hashmlen=30 BSRprio=20 BSR=10.255.0.2 (group0: 239.0.0.0/8
  RPcnt=1 FRPcnt=1 RP0=10.255.0.100,holdtime=2m31s,prio=192)
10.0.4.0 > 224.0.0.13: PIMv2, length 36
  Bootstrap, tag=2d2f ... (the same message, from r3)
```

Every router copies the bootstrap out of all its PIM interfaces, with TTL 1 on every hop. `r4` got
it from `r2` and sent it on to `r3`; `r3` got it from `r1` and sent it on to `r4`. RFC 5059 §3.1.3
has each router accept only the copy from its neighbor towards the BSR (`r4`: `r2`, `r3`: `r1`) and
drop the other: the RPF check that stops the flood from looping.

Sending a copy back where it came from looks wasteful, but the RFC gives a reason. Routers sharing one
Local Area Network (LAN) may disagree about which neighbor leads to the BSR, and one of them might accept only the re-sent
copy ([RFC 5059 §3.4](https://www.rfc-editor.org/rfc/rfc5059.html#section-3.4)).

`RPcnt=1`: the two candidate RPs collapsed into one entry, because they announced the same address.
The holdtime of about 150 seconds is 2.5 × the 60-second advertisement interval (RFC 5059 §4.2): if
both RPs stop advertising, the mapping times out. Run **New viewer: h1 tunes to 239.1.1.5 for 8 s**
once more: nothing about the data path changed, only how routers learned the RP's address.

<details class="deeper"><summary>Going deeper: the BSR states and the hash</summary>

RFC 5059 §3.1 gives every router a bootstrap state. A router that is not a candidate has these:

- **AcceptAny**, where it starts: it will take the first bootstrap it hears.
- **AcceptPreferred**: it has a BSR and accepts only bootstraps from that one or a better one. This
  is the `ACCEPT_PREFERRED` that `r4` shows.
- **NoInfo**: exists only for a region with its own scoped groups that the router hasn't heard of yet.

A candidate BSR moves between three others:

- **Candidate**: another router is the preferred BSR for now.
- **Pending**: it believes it should win and waits a while before announcing, less if its priority is
  high, to cut control traffic during the election.
- **Elected**: it is the BSR now.

The `tag` in the bootstrap is the fragment tag: every fragment of one RP set carries the same random
number, so a router knows which pieces belong together.

When several candidate RPs serve the same range with the same priority, every router runs the same
hash (RFC 7761 §4.7.2) for each group G, mask M and candidate address C:
`(1103515245 × ((1103515245 × (G AND M) + 12345) XOR C) + 12345) mod 2³¹`. The highest value wins.
With the default mask length of 30, groups that differ only in their last two bits get the same
result and so the same RP; a shorter mask keeps larger blocks of groups together.

</details>

```show
title: Static first, then BSR, and the bootstrap's RPF check
text: Step through Task 3 as r4 sees it.
tables:
  "r4: show ip pim rp-info":
    columns: [RP, group, Source]
    rows:
      - [10.255.0.100, 239.0.0.0/8, Static]
simulate:
  - caption: r3 sends a unicast candidate-RP advertisement to r2, the elected BSR with priority 20.
    send:
      - {path: [r3, r1, r2], label: candidate-RP adv, color: "#f08c00", pdu: {proto: PIM C-RP-Adv, Type: "8", RP Address: 10.255.0.100, Prefix: 239.0.0.0/8, Priority: "192", Holdtime: 150 s}}
  - caption: r2 floods a bootstrap to 224.0.0.13 with TTL 1. r4 gets it on eth1 from r2, its RPF neighbor toward 10.255.0.2, and accepts it.
    send:
      - {path: [r2, r4], label: bootstrap, color: "#2b8a3e", pdu: {proto: PIM Bootstrap, Type: "4", Source: 10.0.3.0, Destination: 224.0.0.13, TTL: "1", BSR Address: 10.255.0.2, BSR Priority: "20", Hash Mask: "30", RP-set: "10.255.0.100 239.0.0.0/8"}}
  - caption: The copy r3 sends on to r4 arrives on eth2, not the RPF interface toward the BSR, so r4 drops it.
    send:
      - {path: [r2, r1, r3, r4], label: bootstrap copy, color: "#c92a2a", drop: not from RPF neighbor}
  - caption: rp-info still says Static. FRR prefers the configured RP for the same range, so the two coexist during migration.
    ports: {r4:eth1: {text: BSR learned, tone: info}}
  - caption: Once the static line is removed on every router, the same mapping is learned from the BSR. Nothing on the data path changes.
    tables: {"r4: show ip pim rp-info": {set: [[10.255.0.100, 239.0.0.0/8, BSR]]}}
```

```show
title: What r4 prints once the bootstrap router runs
text: Step through r4's view after Task 3, then the bootstrap messages it sees.
simplifies: "The bootstrap capture is trimmed as above; show ip pim bsr rp-info is left out."
scene: {type: terminal, host: r4, prompt: "#", from: "mcast-anycast-rp-msdp Task 3, vtysh and tcpdump on r4 (output above)"}
simulate:
  - caption: "r2, priority 20, won the election to hand out the list of meeting points: it is the bootstrap router (BSR). r4 accepts bootstraps only from it or a better one (ACCEPT_PREFERRED)."
    run:
      cmd: show ip pim bsr
      out: |
        Current preferred BSR address: 10.255.0.2
        Priority        Fragment-Tag       State           UpTime
          20              11565           ACCEPT_PREFERRED    00:00:40
      hl: {10.255.0.2: ok, ACCEPT_PREFERRED: info}
  - caption: Once the static line is gone, the meeting point (RP) for 239.0.0.0/8 is still the shared anycast address 10.255.0.100, now learned from the BSR.
    run:
      cmd: show ip pim rp-info
      out: |
         RP address    group/prefix-list  OIF   I am RP  Source  Group-Type
         10.255.0.100  239.0.0.0/8        eth2  no       BSR     ASM
      hl: {BSR: ok}
  - caption: A bootstrap arrives from r2's side of the ring with TTL 1. Both candidate meeting points announced the same address, so the list it carries (the RP-set) holds one entry (RPcnt=1).
    run:
      cmd: "timeout 70 tcpdump -lnvi eth2 'pim and not ip[20] = 0x20'"
      out: |
        10.0.4.1 > 224.0.0.13: PIMv2, length 36
          Bootstrap, tag=2d2f hashmlen=30 BSRprio=20 BSR=10.255.0.2 (group0: 239.0.0.0/8
          RPcnt=1 FRPcnt=1 RP0=10.255.0.100,holdtime=2m31s,prio=192)
      hl: {RPcnt=1: info, holdtime=2m31s: info}
  - caption: A fraction of a millisecond later the same message crosses the link the other way. Each router keeps only the copy from its neighbor on the way back to the BSR (the RPF check), which stops the flood looping.
    run:
      out: |
        10.0.4.0 > 224.0.0.13: PIMv2, length 36
          Bootstrap, tag=2d2f ... (the same message, from r3)
      hl: {10.0.4.0 > 224.0.0.13: warn}
```

```quiz
question: "After adding the BSR candidates but before removing the static `rp` lines, what does `show ip pim rp-info` say on r4?"
choices:
  - text: "Source Static: FRR prefers the configured RP over the BSR-learned one for the same range"
    correct: true
    why: "That lets you add BSR first and remove the static lines afterwards without a gap."
  - text: "Source BSR, as soon as the first bootstrap arrives"
    why: "In FRR static wins for the same range until it's removed."
  - text: "Two RP entries, one of each"
    why: "Both map 239.0.0.0/8 to 10.255.0.100; only one source is shown, and static wins."
```

```quiz
question: "Why does the RP set have only one entry, RPcnt=1, when r2 and r3 are both candidate RPs?"
choices:
  - text: "Both advertise the same anycast address, 10.255.0.100, so they collapse into one entry"
    correct: true
    why: "BSR distributes the mapping; anycast and OSPF still decide which router answers."
  - text: "Only the elected BSR can be an RP"
    why: "Any candidate RP can be in the set; here both name the same address."
  - text: "r3's advertisement failed"
    why: "It reached r2; the entries merged because the address is the same."
```

## Implementation notes

- **BSR tie-break.** With both candidates at priority 20, FRR 10.4.1 elected `r3` (`10.255.0.3`),
  the higher address, as RFC 5059 §3.1 says, and `r2` showed `Elected: No` (a run of this lab, after
  `no bsr candidate-bsr` on `r3`). Changing only the priority on a router that already had the line left the
  source address at `0.0.0.0` in that run, and `r3` never became a candidate. Remove the old
  candidate line first, then configure the new one.
- **Static beats BSR** for the same range in FRR (`Source Static` in `rp-info`), so add the
  candidates before you remove the static lines.
- **`msdp originator-id`.** Without it FRR puts the RP address, the anycast address, in its SAs,
  which RFC 3446 §3.1.3 says breaks the peer-RPF check. `show ip msdp sa` on the originating RP
  shows `RP -` and `Local y` for its own sources.
- **RFC 4610** does anycast RP without MSDP: an RP copies each register to the other RPs. FRR's
  documentation lists no commands for it, so this lab uses MSDP (RFC 3446).

## Summary

- One RP is a single point of failure for everything new: new viewers, new channels and restarted sources. A stream that has switched to the shortest-path tree no longer needs it.
- You made r3 a second RP by giving it the same /32 address as r2. OSPF then took r1 to r2 and r4 to r3, and no other router's RP configuration changed.
- That split the network in two: src was registered at r2, the new viewer's join went to r3, and r3 had no source. Channel 1 kept flowing, because its (S,G) tree doesn't pass any RP.
- MSDP joined the halves. r2 sent r3 a Source-Active message for both channels, and r3 then joined (S,G) towards src through r1, not through r2.
- Each RP puts its own address, not the anycast address, in its SAs. Otherwise the peer-RPF check fails on the other RP, which owns that address itself.
- When you pulled the links of r3, the failover was just an OSPF route change: r4 moved its route to the RP, and its joins, to r2.
- With BSR, candidate RPs report to an elected bootstrap router, which floods the mapping hop by hop, so no router needs a static RP line. In FRR a static RP wins until you remove it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Anycast RP | the same RP address on two or more routers; the unicast table leads each router to the nearest | Part 1 — Two routers, one RP address |
| Unique loopback | each RP's own address, used as its OSPF router ID and to peer with the other RP | Anycast RP: two routers, one address (Part 1) |
| MSDP | the protocol RPs use to share their sources, over a TCP session on port 639 | Part 2 — MSDP: the RPs tell each other about sources |
| Source-Active (SA) message | tells a peer that a source is sending to a group, and which RP it registered with | Part 2 — MSDP: the RPs tell each other about sources |
| SA cache | the SAs an RP has heard, kept so that it already knows the source when a viewer tunes in later | Part 2 — MSDP: the RPs tell each other about sources |
| Flood-and-join | every RP hears about every source, and joins only those its own viewers asked for | The RPs share their sources (Part 2) |
| Peer-RPF | accept an SA only from the peer on the best path back to the originating RP | Part 2 — MSDP: the RPs tell each other about sources |
| Originator ID | the RP's own address, written in its SAs as the RP address | Part 2 — MSDP: the RPs tell each other about sources |
| Bootstrap router (BSR) | the elected router that floods the RP set to every other router | Part 3 — BSR: finding the RP without static config |
| Candidate RP | a router that offers itself to the BSR as RP for a group range | Part 3 — BSR: finding the RP without static config |
| RP set | the list of group ranges and their candidate RPs, carried in the bootstrap message | Part 3 — BSR: finding the RP without static config |

## Verify

```console
labctl check mcast-anycast-rp-msdp
```

## Further consideration

1. Five RPs share one anycast address. How many MSDP sessions do they need, and what does an MSDP
   mesh group (RFC 3618 §10.2) save?
2. Anycast RP fails over as fast as the IGP. What would slow it down if the RPs' links stayed up
   but `pimd`, FRR's PIM daemon, crashed on one of them?
3. Any router configured as a candidate RP or BSR is believed. What could a compromised or
   misconfigured router do with that, and how would you limit it at the edges of the PIM domain?
4. Your company merges with another that runs its own RP. What would you peer with MSDP, and which
   SAs would you filter in each direction?

## Reference

- [RFC 3446 §3.1–3.2](https://www.rfc-editor.org/rfc/rfc3446.html#section-3): anycast RP with MSDP, the
  rules for addresses, unique originator addresses (Parts 1 and 2)
- [RFC 3446 §1, §2.2 and §4.1.1](https://www.rfc-editor.org/rfc/rfc3446.html#section-1): the goals, the distant-RP example,
  and what unstable unicast routing does (Concepts, Part 1)
- [RFC 4611 §1.1](https://www.rfc-editor.org/rfc/rfc4611.html#section-1.1): how readvertising every 60 seconds limits MSDP (Concepts)
- [RFC 2117](https://www.rfc-editor.org/rfc/rfc2117.html): PIM sparse mode, June 1997, with the first bootstrap router (Introduction)
- [FRR source, pimd/pim_msdp.h, 10.4.1](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_msdp.h): FRR's
  210 s cache time (Concepts)
- [RFC 3618](https://www.rfc-editor.org/rfc/rfc3618.html): MSDP. §3 SA messages; §5 timers, including
  sending cached SAs to a new peer (§5.2) and SA-State (§5.3); §10 peer-RPF flooding and mesh
  groups; §11 the TCP connection and the peer state machine (lower address connects, higher
  listens, ConnectRetry 30 s, hold 75 s, KeepAlive 60 s); §12.1 and §12.2 the TLV layout (Concepts, Part 2)
- [RFC 4610 §1–3](https://www.rfc-editor.org/rfc/rfc4610.html#section-3): anycast RP without MSDP
  (Implementation notes)
- [RFC 5059](https://www.rfc-editor.org/rfc/rfc5059.html): BSR. §3 election, candidate-RP
  advertisements and bootstrap flooding; §1.1 why static mappings fall short, and why all routers must agree; §3.1 the
  states AcceptAny, AcceptPreferred, NoInfo (scope zones only), and Candidate, Pending, Elected; §3.1.3 the RPF check on a bootstrap; §3.4
  sending a bootstrap out of the interface it came in on; §6.1 what a false BSR can do; §4.1 the fragment tag; §5 timers and the default hash mask length of
  30 (Part 3)
- [RFC 7761 §4.7](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.7): choosing an RP from the RP
  set, and the RP hash function (§4.7.2) (Part 3)
- [FRR: PIM](https://docs.frrouting.org/en/latest/pim.html): `msdp peer`, `msdp originator-id`,
  `bsr candidate-bsr`, `bsr candidate-rp`, `show ip msdp`, `show ip pim bsr` (Tasks 2 and 3)
- [Junos: show msdp source-active](https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast/topics/ref/command/show-msdp-source-active.html)
  and [show pim bootstrap](https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-pim-bootstrap.html):
  the same views on Junos
- [FRR `zebra/router-id.c`, stable/10.4](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/router-id.c): automatic router ID, highest loopback address first, then highest address
- [RFC 2328 §13.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-13.4): receiving self-originated link-state advertisements (LSAs), the effect of a duplicate router ID

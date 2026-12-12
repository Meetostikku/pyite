# RP redundancy: anycast RP and MSDP

## Scenario

The company from `mcast-pim-sm` still streams two channels from `src`: channel 1, the all-hands
meeting on `239.1.1.1`, and channel 2, a training feed on `239.1.1.5`. Every new viewer and every new source depends on one
router, `r2`, the rendezvous point (RP) at `10.255.0.100`. If `r2` dies, nobody new can tune in.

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

All four routers run Open Shortest Path First (OSPF) and Protocol Independent Multicast (PIM)
sparse mode on every link. Links cost 10, except the two marked 20: `r1` is closest to `r2`, and
`r4` is closest to `r3`.

## Concepts for this lab

If you want the full background on Anycast Rendezvous Point (RP), the Multicast Source Discovery
Protocol (MSDP), and the Bootstrap Router (BSR) mechanism, read `mcast-reading-rp-redundancy`.
Everything you need to run and understand this lab is taught here.

### Why one RP is a single point of failure, and how Anycast RP fixes it

In Any-Source Multicast (ASM), active streams that have switched to the Shortest-Path Tree (SPT) no
longer cross the RP — but every new viewer (`(*,G)` Join) and every new source (PIM Register) depends
on it. If a single RP fails, new joins stall until routers learn a new RP.

**Anycast RP** (Request for Comments (RFC) 3446 §3.1) assigns the **same `/32` RP address**
(`10.255.0.100/32` here) to loopbacks on two or more routers and advertises it in the Interior Gateway
Protocol (IGP) (OSPF). Every PIM router maps `239.0.0.0/8` to `10.255.0.100`, and OSPF routes each
router to whichever RP is closest. If one RP fails, OSPF reconverges to the surviving RP with no PIM
RP-mapping change; how fast depends on how OSPF detects the failure and on its timers. Each RP keeps its own **unique loopback** (`10.255.0.2`,
`10.255.0.3`) for its OSPF router ID and inter-RP peering.

The catch is **split-brain discovery**: a source's First-Hop Router (FHR) registers with its nearest
RP (`r2`), while a viewer's Last-Hop Router (LHR) joins `(*,G)` at *its* nearest RP (`r3`). Unless the
RPs synchronise their active sources, `r3` has an empty shared tree and new viewers see nothing.

### MSDP: synchronising active sources across RPs

**MSDP** (RFC 3618) runs over Transmission Control Protocol (TCP) **port 639** between the RPs' unique
loopbacks. The peer with the **lower IPv4 address** is active and opens the TCP connection; the higher
address listens passively (§11). Messages use Type-Length-Value (TLV) framing (§12.2): `Type 1`
**IPv4 Source-Active (SA)**, `Type 2` SA-Request, `Type 3` SA-Response, and `Type 4` **KeepAlive**.

```figure
type: header
title: "MSDP IPv4 Source-Active TLV"
note: "Layout from RFC 3618 §12.2.1."
fields:
  - {name: "Type", bits: 8, value: 1, about: "1 = IPv4 Source-Active (SA) TLV"}
  - {name: "Length", bits: 16, about: "Total TLV length in bytes, including Type and Length"}
  - {name: "Entry Count", short: "Count", bits: 8, about: "Number of 12-byte (S,G) entries that follow"}
  - {name: "RP Address", bits: 32, highlight: true, about: "Originating RP's unique loopback (e.g. 10.255.0.2), used for Peer-RPF"}
  - {name: "Reserved", bits: 24, value: 0, about: "Zeroed on transmission, ignored on receipt (starts each entry)"}
  - {name: "Source Prefix Length", short: "Sprefix Len", bits: 8, value: 32, about: "Mask length of the source address; always 32 for an IPv4 host"}
  - {name: "Group Address", bits: 32, about: "IPv4 multicast group address (G)"}
  - {name: "Source Address", bits: 32, highlight: true, about: "IPv4 address of the active multicast source (S)"}
  - {name: "Encapsulated Data Packet", bytes: var, about: "Optional IPv4 multicast data packet for bursty sources"}
```

- **SA advertisement and cache:** When a source registers with `r2`, `r2` sends an SA naming `(S, G,
  RP)` to `r3` and repeats it every `60 s` (`SA-Advertisement-Period`, §5.1). `r3` caches the SA
  (`SA-State-Period ≥ 90 s`, §5.3). Whenever `r3` has `(*,G)` receivers, it immediately sends a native
  **PIM Join `(S,G)`** directly toward `S` along its own Reverse Path Forwarding (RPF) interface — not
  toward `r2`.
- **Timers:** KeepAlive every `60 s` (§5.5), Peer Hold `75 s` (§5.4), ConnectRetry `30 s` (§5.6).
- **Peer-RPF and `originator-id`:** To stop SA flooding loops, a receiving RP accepts an SA only if it
  arrived from the MSDP peer on the best unicast path toward the `RP` field inside the SA (§10.1.3).
  Therefore each Anycast RP must set `msdp originator-id` to its **unique loopback**, never the shared
  anycast address (RFC 3446 §3.1.3) — otherwise `r3` would see its own anycast IP as the originator and
  drop the SA. (In networks with three or more RPs, **MSDP mesh groups**, §10.2, prevent redundant
  flooding.)

### PIM Bootstrap Router (BSR): dynamic RP discovery

**BSR** (RFC 5059) replaces static `rp` lines on every router:

1. **Candidate-BSR (C-BSR) election (§3.1):** C-BSRs flood **Bootstrap Messages (BSMs)** (PIM type `4`).
   The **highest priority** wins (`0–255`), with highest Internet Protocol (IP) address as tie-break.
2. **Candidate-RP (C-RP) advertisements (§3.2):** C-RPs unicast **C-RP-Adv** (PIM type `8`) to the
   elected BSR every `60 s` (`C_RP_Adv_Period`), with `RP_Holdtime` `150 s` (`2.5 × 60 s`). Both
   Anycast RPs advertise `10.255.0.100`, collapsing into one RP-set entry.
3. **Hop-by-hop BSM flooding (§3.4, §5):** Every `60 s` (`BS_Period`; timeout `BS_Timeout = 130 s`),
   the elected BSR floods the RP-set in a BSM to `224.0.0.13` with Time to Live (TTL) `1`. Each router
   runs an RPF check toward the BSR, accepting only the copy from its RPF neighbor and copying it out
   of all other PIM interfaces.
4. **RP selection (RFC 7761 §4.7.1):** Each router maps group `G` using longest matching prefix →
   **lowest** C-RP priority → highest hash (using the BSM's **Hash Mask Length**, default `30`) →
   highest IP. In Free Range Routing (FRR), a static RP beats BSR for the same prefix, allowing clean
   migration.

### Reading the `show` output in this lab

| Command | Column | Meaning |
|---|---|---|
| `show ip msdp peer` | `Peer` / `Local` / `State` / `SaCnt` | Remote and local unique loopbacks, TCP session state (`connecting` / `established`), and number of SAs learned from that peer |
| `show ip msdp sa` | `Source` / `Group` / `RP` | Active `(S,G)` pair and the originating RP's `originator-id` (`-` for locally originated SAs) |
| | `Local` / `SPT` | `y` if originated by this RP (`n` if learned via MSDP); `y` if this RP has joined the `(S,G)` SPT |
| `show ip pim bsr` | `Priority` / `Fragment-Tag` / `State` | Elected BSR priority, BSM fragment identifier, and BSR state machine state (`ACCEPT_PREFERRED` on non-BSR routers) |
| `show ip pim rp-info` | `OIF` / `I am RP` / `Source` / `Group-Type` | Outgoing RPF interface toward the RP, whether this router owns the RP IP, how it was learned (`Static` vs `BSR`), and `ASM` vs `SSM` |

## Before you start

- `mcast-reading-rp-redundancy`: Anycast RP, MSDP, and PIM BSR in depth.
- `mcast-pim-sm`: the RP, registers, the shared tree, and the switch to the shortest-path tree.
- `ospf-lsdb-spf`: OSPF costs and the shortest path.

## Part 1 — Two routers, one RP address

### The idea

An RP is a meeting point: the source's router tells it "I have `src`", and the viewers' routers ask
it for the group. Once a viewer's router has seen the first packet it joins the source directly,
so a running stream no longer needs the RP. Everything *new* does: a new viewer, a new channel, a
source that restarts. One RP is a single point of failure for all of them.

A backup RP with a different address doesn't fix that by itself: every router must agree on one RP
per group, so failing over means reconfiguring every router, or a protocol to do it. Anycast RP
uses a trick from unicast routing instead (Request for Comments (RFC) 3446 §3.1).

### How it works

Give two routers the *same* address, here `10.255.0.100/32` on a loopback, and advertise it in
the Interior Gateway Protocol (IGP), OSPF here. Every router still has one RP address in its
config. The unicast table decides which of the two that address leads to: the nearest one.

It's like a taxi company with one phone number and two call centres: the phone network connects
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
- the anycast address is never a router ID, or OSPF would see two routers with one name;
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

**Predict:** once `r3` owns `10.255.0.100` too, which RP will `r1` use, and which will `r4`? What
happens to channel 1, which `h1` already watches, and to a viewer who tunes to channel 2 now?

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

Run **Watch channel 1 on h1** in **Tests**, then **New viewer: h1 tunes to 239.1.1.5**.

### What happened

```text
r4: * 10.0.4.0, via eth2          (the RP is r3 now)
r1: * 10.0.1.1, via eth2          (still r2)
r3:
 Source        Group      Flags  Proto  Input  Output
 *             239.1.1.5  S      PIM    lo     eth2
```

The network split in two. `r1` still registers `src` with `r2`, the RP nearest to it. `r4` now
joins towards `r3`, the RP nearest to *it*. `r3` has a (\*,G) entry for channel 2 rooted at `lo`
and no source: nobody told it about `src`. The new viewer sees nothing. On `r1`,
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
The Multicast Source Discovery Protocol (MSDP) does it (RFC 3618). It was built to connect RPs in
different companies' networks, so each could keep its own RP and still find the other's sources.
RFC 3446 reuses it inside one network to connect anycast RPs.

### How it works

- **A session.** Two RPs open a Transmission Control Protocol (TCP) session on port 639. The peer
  with the lower address connects; the higher one listens (RFC 3618 §11). Keepalives every 60
  seconds, and the session drops after 75 seconds of silence (§5.4, §5.5).
- **Source-Active (SA) messages.** When a source registers, its RP sends an SA to its peers: "source
  `192.168.1.10` is sending to `239.1.1.5`, and I'm its RP" (§3). It repeats this every 60 seconds
  while the source is active (§5.1), and each peer keeps a cache of the SAs it has heard.
- **Acting on an SA.** If the RP receiving the SA has viewers for the group, (\*,G) state, it
  joins (S,G) towards the source, exactly as if a join had arrived for it (§3).
- **Loop prevention.** An SA can travel through several MSDP peers. Each accepts it only from the
  peer on the best path back to the originating RP, the *peer-RPF* (Reverse Path Forwarding) rule (§10.1.3). That's why the
  RP address inside the SA must be the RP's own address. With the anycast address in it, `r3`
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
  - caption: r3 has a viewer for 239.1.1.5, (*,G) from h1's router r4. It joins (S,G) towards the source, through r1, its RPF neighbour for 192.168.1.10.
    send:
      - {path: [r3, r1], label: "join (S,G)", color: "#1c7ed6", pdu: {proto: PIM Join/Prune, Upstream nbr: 10.0.2.0, Join: "(192.168.1.10, 239.1.1.5)"}, tag: [Join]}
  - caption: Channel 2 now flows from src through r1 and r3 down to r4 and h1. The two RPs never shared state, only one SA.
    send:
      - {path: [src, r1, r3, r4, h1], label: "channel 2", color: "#e8590c", pdu: {proto: UDP multicast, Source IP: 192.168.1.10, Destination IP: 239.1.1.5}, tag: [Destination IP]}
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
junos:
  cmd: show msdp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast/topics/ref/command/show-msdp.html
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
junos:
  cmd: show msdp source-active
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast/topics/ref/command/show-msdp-source-active.html
```

Until `r3` is configured, `r2` shows the peer as `connecting`; it retries every 30 seconds, so the
session can take that long to come up (RFC 3618 §5.6). Start **Watch MSDP between r2 and r3** in
**Tests** first if you'd like to see it open, then run **New viewer: h1 tunes to 239.1.1.5** again.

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

The capture shows `r2`, the lower address, opening the connection to `10.255.0.3.639`. The first message
after the Keepalive is `SA 2 entries`: both of `src`'s channels, in one message. `r3` now lists
them with RP `10.255.0.2`, the originator ID, not the anycast address. When the new viewer tunes
in, `r3` has (\*,G) for channel 2 and an SA for it, so it joins (S,G) towards `src` out of `eth1`,
to `r1`, not to `r2`: the join follows the unicast path to the source, and the SA only told `r3` the
source exists. `h1` reports `connected with 192.168.1.10`.

<details class="deeper"><summary>Going deeper: the MSDP session's life</summary>

RFC 3618 §11 gives each peer a small state machine. The lower-address peer goes from `INACTIVE` to
`CONNECTING` and retries its TCP connection every 30 s (ConnectRetry). The higher-address peer sits in
`LISTEN`. Once the connection opens, both are `ESTABLISHED` and each sends a KeepAlive at once, so each
side knows the other is alive before any SA arrives.

Right after that, an RP should send every SA it has (§5.2), not wait for the next 60 s period, which
is why the first message after the KeepAlive in the capture is `SA 2 entries`. After that, any MSDP
message restarts the 75 s hold timer, and each side sends a KeepAlive only when it has sent nothing
else for 60 s. If the hold timer runs out, the session closes and both peers start the state
machine over. Each cached SA has its own timer (§5.3) and expires unless it is heard again.

</details>

> **Think about it:** `SPT y` for channel 1 means `r3` already has that source's tree. Why did it
> have one before MSDP?

```show
title: An SA turns r3's empty shared tree into channel 2
text: Step through Task 2 and the new viewer.
simplifies: The TCP handshake is drawn as one segment; the session packets follow OSPF round the ring.
tables:
  "r3: show ip msdp sa":
    columns: [source, group, RP, SPT]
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

Anycast RP's failover is just an OSPF route change. Start **Channel 1 on h1, packets per second**
in **Tests**, then pull both of `r3`'s links:

```console
labctl link mcast-anycast-rp-msdp r3:eth1 down
labctl link mcast-anycast-rp-msdp r3:eth2 down
```

```on:r4
show ip route 10.255.0.100
show ip mroute
```

When we ran it, the count stayed at about ten packets a second throughout. OSPF moved `r4`'s RP to
`r2` and its route to `src` to `eth1` within a second, `r4` sent its joins there, and `r2` already
knew `src` because `r1` registers with it. A new viewer works at once too. Pull `r2`'s links instead
and channel 1 doesn't notice at all: its tree never passed `r2`. Put the links back (`… up`) before
you go on.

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
remember the line; move a group range and someone must change every router. PIM's bootstrap router
(BSR) mechanism lets the RPs announce themselves instead, and every router learns the mapping
(RFC 5059).

It's the office noticeboard: one person is chosen to keep it, anyone who runs a service hands them
a card, and the board is copied to every floor.

### How it works

1. **Elect a BSR.** Routers configured as *candidate BSRs* send bootstrap messages. The highest
   priority wins, and the highest address breaks a tie (RFC 5059 §3.1).
2. **Candidate RPs report to it.** Each candidate RP sends a unicast candidate-RP advertisement
   to the BSR: "I'll serve `239.0.0.0/8` at `10.255.0.100`, priority 192" (§3.2).
3. **The BSR floods the RP set.** Its bootstrap message lists every group range and its candidate
   RPs. It goes to `224.0.0.13`, all PIM routers, with Time to Live (TTL) 1, so each router
   accepts it, checks it came from its neighbor towards the BSR, and sends it on hop by hop
   (§3.4). It repeats every 60 seconds (§5).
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
  - caption: r4 and r1 each check the bootstrap arrived from their neighbour towards the BSR, keep the RP set, and send a fresh copy on hop by hop. Both copies reach r3; it keeps the one from its RPF neighbour towards 10.255.0.2.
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

On `r3` the same, with `priority 10 source address 10.255.0.3` for the BSR. Wait for a bootstrap
message, then look on `r1` and `r4`:

```on:r4
show ip pim bsr
show ip pim bsr rp-info
show ip pim rp-info
```

```vendors
junos:
  cmd: show pim bootstrap
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-pim-bootstrap.html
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

Until you removed the static line, `rp-info` still said
`Static`: FRR prefers a configured RP over one learned from the BSR, so the two can coexist during a
migration. **Watch bootstrap messages on r4** shows the same bootstrap crossing the `r3`–`r4` link in both
directions, a fraction of a millisecond apart:

```text
10.0.4.1 > 224.0.0.13: PIMv2, length 36
  Bootstrap, tag=2d2f hashmlen=30 BSRprio=20 BSR=10.255.0.2 (group0: 239.0.0.0/8
  RPcnt=1 FRPcnt=1 RP0=10.255.0.100,holdtime=2m31s,prio=192)
10.0.4.0 > 224.0.0.13: PIMv2, length 36
  Bootstrap, tag=2d2f ... (the same message, from r3)
```

Every router copies the bootstrap out of all its PIM interfaces, with TTL 1 on every hop. `r4` got
it from `r2` and sent it on to `r3`; `r3` got it from `r1` and sent it on to `r4`. RFC 5059 §3.4
has each router accept only the copy from its neighbor towards the BSR (`r4`: `r2`, `r3`: `r1`) and
drop the other: the RPF check that stops the flood from looping.

`RPcnt=1`: the two candidate RPs collapsed into one entry, because they announced the same address.
The holdtime of about 150 seconds is 2.5 × the 60-second advertisement interval (RFC 5059 §3.2): if
both RPs stop advertising, the mapping times out. Run **New viewer** once more: nothing about the
data path changed, only how routers learned the RP's address.

<details class="deeper"><summary>Going deeper: the BSR states and the hash</summary>

RFC 5059 §3.1 gives every router a bootstrap state. A router that is not a candidate is in
**NoInfo** (no bootstrap heard yet), **AcceptAny** (it will take the first bootstrap it hears) or
**AcceptPreferred** (it has a BSR and accepts only bootstraps from that one or a better one), which
is the `ACCEPT_PREFERRED` that `r4` shows. A candidate BSR moves between **Candidate**, **Pending**
(it believes it should win and waits a short random time before announcing) and **Elected**.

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

- **BSR tie-break.** With both candidates at the same priority, FRR 10.4 elected `r2`
  (`10.255.0.2`) in our runs, and `r3` stayed `Elected: No`, although RFC 5059 §3.1 says the higher
  address wins. Give candidates different priorities rather than rely on the tie-break.
- **Static beats BSR** for the same range in FRR (`Source Static` in `rp-info`), so add the
  candidates before you remove the static lines.
- **`msdp originator-id`.** Without it FRR puts the RP address, the anycast address, in its SAs,
  which RFC 3446 §3.1.3 says breaks the peer-RPF check. `show ip msdp sa` on the originating RP
  shows `RP -` and `Local y` for its own sources.
- **RFC 4610** does anycast RP without MSDP: an RP copies each register to the other RPs. FRR's
  documentation lists no commands for it, so this lab uses MSDP (RFC 3446).

## Verify

```console
labctl check mcast-anycast-rp-msdp
```

## Further consideration

1. Five RPs share one anycast address. How many MSDP sessions do they need, and what does an MSDP
   mesh group (RFC 3618 §10.2) save?
2. Anycast RP fails over as fast as the IGP. What would slow it down if the RPs' links stayed up
   but `pimd` crashed on one of them?
3. Any router configured as a candidate RP or BSR is believed. What could a compromised or
   misconfigured router do with that, and how would you limit it at the edges of the PIM domain?
4. Your company merges with another that runs its own RP. What would you peer with MSDP, and which
   SAs would you filter in each direction?

## Reference

- [RFC 3446 §3.1–3.2](https://www.rfc-editor.org/rfc/rfc3446#section-3): anycast RP with MSDP, the
  rules for addresses, unique originator addresses (Parts 1 and 2)
- [RFC 3618 §3, §5, §10, §11](https://www.rfc-editor.org/rfc/rfc3618#section-3): MSDP SA messages,
  timers, peer-RPF flooding and mesh groups, the TCP connection (Part 2)
- [RFC 4610 §1–3](https://www.rfc-editor.org/rfc/rfc4610#section-3): anycast RP without MSDP
  (Implementation notes)
- [RFC 5059 §3, §5](https://www.rfc-editor.org/rfc/rfc5059#section-3): BSR election, candidate-RP
  advertisements, bootstrap flooding, timers (Part 3)
- [RFC 7761 §4.7](https://www.rfc-editor.org/rfc/rfc7761#section-4.7): choosing an RP from the RP
  set, the hash (Part 3)
- [FRR: PIM](https://docs.frrouting.org/en/latest/pim.html): `msdp peer`, `msdp originator-id`,
  `bsr candidate-bsr`, `bsr candidate-rp`, `show ip msdp`, `show ip pim bsr` (Tasks 2 and 3)
- [Junos: show msdp source-active](https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast/topics/ref/command/show-msdp-source-active.html)
  and [show pim bootstrap](https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-pim-bootstrap.html):
  the same views on Junos
- [FRR `zebra/router-id.c`, stable/10.4](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/router-id.c): automatic router ID, highest loopback address first, then highest address
- [RFC 2328 §13.4](https://www.rfc-editor.org/rfc/rfc2328#section-13.4): receiving self-originated LSAs, the effect of a duplicate router ID
- [RFC 3618 §5.2–5.3, §11](https://www.rfc-editor.org/rfc/rfc3618#section-11): sending cached SAs to a new peer, SA-State timers, the peer state machine, higher address listens, ConnectRetry 30 s, hold 75 s, KeepAlive 60 s
- [RFC 5059 §3.1](https://www.rfc-editor.org/rfc/rfc5059#section-3.1): NoInfo, AcceptAny, AcceptPreferred, and Candidate, Pending, Elected
- [RFC 5059 §4.1, §5](https://www.rfc-editor.org/rfc/rfc5059#section-4.1): the fragment tag and the default hash mask length of 30
- [RFC 7761 §4.7.2](https://www.rfc-editor.org/rfc/rfc7761#section-4.7.2): the RP hash function

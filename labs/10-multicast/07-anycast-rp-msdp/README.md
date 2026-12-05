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
router to whichever RP is closest. If one RP fails, OSPF reconverges to the surviving RP in under a
second with no PIM RP-mapping change. Each RP keeps its own **unique loopback** (`10.255.0.2`,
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
title: "MSDP IPv4 Source-Active TLV (RFC 3618 §12.2.1)"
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
4. **RP selection (RFC 7761 §4.7.2):** Each router maps group `G` using longest matching prefix →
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
title: MSDP session and Source-Active
text: Live once you do Task 2 (the r2–r4 link carries r2's side of the session), or press Simulate.
live:
  link: r2:eth2
  filter: tcp port 639
simulate:
  - {path: [r2, r4, r3], label: "TCP open, port 639", color: "#1c7ed6", at: 0}
  - {path: [r3, r1, r2], label: "TCP accept", color: "#1c7ed6", at: 1.6}
  - {path: [r2, r4, r3], label: "Keepalive", color: "#1c7ed6", at: 3.2}
  - {path: [r2, r4, r3], label: "SA: src → 239.1.1.5, RP r2", color: "#2b8a3e", at: 4.2}
  - {path: [r3, r1], label: "join (S,G)", color: "#1c7ed6", at: 5.8}
  - {path: [src, r1, r3, r4, h1], label: "channel 2", color: "#e8590c", at: 6.8}
```

The session runs between loopbacks, so its packets follow OSPF, which here goes round in a circle:
`r2` → `r4` → `r3` one way and `r3` → `r1` → `r2` the other.

**Predict:** which router opens the TCP connection? After the session comes up, which router will
`r3` join channel 2 towards, `r2` or `r1`?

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

> **Think about it:** `SPT y` for channel 1 means `r3` already has that source's tree. Why did it
> have one before MSDP?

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
text: Live on the r3–r4 link once you do Task 3, or press Simulate.
live:
  link: r3:eth2
  filter: pim
  match: Bootstrap
simulate:
  - {path: [r3, r1, r2], label: "candidate-RP adv", color: "#1c7ed6", at: 0}
  - {from: r2, to: r4, label: "bootstrap", color: "#2b8a3e", at: 1.5}
  - {from: r2, to: r1, label: "bootstrap", color: "#2b8a3e", at: 1.5}
  - {from: r4, to: r3, label: "bootstrap", color: "#2b8a3e", at: 2.3}
  - {from: r1, to: r3, label: "bootstrap", color: "#2b8a3e", at: 2.3}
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
  doc: https://juniper.net/documentation/en_US/junos12.3/topics/reference/command-summary/show-pim-rps.html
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

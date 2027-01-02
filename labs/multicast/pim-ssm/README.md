# Source-specific multicast

## Introduction

**What source-specific multicast is.** In source-specific multicast (SSM), a receiver asks for one
group from one named source, and the network builds a tree straight to that source. A channel is the
pair of source and group, and IPv4 sets aside `232.0.0.0/8` for it (Request for Comments (RFC) 4607
§1). With no unknown sources to discover, the rendezvous point of `mcast-pim-sm` isn't needed.

**The story so far.** The module's first lesson, `mcast-primer`, tells multicast's own story, and
the reading `mcast-reading-pim-and-rpf` tells where Protocol Independent Multicast (PIM) and SSM came from, in full.

**Where the idea came from.** SSM grew out of a 1999 proposal for channels with exactly one source,
made because large one-to-many applications strain a model in which any host can send to a group
([Holbrook and Cheriton, 1999](https://doi.org/10.1145/316194.316207); [RFC 3569 §2](https://www.rfc-editor.org/rfc/rfc3569.html#section-2)). Hugh Holbrook, one of its two authors, co-wrote the standard, RFC 4607, in 2006.

**Where it's used today.** Between separately run networks, the Internet Engineering Task Force
(IETF) now recommends SSM and deprecates any-source multicast, which stays acceptable inside one
organization (RFC 8815, August 2020).

**Where this lab fits.** This lab follows `mcast-pim-sm` in the multicast module. After it,
`mcast-reading-rp-redundancy` and `mcast-anycast-rp-msdp` return to any-source multicast and make its
rendezvous point redundant.

## Before you start

- `mcast-reading-pim-and-rpf`: Reverse Path Forwarding (RPF), Protocol Independent Multicast (PIM)
  sparse mode, and how source-specific multicast (SSM) does without the rendezvous point (RP).
- `mcast-pim-sm`: the RP, the shared tree and the (S,G) shortest-path tree.
- `mcast-igmp-mld`: Internet Group Management Protocol (IGMP) and Multicast Listener Discovery (MLD)
  reports and queries.
- Unicast routing is taken as given: it already runs here, and PIM asks it for the way to the source.

In this lesson (S,G) means one source S sending to one group G, and (\*,G) means any source sending
to G.

## Scenario

A broadcaster sends its channels from one known server, `src` (`192.168.1.10`, `2001:db8:1::10`).
Its viewers' set-top boxes ship with that address built in, so nobody ever needs to discover a
source. The network has no RP at all: `r1`, `r2` and `r3` run FRRouting (FRR) with PIM and Open
Shortest Path First (OSPF), and nothing else.

`h1` is tuned to three channels: `232.1.1.1`, `239.232.1.1` and the IPv6 channel `ff3e::8000:1`, each
from `src`. None arrives. Meanwhile `rogue`, on `r2`'s other local area network (LAN), sends its own
stream to `232.1.1.1` too. Your job: deliver all three channels without adding an RP, and check
that `rogue` can't get onto `h1`'s screen.

| Node | Role | Addresses |
|---|---|---|
| `src` | the broadcaster's server, always sending (16 kbit/s per channel) | `192.168.1.10/24`, `2001:db8:1::10/64` |
| `r1` | the source's router (FRR) | lo `10.255.0.1`; eth1 `192.168.1.1/24`, `2001:db8:1::1/64` → src; eth2 `10.0.1.0/31`, `2001:db8:0:1::/127` → r2 |
| `r2` | core router (FRR) | lo `10.255.0.2`; eth1 `10.0.1.1/31` → r1; eth2 `10.0.2.0/31` → r3; eth3 `192.168.2.1/24`, `2001:db8:2::1/64` → rogue |
| `r3` | the receiver's router (FRR) | lo `10.255.0.3`; eth1 `10.0.2.1/31`, `2001:db8:0:2::1/127` → r2; eth2 `192.168.3.1/24`, `2001:db8:3::1/64` → h1 |
| `rogue` | a second sender to `232.1.1.1` | `192.168.2.66/24` |
| `h1` | a viewer that knows its source | `192.168.3.10/24`, `2001:db8:3::10/64` |

## Concepts for this lab

This section is the whole picture in one place; the Parts then take each piece slowly, on the
running lab. The reading lesson `mcast-reading-pim-and-rpf` has more background on PIM sparse
mode, RPF and SSM, but you don't need it to follow this lab.

### Why SSM removes the rendezvous point

**The problem.** In **Any-Source Multicast (ASM)**, a receiver joins only a group `G`, because it
doesn't know which sources exist. That one unknown is the reason for all of the RP machinery:

- `(*,G)` shared trees;
- Register encapsulation at the First-Hop Router (FHR), and Register-Stop;
- the switch to the Shortest-Path Tree (SPT), and `(S,G,rpt)` prunes;
- discovery between RPs.

**The simpler case.** Often the receiver application already knows the source's Internet Protocol
(IP) address `S`: broadcast television, market data, software distribution. **SSM** (Request for
Comments (RFC) 4607) is built for that case. A channel is the pair `(S,G)`, not `G` alone. It works
in three steps:

1. **The host names `(S,G)`.** The receiver sends an IGMPv3 or MLDv2 report in `INCLUDE` mode. It
   names both the group and the exact source (`IS_IN` / `ALLOW` for `(S,G)`, RFC 4604 §2). Routers
   ignore `EXCLUDE` reports ("everything except these sources") for SSM groups, and IGMPv2 reports
   too (RFC 4604 §3.1, §3.5).
2. **The router joins `(S,G)` directly.** The Last-Hop Router (LHR) looks up its RPF interface
   towards `S`. It sends a PIM **Join `(S,G)`** straight towards `S`, hop by hop (RFC 7761 §4.8). No
   `(*,G)` state is created, no RP is consulted, and the FHR never sends Registers.
3. **Strangers are left out.** `(src, 232.1.1.1)` and `(rogue, 232.1.1.1)` are different channels.
   A sender that nobody asked for can transmit to `232.1.1.1` all day, but it can't reach
   receivers that subscribed to `src`: no router has joined `(rogue, 232.1.1.1)`.

**What it buys, and what it costs.** The network loses its most complicated parts. Two broadcasters
can even use the same group number without agreeing on it, because their channels differ by source
([RFC 4607 §1](https://www.rfc-editor.org/rfc/rfc4607.html#section-1)). In return, the application
has to find out the source's address by itself, from a web page or a session announcement, say ([RFC 3569
§6.2](https://www.rfc-editor.org/rfc/rfc3569.html#section-6.2)). The hosts need IGMPv3 or MLDv2.

Any-source multicast stays useful where sources come and go, as in a video conference ([RFC 8815
§3.1](https://www.rfc-editor.org/rfc/rfc8815.html#section-3.1)). Between organizations, the Internet
Engineering Task Force has recommended SSM alone since August 2020, chiefly because it is so much
simpler to run ([RFC 8815 §3.2.1](https://www.rfc-editor.org/rfc/rfc8815.html#section-3.2.1)).

### Which groups are SSM

A router can't see from a packet which service the sender had in mind, so the group address has to
say it: one range is SSM, the rest is ASM ([RFC 7761
§4.8](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.8)). RFC 4607 calls it essential that
all routers agree on that range ([RFC 4607
§5.2](https://www.rfc-editor.org/rfc/rfc4607.html#section-5.2)).

The receiver's router feels a mismatch first. If it treats a group as ASM, FRR accepts the report that names a source but never
turns it into an `(S,G)` Join ([FRR 10.4.1,
pim_igmp.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_igmp.c)).

A core router with the wrong range does less visible harm. In FRR it still passes on a join that names its source
(RFC 7761 §4.5.2 attaches no range test to that join; the check is in the FRR source, and this
lesson did not run it). If an RP covered the group, it would also accept any-source joins, and
the protection against strangers would be gone there.

- **IPv4:** the Internet Assigned Numbers Authority (IANA) reserves `232.0.0.0/8` for SSM
  worldwide (RFC 4607 §1). It is FRR's default range. Part 2 adds a private range.
- **IPv6:** `ff3x::/32`. That is the `ff` multicast prefix, flags `3` (`P=1, T=1`,
  unicast-prefix-based), scope `x` (such as `e` for global) and prefix length `0` (RFC 3306 §6).
  RFC 4607 §1 currently restricts allocated SSM group IDs to `ff3x::/96`: bits 32–95 are zero, and
  the low 32 bits are the group ID. Part 3 takes `ff3e::8000:1` apart field by field.

The two IPv6 sizes serve two purposes. Addresses are handed out only from the smaller range, while
routers treat the whole larger one as SSM, so that the unused bits can be given a meaning later
without breaking old routers ([RFC 4607 §1](https://www.rfc-editor.org/rfc/rfc4607.html#section-1)).

```figure
type: header
title: "IPv6 SSM address"
note: "Layout from RFC 3306 §6 and RFC 4607 §1."
fields:
  - {name: "Prefix", bits: 8, value: "0xff", about: "Fixed 11111111 prefix identifying an IPv6 multicast address"}
  - {name: "Reserved", short: "0", bits: 1, value: 0, about: "Reserved flag bit, must be 0"}
  - {name: "Embedded RP", short: "R", bits: 1, value: 0, about: "Must be 0 for SSM (no embedded Rendezvous Point)"}
  - {name: "Prefix-based", short: "P", bits: 1, value: 1, highlight: true, about: "1 for unicast-prefix-based multicast (P=1, T=1 gives flags 3)"}
  - {name: "Transient", short: "T", bits: 1, value: 1, about: "1 for transient/dynamic group (required when P=1)"}
  - {name: "Scope", bits: 4, about: "Forwarding boundary (e.g. e = global in ff3e::8000:1)"}
  - {name: "Reserved", short: "Resv", bits: 8, value: 0, about: "Reserved by RFC 3306 §4, must be 0"}
  - {name: "Prefix Length", short: "Plen", bits: 8, value: 0, highlight: true, about: "Zero marks an SSM address (RFC 3306 §6)"}
  - {name: "Network Prefix", bits: 64, value: 0, about: "All zeros for SSM per RFC 4607 §1 (ff3x::/96)"}
  - {name: "Group ID", bits: 32, about: "32-bit SSM group identifier (8000:0001 in ff3e::8000:1)"}
```

### Reading the `show` output in this lab

| Command | Column / Flag | Meaning |
|---|---|---|
| `show ip igmp groups` | `Mode` / `Srcs` / `V` | `INCL` (IGMPv3 `INCLUDE` mode), count of joined sources, IGMP version (`3`) |
| `show ip igmp sources` | `Source` / `Timer` / `Fwd` | Requested source IP, remaining source membership timer, and `Y` if the router is forwarding `(S,G)` (`N` if the group is treated as ASM) |
| `show ip pim group-type` | `SSM` / `ASM` | Whether this router classifies the group as source-specific or any-source |
| `show ip mroute` / `show ipv6 mroute` | `Flags` | `S` Sparse, `C` directly Connected receiver, `F` FHR flag, `T` SPT bit (packets arriving on SPT), `P` Pruned (no outgoing interface, e.g. `rogue` when unjoined) |
| `show ipv6 mld joins` | `Group` / `Source` / `State` | Active IPv6 `(S,G)` memberships learned via MLDv2 (`JOIN`) |

## Part 1 — Naming the source: IGMP version 3

### The idea

In the last lab (PIM sparse mode with an RP), `r3` knew only the group, so it had to ask the RP who sends it, and later switch to
the source. Every step of that, the register, the shared tree, the switchover, exists because the
receiver didn't know the source. If the receiver already knows it, all of that can go: its router
joins (S,G) straight towards the source on the first try. That's **source-specific multicast**
(RFC 4607).

It's the difference between asking at reception "is anyone here selling a bicycle?" and phoning the
seller whose number you already have.

No new routing protocol was needed for this. The (S,G) join is the same message the receiver's
router sent in the last lab when it moved to the shortest path. SSM keeps that part of PIM sparse
mode and forbids the rest ([RFC 7761
§4.8.1](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.8.1)). The new piece is on the host
side: IGMP version 2 can say only "I want this group", so the source could not be named before
version 3 ([RFC 3569 §6.4](https://www.rfc-editor.org/rfc/rfc3569.html#section-6.4)).

### How it works

1. **The receiver names the source.** IGMP version 3 carries a source list per group. `h1`'s report
   says "for `232.1.1.1`, `INCLUDE` only `192.168.1.10`" (RFC 3376 §4.2.12, RFC 4604 §2).
2. **The router joins (S,G) at once.** `r3` looks up its RPF interface towards `192.168.1.10` and
   sends an (S,G) join there. Each router does the same, hop by hop, to
   `r1` (RFC 7761 §4.8).
3. **No RP, no register.** For groups in the SSM range, routers never build (\*,G) state, never
   look up an RP, and the source's router never registers. Packets from any other source are
   simply not on anyone's tree.

The range matters because every router must agree that a group is SSM. IANA set aside
`232.0.0.0/8` for IPv4 SSM. In IPv6 it is the groups that start with `ff3`, a scope digit, and then
zeros up to bit 32 (RFC 4607 §1, RFC 3306 §6). With a prefix length other than zero in those bits,
the address is an ordinary group tied to somebody's unicast prefix, not SSM. FRR applies the IPv4
range by default:

```on:r2
show ip pim group-type 232.1.1.1
show ip pim group-type 239.232.1.1
```

```text
Group type : SSM
Group type : ASM
```

ASM is any-source multicast, the RP-based model of the last lab. Now look at `r3`:

```on:r3
show ip igmp interface
show ip mroute
```

`eth2`, `h1`'s LAN, shows as `mtrc`: FRR's mark for an interface where IGMP is not enabled (it is kept only for mtrace, the multicast traceroute), so `r3` hasn't heard `h1` at all.

**Predict:** once `r3` hears `h1`, which routers will hold state for `232.1.1.1`, and will any of
it be (\*,G)?

Step through the three steps from "How it works" as they will run after Task 1, or start the card
and do Task 1 to see the real joins on the r2–r3 link:

```show
title: An (S,G) join, straight to the source
text: Step through h1 naming its source and the joins that follow, with no RP anywhere.
live:
  link: r3:eth1
  filter: pim
  match: Join
simulate:
  - caption: "h1 sends an IGMP version 3 report that names the source: for 232.1.1.1, INCLUDE only 192.168.1.10. r3 now knows both the group and the source."
    send:
      - {path: [h1, r3], label: "v3 report: 232.1.1.1 from src", color: "#2b8a3e", pdu: {proto: IGMPv3 Membership Report, Source IP: 192.168.3.10, Destination IP: 224.0.0.22, Record: "ALLOW 232.1.1.1", Sources: 192.168.1.10}, tag: [Record, Sources]}
  - caption: 232.1.1.1 is in the SSM range, so r3 looks up no RP. It finds its RPF interface towards 192.168.1.10, eth1, and sends an (S,G) join to r2 at once.
    send:
      - {path: [r3, r2], label: "join (src, 232.1.1.1)", color: "#1c7ed6", pdu: {proto: PIM Join/Prune, Upstream nbr: 10.0.2.0, Join: "(192.168.1.10, 232.1.1.1)", Holdtime: 210 s}, tag: [Join]}
  - caption: r2 does the same, hop by hop, and joins towards r1, the source's router. Every router on the path holds (S,G) state, and none holds (*,G).
    send:
      - {path: [r2, r1], label: "join (src, 232.1.1.1)", color: "#1c7ed6", pdu: {proto: PIM Join/Prune, Upstream nbr: 10.0.1.0, Join: "(192.168.1.10, 232.1.1.1)", Holdtime: 210 s}, tag: [Join]}
  - caption: src's packets flow down the tree to h1 from the very first one. r1 never registers, because there is no RP to register with.
    send:
      - {path: [src, r1, r2, r3, h1], label: "232.1.1.1 from src", color: "#e8590c", pdu: {proto: UDP multicast, Source IP: 192.168.1.10, Destination IP: 232.1.1.1}, tag: [Source IP]}
```

**Task 1.** Turn on IGMP (version 3 is FRR's default) on `r3`'s LAN interface:

```on:r3
configure terminal
interface eth2
 ip igmp
exit
end
show ip igmp groups
show ip igmp sources
show ip mroute
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/0/2
     ip pim sparse-mode
     # IGMP comes with PIM, version 2 by default; SSM needs version 3
     ip igmp version 3
    show ip igmp groups
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_igmp.html
junos:
  cmd: |
    # Junos IGMP defaults to version 2
    set protocols igmp interface ge-0/0/2.0 version 3
    show igmp group detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/version-edit-protocols-igmp.html
sros:
  cmd: |
    # version 3 is the SR OS default
    /configure router "Base" igmp interface "to-lan" version 3
    show router igmp group
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/books/md-cli-command-reference/router-router_0.html#d49491
```

Then look at `r2` and `r1`:

```on:r2
show ip mroute
show ip pim join
```

```vendors
ios-xe:
  cmd: show ip mroute
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_basic_ip___multicast_routing.html
junos:
  cmd: show pim join
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-pim-join.html
sros:
  cmd: show router pim group 232.1.1.1
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-g-commands.html#ai9j784ky6
```

### What happened

```text
r3: Interface        Group           Mode Timer    Srcs V Uptime
    eth2             232.1.1.1       INCL --:--:--    1 3 00:00:12
    eth2             239.232.1.1     INCL --:--:--    1 3 00:00:12

    Interface        Group           Source          Timer Fwd Uptime
    eth2             232.1.1.1       192.168.1.10    04:07   Y 00:00:12
    eth2             239.232.1.1     192.168.1.10    04:07   N 00:00:12

r2:  Source        Group      Flags  Proto  Input  Output  TTL
     192.168.1.10  232.1.1.1  S      PIM    eth1   eth2    1
     192.168.2.66  232.1.1.1  SFP    none   eth3   none    0
```

A capture of the report (**Watch IGMP and MLD on h1's LAN (140 s)** in **Tests**) shows `[gaddr
232.1.1.1 is_in, 1 source(s)]`: "my current state for this group is `INCLUDE` this one source".
`r3` records the group in `INCL` mode with one source. Every router from `r3` to `r1` has a single
(S,G) entry and no (\*,G). The first packet took the shortest path; there was no tree to switch
from.

`h1` only reports when `r3` queries, and `r3` queries every 125 s here (see the fold below). So
the test captures for 140 s: long enough to catch one query and `h1`'s answer to it.

That capture line is one **group record** of an IGMPv3 Membership Report. `h1` sends the report to
`224.0.0.22`, the address every IGMPv3 router listens on. It goes with an IP Time to Live (TTL) of 1
and the Router Alert option, so it never leaves the LAN (RFC 3376 §4). The report itself is a short
header followed by one record per group:

```figure
type: header
title: IGMPv3 Membership Report from h1 to 224.0.0.22
note: "Layout from RFC 3376 §4.2."
fields:
  - {name: Type, bits: 8, value: "0x22", about: "Version 3 Membership Report"}
  - {name: Reserved, bits: 8, value: 0}
  - {name: Checksum, bits: 16}
  - {name: Reserved, bits: 16, value: 0}
  - {name: Number of Group Records, short: "Records (M)", bits: 16, about: "one record per group h1 has joined"}
  - {name: Group Records, bytes: var, highlight: true, about: "each record below is 8 bytes plus 4 per source"}
```

```figure
type: header
title: The group record for 232.1.1.1 in that report
note: "Layout from RFC 3376 §4.2.4–4.2.12."
fields:
  - {name: Record Type, short: Type, bits: 8, value: 1, highlight: true, about: "MODE_IS_INCLUDE: the current state is INCLUDE these sources (is_in)"}
  - {name: Aux Data Len, short: Aux, bits: 8, value: 0, about: "no auxiliary data"}
  - {name: Number of Sources (N), short: Sources, bits: 16, value: 1}
  - {name: Multicast Address, bits: 32, value: 232.1.1.1}
  - {name: "Source Address [1]", bits: 32, value: 192.168.1.10, highlight: true, about: "the source h1 wants; this is what makes an (S,G) join possible"}
```

A report has to say more than "I'm in", because it can answer a question or announce a change, and it
can list sources to accept or sources to refuse. The record type tells these apart, and it is what an
SSM router checks. These two types carry an `INCLUDE` list, which maps
straight onto (S,G) joins (a third, type 3, CHANGE_TO_INCLUDE_MODE, does too, RFC 4604 §2.2.2):

| Type | Name | Sent when |
|---|---|---|
| 1 | `MODE_IS_INCLUDE` (`is_in` in the capture) | answering a query with the current state |
| 5 | `ALLOW_NEW_SOURCES` | the host adds a source |

A record in `EXCLUDE` mode means "everything except these sources". RFC 4604 says `EXCLUDE` "does
not apply to SSM addresses" (§2.2.2), and a router should ignore such a record for an SSM group (§3.1). An
IGMPv2 report has no source list at all, and a router should ignore it too (§3.5).

Being this strict keeps a promise to the sender: packets sent to a channel go only to hosts that
asked for that source ([RFC 4607 §8](https://www.rfc-editor.org/rfc/rfc4607.html#section-8)). The
strictness is also silent. An application that joins an SSM group the old way, without a source,
gets no error from the network. It simply never receives anything ([RFC 4604
§2.1](https://www.rfc-editor.org/rfc/rfc4604.html#section-2.1)). When one viewer out of many sees
nothing, look at the version and the mode in the router's group table before you look at PIM.

`r2` also has an entry for `rogue`, `192.168.2.66`, because packets arrive from it. But its output
is `none` and it is pruned (`P`): nobody joined `rogue`'s tree, so its packets die at `r2`. Run **Who
reaches h1 on 232.1.1.1? (5 s)**: every packet is from `192.168.1.10`.

`239.232.1.1` was learned too, with the same source, but `Fwd N`: it's not in the SSM range, so `r3`
treats it as any-source. FRR doesn't build PIM state from a report that names a source for such a
group ([FRR 10.4.1, pim_igmp.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_igmp.c)),
so no join leaves the router, and nothing arrives.

<details class="deeper"><summary>Going deeper: per-source timers, and how the box asks</summary>

In `INCLUDE` mode the router keeps no group timer (hence `--:--:--` in `show ip igmp groups`).
Each source in the list has its own timer instead: the `04:07` in `show ip igmp sources`. Every
report that names the source restarts its timer at the group membership interval (RFC 3376 §6.2
and §6.4). When the
last source's timer runs out, the group goes. That fits `r3` running IGMP's default 125 s query
interval here: 2 × 125 + 10 = 260 s (RFC 3376 §8.4), and 4 minutes 7 seconds was left when the output was taken.

When a box stops wanting one source, it sends a `BLOCK` record for it. The router can't drop the
source straight away, since another box may still want it. So it sends a **group-and-source-specific
query** ("does anyone still want 232.1.1.1 from 192.168.1.10?"), and lowers that source's timer to
the last member query time. A box that still wants it answers with `IS_IN`, and the timer goes back up.

On the box, the application asks by socket option: `IP_ADD_SOURCE_MEMBERSHIP` or the
protocol-independent `MCAST_JOIN_SOURCE_GROUP` (RFC 3678). The kernel merges every socket's
requests into one source list per group and per interface, and reports that list.

</details>

```show
title: Three routers, three (S,G) entries, and rogue pruned at r2
text: Step through Task 1 with the state each router builds.
tables:
  "232.1.1.1 state":
    columns: [router, entry, in, out]
    rows: []
simulate:
  - caption: IGMP comes up on r3's eth2. h1's report names the source, INCLUDE 192.168.1.10, for 232.1.1.1 and for 239.232.1.1.
    send:
      - {path: [h1, r3], label: "is_in {src} 232.1.1.1", color: "#2b8a3e", pdu: {proto: IGMPv3 Report, Source: 192.168.3.10, Destination: 224.0.0.22, Record: IS_IN (1), Group: 232.1.1.1, Sources: 192.168.1.10}}
  - caption: 232.1.1.1 is in the SSM range, so r3 joins (S,G) out of eth1, its RPF interface toward 192.168.1.10. No (*,G), no RP lookup.
    send:
      - {path: [r3, r2], label: "join (src, 232.1.1.1)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Upstream Nbr: 10.0.2.0, Group: 232.1.1.1, Joins: "192.168.1.10 (S)", Holdtime: 210 s}}
    tables: {"232.1.1.1 state": {set: [[r3, "(src,G)", eth1, eth2]]}}
  - caption: r2 repeats the join out of eth1 toward r1, and r1 starts forwarding.
    send:
      - {path: [r2, r1], label: "join (src, 232.1.1.1)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Upstream Nbr: 10.0.1.0, Group: 232.1.1.1, Joins: "192.168.1.10 (S)"}}
    tables: {"232.1.1.1 state": {set: [[r2, "(src,G)", eth1, eth2], [r1, "(src,G)", eth1, eth2]]}}
  - caption: The first packet takes the shortest path; there is no tree to switch from.
    send:
      - {path: [src, r1, r2, r3, h1], label: "232.1.1.1 from src", color: "#e8590c"}
  - caption: rogue sends to 232.1.1.1 too. r2 creates (rogue, G) with no output, flag P, and drops the packets.
    send:
      - {path: [rogue, r2], label: "232.1.1.1 from rogue", color: "#c92a2a", pdu: {proto: IPv4 UDP, Source: 192.168.2.66, Destination: 232.1.1.1}}
      - {path: [r2, r3], label: rogue, color: "#c92a2a", at: 1, drop: nobody joined (rogue G)}
    tables: {"232.1.1.1 state": {set: [[r2 (rogue), "(rogue,G) SFP", eth3, none]]}}
  - caption: 239.232.1.1 is outside the default SSM range. r3 keeps the INCLUDE join but treats the group as any-source, so FRR builds no PIM state for the named source and forwards nothing, Fwd N.
    ports: {r3:eth2: {text: "239.232.1.1 Fwd N", tone: warn}}
```

```quiz
question: "After Task 1, which routers hold state for (192.168.1.10, 232.1.1.1), and is any of it (*,G)?"
choices:
  - text: "r3, r2 and r1 each hold one (S,G) entry; nobody holds (*,G)"
    correct: true
    why: "In SSM the receiver's router joins (S,G) straight toward the source, hop by hop, and never builds a shared tree."
  - text: "Only r3, because there is no RP to join toward"
    why: "The (S,G) Join travels hop by hop toward the source, so every router on the path creates state."
  - text: "All three hold (*,G), plus (S,G) after switchover"
    why: "There is no RP and no shared tree in SSM; there is nothing to switch from."
```

```quiz
question: "rogue sends to 232.1.1.1, the same group h1 watches. Why doesn't it reach h1?"
choices:
  - text: "h1 named 192.168.1.10 as its source, so nobody joined (rogue, 232.1.1.1); r2 has no output for it"
    correct: true
    why: "In SSM a channel is the pair (S,G); the group number alone opens nothing."
  - text: "r2 filters 192.168.2.66 with an access list"
    why: "No filter is configured; the pruned entry (P, output none) is simply untouched by any join."
  - text: "rogue's packets fail the RPF check"
    why: "They arrive on r2's eth3, the RPF interface toward rogue, so RPF passes; there is just no tree to put them on."
```

## Part 2 — Choosing the SSM range

### The idea

`232.0.0.0/8` is the standard, but nothing forces an organization to use it. The broadcaster's
private channels live in `239.232.0.0/16`, inside the administratively scoped `239.0.0.0/8`, and
its boxes already join them with a source. To make them SSM, every router must be told. The standard
allows this: a router may apply SSM to other ranges, as long as the official one is the default
([RFC 4604 §3](https://www.rfc-editor.org/rfc/rfc4604.html#section-3)). The price is yours to carry.
The official range is known to every compliant router, and a private one only to the routers you
configured. A replacement router set up from an old template will not know it.

```show
title: The SSM range must match on every router
text: Simulated. What happens if r3 misses the new range, or if only r3 has it.
simulate:
  - caption: Suppose r3 misses the new range. h1 asks for (src, 239.232.1.1), but r3 treats the group as any-source, and FRR sends no join for a source named in such a group.
    send:
      - {from: h1, to: r3, label: "report (src, 239.232.1.1)", color: "#2b8a3e"}
      - {from: r3, to: r2, label: "join (src, 239.232.1.1)", color: "#c92a2a", at: 1, drop: "ASM on r3"}
  - caption: Now only r3 has the range. It joins (S,G), and r2 passes the join on, because a join that names its source needs no RP. But r1 and r2 would still accept any-source joins for the group if an RP covered it.
    send:
      - {path: [r3, r2, r1], label: "join (src, 239.232.1.1)", color: "#1c7ed6"}
  - caption: With the same range on every router, the channel flows and no router accepts any-source joins for the group.
    send:
      - {path: [r3, r2, r1], label: "join (src, 239.232.1.1)", color: "#1c7ed6"}
      - {path: [src, r1, r2, r3, h1], label: "239.232.1.1", color: "#e8590c", at: 1.2}
```

**Predict:** Task 2's list repeats `232.0.0.0/8`, although that is already FRR's default. What
would happen to `232.1.1.1`, which works today, if you left that line out?

**Task 2.** On every router, define the SSM range as `232.0.0.0/8` plus `239.232.0.0/16`. On `r1`:

```on:r1
configure terminal
ip prefix-list SSM-RANGE seq 5 permit 232.0.0.0/8
ip prefix-list SSM-RANGE seq 10 permit 239.232.0.0/16
router pim
 ssm prefix-list SSM-RANGE
exit
end
show ip pim group-type 239.232.1.1
```

```vendors
ios-xe:
  cmd: |
    # 30 is a standard access list that permits 232.0.0.0/8 and 239.232.0.0/16
    ip pim ssm range 30
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_ssm.html
junos:
  cmd: |
    # adds to 232.0.0.0/8, which is always SSM and can't be listed here
    set routing-options multicast ssm-groups 239.232.0.0/16
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/ssm-groups-edit-routing-options.html
sros:
  cmd: |
    /configure router "Base" pim ssm-groups group-range 232.0.0.0/8
    /configure router "Base" pim ssm-groups group-range 239.232.0.0/16
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/books/md-cli-command-reference/router-router_0.html#d52225
```

Do the same on `r2` and `r3`, then:

```on:r3
show ip igmp sources
```

```on:r1
show ip mroute
```

### What happened

`show ip pim group-type 239.232.1.1` now answers `SSM`, `r3`'s source entry flips to `Fwd Y`, and
`r1` gains `192.168.1.10  239.232.1.1  SF  PIM  eth1  eth2`. The prefix list *replaces* the default
range, which is why it repeats `232.0.0.0/8`; leave that line out and `232.1.1.1` would become
any-source and stop.

The router that had to change for this stream was `r3`: it is the one that turns the box's report
into a join. An (S,G) join names its source, so forwarding it takes no RP. In FRR, only an
any-source join is checked against one ([FRR 10.4.1,
pim_join.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_join.c)). The same range
belongs on `r2` and on the source's router all the same. Until they have it, they would accept any-source
joins for the group if an RP covered it. In that case the source's router would
register the stream there too. A receiver's router that was missed is the classic way to get a
stream that works in one part of a network and not another.

```show
title: Task 2 on every router, and what if one is missed
text: Step through a list that forgets 232.0.0.0/8, then the correct list.
tables:
  "r3: group type":
    columns: [group, type]
    rows:
      - [232.1.1.1, SSM]
      - [239.232.1.1, ASM]
simulate:
  - caption: Suppose the prefix list held only 239.232.0.0/16. It replaces the default, so 232.1.1.1 turns into any-source. r3 no longer turns h1's report into a join, and the channel stops.
    tables: {"r3: group type": {set: [[232.1.1.1, ASM], [239.232.1.1, SSM]]}}
    send:
      - {path: [h1, r3], label: "report (src, 232.1.1.1)", color: "#2b8a3e"}
      - {path: [r3, r2], label: "join (src, 232.1.1.1)", color: "#c92a2a", at: 1.2, drop: ASM on r3}
  - caption: With 232.0.0.0/8 and 239.232.0.0/16 both in SSM-RANGE on every router, both groups are SSM everywhere.
    tables: {"r3: group type": {set: [[232.1.1.1, SSM], [239.232.1.1, SSM]]}}
  - caption: r3 now sends its join for (src, 239.232.1.1). It passes r2 and reaches r1, which starts forwarding, and r3's source entry flips to Fwd Y.
    send:
      - {path: [r3, r2, r1], label: "join (src, 239.232.1.1)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Group: 239.232.1.1, Joins: "192.168.1.10 (S)"}}
      - {path: [src, r1, r2, r3, h1], label: "239.232.1.1", color: "#e8590c", at: 1.4}
    ports: {r3:eth2: {text: "239.232.1.1 Fwd Y", tone: ok}}
```

```show
title: The one line that says SSM or ASM
text: Step through r2 asking about two groups, before Task 2, and r1 after it.
simplifies: Each command's output is the one line that matters.
scene: {type: terminal, host: "r2, then r1", prompt: "#", from: "mcast-pim-ssm, vtysh on r2 and r1 (outputs above)"}
simulate:
  - caption: FRR's default range for source-specific groups (SSM) is 232.0.0.0/8, so 232.1.1.1 is one.
    run: {cmd: show ip pim group-type 232.1.1.1, out: "Group type : SSM", hl: {SSM: ok}}
  - caption: The broadcaster's private group is outside it. r2 treats 239.232.1.1 as any-source (ASM), a type that needs a meeting point (RP), and this network has none.
    run: {cmd: show ip pim group-type 239.232.1.1, out: "Group type : ASM", hl: {ASM: warn}}
  - caption: After Task 2 on every router, SSM-RANGE holds both prefixes, and the same question answers SSM.
    run: {cmd: show ip pim group-type 239.232.1.1, out: "Group type : SSM", hl: {SSM: ok}}
  - caption: r1 now forwards the channel. Its entry for this source and group, (S,G), comes in on eth1 from src and goes out on eth2 towards r2.
    run: {cmd: show ip mroute, out: "192.168.1.10  239.232.1.1  SF  PIM  eth1  eth2", hl: {239.232.1.1: ok}}
```

```quiz
question: "Why does SSM-RANGE repeat `232.0.0.0/8` when that is already FRR's default?"
choices:
  - text: "`ssm prefix-list` replaces the default range, so leaving it out would turn 232.1.1.1 into any-source"
    correct: true
    why: "As an any-source group, 232.1.1.1 would get no join from r3 for the source h1 named, so it would stop."
  - text: "It's harmless duplication for documentation"
    why: "It is required: the list defines the whole range."
  - text: "IANA requires every router to list 232.0.0.0/8"
    why: "IANA reserves the range; it's FRR's replace behavior that makes the line necessary."
```

```quiz
question: "Only r3 gets the new range. How far does its (src, 239.232.1.1) join get?"
choices:
  - text: "To r1: a join that names its source is passed on whatever range r2 has"
    correct: true
    why: "FRR looks up an RP only for any-source joins. The range still belongs on every router, or r1 and r2 would accept any-source joins for the group if an RP covered it."
  - text: "To r2, which treats the group as any-source and wants an RP it doesn't have"
    why: "An (S,G) join already names the source, so r2 needs no RP to pass it on."
  - text: "Nowhere: r3 won't send it"
    why: "r3 has the new range, so it turns h1's report into a join. It would send none if r3 were the router that missed the range."
```

## Part 3 — IPv6, and the stranger on your group

### The idea

MLD version 2 is IGMP version 3 for IPv6, with the same source list (RFC 3810 §5.2).

IPv6 groups encode SSM in the address itself. `ff3e::8000:1` starts with `ff`. Then come the flags,
`3` (`P=1, T=1`): unicast-prefix-based, with prefix length `0`, which RFC 3306 §6 reserves for SSM.
Then comes the scope, `e` (global). RFC 4607 §1 allocates `ff3x::/32` for IPv6 SSM and assigns
current group IDs from `ff3x::/96` (keeping bits 32–95 zero). So every router recognizes
`ff3e::8000:1` as SSM without any configuration.

The lab's address is short so that you can read it. In production, choose a higher group ID. RFC
4607 lists IPv6 SSM group IDs below hexadecimal 4000:0000 as invalid, and a router may drop packets
to them ([RFC 4607 §1](https://www.rfc-editor.org/rfc/rfc4607.html#section-1)). A host that picks
its own takes one at random with the top bit set. Random matters: an Ethernet multicast address is
built from the group and ignores the source, so if everyone started counting at the first free
number, many channels would share one Ethernet address, and hosts would receive frames they have to
throw away ([RFC 4607 §4.3](https://www.rfc-editor.org/rfc/rfc4607.html#section-4.3)).

```figure
type: address
title: "The SSM group ff3e::8000:1, field by field"
note: "Multicast address layout from RFC 4291 §2.7; the flags from RFC 3306 §6."
address: "ff3e::8000:1"
parts:
  - {name: Multicast, bits: 8, value: ff, about: "every IPv6 multicast address starts with ff"}
  - {name: Flags, bits: 4, value: "3", highlight: true, about: "P=1, T=1: unicast-prefix-based with prefix length 0, reserved for SSM"}
  - {name: Scope, bits: 4, value: e, about: "global"}
  - {name: Group ID, bits: 112, value: "::8000:1"}
```

**Predict:** `h1`'s box already asks for (`2001:db8:1::10`, `ff3e::8000:1`). What is the one thing
missing for it to arrive, given that no router has an IPv6 SSM range configured?

**Task 3.** Turn on MLD on `r3`'s LAN interface:

```on:r3
configure terminal
interface eth2
 ipv6 mld
exit
end
show ipv6 mld joins
show ipv6 mroute
```

```vendors
ios-xe:
  cmd: show ipv6 mld groups
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-multicast/b-ip-multicast/m_ipv6-mcast-mld-xe.html
junos:
  cmd: show mld group detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-mld-group.html
sros:
  cmd: show router mld group
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-g-commands.html#ai9j784ky1
```

### What happened

```text
ff3e::8000:1                    2001:db8:1::10                  JOIN                00:00:16           -    00:00:16

 Source          Group         Flags  Proto  Input  Output  TTL  Uptime
 2001:db8:1::10  ff3e::8000:1  SC     MLD    eth1   eth2    1    00:00:21
```

The same story as Task 1, in IPv6: one (S,G) entry per router, no RP, no (\*,G). `show ipv6 pim
group-type ff3e::8000:1` on any router says `SSM` without any prefix list.

### What if the viewer asks for the stranger?

SSM doesn't block `rogue`; it delivers exactly what each receiver names. Ask for `rogue` as the
source, with **Join a channel from the wrong source (8 s)** in **Tests**, then look at `r2`:

```on:r2
show ip mroute 232.1.1.1
```

```text
 192.168.1.10  232.1.1.1  ST     PIM    eth1   eth2    1    00:01:18
 192.168.2.66  232.1.1.1  SFT    PIM    eth3   eth2    1    00:02:39
```

Now `rogue`'s (S,G) has an output, and its packets reach `h1`. In SSM a channel is the pair (S,G),
not G: (`src`, `232.1.1.1`) and (`rogue`, `232.1.1.1`) are two different channels that happen to
share a group number. Your viewers get the stranger only if their own box asks for it.

When the test ends, three things happen within a few seconds:

1. `h1` sends an IGMPv3 leave (`BLOCK` / `TO_IN`).
2. `r3` confirms that nobody else wants `rogue`, with its 2-second last-member query.
3. `r3` immediately sends a PIM Prune, and `r2` drops `eth2`, back to `SFP`.

With any-source multicast it is different: anyone who can send to the group reaches every receiver
through the RP, and the receivers can't say no. That's the main security argument for SSM.

RFC 8815 calls unwanted senders one of the biggest problems of multicast between organizations ([RFC
8815 §3.1](https://www.rfc-editor.org/rfc/rfc8815.html#section-3.1)). SSM also stops them early.
When nobody asks for a source, its first router discards the packets, so they don't even use up
bandwidth on the way ([RFC 8815 §3.2.3](https://www.rfc-editor.org/rfc/rfc8815.html#section-3.2.3)).

<details class="deeper"><summary>Going deeper: what SSM protects against, and what it doesn't</summary>

A stranger can't simply pretend to be `src` either. If `rogue` sent packets with `192.168.1.10` as
the source address, they would reach `r2` on `eth3`, but `r2`'s route to `192.168.1.10` points out
of `eth1`, so the RPF check drops them. RFC 4607 relies on this check, but only for "some degree of
protection", and advises an application that needs certainty to authenticate the data itself
([RFC 4607 §7.4](https://www.rfc-editor.org/rfc/rfc4607.html#section-7.4)). Only a device on `src`'s own LAN, or on a link along the
tree's path, could inject packets that pass every RPF check on the way to `h1`.

SSM doesn't limit how much state receivers can create. A box that asks for thousands of (S,G)
channels makes every router on the paths to those sources hold an entry for each, and an IGMP report
costs the box almost nothing. Routers therefore offer limits per interface: FRR's `ip igmp
max-groups` and `ip igmp max-sources`, or `ip igmp limit` on Cisco IOS (the Internetwork Operating
System). Some offer a filter of permitted (S,G) channels instead, much as operators limit groups
per port in any-source multicast.

</details>

```show
title: MLDv2 names an IPv6 source
text: Step through Task 3, with ff3e::8000:1 recognized as SSM from its address alone.
simplifies: The IPv6 PIM join is drawn as one message per hop.
simulate:
  - caption: MLD comes up on r3's eth2. h1's MLDv2 report, sent to ff02::16 from its link-local address, includes one source, 2001:db8:1::10.
    send:
      - {path: [h1, r3], label: "MLDv2 is_in", color: "#2b8a3e", pdu: {proto: MLDv2 Report, Type: "143", Destination: "ff02::16", Record: IS_IN (1), Group: "ff3e::8000:1", Sources: "2001:db8:1::10"}}
  - caption: Flags 3 with prefix length 0 mark ff3e::8000:1 as SSM on every router, with no prefix list. r3 joins (S,G) out of eth1.
    send:
      - {path: [r3, r2, r1], label: "join (S,G) IPv6", color: "#7048e8", pdu: {proto: PIMv6 Join/Prune, Destination: "ff02::d", Group: "ff3e::8000:1", Joins: "2001:db8:1::10 (S)"}}
  - caption: The IPv6 channel flows on its own (S,G) tree.
    send:
      - {path: [src, r1, r2, r3, h1], label: "ff3e::8000:1", color: "#e8590c"}
```

```show
title: The viewer asks for the stranger
text: Step through the Join a channel from the wrong source test.
tables:
  "r2: 232.1.1.1":
    columns: [source, flags, out]
    rows:
      - [192.168.1.10, ST, eth2]
      - [192.168.2.66, SFP, none]
simulate:
  - caption: h1's box now names rogue, 192.168.2.66, as a source for 232.1.1.1.
    send:
      - {path: [h1, r3], label: "allow {rogue}", color: "#2b8a3e", pdu: {proto: IGMPv3 Report, Record: ALLOW (5), Group: 232.1.1.1, Sources: 192.168.2.66}}
  - caption: r3 joins (rogue, G) toward r2, the RPF neighbor for 192.168.2.0/24, and r2 adds eth2 to that entry's output.
    send:
      - {path: [r3, r2], label: "join (rogue, 232.1.1.1)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Group: 232.1.1.1, Joins: "192.168.2.66 (S)"}}
    tables: {"r2: 232.1.1.1": {set: [[192.168.2.66, SFT, eth2]]}}
  - caption: rogue's stream reaches h1, because h1 asked for it.
    send:
      - {path: [rogue, r2, r3, h1], label: "from rogue", color: "#c92a2a"}
  - caption: The test ends. h1 blocks rogue, r3 waits out its 2 s last-member query and prunes, and r2 goes back to SFP.
    send:
      - {path: [h1, r3], label: "block {rogue}", color: "#868e96", pdu: {proto: IGMPv3 Report, Record: BLOCK (6), Group: 232.1.1.1, Sources: 192.168.2.66}}
      - {path: [r3, r2], label: "prune (rogue, G)", color: "#c92a2a", at: 2}
    tables: {"r2: 232.1.1.1": {set: [[192.168.2.66, SFP, none]]}}
```

```quiz
question: "Why does `ff3e::8000:1` work as SSM with no prefix list on any router?"
choices:
  - text: "Its flags 3 and prefix length 0 put it in ff3x::/32, the IPv6 SSM range every router recognizes by default"
    correct: true
    why: "IPv6 encodes SSM in the address itself (RFC 3306 §6, RFC 4607 §1)."
  - text: "IPv6 has no any-source multicast"
    why: "It does; groups such as ff05::1:1 are any-source and need an RP."
  - text: "The e scope makes it SSM"
    why: "e means global scope; the flags and prefix length mark SSM."
```

```quiz
question: "h1 asks for (rogue, 232.1.1.1) and rogue's stream arrives. What does that show about SSM's protection?"
choices:
  - text: "SSM delivers exactly the (S,G) channels a receiver names; a stranger arrives only if the receiver asks for it"
    correct: true
    why: "With any-source multicast, anyone sending to G reaches every receiver via the RP and receivers can't refuse."
  - text: "SSM's protection is broken by design"
    why: "The receiver chose the source; nobody else's box got rogue's stream."
  - text: "r2 should have blocked 192.168.2.66 anyway"
    why: "SSM doesn't block sources; it only forwards what was joined."
```

## Implementation notes

- **`ssm prefix-list` replaces the default.** FRR's default IPv4 range is `232.0.0.0/8`; a prefix
  list defines the whole range, so include `232.0.0.0/8` in it. IPv6 has its own `ssm prefix-list`
  under `router pim6`.
- **A source join in an ASM group.** FRR keeps an IGMP version 3 `INCLUDE` join for an ASM group
  (`Fwd N` in `show ip igmp sources`) but builds no PIM state from it, RP or not. RFC 7761 allows a
  router to join (S,G) in that case ([§3.4](https://www.rfc-editor.org/rfc/rfc7761.html#section-3.4)),
  so other implementations may do it, and you shouldn't rely on this to keep a group off the network.
- **`rogue`'s pruned entry.** `r2` keeps (S,G) state for a source on its own LAN, even with no
  receivers, and marks it `F` (it would register in ASM). It does no harm and expires when `rogue`
  stops.

## Summary

- In any-source multicast the receiver knows only the group, and that is why the network needs an
  RP, registers, a shared tree and the switch to the shortest path.
- In SSM the receiver names the source as well, with IGMP version 3 or MLD version 2, and its router
  joins (S,G) straight towards that source on the first try.
- You turned on IGMP on one interface and got a single (S,G) entry on every router from the
  receiver's to the source's, with no RP and no (\*,G).
- The group address tells a router which model applies: 232.0.0.0/8 is the IPv4 default, and IPv6
  groups in ff3x::/32 carry the mark in the address itself.
- A private SSM range has to be configured on every router, and in FRR the prefix list replaces the
  default range instead of adding to it.
- The receiver's router is where a missed range shows first: FRR keeps the report but sends no join.
  A join that names its source is passed on by the other routers whatever their range.
- A stranger on the same group number is a different channel. Its packets reach a viewer only if
  that viewer's box asks for it by source.
- SSM leaves finding the source to the application, and it doesn't limit how many channels a
  receiver can ask for.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Any-source multicast (ASM) | The receiver joins a group without knowing its sources, so the network needs an RP | Why SSM removes the rendezvous point |
| Source-specific multicast (SSM) | The receiver names source and group, and its router joins straight towards the source | Why SSM removes the rendezvous point |
| Channel | The pair (S,G): the same group from another source is another channel | Why SSM removes the rendezvous point |
| SSM range | The group addresses a router treats as source-specific | Which groups are SSM |
| INCLUDE mode | A membership report that lists the only sources the host wants | Part 1 — Naming the source: IGMP version 3 |
| EXCLUDE mode | "Everything except these sources"; ignored for SSM groups | Part 1 — Naming the source: IGMP version 3 |
| Group record | One group's entry in an IGMP version 3 report: record type, group and source list | Part 1 — Naming the source: IGMP version 3 |
| Pruned entry | (S,G) state with no output, such as the stranger's before anyone asks for it | Part 1 — Naming the source: IGMP version 3 |
| Source timer | The router's timer for each named source, restarted by every report that names it | Part 1 — Naming the source: IGMP version 3 |
| SSM prefix list | FRR's setting for the whole SSM range, which replaces the default | Part 2 — Choosing the SSM range |
| MLD version 2 | IGMP version 3 for IPv6, with the same source list | Part 3 — IPv6, and the stranger on your group |

## Verify

```console
labctl check mcast-pim-ssm
```

## Further consideration

1. SSM needs every receiver to know its source. How would a receiver learn the source address in
   practice (a channel list, a session description, Domain Name System lookups), and what happens
   when the broadcaster moves the server?
2. A television operator wants a backup head-end at another site. With SSM, how do the boxes fail
   over, and what does that cost compared with any-source multicast and an anycast RP?
3. Some old set-top boxes speak only IGMP version 2. What would you need on the router to serve
   them SSM channels, and what risk does that bring back?
4. When would you still choose any-source multicast over SSM?

## Reference

- H. Holbrook and D. Cheriton, ["IP Multicast Channels: EXPRESS Support for Large-scale Single-source Applications"](https://doi.org/10.1145/316194.316207), ACM SIGCOMM 1999: the channel model that SSM is derived from (full text read) (Introduction)
- [RFC 3569 §2, §6.2, §6.4](https://www.rfc-editor.org/rfc/rfc3569.html#section-6): overview of SSM: its origin, how receivers learn the source, why IGMP version 3 is needed (Concepts, Part 1, Introduction)
- [RFC 8815](https://www.rfc-editor.org/rfc/rfc8815.html), August 2020, Abstract: SSM recommended between domains, ASM deprecated there but not within one organization (Introduction)
- [RFC 8815 §3.1, §3.2.1, §3.2.3](https://www.rfc-editor.org/rfc/rfc8815.html#section-3): when any-source multicast still fits, its deprecation between domains, and unwanted sources (Concepts, Part 3)
- [RFC 4607 §1, §4.3, §5.2, §7.4, §8](https://www.rfc-editor.org/rfc/rfc4607.html#section-1): benefits and address ranges, invalid and random group IDs, agreement on the range, forged sources, the promise to the sender (Concepts, Parts 1 and 3)
- [RFC 4604 §2.1, §3](https://www.rfc-editor.org/rfc/rfc4604.html#section-3): no error for a join without a source; SSM on other ranges (Parts 1 and 2)
- [RFC 7761 §3.4, §4.8.1](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.8.1): source joins outside the SSM range; what SSM forbids (Part 1, Implementation notes)
- [FRR 10.4.1 source, pim_igmp.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_igmp.c) and [pim_join.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_join.c): no PIM state from a named source outside the SSM range; the RP is checked only for any-source joins (Concepts, Parts 1 and 2)
- [RFC 4607 §1, §3](https://www.rfc-editor.org/rfc/rfc4607.html): source-specific multicast, channels (S,G), the 232/8 and ff3x::/96 ranges (Concepts, Parts 1–3)
- [RFC 4604 §2](https://www.rfc-editor.org/rfc/rfc4604.html#section-2): IGMP version 3 and MLD version 2 for SSM (Concepts, Part 1)
- [RFC 4604 §3.1, §3.5](https://www.rfc-editor.org/rfc/rfc4604.html#section-3.1): routers ignore EXCLUDE records and IGMPv1/v2 reports for SSM groups (Concepts, Part 1)
- [RFC 3376 §4, §4.2, §4.2.12](https://www.rfc-editor.org/rfc/rfc3376.html#section-4.2): reports to 224.0.0.22 with TTL 1 and Router Alert; report and group record layout; record types 1 and 5, `is_in` (Part 1)
- [RFC 3376 §6.2, §6.4](https://www.rfc-editor.org/rfc/rfc3376.html#section-6.4): per-source timers in INCLUDE mode, BLOCK records and group-and-source-specific queries (Part 1 fold)
- [RFC 7761 §4.8](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.8): PIM sparse mode for SSM: no (\*,G), no RP, no register (Concepts, Part 1)
- [RFC 3306 §6](https://www.rfc-editor.org/rfc/rfc3306.html#section-6): unicast-prefix-based IPv6 groups and the SSM range (Concepts, Part 3)
- [RFC 3810 §5.2](https://www.rfc-editor.org/rfc/rfc3810.html#section-5.2): MLD version 2 reports and source lists (Part 3)
- [RFC 9776](https://www.rfc-editor.org/rfc/rfc9776.html) and [RFC 9777](https://www.rfc-editor.org/rfc/rfc9777.html) (March 2025): the current editions of IGMP version 3 and MLD version 2, replacing RFC 3376 and RFC 3810
- [RFC 3678](https://www.rfc-editor.org/rfc/rfc3678.html): socket interfaces for source filters, `IP_ADD_SOURCE_MEMBERSHIP` and `MCAST_JOIN_SOURCE_GROUP` (Part 1 fold)
- [FRR: PIM](https://docs.frrouting.org/en/latest/pim.html): `ssm prefix-list`, `show ip pim group-type`, `show ip igmp sources` (Tasks 1 and 2), and `ip igmp max-groups`, `ip igmp max-sources` (Part 3 fold)
- [FRR: PIMv6](https://docs.frrouting.org/en/latest/pimv6.html): `ipv6 mld`, `show ipv6 mld joins` (Task 3)
- [Cisco IOS XE 17, "Mroute Limit and IGMP Limit"](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/multicast/multicast-configuration-guide/mroute-limit-and-igmp-limit.html): `ip igmp limit` per interface (Part 3 fold)

# PIM sparse mode

## Introduction

**What PIM sparse mode is.** Protocol Independent Multicast (PIM) is the protocol routers use to
carry a group's traffic across a network, from the source's router to every router with a receiver.
Its sparse mode (Request for Comments (RFC) 7761) sends a group nowhere until a router asks for it,
and it builds its trees from whatever unicast routing the network already runs.

**The story so far.** The module's first lesson, `mcast-primer`, tells multicast's own story, and
the reading `mcast-reading-pim-and-rpf` tells how multicast routing grew from the first protocols to
PIM. Two pieces of that story matter for this lab:

**Reverse path forwarding.** The idea is much older than PIM. Yogen Dalal and Robert Metcalfe
described it in 1978 for broadcasts, and its attraction was that a network could reuse the routing
tables it already had ([Dalal and Metcalfe, 1978](https://doi.org/10.1145/359657.359665)).

**Protocol independence.** PIM's independence was a deliberate break with the past. The first
multicast routing protocol specified as an RFC, the Distance Vector Multicast Routing Protocol
(DVMRP) of 1988, brought its own routing along, so a router had to run two routing processes side by
side ([RFC 1075 §2](https://www.rfc-editor.org/rfc/rfc1075.html#section-2)). PIM was proposed in 1994
by a group that included Steve Deering, Deborah Estrin and Van Jacobson ([Deering et al.,
1994](https://doi.org/10.1145/190809.190326)).

**Where this lab fits.** This is the multicast module's first lab between routers. It comes after
`mcast-igmp-mld`, which stays on the last hop, and before `mcast-pim-ssm`, which does without the
rendezvous point, and `mcast-anycast-rp-msdp`, which makes it redundant.

## Before you start

- `mcast-reading-pim-and-rpf`: Reverse Path Forwarding (RPF), the messages of Protocol Independent
  Multicast version 2 (PIMv2), shared trees, Register/Register-Stop and the switch to the
  shortest-path tree.
- `mcast-igmp-mld`: how `h1` tells `r3` which groups it wants.
- `ospf-reading-lsas-lsdb-and-spf`: Open Shortest Path First (OSPF), which fills the unicast table PIM relies on.

In this lesson (S,G) means one source S sending to one group G, and (\*,G) means any source sending
to G.

## Scenario

A company streams two internal channels from `src`: the all-hands meeting on `239.1.1.1` and a
training feed on `239.2.2.2`. Three routers run OSPF, so unicast works everywhere. `h1`, a viewer
behind `r3`, has asked for both channels. `r3` heard it: its Internet Group Management Protocol
(IGMP) table lists both groups.

Nothing arrives. The routers run FRRouting (FRR) with PIM sparse mode, but nobody told them where the rendezvous point
(RP) is. And the direct `r1`–`r3` link was added last month without PIM. Your job: make the
channels flow, find out why they take the long way, and fix it.

| Node | Role | Addresses |
|---|---|---|
| `src` | the source, always sending (16 kbit/s per channel) | eth1 `192.168.1.10/24` |
| `r1` | the source's router (FRR) | lo `10.255.0.1`; eth1 `192.168.1.1/24` → src; eth2 `10.0.1.0/31` → r2; eth3 `10.0.3.0/31` → r3 (no PIM) |
| `r2` | the rendezvous point (FRR) | lo `10.255.0.2`; eth1 `10.0.1.1/31` → r1; eth2 `10.0.2.0/31` → r3 |
| `r3` | the receiver's router (FRR) | lo `10.255.0.3`; eth1 `10.0.2.1/31` → r2; eth2 `10.0.3.1/31` → r1 (no PIM); eth3 `192.168.3.1/24` → h1 |
| `h1` | a viewer tuned to both channels | eth1 `192.168.3.10/24` |

Every OSPF link costs 10, so the best unicast path from `r3` to `src` is the direct link.

## Concepts for this lab

This section is the whole picture in one place; the Parts then take each piece slowly, on the
running lab. The reading lesson `mcast-reading-pim-and-rpf` has more background on RPF, PIM sparse
mode and source-specific multicast, but you don't need it to follow this lab.

### Why PIM needs Reverse Path Forwarding

**The problem.** A multicast router copies one incoming packet out of several interfaces. This
lab's routers form a loop, the `r1`–`r2`–`r3` triangle. If each router sent a copy out of every
interface with no loop check, copies would chase each other round the ring in both directions,
delivering a duplicate to every viewer on every lap, until the hop limit in their headers ran out.

**The fix: the RPF check** (Request for Comments (RFC) 7761 §4.2). For a packet from source `S`,
the router looks up `S` in its unicast Routing Information Base (RIB). For a join towards the RP, it
looks up the RP instead. The route it finds gives two names:

- the **RPF interface**: the route's outgoing interface;
- the **RPF neighbor**: the route's next hop.

The router uses them in two ways:

| Plane | Rule |
|---|---|
| Data | A multicast packet is accepted *only* if it arrives on the RPF interface. Arriving on any other interface, it is silently dropped. |
| Control | PIM Join and Prune messages go *only* out of the RPF interface, and only if a **PIM neighbor** exists there. |

**Why "protocol independent".** PIM has no routing protocol of its own. It borrows whatever OSPF,
Intermediate System to Intermediate System (IS-IS), Border Gateway Protocol (BGP) or static routes
put in the unicast RIB. So if unicast chooses a link that doesn't run PIM, the RPF neighbor lookup
fails, and the multicast tree can't use that link.

PIM takes its name from that independence: it may use the unicast routing for reverse-path
information, but it is not dependent on any particular unicast routing protocol ([RFC 7761
§1](https://www.rfc-editor.org/rfc/rfc7761.html#section-1)). An earlier protocol brought its own
routing along, so a router had to run two routing processes side by side (see Introduction). You gain one routing table to run and troubleshoot instead of two. You also inherit its opinions:
unicast doesn't know, or care, which links run PIM.

### PIM version 2 on the wire, and router roles

PIM version 2 runs directly over Internet Protocol (IP) **protocol 103**. Messages for the local
link go to `224.0.0.13` (`ALL-PIM-ROUTERS`) with Time to Live (TTL) `1` (RFC 7761 §4.9). Five
message types matter here, and every one starts with the same four bytes:

```figure
type: header
title: "PIMv2 common header"
note: "Layout from RFC 7761 §4.9."
fields:
  - {name: "PIM Version", short: "Ver", bits: 4, value: 2, about: "Always 2 for PIMv2"}
  - {name: "Type", bits: 4, highlight: true, about: "Message type: 0 Hello, 1 Register, 2 Register-Stop, 3 Join/Prune, 5 Assert"}
  - {name: "Reserved", bits: 8, value: 0, about: "Set to 0 on transmission, ignored on receipt"}
  - {name: "Checksum", bits: 16, about: "16-bit one's complement checksum over the PIM message (first 8 bytes only for Register)"}
```

The timers are worth knowing, because they tell you how long a problem can hide. PIM never
acknowledges a Hello or a join. It repeats them, and forgets what isn't repeated, a style called
soft state. Each holdtime is 3.5 times its interval ([RFC 7761
§4.11](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.11)), so a few lost packets do no harm,
and a router that dies is forgotten without anyone having to report it:

| Message (type) | What it does | Timers |
|---|---|---|
| Hello (0) | Finds PIM neighbors. On a multi-access Local Area Network (LAN) it also elects a **Designated Router (DR)**: highest DR Priority (default `1`), then highest IP address (§4.3.2). | sent every `30 s`, holdtime `105 s` |
| Register (1), Register-Stop (2) | Unicast between the source's **First-Hop Router (FHR)** and the RP (§4.4). | — |
| Join/Prune (3) | Builds and refreshes trees. Sent as multicast to `224.0.0.13`. | sent every `60 s`, holdtime `210 s` (§4.11) |
| Assert (5) | Elects one forwarder if two routers send the same stream onto a shared LAN (§4.6). | — |

### The shared tree, Register, and the switch to the shortest path

**The problem.** In **Any-Source Multicast (ASM)**, a receiver asks for a group `G` with IGMP. It
doesn't know who sends to `G`. So every router agrees on one meeting place, the RP, and the stream
gets going in three steps:

1. **The shared tree, `(*,G)`.** The receiver's **Last-Hop Router (LHR)** sends a PIM **Join
   `(*,G)`** hop by hop towards the RP. The join carries the RP address with the flags `S` Sparse,
   `W` Wildcard and `R` RP-tree, written `(SWR)`. The branches it builds form the **Rendezvous Point
   Tree (RPT)**, also called the **shared tree**.
2. **Register and Register-Stop.**
   - When `src` starts sending, the FHR wraps the native multicast packets (plain ones, not wrapped
     in anything) in unicast **PIM Register** messages to the RP.
   - The RP unwraps them and sends them down the shared tree. It also sends a native **PIM Join
     `(S,G)`** towards the FHR, and once native packets arrive it sends a **Register-Stop**.
   - The FHR then starts its **Register-Suppression Timer** (`60 s` by default, but randomized; see
     the fold in Part 1). `5 s` before that timer expires, it sends a **Null-Register** probe to
     check whether wrapping is needed again.
3. **The switch to the Shortest-Path Tree (SPT).**
   - The first packet down the shared tree tells the LHR the source address `S`. Unless policy
     forbids it (`SwitchToSptDesired`, RFC 7761 §4.2.1), the LHR sends a **Join `(S,G)`** along its
     RPF path towards `S`.
   - Native packets then arrive on the new **Incoming Interface (IIF)**, which sets the SPT bit
     (`T`).
   - Only then does the LHR send a **Prune `(S,G,rpt)`** (flags `SR`: this source, on the shared
     tree) towards the RP, so duplicates stop flowing down the shared tree. `(*,G)` stays up for any
     future sources.

Why three steps, when one tree would do? Each step fixes a weakness of the one before. The shared
tree solves discovery, but the source isn't on it. Registers get the first packets there at once,
but wrapping is work for both routers, and the trip to the RP and back can be a long one ([RFC 7761
§3.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-3.2)). The RP's own join ends the
wrapping, yet the path still bends through the RP. The last step straightens it, for "lower
latencies or more efficient bandwidth utilization" ([RFC 7761
§3.3](https://www.rfc-editor.org/rfc/rfc7761.html#section-3.3)). What you pay is an extra entry per
source in every router on the new path.

### Reading the `show` output in this lab

| Command | Field / Flag | Meaning |
|---|---|---|
| `show ip mroute` | `Source` / `Group` | `*` for a shared tree `(*,G)`, or a specific source IP for an SPT `(S,G)` |
| | `Flags` | `S` Sparse, `C` directly Connected receiver, `F` FHR Register flag, `T` SPT bit (packets received on SPT), `P` Pruned (no active outgoing interface), `R` RPT bit (pruned on shared tree) |
| | `Proto` | How the outgoing interface was learned: `IGMP`, `PIM`, `STAR` (inherited from `(*,G)`), or `none` (pruned) |
| | `Input` / `Output` | RPF Incoming Interface (`lo` on the RP for `(*,G)`) and Outgoing Interface List (OIL); `pimreg` is FRR's virtual register interface |
| `show ip pim upstream` | `Iif` / `State` | RPF incoming interface (`Unknown` if RPF fails); `J` Joined, `NotJ` Not Joined, `RegP` Register-Pruned (suppressed) |
| | `JoinTimer` / `RSTimer` / `KATimer` | Countdown to next `60 s` Join refresh, Register-Suppression timer, and `(S,G)` Keepalive timer (`210 s`) |

## Part 1 — The rendezvous point and the shared tree

### The idea

`r3` knows `h1` wants `239.1.1.1`, but not who sends it. `r1` knows `src` sends it, but not who
wants it. Neither can find the other: IP has no "directory" of sources. Sparse mode's answer is a
meeting place every router agrees on in advance, the rendezvous point. Receivers' routers join
towards it, sources' routers tell it about their traffic, and it brings the two together (RFC 7761
§3.1–3.2).

The older answer needed no desk. A dense-mode protocol sends every stream everywhere and lets
routers without viewers prune it off again. That works while almost every network has a viewer, but
most networks have no viewers for most groups, and flooding was given up to save bandwidth and state
([RFC 5110 §2.1.2](https://www.rfc-editor.org/rfc/rfc5110.html#section-2.1.2)). Sparse mode sends
nothing until someone asks. In exchange it needs the RP, and an RP that some routers don't know
about is a failure flooding never had.

It's like a lost-and-found desk: you don't know who found your bag, the finder doesn't know you, but
you both know where the desk is.

### How it works

1. **Join.** `r3` sends a PIM *join* for (\*, 239.1.1.1), "any source, this group", one hop towards
   the RP. Each router on the way creates state and passes it on. The result is the **shared tree**,
   rooted at the RP.
2. **Register.** `r1`, the router on the source's LAN, wraps each of `src`'s packets in a unicast
   *register* message to the RP (§4.4). It does this without knowing whether anyone listens.
3. **Join towards the source.** The RP unwraps the packets and sends them down the shared tree. It
   also joins (S,G) = (192.168.1.10, 239.1.1.1) towards `r1`, so native multicast can flow to it.
4. **Register-stop.** Once native packets arrive, the RP tells `r1` to stop wrapping (§3.2).

A router can serve an any-source group only if it knows the RP for that group. A join for a group
with no RP has nowhere to go, and a register has no address to go to. That's today's problem:

```on:r3
show ip pim rp-info
show ip mroute
```

The table is empty, and `show ip mroute` has no (\*,G) entry despite the IGMP report.

```show
title: Without an RP, neither half can start
text: Step through today's state, before Task 1.
tables:
  "r3: RP for 239.1.1.1":
    columns: [field, value]
    rows:
      - [RP, none]
simulate:
  - caption: h1's IGMP report reaches r3, so r3 knows a viewer wants 239.1.1.1.
    send:
      - {path: [h1, r3], label: "report 239.1.1.1", color: "#2b8a3e", pdu: {proto: IGMPv3 Report, Source: 192.168.3.10, Destination: 224.0.0.22, Record: IS_EX (2), Group: 239.1.1.1}}
  - caption: A Join (*,G) must go toward the RP, but r3 has no RP for the group, so no join leaves r3 and it creates no (*,G) state.
    send:
      - {path: [r3, r2], label: "join (*,G)", color: "#7048e8", drop: no RP for 239.1.1.1}
  - caption: On the other side src sends channel 1. r1 has no RP address to register to, so the packets go no further.
    send:
      - {path: [src, r1], label: "channel 1", color: "#e8590c", pdu: {proto: IPv4 UDP, Source: 192.168.1.10, Destination: 239.1.1.1}}
      - {path: [r1, r2], label: register, color: "#e8590c", at: 1, drop: no RP to register to}
```

**Predict:** after you configure the RP, which routers will hold (\*,G) state, and which (S,G)?

Step through the four steps from "How it works" as they will run once every router knows the RP,
or start the card and do Task 1 to see the real messages on the r1–r2 link:

```show
title: Join, register, register-stop
text: Step through the shared tree and the source's registration meeting at r2, the RP.
live:
  link: r1:eth2
  filter: pim
  match: Register|Join
simulate:
  - caption: "Join. r3 knows h1 wants 239.1.1.1 and that the RP is 10.255.0.2, so it sends a PIM join for (*, 239.1.1.1) one hop towards the RP. r2 creates (*,G) state with eth2 as outgoing interface: the shared tree."
    send:
      - {path: [r3, r2], label: "join (*,239.1.1.1)", color: "#1c7ed6", pdu: {proto: PIM Join/Prune, Upstream nbr: 10.0.2.0, Join: "(*, 239.1.1.1)", RP: 10.255.0.2, Holdtime: 210 s}, tag: [Join, Upstream nbr]}
  - caption: "Register. src sends channel 1. r1, the source's router, wraps each packet in a unicast register message addressed to the RP, without knowing if anyone listens."
    send:
      - {path: [src, r1], label: "channel 1", color: "#e8590c", pdu: {proto: UDP multicast, Source IP: 192.168.1.10, Destination IP: 239.1.1.1}, tag: [Destination IP]}
      - {path: [r1, r2], label: "register (wrapped)", color: "#e8590c", at: 0.7, pdu: {proto: PIM Register, Source IP: 192.168.1.1, Destination IP: 10.255.0.2, Inner packet: "192.168.1.10 → 239.1.1.1"}, tag: [Destination IP]}
  - caption: The RP unwraps the packet and sends it down the shared tree to r3 and h1. The viewer has its first packets.
    send:
      - {path: [r2, r3, h1], label: "channel 1", color: "#e8590c", pdu: {proto: UDP multicast, Source IP: 192.168.1.10, Destination IP: 239.1.1.1}, tag: [Source IP]}
  - caption: "Join towards the source. The RP now knows the source, so it joins (192.168.1.10, 239.1.1.1) towards r1. r1 starts sending channel 1 to r2 as plain multicast, no wrapping."
    send:
      - {path: [r2, r1], label: "join (S,G)", color: "#1c7ed6", pdu: {proto: PIM Join/Prune, Upstream nbr: 10.0.1.0, Join: "(192.168.1.10, 239.1.1.1)", Holdtime: 210 s}, tag: [Join]}
      - {path: [r1, r2], label: "native multicast", color: "#e8590c", at: 1}
  - caption: "Register-stop. Native packets arrive at the RP, so the wrapped copies are now duplicates. r2 tells r1 to stop registering."
    send:
      - {path: [r2, r1], label: "register-stop", color: "#c92a2a", pdu: {proto: PIM Register-Stop, Source IP: 10.255.0.2, Group: 239.1.1.1, Source: 192.168.1.10}, tag: [Group, Source]}
```

```show
title: Join, register, register-stop, as tcpdump timed it
text: Step through the PIM messages on r2's two links after Task 1, for channel 1.
simplifies: Hellos and channel 2's copies of each message are left out; times count from Task 1's config reaching the routers.
scene:
  type: ladder
  parties: [{r3: "r3, viewer's router"}, {r2: "r2, meeting point"}, {r1: "r1, source's router"}]
  from: "mcast-pim-sm Task 1, tcpdump -tt -v pim on r1 eth2 and r2 eth2, FRR 10.4.1"
simulate:
  - caption: 2.3 s after Task 1, r3 joins the shared tree for channel 1. Its join is for any source, rooted at the meeting point (RP) 10.255.0.2, and holds for 3 min 30 s unless r3 repeats it.
    send:
      - {from: r3, to: r2, label: "join, any source (*,G)", time: "+2.287 s", pdu: {proto: PIM Join/Prune, Source IP: 10.0.2.1, Upstream nbr: 10.0.2.0, Group: 239.1.1.1, Joined: "10.255.0.2 (SWR)", Holdtime: 3m30s}, new: [Joined]}
    mark: {r2: {text: "(*,G) out of eth2", tone: info}}
  - caption: "r1's first register follows 11.9 s after Task 1: a channel 1 packet wrapped in a unicast PIM message, from r1's LAN address to the RP."
    send:
      - {from: r1, to: r2, label: "register, packet inside", time: "+11.852 s", pdu: {proto: PIM Register, Source IP: 192.168.1.1, Destination IP: 10.255.0.2, Inner packet: "192.168.1.10 > 239.1.1.1, UDP"}, new: [Inner packet]}
  - caption: Half a millisecond later the RP joins towards the source, for this one source and group (S,G), so that plain multicast can reach it.
    send:
      - {from: r2, to: r1, label: "join, this source (S,G)", time: "+11.853 s", pdu: {proto: PIM Join/Prune, Source IP: 10.0.1.1, Upstream nbr: 10.0.1.0, Group: 239.1.1.1, Joined: "192.168.1.10 (S)", Holdtime: 3m30s}, new: [Joined]}
  - caption: "r1 sends one more wrapped copy, 94 ms after the first. Plain packets now reach the RP too, so it answers with a register-stop: stop wrapping."
    send:
      - {from: r1, to: r2, label: "register (one more)", time: "+11.946 s"}
      - {from: r2, to: r1, label: "stop wrapping (register-stop)", time: "+11.947 s", pdu: {proto: PIM Register-Stop, Source IP: 10.255.0.2, Destination IP: 192.168.1.1, Group: 239.1.1.1, Source: 192.168.1.10}, new: [Group, Source]}
    mark: {r1: {text: "register-prune (RegP)", tone: ok}}
  - caption: About a minute later r1 checks in with an empty register (Null-Register), and the RP stops it again 1.2 ms later. The RSTimer in show ip pim upstream counts down to this check.
    send:
      - {from: r1, to: r2, label: "empty register (Null)", time: "+73.958 s"}
      - {from: r2, to: r1, label: "stop (register-stop)", time: "+73.959 s"}
```

**Task 1.** Tell all three routers that `r2`'s loopback is the RP for `239.0.0.0/8`. On `r1`:

```on:r1
configure terminal
router pim
 rp 10.255.0.2 239.0.0.0/8
exit
end
show ip pim rp-info
```

```vendors
ios-xe:
  cmd: |
    # 10 is a standard access list that permits 239.0.0.0/8;
    # with no list the RP serves all groups
    ip pim rp-address 10.255.0.2 10
    show ip pim rp mapping
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html
junos:
  cmd: |
    set protocols pim rp static address 10.255.0.2 group-ranges 239.0.0.0/8
    show pim rps
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/group-ranges-edit-protocols-pim.html
sros:
  cmd: |
    /configure router "Base" pim rp ipv4 static address 10.255.0.2 group-prefix 239.0.0.0/8
    show router pim rp
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/books/md-cli-command-reference/router-router_0.html#d52186
```

Do the same on `r2` and `r3`. Then look at the tree from each end:

```on:r3
show ip mroute
show ip pim upstream
```

```on:r2
show ip mroute
```

### What happened

```text
r2:
 Source        Group      Flags  Proto  Input  Output  TTL
 *             239.1.1.1  S      PIM    lo     eth2    1
 192.168.1.10  239.1.1.1  ST     STAR   eth1   eth2    1
r3:
 *             239.1.1.1  SC     IGMP   eth1   pimreg  1
                                 IGMP          eth3    1
```

**Watch PIM messages on r1 (60 s)** in **Tests** (or **Flows → History**, which records PIM from
the start) shows the four steps in order: two `Register` messages, a `Join / Prune` from `r2`, then
`Register Stop` for each group. Channel 1 reaches `h1` (**Watch channel 1 on h1 (5 s)** in
**Tests**).

`r2` holds the shared tree (\*,G) and also (S,G) from `r1`. `r3` has only (\*,G), coming in from
`r2`. The flags and columns carry the story:

- On `r2`, `(*, 239.1.1.1)` enters on `lo`, because the RP is the root of the shared tree. It has
  `Proto PIM` and `Output eth2`, towards `r3`.
- On `r2`, `(192.168.1.10, 239.1.1.1)` has `Flags ST`: Sparse, and the SPT bit is set because
  native packets arrived on `eth1`. `Proto STAR` means its outgoing interface, `eth2`, was
  inherited from `(*,G)`.
- On `r1`, `F` means "I register for this source".
- On `r3`, `C` means "a directly connected receiver asked via IGMP". `pimreg` is FRR's virtual
  register interface, used only if `r3` had a local source to register.

<details class="deeper"><summary>Going deeper: how a router maps a group to its RP</summary>

Every router holds a table of group ranges and RP addresses, filled by static configuration (as in
Task 1), by the bootstrap router, or by both. For a group, the longest matching range wins; for
`239.1.1.1`, a `239.1.1.0/24` entry would beat `239.0.0.0/8`. When ranges tie, the RPs'
priorities and then a hash of the group address decide (RFC 7761 §4.7.1–4.7.2). Each router
decides alone, so routers with different tables build trees towards different RPs, and receivers
and sources never meet. FRR goes further: it drops a shared-tree join that names a different RP
from its own and logs a warning ([FRR 10.4.1, pim_join.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_join.c)).

The RP address is usually a loopback, as here, so it stays reachable while any path to the router
works. The RP must also recognize the address as its own: that is why `r2`'s (\*,G) enters on `lo`.
Its RPF interface towards itself is the loopback, which marks it as the root of the shared tree, and
it accepts registers sent to that address. A router that receives a register sent to an address
that isn't its own drops it silently. A register sent to its own address, for a group it isn't the
RP for, draws a register-stop (RFC 7761 §4.4.2).

The RP also has to be reachable by unicast from every first-hop router, because registers are plain
unicast packets. And every last-hop router needs a PIM path to it, because joins follow the RPF
interface towards the RP hop by hop.

</details>

<details class="deeper"><summary>Going deeper: why the register check-in isn't exactly every minute</summary>

A Register-Stop is not permanent. Just before the suppression timer ends, the source's router
sends an empty register (Null-Register) so the RP can refresh the stop. If the timer actually
runs out, the router goes back to wrapping full packets ([RFC 7761
§4.4](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.4)). The RFC doesn't say why the stop
expires. A likely reason, this lesson's own reasoning, is that the RP may need registers again,
for example after a restart.

The timer is random: a value between half and one and a half times 60 s, less 5 s for the probe
([RFC 7761 §4.4.1](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.4.1)). The RFC doesn't say
why, but it does mean that a router with many sources doesn't probe for all of them at the same
instant. The timed capture in the ladder card above shows about 62 s between the stop and the
check-in; your own run will show a different figure.

The RP has to remember the source for longer than that gap. It keeps the entry for at least three
suppression periods, or it could forget the source while the source's router is still holding its
registers back, and the stream would stop until the timer ran out ([RFC 7761
§4.4.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.4.2)).

</details>

```show
title: Where each router's state comes from after Task 1
text: Step through the messages that build the shared tree and the RP's (S,G).
simplifies: Channel 2, 239.2.2.2, builds the same state alongside and is left out.
tables:
  "r3: mroute":
    columns: [entry, flags, in, out]
    rows: []
  "r2: mroute":
    columns: [entry, flags, in, out]
    rows: []
simulate:
  - caption: r3 now knows the RP is 10.255.0.2 and sends Join (*,G) out of eth1, its RPF interface toward the RP, to r2.
    send:
      - {path: [r3, r2], label: "join (*,G)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Upstream Nbr: 10.0.2.0, Group: 239.1.1.1, Joins: "10.255.0.2 (SWR)", Holdtime: 210 s}}
    tables:
      "r3: mroute": {set: [["(*,239.1.1.1)", SC, eth1, eth3]]}
      "r2: mroute": {set: [["(*,239.1.1.1)", S, lo, eth2]]}
  - caption: r1 wraps src's packets in unicast Registers to the RP. r2 unwraps them and sends them down the shared tree to r3.
    send:
      - {path: [src, r1, r2], label: register, color: "#e8590c", pdu: {proto: PIM Register, Type: "1", Destination: 10.255.0.2, Inner: "192.168.1.10 → 239.1.1.1"}}
      - {path: [r2, r3, h1], label: "channel 1", color: "#e8590c", at: 1.6}
  - caption: r2 joins (S,G) out of eth1 toward r1, its RPF interface for 192.168.1.10.
    send:
      - {path: [r2, r1], label: "join (S,G)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Upstream Nbr: 10.0.1.0, Group: 239.1.1.1, Joins: "192.168.1.10 (S)"}}
  - caption: Native packets arrive on r2's eth1, which sets the SPT bit. r2 sends Register-Stop and r1 stops wrapping.
    send:
      - {path: [src, r1, r2, r3, h1], label: "native", color: "#e8590c"}
      - {path: [r2, r1], label: register-stop, color: "#c92a2a", at: 1, pdu: {proto: PIM Register-Stop, Type: "2", Source: 10.255.0.2, Group: 239.1.1.1, Src addr: 192.168.1.10}}
    tables:
      "r2: mroute": {set: [["(192.168.1.10,239.1.1.1)", ST, eth1, "eth2 (STAR)"]]}
```

```show
title: Reading the flags in show ip mroute
text: Step through r2's and r3's tables after Task 1, then after Task 2.
simplifies: The column header is shown once per router; channel 2's rows are left out.
scene:
  - {type: terminal, id: r2, host: "r2, the meeting point (RP)", prompt: "r2#", from: "mcast-pim-sm, show ip mroute on r2 (output above)"}
  - {type: terminal, id: r3, host: r3, prompt: "r3#", from: "mcast-pim-sm, show ip mroute on r3 (output above)"}
simulate:
  - caption: "On r2, the meeting point (RP), the entry for any source to the group, (*,G), comes in on lo: the RP is the root of the shared tree. It goes out of eth2 towards r3."
    run:
      r2:
        cmd: show ip mroute
        out: |
          Source        Group      Flags  Proto  Input  Output  TTL
          *             239.1.1.1  S      PIM    lo     eth2    1
        hl: {"PIM    lo": info}
  - caption: "r2 also has an entry for this one source and group, (S,G), from r1. ST: sparse mode, and on the shortest path (the SPT bit), since plain packets arrive on eth1. STAR: it copied its outgoing interface from (*,G)."
    run:
      r2:
        cmd: ""
        out: "192.168.1.10  239.1.1.1  ST     STAR   eth1   eth2    1"
        hl: {ST     STAR: ok}
  - caption: "r3 has only the any-source entry, (*,G), coming in from r2 on eth1. C: a receiver on a connected LAN asked for it by IGMP, h1 on eth3."
    run:
      r3:
        cmd: show ip mroute
        out: |
          Source        Group      Flags  Proto  Input  Output  TTL
          *             239.1.1.1  SC     IGMP   eth1   pimreg  1
                                          IGMP          eth3    1
        hl: {SC     IGMP   eth1: info}
  - caption: After Task 2, r3's source entry, (S,G), enters on eth2, straight from r1, on the shortest path (T). On r2 it is now pruned (P) off the RP's tree (R, the RP bit), with no outgoing interface.
    run:
      r3: {cmd: show ip mroute, out: "192.168.1.10  239.1.1.1  ST     STAR   eth2   eth3    1", hl: {eth2: ok}}
      r2: {cmd: show ip mroute, out: "192.168.1.10  239.1.1.1  SRP    none   eth1   none    0", hl: {SRP: warn}}
```

```quiz
question: "Before Task 1, h1 had reported 239.1.1.1 and src was sending. Why did nothing reach h1?"
choices:
  - text: "No router knew the RP, so r3 had nowhere to send its (*,G) Join and r1 nowhere to send Registers"
    correct: true
    why: "Sparse mode only forwards where a join asked for it, and both halves meet at the RP."
  - text: "OSPF hadn't converged"
    why: "Unicast worked everywhere; the missing piece was the RP mapping."
  - text: "IGMP was off on r3"
    why: "r3's IGMP table already listed both groups."
```

```quiz
question: "On r2, why does `(*, 239.1.1.1)` enter on `lo`?"
choices:
  - text: "r2 is the RP, the root of the shared tree, and its RP address is on its loopback"
    correct: true
    why: "The IIF of (*,G) points toward the RP; on the RP itself that is the interface holding 10.255.0.2."
  - text: "The source is connected to r2's loopback"
    why: "src is behind r1; the (S,G) entry enters on eth1, toward r1."
  - text: "FRR shows lo for any group with no traffic"
    why: "Entries with no RPF neighbor show Unknown; lo here is the RP's own address."
```

## Part 2 — Reverse Path Forwarding, and the switch to the shortest path

### The idea

The shared tree works, but look at the path: `src` → `r1` → `r2` → `r3`, when `r1` and `r3` are
directly connected. Once `r3` has seen a packet, it knows the source's address and can join
straight towards it. That's the **shortest-path tree** (S,G). FRR switches to it on the very first
packet, as Cisco's Catalyst switches do by default ([Cisco, "Configuring PIM"](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html)).
RFC 7761 §4.2.1 leaves the policy to the implementation.

### How it works: Reverse Path Forwarding

"Towards the source" means the **RPF interface**: the one this router's unicast table would use
to reach the source. PIM has no routing of its own (that's the "protocol
independent"); it asks the unicast table. Two jobs depend on the answer (§4.2):

- **Where joins go.** An (S,G) join goes out of the RPF interface, to the PIM neighbor there.
- **Which packets are accepted.** A packet for (S,G) is accepted only on the RPF interface. Arriving
  anywhere else, it is dropped, which is what stops copies looping round a ring.

The two jobs fit together. Because the join left on the RPF interface, the data it asks for comes
back on that same interface and passes the check. The idea is older than PIM, and its attraction was
that a network could reuse the routing tables it already had (see Introduction).

```mermaid
flowchart TD
  A["packet from 192.168.1.10 arrives"] --> B{"on the interface my route to 192.168.1.10 uses?"}
  B -->|yes| C["copy to every outgoing interface"]
  B -->|no| D["drop"]
```

Ask `r3` what its RPF interface for `src` is, and whether PIM runs there:

```on:r3
show ip rpf 192.168.1.10
show ip pim neighbor
show ip pim upstream
```

```vendors
ios-xe:
  cmd: |
    show ip rpf 192.168.1.10
    show ip pim neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_basic_ip___multicast_routing.html
junos:
  cmd: |
    show multicast rpf
    show pim neighbors
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-multicast-rpf.html
```

```text
(192.168.1.10, 0.0.0.0) --- Nexthop Lookup failed, no usable routes returned.

 Iif      Source        Group      State  Uptime    JoinTimer  RSTimer   KATimer   RefCnt
 eth1     *             239.1.1.1  J      00:00:15  00:00:46   --:--:--  --:--:--  1
 Unknown  192.168.1.10  239.1.1.1  NotJ   00:00:11  --:--:--   --:--:--  00:03:18  1
```

The unicast route to `src` points at `eth2`, the direct link, but `eth2` has no PIM, so FRR finds no
usable RPF neighbor: (S,G) has `Iif Unknown` and stays `NotJ`, not joined. `r3` wanted to switch,
couldn't, and stayed on the shared tree. The stream still flows, the long way round.

```show
title: r3's RPF lookup points at a link without PIM
text: Step through r3 trying to switch to the shortest path before Task 2.
tables:
  "r3: show ip pim upstream":
    columns: [Iif, entry, State]
    rows:
      - [eth1, "(*,239.1.1.1)", J]
simulate:
  - caption: The first packet down the shared tree tells r3 the source, 192.168.1.10. r3 wants to switch.
    send:
      - {path: [src, r1, r2, r3, h1], label: "channel 1", color: "#e8590c"}
  - caption: r3's unicast route to 192.168.1.10 uses eth2, the direct link, cost 10 against 20 via r2. That is its RPF interface.
    ports: {r3:eth2: {text: RPF interface, tone: info}}
  - caption: eth2 has no PIM, so there is no PIM neighbor to send the (S,G) Join to. The entry stays NotJ with Iif Unknown.
    send:
      - {path: [r3, r1], label: "join (S,G)", color: "#7048e8", drop: no PIM neighbor on eth2}
    tables: {"r3: show ip pim upstream": {set: [[Unknown, "(192.168.1.10,239.1.1.1)", NotJ]]}}
    ports: {r3:eth2: {text: no PIM, tone: bad}}
  - caption: The shared tree is untouched, so channel 1 keeps arriving the long way round.
    send:
      - {path: [src, r1, r2, r3, h1], label: "channel 1", color: "#e8590c"}
```

```show
title: What r3 answers when asked about the source
text: Step through Task 2's questions on r3, before and after PIM goes on the direct link.
simplifies: The show ip pim neighbor output is left out; the after line is from the same lab's run in the PIM reading lesson.
scene: {type: terminal, host: r3, prompt: "r3#", from: "mcast-pim-sm before Task 2, vtysh on r3 (output above)"}
simulate:
  - caption: r3 asks which way leads back to the source (the RPF lookup). Its route to src uses eth2, the direct link, but no PIM neighbor is there, so FRR finds no next hop it can use.
    run:
      cmd: show ip rpf 192.168.1.10
      out: "(192.168.1.10, 0.0.0.0) --- Nexthop Lookup failed, no usable routes returned."
      hl: {Nexthop Lookup failed: bad}
  - caption: The shared tree, (*,G) on eth1 towards the RP, is joined (J). The source entry, (S,G), has no way in (Unknown) and stays not joined (NotJ), so r3 can't switch.
    run:
      cmd: show ip pim upstream
      out: |
         Iif      Source        Group      State  Uptime    JoinTimer  RSTimer   KATimer   RefCnt
         eth1     *             239.1.1.1  J      00:00:15  00:00:46   --:--:--  --:--:--  1
         Unknown  192.168.1.10  239.1.1.1  NotJ   00:00:11  --:--:--   --:--:--  00:03:18  1
      hl: {"Unknown  192.168.1.10": bad, NotJ: warn}
  - caption: After Task 2 turns PIM on at both ends of the link, the same lookup returns r1, 10.0.3.0, on eth2.
    run:
      cmd: show ip rpf 192.168.1.10
      out: "(192.168.1.10, *) --- Nexthop 10.0.3.0 Interface eth2"
      hl: {Nexthop 10.0.3.0 Interface eth2: ok}
      from: "mcast-pim-sm after Task 2 (printed in mcast-reading-pim-and-rpf)"
```

**Predict:** you turn PIM on at both ends of the direct link. Which messages cross which links, and
which router stops sending channel 1 to `r3`?

```show
title: The switch to the shortest-path tree
text: Simulated. The steps after Task 2.
tables:
  "r3: where channel 1 comes in":
    columns: [entry, in on]
    rows:
      - ["(*,G)", "eth1 (r2)"]
      - ["(S,G)", "unknown"]
simulate:
  - caption: Today channel 1 follows the shared tree, src → r1 → r2 → r3.
    send:
      - {path: [src, r1, r2, r3, h1], label: "channel 1", color: "#e8590c"}
  - caption: With PIM on the direct link, r3 finds an RPF neighbor and joins (S,G) straight to r1.
    send:
      - {from: r3, to: r1, label: "join (S,G)", color: "#1c7ed6"}
    tables: {"r3: where channel 1 comes in": {set: [["(S,G)", "eth2 (r1)"]]}}
  - caption: r1 now sends a copy on the direct link. Packets reach r3 twice for a moment.
    send:
      - {path: [r1, r3], label: "channel 1", color: "#e8590c"}
      - {path: [r1, r2, r3], label: "channel 1", color: "#e8590c"}
  - caption: r3 prunes this source off the shared tree, and r2, with no one left, prunes itself off r1.
    send:
      - {from: r3, to: r2, label: "prune (S,G,rpt)", color: "#c92a2a"}
      - {from: r2, to: r1, label: "prune (S,G)", color: "#c92a2a", at: 0.8}
  - caption: Channel 1 now takes the short path. The shared tree stays up, ready for new sources.
    send:
      - {path: [src, r1, r3, h1], label: "channel 1", color: "#e8590c"}
```

**Task 2.** Turn on PIM on the direct link, at both ends. On `r1`:

```on:r1
configure terminal
interface eth3
 ip pim
exit
end
```

and on `r3`:

```on:r3
configure terminal
interface eth2
 ip pim
exit
end
show ip pim neighbor
show ip mroute
show ip pim join
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/0/2
     ip pim sparse-mode
    show ip pim neighbor
    show ip mroute
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html
junos:
  cmd: |
    set protocols pim interface ge-0/0/2.0 mode sparse
    show pim neighbors
    show pim join
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/mode-edit-protocols-pim.html
sros:
  cmd: |
    /configure router "Base" pim interface "to-r1" admin-state enable
    show router pim neighbor
  doc: https://documentation.nokia.com/sr/24-7/7x50-shared/multicast/pim.html
```

Run **Which link carries channel 1? (5 s each)** in **Tests** before and after.

### What happened

```text
r3:
 192.168.1.10  239.1.1.1  ST     STAR   eth2   eth3    1    00:00:20
r2:
 192.168.1.10  239.1.1.1  SRP    none   eth1   none    0    --:--:--
```

A capture on `r3` shows its two messages:

1. Out of `eth2`, a join to upstream neighbor `10.0.3.0` (`r1`): `joined source:
   192.168.1.10(S)`.
2. Out of `eth1`, to `r2`, a join that keeps the shared tree (`10.255.0.2(SWR)`: the RP, wildcard,
   RP-tree), together with `pruned source: 192.168.1.10(SR)`. That means "on the shared tree, I
   don't want this source any more" (RFC 7761 §3.5).

`r2`'s (S,G) is now `P`runed with `R`: no outgoing interface. On `r1`, the (S,G) output moved from
`eth2` to `eth3`.

The shared tree didn't go away: `r3` still has (\*,G) to `r2`, so a second source for the same group
would be found the same way. The data simply moved to the shorter tree. And the RPF check moved
with the route: `show ip rpf 192.168.1.10` now answers `Nexthop 10.0.3.0 Interface eth2`.

<details class="deeper"><summary>Going deeper: why the switch to the shortest path loses no packets</summary>

`r3` doesn't drop the shared tree first and hope the new branch arrives. That would risk what the RFC
calls a temporary black hole, a gap with no copies at all. RFC 7761 §4.2.2 sets the
**SPT bit** of an (S,G) entry only once a packet from S arrives on the RPF interface towards S. Until
then, `r3` keeps accepting S's packets from the shared tree on `eth1` and forwarding them to `h1`.
The first packet that arrives on `eth2` sets the bit; from then on `eth2` is the only accepted
interface, and only then does `r3` send the (S,G,rpt) prune to `r2`. For a moment both copies
arrive, and the router drops the shared-tree copy because it fails the RPF check for the (S,G)
entry.

Sometimes the same upstream neighbor leads to both the source and the RP. Then the two trees share
that link, and the router could never tell from the arriving packets whether the new one is ready.
So it sets the SPT bit at once (RFC 7761 §4.2.2), and for an entry with the SPT bit set it sends the
(S,G,rpt) prune only when the two upstream neighbors differ (§4.5.7). If the interface is the same but the neighbors differ, two
routers on one LAN, the RFC also lets the router set the bit when it receives an Assert for the
source on that interface.

</details>

### What if the direct link fails?

PIM follows unicast, so a failure is an OSPF event first. Pull the cable and look:

```console
labctl link mcast-pim-sm r1:eth3 down
```

```on:r3
show ip rpf 192.168.1.10
show ip mroute 239.1.1.1
```

OSPF reroutes `src` via `r2`, the RPF interface becomes `eth1`, and `r3` sends its (S,G) join there.
Channel 1 keeps flowing through `r2`, now on a shortest-path tree that happens to pass the RP. Bring
the link back (`labctl link mcast-pim-sm r1:eth3 up`) and it moves back to `eth2`.

<details class="deeper"><summary>Going deeper: what happens when the RPF neighbor changes</summary>

PIM can't fail over faster than unicast routing, and then it adds its own step. The order is:

1. OSPF notices the link loss. How quickly depends on how it is detected. Losing carrier on its own
   interface is seen at once. A neighbor that simply goes quiet is noticed only after the dead
   interval: four hello intervals, 40 s by default in FRR, unless faster detection is configured.
2. OSPF runs the shortest-path calculation and installs the new route.
3. PIM sees the new next hop for the source and recomputes the RPF interface.
4. The router sends a join to the new upstream neighbor at once, and a prune to the old one,
   rather than waiting for the 60 s refresh (RFC 7761 §4.5.4–4.5.5).

Packets arriving on the old interface fail the RPF check from that moment, so a short gap is
normal while the new branch builds hop by hop.

Sometimes upstream state loses its downstream router without a prune: a crashed neighbor, or a
cut link far away. That state simply ages out after the holdtime, 210 s by default. So a router can
keep forwarding onto a dead branch for minutes. The PIM neighbor is declared gone sooner, after the
hello holdtime (105 s by default), but that doesn't help here: the join has an expiry timer of its
own ([RFC 7761 §4.5.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.5.2)), and FRR leaves
it running when the neighbor disappears.

</details>

```show
title: The direct link fails, and RPF follows OSPF
text: Step through pulling r1's eth3 after Task 2.
simplifies: OSPF reconvergence is folded into one step.
tables:
  "r3: RPF for 192.168.1.10":
    columns: [field, value]
    rows:
      - [interface, eth2]
      - [nexthop, 10.0.3.0 (r1)]
simulate:
  - caption: Channel 1 runs on the shortest-path tree over the direct link.
    send:
      - {path: [src, r1, r3, h1], label: "channel 1", color: "#e8590c"}
  - caption: The link fails. OSPF reroutes 192.168.1.0/24 via r2, so r3's RPF interface moves to eth1.
    links: {r1:eth3: down}
    tables: {"r3: RPF for 192.168.1.10": {set: [[interface, eth1], [nexthop, 10.0.2.0 (r2)]]}}
  - caption: r3 sends its (S,G) Join out of the new RPF interface to r2, which joins toward r1.
    send:
      - {path: [r3, r2, r1], label: "join (S,G)", color: "#7048e8", pdu: {proto: PIM Join/Prune, Type: "3", Upstream Nbr: 10.0.2.0, Group: 239.1.1.1, Joins: "192.168.1.10 (S)"}}
  - caption: Channel 1 flows again through r2, on a shortest-path tree that now happens to pass the RP.
    send:
      - {path: [src, r1, r2, r3, h1], label: "channel 1", color: "#e8590c"}
```

```quiz
question: "Before Task 2, why did r3 show `Iif Unknown` for (192.168.1.10, 239.1.1.1)?"
choices:
  - text: "Its unicast route to the source used eth2, which had no PIM, so it found no RPF neighbor"
    correct: true
    why: "PIM sends joins only to a PIM neighbor on the RPF interface, and the RPF interface comes from the unicast table."
  - text: "The source was unreachable"
    why: "Unicast reached src fine over the direct link; only PIM was missing there."
  - text: "r3 didn't know the source address yet"
    why: "It did: the (S,G) entry exists because the first packet named the source."
```

```quiz
question: "After Task 2, r3 sends a join toward r2 that keeps (*,G) but prunes (192.168.1.10, 239.1.1.1, rpt). Why both in one message?"
choices:
  - text: "r3 still wants the shared tree for any new source, but no longer wants this source down it"
    correct: true
    why: "The data moves to the shortest path while the shared tree stays up for discovery."
  - text: "The prune cancels the join; r3 is leaving the group"
    why: "h1 still watches; r3 only stops this one source arriving via the RP."
  - text: "FRR always sends both"
    why: "The prune appears only after r3 switched to the shortest path."
```

```quiz
question: "The direct r1–r3 link fails. What happens to channel 1?"
choices:
  - text: "OSPF reroutes, r3's RPF interface becomes eth1, it joins (S,G) via r2, and the channel keeps flowing"
    correct: true
    why: "PIM follows the unicast table, so a link failure is an OSPF event first, and the tree rebuilds along the new path."
  - text: "It stops until the link returns"
    why: "PIM rejoins along the new RPF path without any configuration change."
  - text: "r3 falls back to the (*,G) shared tree only"
    why: "It still joins (S,G); the new shortest path just happens to pass through r2."
```

## Part 3 — Staying on the shared tree

### The idea

Switching on the first packet suits a few big streams. With thousands of sources that each send a
packet now and then, think stock tickers or sensors, every receiver's router would hold (S,G) state
for each of them. Staying on the shared tree keeps just one (\*,G) per group, at the cost of the
detour through the RP. Routers let you choose per group: the switchover threshold, where "infinity"
means "never switch".

FRR's default, switching at once, puts delay first. The design that PIM took shared trees from made
the opposite choice and never left them, to keep the state in routers small (see the fold below). Task 3
turns one group back to that older choice.

<details class="deeper"><summary>Going deeper: when to leave the shared tree</summary>

**When to leave the shared tree.** The question is as old as shared trees. The Core Based Trees
design, which PIM took the idea from ([RFC 5110
§2.1.7](https://www.rfc-editor.org/rfc/rfc5110.html#section-2.1.7)), refused shortest-path trees
altogether: its authors expected the state in routers to become the limit, and chose to live with
the longer paths ([RFC 2201 §4.1](https://www.rfc-editor.org/rfc/rfc2201.html#section-4.1)). The
first PIM sparse mode RFC went for the middle, and recommended switching only after a source had
sent a significant number of packets within a set time ([RFC 2117
§2.4](https://www.rfc-editor.org/rfc/rfc2117.html#section-2.4)).

</details>

**Predict:** you set the threshold to infinity for `239.2.2.2` on `r3`. Which router must still
forward channel 2, and which (S,G) state does `r3` keep?

**Task 3.** Keep channel 2 on the shared tree. FRR applies the policy when it builds new state, so
clear the old trees and have `r3` ask `h1` again:

```on:r3
configure terminal
ip prefix-list STAY-SHARED seq 5 permit 239.2.2.2/32
router pim
 spt-switchover infinity-and-beyond prefix-list STAY-SHARED
exit
end
clear ip mroute
clear ip igmp interfaces
```

```vendors
ios-xe:
  cmd: |
    # 20 is a standard access list that permits 239.2.2.2
    ip pim spt-threshold infinity group-list 20
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html
junos:
  cmd: |
    # STAY-SHARED is a routing policy that matches 239.2.2.2/32
    set protocols pim spt-threshold infinity STAY-SHARED
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/spt-threshold-edit-protocols-pim.html
```

Wait about 15 seconds for `h1`'s reports, then:

```on:r3
show ip mroute
```

```vendors
ios-xe:
  cmd: show ip mroute
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_basic_ip___multicast_routing.html
junos:
  cmd: show multicast route
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-multicast-route.html
sros:
  cmd: show router pim group 239.2.2.2
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-g-commands.html#ai9j784ky6
```

```on:r2
show ip mroute
```

### What happened

```text
r3:
 *             239.1.1.1  SC     IGMP   eth1   pimreg  1    00:00:09
                                 IGMP          eth3    1
 192.168.1.10  239.1.1.1  S      STAR   eth2   eth3    1    00:00:09
 *             239.2.2.2  SC     IGMP   eth1   eth3    1    00:00:09
```

Channel 1 rebuilt its shortest-path tree on `eth2`. Channel 2 has only (\*,G): its packets come in on
`eth1` from `r2`, which keeps (S,G) for `239.2.2.2` with `r3` as output, while its (S,G) for
`239.1.1.1` stays pruned. For a while you lost both channels: `clear ip mroute` also dropped the
groups `h1` had reported, which is why you made `r3` query again. Clearing state on a production
router is an outage, so policies like this are best set before the first viewer arrives.

<details class="deeper"><summary>Going deeper: thresholds on other routers</summary>

FRR offers two choices per group range: switch on the first packet (the default) or never. Some
other routers also accept a rate. On Cisco IOS (Internetwork Operating System), `ip pim
spt-threshold` takes a value in kbit/s. The receiver's router then switches only when a source's
traffic on the shared tree exceeds it, so occasional low-rate sources stay on the shared tree and
busy ones move to their own tree. Some Catalyst switches accept only 0 or `infinity`.

Whatever the setting, a receiver's path is decided on its own last-hop router. The routers in between just follow the joins and prunes they receive. The RP has one decision of its own:
whether to join towards a source it learned from a register, or to go on unwrapping registers
([RFC 7761 §4.4.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.4.2)). That is why channel 2 still has an (S,G) entry
on the RP.

</details>

```show
title: Channel 2 stays on the shared tree
text: Step through r3 after Task 3, with the threshold set to infinity for 239.2.2.2.
tables:
  "r3: mroute":
    columns: [entry, in, out]
    rows:
      - ["(*,239.1.1.1)", eth1, eth3]
      - ["(*,239.2.2.2)", eth1, eth3]
simulate:
  - caption: The first channel 1 packet arrives down the shared tree. 239.1.1.1 isn't in STAY-SHARED, so r3 switches and joins (S,G) on eth2.
    send:
      - {path: [r3, r1], label: "join (S,G) 239.1.1.1", color: "#7048e8"}
    tables: {"r3: mroute": {set: [["(192.168.1.10,239.1.1.1)", eth2, eth3]]}}
  - caption: The first channel 2 packet arrives too. 239.2.2.2 matches STAY-SHARED, so r3 creates no (S,G) and sends no join toward r1.
    send:
      - {path: [src, r1, r2, r3, h1], label: "channel 2", color: "#1c7ed6"}
  - caption: Channel 1 takes the direct link, channel 2 the detour through r2, which keeps (S,G) for 239.2.2.2 with r3 as output.
    send:
      - {path: [src, r1, r3, h1], label: "channel 1", color: "#e8590c"}
      - {path: [src, r1, r2, r3, h1], label: "channel 2", color: "#1c7ed6", at: 0.2}
```

```quiz
question: "Why would you keep a group on the shared tree on purpose?"
choices:
  - text: "With thousands of occasional sources, it saves every receiver's router one (S,G) entry per source"
    correct: true
    why: "One (*,G) per group replaces many (S,G), at the cost of the detour through the RP."
  - text: "The shared tree is always faster"
    why: "It is usually longer, as channel 2's path through r2 shows."
  - text: "It removes the RP from the path"
    why: "It does the opposite: the stream keeps flowing through the RP."
```

```quiz
question: "After Task 3, which router must still forward channel 2 toward r3?"
choices:
  - text: "r2, the RP: channel 2 arrives at r3 down the shared tree on eth1"
    correct: true
    why: "r3 never joined (S,G) for 239.2.2.2, so the RP keeps its (S,G) with r3 as the output."
  - text: "r1, over the direct link"
    why: "That would need r3 to join (S,G) for 239.2.2.2, which the policy prevents."
  - text: "Nobody; channel 2 stops"
    why: "The shared tree still delivers it, just the long way."
```

## Implementation notes

- **FRR switches on the first packet** (`SwitchToSptDesired` always true, RFC 7761 §4.2.1) unless
  `spt-switchover infinity-and-beyond` says otherwise. The RFC leaves this policy to each
  implementation, so check the default on other platforms before you rely on it.
- **An RPF interface without PIM.** FRR reports a lookup failure and `Iif Unknown` rather than
  joining out of the interface anyway, and the receiver stays on the shared tree. If the route to
  the RP also pointed at that interface, even the (\*,G) join would fail and nothing would arrive.
- **`pimreg`** is FRR's virtual register interface: (\*,G) lists it so the router could register
  if a local source appeared. **Holdtime 3m30s** in the captured joins is RFC 7761's 210-second
  J/P holdtime, 3.5 × the 60-second join interval (§4.11).

## Summary

- PIM has no routing protocol of its own. It asks the unicast table which way leads back to the
  source or the RP, and that interface is the RPF interface.
- The RPF check accepts a packet only on that interface, which stops copies from looping. Joins and
  prunes leave on the same interface, and only if a PIM neighbor is there.
- Receivers' routers and sources' routers find each other through the RP, so every router must know
  the RP before any-source multicast can flow. You configured it on all three routers.
- The receiver's router builds the shared tree with (\*,G) joins. The source's router wraps the
  first packets in registers, until native packets reach the RP and it answers with a register-stop.
- After the first packet, the receiver's router can join (S,G) along the shortest path. It prunes
  the source off the shared tree only once packets arrive on the new path.
- The switch failed at first because the unicast route used a link without PIM. The stream stayed on
  the shared tree until you turned PIM on at both ends.
- When a link fails, OSPF reroutes first and PIM then rebuilds the tree along the new RPF path.
- Staying on the shared tree saves an (S,G) entry per source in the receivers' routers, and costs the
  detour through the RP. You chose that for one group.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| RPF interface | The interface the unicast route towards the source (or the RP) goes out of | Why PIM needs Reverse Path Forwarding |
| RPF neighbor | The next hop of that route | Why PIM needs Reverse Path Forwarding |
| Soft state | State that is repeated, never acknowledged, and forgotten when the repeats stop | PIM version 2 on the wire, and router roles |
| Designated router (DR) | The router elected among PIM neighbors on a LAN: highest priority, then highest address | PIM version 2 on the wire, and router roles |
| Rendezvous point (RP) | The meeting place every router agrees on in advance for a group | Part 1 — The rendezvous point and the shared tree |
| Shared tree | The (\*,G) tree, rooted at the RP, that carries any source of the group | Part 1 — The rendezvous point and the shared tree |
| Register | A unicast message in which the source's router wraps a packet for the RP | Part 1 — The rendezvous point and the shared tree |
| Register-stop | The RP's message telling the source's router to stop wrapping | Part 1 — The rendezvous point and the shared tree |
| Shortest-path tree (SPT) | The (S,G) tree along the receiver's own unicast path to the source | Part 2 — Reverse Path Forwarding, and the switch to the shortest path |
| SPT bit | Set on an (S,G) entry once packets from the source arrive on its RPF interface | Part 2 — Reverse Path Forwarding, and the switch to the shortest path |
| (S,G,rpt) prune | "On the shared tree, I don't want this source any more" | Part 2 — Reverse Path Forwarding, and the switch to the shortest path |
| Switchover threshold | The setting that decides when to leave the shared tree; infinity means never | Part 3 — Staying on the shared tree |

## Verify

```console
labctl check mcast-pim-sm
```

## Further consideration

1. The RP sits on the data path for every new source until receivers switch. Where would you put it
   in a real network, and what happens to traffic during the first second of a new stream if it's
   far away?
2. Two routers share the receivers' LAN and both hear the IGMP report. How does PIM make sure only
   one of them joins and forwards, and what happens if both do for a moment?
3. You add a static unicast route on `r3` for `192.168.1.0/24` pointing at `r2`, for an unrelated
   reason. What changes for multicast, and how would you notice?
4. Why does the shared tree need (S,G,rpt) prunes at all, instead of letting `r3` simply ignore the
   duplicate packets arriving from `r2`?

## Reference

- S. Deering, D. Estrin, D. Farinacci, V. Jacobson, C.-G. Liu and L. Wei, ["An Architecture for Wide-Area Multicast Routing"](https://doi.org/10.1145/190809.190326), ACM SIGCOMM 1994: PIM proposed; authors and year (the paper's full text was not readable; the independence claim is cited to RFC 7761 §1) (Introduction)
- Y. Dalal and R. Metcalfe, ["Reverse path forwarding of broadcast packets"](https://doi.org/10.1145/359657.359665), Communications of the ACM 21(12), December 1978: the reverse-path idea, exploiting routing procedures and data structures already available (publisher abstract via Crossref; full text not read) (Introduction)
- [RFC 7761 §1](https://www.rfc-editor.org/rfc/rfc7761.html#section-1): PIM-SM may use unicast routing for reverse-path information but is not dependent on any particular unicast routing protocol (Concepts)
- [RFC 7761 §4.5.7](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.5.7): PruneDesired(S,G,rpt), no prune to the same neighbor once the SPT bit is set (Part 2 fold)
- [RFC 1075 §2](https://www.rfc-editor.org/rfc/rfc1075.html#section-2): DVMRP, the 1988 experimental protocol that ran its own routing process (Introduction)
- [RFC 5110 §2.1](https://www.rfc-editor.org/rfc/rfc5110.html#section-2.1): why flooding was abandoned; Core Based Trees as the basis for shared trees (Part 1, Part 3 fold)
- [RFC 2201 §4.1](https://www.rfc-editor.org/rfc/rfc2201.html#section-4.1): Core Based Trees and the decision against shortest-path trees (Part 3 fold)
- [RFC 2117 §2.4](https://www.rfc-editor.org/rfc/rfc2117.html#section-2.4): the first recommended switchover policy (Part 3 fold)
- [RFC 7761 §4.4, §4.4.1, §4.4.2, §4.5.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.4): the register check-in and its random timer; how long the RP keeps a source, and its own join; join expiry (Part 1 and Part 2 folds, Part 3 fold)
- [FRR 10.4.1 source, pim_join.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_join.c) and [pim_neighbor.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pimd/pim_neighbor.c): a join naming another RP is dropped; losing a neighbor doesn't remove its joins (Part 1 and Part 2 folds)
- [Cisco Catalyst 9300, "Configuring PIM"](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html): the switch to the source's tree on the first packet by default (Part 2)
- [RFC 7761 §3.1–3.5](https://www.rfc-editor.org/rfc/rfc7761.html#section-3): the shared tree, register-stop, the shortest-path tree, and (S,G,rpt) prunes (Parts 1–3)
- [RFC 7761 §4.2, §4.2.1, §4.3, §4.6](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.2): data forwarding, the RPF check, the last-hop switch to the shortest-path tree, DR election and Assert (Concepts, Parts 2 and 3)
- [RFC 7761 §4.2.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.2.2): setting the SPT bit (Part 2 fold)
- [RFC 7761 §4.4, §4.5, §4.9](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.4): register, join/prune and PIMv2 packet formats (Concepts, Parts 1 and 2)
- [RFC 7761 §4.4.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.4.2): registers to a foreign address are dropped; register-stop when this router isn't the RP for the group (Part 1 fold)
- [RFC 7761 §4.5.4–4.5.5](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.5.4): joins to the new and prunes to the old upstream neighbor when RPF changes (Part 2 fold)
- [RFC 7761 §4.7.1–4.7.2](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.7.1): group-to-RP mapping (longest match, priority, hash) (Part 1 fold)
- [RFC 7761 §4.11](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.11): timer values: J/P holdtime 210 s, hello holdtime 105 s, refresh 60 s (Concepts, Part 2 fold, Implementation notes)
- [RFC 2328 Appendix C.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-C): RouterDeadInterval "some multiple of the HelloInterval (say 4)"; sample LAN HelloInterval 10 s (Part 2 fold)
- [FRR: PIM](https://docs.frrouting.org/en/latest/pim.html): `rp`, `spt-switchover infinity-and-beyond`, `show ip mroute`, `show ip rpf`, `clear ip mroute` (Tasks 1–3)
- [FRR: OSPF](https://docs.frrouting.org/en/latest/ospfd.html): `ip ospf dead-interval`, default 40 s (Part 2 fold)
- [Juniper: show pim rps](https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-pim-rps.html) and [show multicast rpf](https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-multicast-rpf.html): the same views on Junos
- [Cisco Catalyst 3850 IP Multicast command reference](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst3850/software/release/16-2/command_reference/b_162_consolidated_3850_cr/b_162_consolidated_3850_cr_chapter_0110.html): `ip pim spt-threshold {kbps | infinity}`, default is to switch at once, and 0 is the only rate accepted (Part 3 fold)

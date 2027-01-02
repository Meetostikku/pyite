# Multicast troubleshooting

## Introduction

**What this lab is about.** Troubleshooting multicast means finding where a stream stopped. A stream
depends on a chain of separate steps, from the viewer asking for a group to the routers building a
tree back to the source, and a break in any one of them looks the same to the viewer: silence.

**Why silence is all you get.** Internet Protocol (IP) multicast delivers with the same "best-efforts" reliability as ordinary IP, so a datagram is not guaranteed to arrive
([Request for Comments (RFC) 1112 §2](https://www.rfc-editor.org/rfc/rfc1112.html#section-2)). A host need not be a member of a group to send to it, so the sender doesn't know who is listening, or whether anyone is.
In practice that means nothing tells the viewer or the sender where a stream stopped, and only the
routers' own tables can show how far it got (the lesson's own reasoning).

**The story so far.** The module's first lesson, `mcast-primer`, tells multicast's own story, and
the three readings tell where each piece came from: `mcast-reading-group-membership` for joining,
`mcast-reading-pim-and-rpf` for the trees between routers, and `mcast-reading-rp-redundancy` for the
redundant rendezvous point. This lab adds no new protocol: it uses them all together, with the
ticket loop that `bgp-troubleshooting` and `inet-troubleshooting` teach.

**Where this lab fits.** This is the last lab of the multicast module, after
`mcast-anycast-rp-msdp`.

## Before you start

Do the module's earlier labs and reading lessons first: each ticket builds on one of them.

- `mcast-reading-group-membership`: how a host asks its router for a group, and what the router keeps
  in its group table.
- `mcast-reading-pim-and-rpf`: how routers build the shared tree and the source tree, one join at a
  time, and how source-specific multicast does without a meeting point.
- `mcast-reading-rp-redundancy`: two rendezvous points with one address, how they share their sources,
  and how routers learn where they are.
- `bgp-troubleshooting` or `inet-troubleshooting` teach the ticket loop used here, if you haven't met it.

## Scenario

You run the company's internal video network. `src` streams four channels, two Protocol Independent
Multicast (PIM) routers share the rendezvous point (RP) duty, and set-top boxes at head office
and at a branch office tune in. Four tickets are waiting, and nobody wrote down what changed.

1. **Ticket 1, sales team:** "We launched our sales channel `239.2.2.2` this morning. Nobody can see
   it, at head office or anywhere else. The all-hands channel works fine."
2. **Ticket 2, branch office:** "Since the new link to the branch went in last week, our set-top
   box `h2` shows nothing at all, not even the all-hands channel."
3. **Ticket 3, facilities:** "The new lobby camera, `239.1.1.9`, shows a black screen on the head office
   set-top box `h1`. Every router we looked at seems to know about the stream."
4. **Ticket 4, head office:** "The news channel is source-specific: `232.1.1.1`, from `192.168.1.10`. `h1`
   never shows it, though all the `239.x` channels it's tuned to are fine."

The tickets are independent: work them in any order. The routers run FRRouting (FRR).

| Node | Role | Addresses |
|---|---|---|
| `src` | the streaming server (16 kbit/s per channel) | eth1 `192.168.1.10/24` |
| `r1` | the server's router (FRR) | lo `10.255.0.1`; eth1 `192.168.1.1/24` → src; eth2 `10.0.1.0/31` → r2; eth3 `10.0.2.0/31` → r3 (cost 20) |
| `r2` | RP and bootstrap router (FRR) | lo `10.255.0.2`, `10.255.0.100`; eth1 `10.0.1.1/31` → r1; eth2 `10.0.3.0/31` → r4 |
| `r3` | RP (FRR) | lo `10.255.0.3`, `10.255.0.100`; eth1 `10.0.2.1/31` → r1; eth2 `10.0.4.0/31` → r4; eth3 `10.0.6.0/31` → r5 |
| `r4` | head office router (FRR) | lo `10.255.0.4`; eth1 `10.0.3.1/31` → r2 (cost 20); eth2 `10.0.4.1/31` → r3; eth3 `192.168.4.1/24` → h1; eth4 `10.0.5.0/31` → r5 |
| `r5` | branch router (FRR) | lo `10.255.0.5`; eth1 `10.0.5.1/31` → r4; eth2 `10.0.6.1/31` → r3 (the new link); eth3 `192.168.5.1/24` → h2 |
| `h1` | head office set-top box | eth1 `192.168.4.10/24` |
| `h2` | branch set-top box, tuned to the all-hands channel | eth1 `192.168.5.10/24` |

The channels:

| Group | Channel | Kind |
|---|---|---|
| `239.1.1.1` | all-hands | any-source multicast (ASM), via the RP |
| `239.1.1.9` | lobby camera | ASM |
| `239.2.2.2` | sales | ASM |
| `232.1.1.1` | news | source-specific multicast (SSM), from `192.168.1.10` |

Your design, from the earlier labs in this module:

| Design rule | Where you met it |
|---|---|
| Every router runs FRR, Open Shortest Path First (OSPF) and PIM sparse mode | `mcast-pim-sm` |
| `r2` and `r3` are anycast RPs at `10.255.0.100`, and share sources over the Multicast Source Discovery Protocol (MSDP) | `mcast-anycast-rp-msdp` |
| Routers learn the RP from the bootstrap router (BSR), `r2`; no router has a static RP | `mcast-anycast-rp-msdp` |
| `232.0.0.0/8` is SSM: no RP, receivers name the source | `mcast-pim-ssm` |

The hosts are yours too. On `src`, `/etc/channels` lists the streams and `channels restart`
restarts them. On `h1`, `/etc/viewers` lists what the box is tuned to and `viewers restart` tunes
in again. You may change any device, but not the design: keep the RPs, MSDP and the BSR as they are.

## Concepts for this lab

This lab uses every mechanism from the module's reading lessons. A multicast stream is a chain of
separate steps: some in the control plane, which builds the tree, and some in the data plane, which
moves the packets. A break in any one of them looks the same to the viewer: silence. So the skill
is knowing the chain and testing it one link at a time.

### The five links in the chain

Every stream here depends on five links. They are listed from the viewer back towards the source,
the order you walk them in. Under each are things that can break that link in a real network. They
are places to look, not a list of this lab's faults: some of them don't happen here at all.

Walking from the viewer follows the way the tree is built. Joins start at the viewer's router and
travel towards the RP or the source, one router at a time, so the first router that lacks the state
you expect marks where building stopped.

**1. The viewer asks for the group.** A host tells its router which groups it wants with the
Internet Group Management Protocol (IGMP, RFC 3376). For an any-source group,
an IGMPv2 report (type `0x16`) or an IGMPv3 report (type `0x22`, mode `EXCLUDE {}`: exclude no source, so accept any) makes the
Last-Hop Router (LHR) join `(*,G)`. For a source-specific group (`232.0.0.0/8`), the host must also
name the source, in an IGMPv3 `INCLUDE (S,G)` report (RFC 4604 §2). The router can't guess on the
host's behalf: this report is the only thing that tells it somebody on the network wants the group.

- The application never joins the group, so no report goes out at all.
- The router's interface doesn't run IGMP, so it ignores every report.
- The report can't say what the group needs: an IGMPv2 report has no field for a source
  (RFC 4604 §2).
- An IGMPv2 querier on the Local Area Network (LAN) makes IGMPv3 hosts fall back to IGMPv2
  reports (RFC 3376 §7.2.1).

**2. Every router knows how to treat the group.** Senders and viewers of an any-source group never
exchange addresses, so all routers must agree on where they meet
([RFC 5059 §1.1](https://www.rfc-editor.org/rfc/rfc5059.html#section-1.1)). A router first checks whether the group is
source-specific. If it is, the router skips the RP and joins `(S,G)` directly. For an any-source
group, it needs an RP whose group range covers the group.

Here routers learn that from the
bootstrap router. Candidate RPs (C-RPs) send unicast advertisements to the elected BSR. The BSR
floods the RP set hop by hop, in Bootstrap Messages (BSMs) to `224.0.0.13` with Time to Live (TTL)
`1` (RFC 5059 §3, RFC 7761 §4.7).

- No candidate RP's group range covers the group, so routers have no RP for it.
- A router hears no bootstrap at all, so it has no RP set.
- Some routers have a static RP that disagrees with the BSR's. In FRR, a static RP wins for the same
  range (`mcast-anycast-rp-msdp`, Part 3).
- The group falls inside a router's configured source-specific range, so that router never looks
  for an RP for it (RFC 4607).

**3. Each router finds the way back.** PIM sparse mode has no routing table of its own. It
looks in the unicast Routing Information Base (RIB) for the interface towards the RP (for `(*,G)`)
or towards the source (for `(S,G)`): the Reverse Path Forwarding (RPF) interface (RFC 7761 §4.2). A
router sends a Join out of that interface *only* if a PIM neighbor is up there. Otherwise the RPF
lookup fails and the tree stops. PIM uses the unicast table for reverse-path information instead of a routing protocol of its own
(RFC 7761 §1). The cost, in the lesson's own reasoning, is that PIM depends on unicast routing being right.

- There is no unicast route to the RP or to the source at all.
- On a LAN with several routers, only the elected Designated Router (DR) joins for the hosts there
  (RFC 7761 §4.3), so you may be looking at the wrong router.
- The RPF interface has no PIM neighbor, because PIM doesn't run on one end of that link.
- Hellos stop getting through on a link, and the neighbor expires after its hello holdtime, 105 s
  by default (RFC 7761 §4.11).

**4. The RPs share their sources.** Here two RPs share one anycast `/32` address. A source's
First-Hop Router (FHR) registers with its nearest RP, and a viewer's LHR joins at *its* nearest RP.
The Multicast Source Discovery Protocol (MSDP) runs between the RPs over Transmission Control
Protocol (TCP) port `639`. It shares each active `(S,G)` pair in a Source-Active (SA) message,
tagged with the sending RP's unique `originator-id` so that the peer-RPF check passes.

The viewer's RP can then join `(S,G)` directly towards the source. The shared address buys fast failover,
and this extra step is what it costs: each RP starts out knowing only the sources that registered with it.

- The MSDP session isn't established, for example because a peer or source address is wrong.
- The source's registers never reach an RP, so no RP knows the source (RFC 7761 §4.4).
- The SAs carry the shared anycast address, so the peer drops them (RFC 3446 §3.1.3).
- The viewer's RP has the SA, but its `(S,G)` join can't get towards the source: link 3 again,
  further up.

**5. The packets get through.** Once every router on the path has its multicast routing state
(`mroute`), packets still have to survive ordinary IP forwarding at each hop.
They must arrive on the RPF interface, and pass every check a router or host applies. The
other four links build the path. This one is about the packets themselves.

- A packet filter on one hop drops the stream.
- The packets' TTL runs out on the way: each router lowers it by one, and discards a packet whose
  TTL reaches zero (RFC 1812 §5.3.1).
- Packets arrive on an interface that isn't the RPF interface, so they fail the RPF check and are
  dropped (RFC 7761 §4.2).
- A packet is bigger than the next link's Maximum Transmission Unit (MTU) and may not be
  fragmented, so it is discarded (RFC 791).

### Reading the diagnostic tables

Each row answers one question about one link of the chain, so pick the row by the question you have:

| Command | What to verify |
|---|---|
| `show ip igmp groups` / `show ip igmp sources` | Group presence, IGMP version (`V`), filter mode (`EXCL` or `INCL`), and `Fwd` (`Y` or `N`) |
| `show ip pim bsr` / `show ip pim rp-info` | The elected BSR, the learned group prefixes, the RP address, and `Source` (`BSR`) |
| `show ip rpf <addr>` / `show ip pim neighbor` | Which interface unicast prefers towards `<addr>`, and whether a PIM neighbor is up there |
| `show ip mroute` / `show ip pim upstream` | `Input`, the Incoming Interface (IIF); `Output`, the Outgoing Interface List (OIL); the flags (`S`, `C`, `F`, `T`, `P`, `R`); and the upstream state (`J` or `NotJ`, `Iif Unknown`) |
| `show ip msdp peer` / `show ip msdp sa` | Session `established`, `SaCnt`, and `(S,G)` entries with the remote RP's `originator-id` |

## Part 1 — Follow the tree from the viewer

### The idea

A multicast tree is built backwards. The viewer asks its router on the LAN, which joins towards the RP or the
source, one hop at a time, and the packets then flow down the path the joins made. So a fault
anywhere shows up as the same symptom at the viewer: nothing. The way in is to walk the joins back
from the viewer until the state stops, then ask why it stopped there.

It's like a broken string of fairy lights: you don't stare at the dark bulb, you test them one at a
time from the plug.

### The walk

```mermaid
flowchart TD
  A["Viewer: does the box ask? (IGMP on its LAN)"] --> B["Last-hop router: does it know the group? (IGMP table)"]
  B --> C["Does it know the RP, or is the group SSM?"]
  C --> D["RPF: which interface leads back, and is there a PIM neighbor on it?"]
  D --> E["Next router upstream: is there join state?"]
  E --> F["Packets: do they arrive, and can they go on?"]
  F --> G["Change one thing, retest from the viewer"]
```

| Question | Where | Command |
|---|---|---|
| What does the box ask for? | the viewer's router | `tcpdump -lnvi <lan> igmp` in its Linux shell |
| Which groups does the router know? | last-hop router | `show ip igmp groups`, `show ip igmp sources` |
| Who is the RP for this group? | any router | `show ip pim rp-info`, `show ip pim bsr` |
| Which way is the source or the RP? | any router | `show ip rpf <address>`, `show ip pim neighbor` |
| What state is there, and why? | each hop | `show ip mroute`, `show ip pim upstream` |
| Do packets arrive, and what's in their header? | any node | `tcpdump -lnvi <iface> -c 5 dst <group>` |

The IGMP table is the start of the walk, and RPF is the step people skip. **Head office: what
reaches h1? (5 s)** and **Branch: what reaches h2? (5 s)** in **Tests** count each channel's packets
at the viewers, so you can retest in one click.

```show
title: A healthy channel at head office
text: Live once a channel reaches h1, or press Simulate. The all-hands channel already does.
live:
  link: r4:eth3
  filter: udp and dst 239.1.1.1
  label: all-hands
  color: "#e8590c"
simulate:
  - {from: h1, to: r4, label: "IGMP report", color: "#1c7ed6", at: 0}
  - {from: r4, to: r3, label: "join (*,G) to the RP", color: "#1c7ed6", at: 1}
  - {path: [src, r1], label: "stream", color: "#e8590c", at: 2}
  - {from: r1, to: r2, label: "register", color: "#e8590c", at: 2.7}
  - {path: [r2, r4, r3], label: "MSDP SA", color: "#2b8a3e", at: 3.5}
  - {from: r3, to: r1, label: "join (S,G)", color: "#1c7ed6", at: 4.5}
  - {path: [r1, r3, r4, h1], label: "stream", color: "#e8590c", at: 5.5}
```

```show
title: The walk in a healthy network
text: Step through the five links from the viewer back to the source, with the answer each command gives when the link works.
simplifies: "Healthy values from the module's earlier labs, not this lab's tickets: links 1–3 and 5 from mcast-pim-sm, link 4 from mcast-anycast-rp-msdp."
scene:
  type: lanes
  lanes: [{ask: ask with}, {ok: healthy answer}]
  slots: [{l1: "1 viewer asks"}, {l2: "2 group is known"}, {l3: "3 way back"}, {l4: "4 RPs share sources"}, {l5: "5 packets arrive"}]
  from: "mcast-pim-sm Task 2 and mcast-anycast-rp-msdp Task 2, vtysh and tcpdump, FRR 10.4.1"
simulate:
  - caption: Start at the viewer's router. Healthy, it lists the group from the viewer's report, here IGMPv3 in exclude mode, so any source.
    pins: {now: l1}
    mark: {ask.l1: {text: show ip igmp groups, tone: info}, ok.l1: {text: "239.1.1.1 EXCL, V 3", tone: ok}}
  - caption: "Next: does the router know what to do with the group? For an any-source group it needs a meeting point (RP) whose range covers it."
    pins: {now: l2}
    mark: {ask.l2: {text: show ip pim rp-info, tone: info}, ok.l2: {text: "RP .2 for 239.0.0.0/8", tone: ok}}
  - caption: "Then the way back towards the source (the RPF check): an interface, a next hop, and a PIM neighbor up on that interface."
    pins: {now: l3}
    mark: {ask.l3: {text: "show ip rpf <source>", tone: info}, ok.l3: {text: "10.0.3.0 on eth2, PIM up", tone: ok}}
  - caption: With two RPs, they must share their sources. Healthy, the MSDP session is established and the viewer's RP has the source in its SA list.
    pins: {now: l4}
    mark: {ask.l4: {text: show ip msdp peer, tone: info}, ok.l4: {text: "established, SaCnt 2", tone: ok}}
  - caption: Last, the packets themselves. A short capture at the viewer counts them.
    pins: {now: l5}
    mark: {ask.l5: {text: "tcpdump dst <group>", tone: info}, ok.l5: {text: "5 packets captured", tone: ok}}
  - caption: The first link whose answer differs from the healthy one is where to look harder. Change one thing there, then walk again from the viewer.
    pins: {now: null}
```

**Predict:** for each ticket, before you log in, which step of the walk would you check first, and
what would you expect it to show if that step were broken?

## Part 2 — Ticket 1: the new channel nobody sees

```show
title: A new ASM channel, when it works
text: Simulated. What should happen when src starts a channel in the RP's range and h1 tunes in.
simulate:
  - {from: h1, to: r4, label: "IGMP report", color: "#1c7ed6", at: 0}
  - {from: r4, to: r3, label: "join (*,G) to the RP", color: "#1c7ed6", at: 1}
  - {from: r1, to: r2, label: "register", color: "#e8590c", at: 1.5}
  - {path: [r2, r4, r3], label: "MSDP SA", color: "#2b8a3e", at: 2.5}
  - {path: [src, r1, r3, r4, h1], label: "sales", color: "#e8590c", at: 4}
```

Reproduce it from `h1`'s side, then start the walk at `r4`. Compare the new channel with one that
works at every step.

```on:r4
show ip igmp groups
show ip mroute 239.2.2.2
show ip mroute 239.1.1.1
```

**Predict:** `r4` has heard `h1` ask for both groups. Name two things `r4` needs before it can send
a join for a group in the RP's range.

```on:r1
show ip pim rp-info
show ip mroute
```

```vendors
ios-xe:
  cmd: |
    show ip pim rp mapping
    show ip mroute
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_pim.html
junos:
  cmd: |
    show pim rps
    show multicast route
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-pim-rps.html
sros:
  cmd: show router pim rp
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html#ai9j784mj5
```

**Task 1.** Get the sales channel `239.2.2.2` to `h1`, keeping the design: no static RPs.

**Close the ticket:** one sentence for the sales team, and one for your team. Then answer: when you
add a channel, what in the network has to know about it besides the source and the viewers?

## Part 3 — Ticket 2: the branch sees nothing

The branch has two links: one to `r4`, and the new one to `r3`. OSPF was happy with the new link
from the start.

```show
title: What the branch should do
text: Simulated. h2 tunes to the all-hands channel.
simulate:
  - {from: h2, to: r5, label: "IGMP report", color: "#1c7ed6", at: 0}
  - {from: r5, to: r3, label: "join (*,G)", color: "#1c7ed6", at: 1}
  - {path: [r1, r3, r5, h2], label: "stream", color: "#e8590c", at: 2.5}
```

**Predict:** unicast works from the branch to everywhere. Which multicast step depends on unicast,
and what else must be true for that step to work?

```on:r5
show ip igmp groups
show ip mroute
show ip pim upstream
show ip rpf 10.255.0.100
show ip rpf 192.168.1.10
show ip pim neighbor
```

```vendors
ios-xe:
  cmd: |
    show ip rpf 10.255.0.100
    show ip rpf 192.168.1.10
    show ip pim neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_basic_ip___multicast_routing.html
junos:
  cmd: |
    show multicast rpf
    show pim neighbors
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-multicast-rpf.html
sros:
  cmd: show router pim neighbor
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html#ai9j784lv8
```

Run **PIM messages on r5 (60 s)** in **Tests** and see which links carry joins and hellos.

**Task 2.** Get the all-hands channel to `h2` at the branch.

**Close the ticket:** one sentence for the branch, and one for your team. Then answer: what would
you add to the checklist for any new link in a multicast network?

## Part 4 — Ticket 3: the camera that every router knows

Facilities are right: walk the camera's group from `r4` to `r1` and the state is there. When the
state is fine and the packets still don't arrive, stop reading tables and look at the packets
themselves.

```on:r4
show ip mroute 239.1.1.9
show ip mroute 239.1.1.1
```

```vendors
ios-xe:
  cmd: show ip mroute 239.1.1.9
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_basic_ip___multicast_routing.html
junos:
  cmd: show multicast route
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-multicast-route.html
sros:
  cmd: show router pim group 239.1.1.9
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-g-commands.html#ai9j784ky6
```

```on:r1
show ip mroute 239.1.1.9
```

```show
title: The camera's path to head office
text: Live on the src–r1 link (the camera leaving src), or press Simulate for the path it should take.
live:
  link: r1:eth1
  filter: udp and dst 239.1.1.9
  label: camera
  color: "#e8590c"
simulate:
  - {path: [src, r1, r3, r4, h1], label: "camera", color: "#e8590c", at: 0, every: 2, count: 3}
```

Capture the camera at each hop, then the all-hands channel at the same hops, and compare every
field of the IP header:

```bash on:r1
tcpdump -lnvi eth1 -c 3 dst 239.1.1.9
```

```bash on:r3
tcpdump -lnvi eth1 -c 3 dst 239.1.1.9
```

```bash on:r4
tcpdump -lnvi eth2 -c 3 dst 239.1.1.9
```

**Leaving src (5 s)** in **Tests** shows all four channels as `src` sends them.

**Predict:** a packet reaches `r4` but never leaves it on `h1`'s LAN. List the reasons a router
might receive a packet and not forward it, and cross off the ones `show ip mroute` already rules
out.

**Task 3.** Get the lobby camera `239.1.1.9` to `h1`.

**Close the ticket:** one sentence for facilities, and one for your team. Then answer: why didn't
any router's state show the problem, and which other tickets could hide the same way?

## Part 5 — Ticket 4: the source-specific channel

For SSM the viewer has to name the source as well as the group: there is no RP to find it for
it. Start at the viewer's LAN, then `r4`:

```show
title: A source-specific join
text: "Simulated. How h1 should tune to the news channel: no RP, no register, no MSDP."
simulate:
  - {from: h1, to: r4, label: "report: 232.1.1.1 from src", color: "#1c7ed6", at: 0}
  - {from: r4, to: r3, label: "join (src, 232.1.1.1)", color: "#1c7ed6", at: 1}
  - {from: r3, to: r1, label: "join (src, 232.1.1.1)", color: "#1c7ed6", at: 1.8}
  - {path: [src, r1, r3, r4, h1], label: "news", color: "#e8590c", at: 3}
```


```on:r4
show ip igmp interface eth3
show ip igmp groups
show ip igmp sources
show ip mroute 232.1.1.1
```

```vendors
ios-xe:
  cmd: |
    show ip igmp interface
    show ip igmp groups
    show ip mroute 232.1.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_basic_ip___multicast_routing.html
junos:
  cmd: |
    show igmp interface
    show igmp group
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-igmp-group.html
sros:
  cmd: |
    show router igmp interface
    show router igmp group
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-i-commands.html#ai9j784k68
```

Run **Tune h1 in again and watch IGMP (20 s)** in **Tests** and read each report: who sends it,
which type, and what it contains for `232.1.1.1`.

**Predict:** `r4` has no entry at all for `232.1.1.1`, but `h1` is tuned to it. Is the problem
before or after `r4`, and what in a report would `r4` need to see?

**Task 4.** Get the news channel `(192.168.1.10, 232.1.1.1)` to `h1`, keeping `232.0.0.0/8`
source-specific.

**Close the ticket:** one sentence for head office, and one for your team. Then answer: you inherit a
network with some boxes you can't change. What would you do on the routers instead?

## Implementation notes

- All five routers are FRR 10.4. `show ip pim upstream` shows `Iif Unknown` when the RPF lookup
  fails, and `show ip rpf` says why.
- PIM, MSDP and the BSR all work on timers of about a minute (and some holdtimes are longer), so after a change on a router allow a
  minute or two before you decide it didn't work. After a change on a host, `viewers restart` on
  `h1` tunes in again at once.
- Traffic stays tiny: four 16 kbit/s streams and short captures.

## Summary

- A multicast stream is a chain of separate steps, and a break in any one of them looks the same to the viewer: silence.
- Nothing tells the viewer or the sender where a stream stopped. Only the routers' own tables can show how far it got.
- The chain here has five links: the viewer asks for the group, every router knows how to treat it, each router finds the way back, the RPs share their sources, and the packets get through.
- Joins start at the viewer's router and travel towards the RP or the source, so walk that way. The first router that lacks the state you expect marks where building stopped.
- Each diagnostic command answers one question about one link of the chain, so pick the command by the question you have.
- Compare the broken channel with one that works, at every step.
- Change one thing, then retest from the viewer. After a change on a router, allow a minute or two before you decide it didn't work.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Last-Hop Router (LHR) | the viewer's router, which joins the tree for the viewers on its LAN | The five links in the chain |
| First-Hop Router (FHR) | the source's router, which registers the source with its nearest RP | The five links in the chain |
| Any-source multicast (ASM) | senders and viewers never exchange addresses, so they meet at an RP | The five links in the chain |
| Source-specific multicast (SSM) | the viewer names the source as well as the group, and no RP is involved | The five links in the chain |
| Bootstrap router (BSR) | the elected router that floods the RP set to all the others | The five links in the chain |
| Reverse Path Forwarding (RPF) interface | the interface the unicast table gives towards the RP or the source | The five links in the chain |
| Multicast Source Discovery Protocol (MSDP) | how the RPs share each active source, in Source-Active messages | The five links in the chain |
| Multicast routing state (mroute) | a router's entry for a stream, with its incoming interface and its outgoing list | Reading the diagnostic tables |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mcast-troubleshooting
```

## Further consideration

1. Which of these faults would your monitoring have caught before a viewer called, and what would
   you have to watch to catch the others?
2. A viewer says a channel "freezes every few minutes". Which timers in PIM, IGMP and MSDP would you
   compare that period with?
3. How would you test a new channel end to end before announcing it, using only the tools in this
   lab?

## Reference

- [RFC 7761 §4](https://www.rfc-editor.org/rfc/rfc7761.html#section-4): PIM sparse mode, RPF, joins,
  registers, the Designated Router (§4.3) and the hello holdtime (§4.11)
- [RFC 5059 §3](https://www.rfc-editor.org/rfc/rfc5059.html#section-3): the bootstrap router; §1.1: why every
  router must use the same mapping
- [RFC 3618](https://www.rfc-editor.org/rfc/rfc3618.html) and [RFC 3446](https://www.rfc-editor.org/rfc/rfc3446.html):
  MSDP and anycast RP
- [RFC 3376](https://www.rfc-editor.org/rfc/rfc3376.html): IGMP version 3, and falling back to an older
  querier's version (§7.2.1)
- [RFC 4604](https://www.rfc-editor.org/rfc/rfc4604.html) and [RFC 4607](https://www.rfc-editor.org/rfc/rfc4607.html):
  source-specific multicast and its range
- [RFC 1112](https://www.rfc-editor.org/rfc/rfc1112.html): host extensions for IP multicasting; best-effort
  delivery, and senders that need not be members
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): a router lowers the
  TTL and discards a packet whose TTL reaches zero
- [RFC 791](https://www.rfc-editor.org/rfc/rfc791.html): the IP header, and a packet that may not be
  fragmented
- [FRR: PIM](https://docs.frrouting.org/en/latest/pim.html): the `show ip pim`, `show ip igmp`,
  `show ip msdp` and `show ip rpf` commands
- Junos: [show pim rps](https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-pim-rps.html),
  [show multicast rpf](https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-multicast-rpf.html),
  [show igmp group](https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/command-summary/show-igmp-group.html)

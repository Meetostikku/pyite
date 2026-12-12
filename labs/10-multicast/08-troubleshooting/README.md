# Multicast troubleshooting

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

The tickets are independent: work them in any order.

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
| Every router runs Open Shortest Path First (OSPF) and PIM sparse mode | `mcast-pim-sm` |
| `r2` and `r3` are anycast RPs at `10.255.0.100`, and share sources over the Multicast Source Discovery Protocol (MSDP) | `mcast-anycast-rp-msdp` |
| Routers learn the RP from the bootstrap router (BSR), `r2`; no router has a static RP | `mcast-anycast-rp-msdp` |
| `232.0.0.0/8` is SSM: no RP, receivers name the source | `mcast-pim-ssm` |

The hosts are yours too. On `src`, `/etc/channels` lists the streams and `channels restart`
restarts them. On `h1`, `/etc/viewers` lists what the box is tuned to and `viewers restart` tunes
in again. You may change any device, but not the design: keep the RPs, MSDP and the BSR as they are.

## Concepts for this lab

This lab brings together every mechanism from `mcast-reading-group-membership`,
`mcast-reading-pim-and-rpf`, and `mcast-reading-rp-redundancy`. Because a multicast stream is a chain
of independent control-plane and data-plane steps, a break in any link produces the exact same symptom
at the viewer: silence.

### The five links in a multicast delivery chain

Every stream in this network depends on five layers working in order from the receiver back toward the
source:

1. **Last-hop group membership (IGMP, Request for Comments (RFC) 3376):** A host signals interest on
   its Local Area Network (LAN) using the Internet Group Management Protocol (IGMP). In Any-Source
   Multicast (ASM), either IGMPv2 (`0x16`) or IGMPv3 (`0x22`, `EXCLUDE {}`) tells the Last-Hop Router
   (LHR) to join `(*,G)`. In Source-Specific Multicast (SSM, `232.0.0.0/8`), the host *must* supply a
   source address in an IGMPv3 `INCLUDE (S,G)` report (RFC 4604 §2).
2. **Group classification and RP discovery (RFC 5059, RFC 7761 §4.7):** For an SSM prefix, routers
   bypass the Rendezvous Point (RP) and join `(S,G)` directly. For an ASM prefix, every router must
   know an RP covering that group prefix. With a Bootstrap Router (BSR), Candidate RPs (C-RPs) unicast
   advertisements to the elected BSR, which floods the RP-set hop by hop in Bootstrap Messages (BSMs)
   (`224.0.0.13`, Time to Live (TTL) `1`).
3. **Reverse Path Forwarding (RPF) and PIM adjacencies (RFC 7761 §4.2):** Protocol Independent
   Multicast — Sparse Mode (PIM-SM) borrows the unicast Routing Information Base (RIB) to pick the
   incoming interface toward the RP (for `(*,G)`) or toward the source (for `(S,G)`). A router sends a
   Join out of that RPF interface *only* if an active PIM neighbor exists on it; otherwise the RPF
   lookup fails and the tree stops.
4. **Source discovery across Anycast RPs (RFC 3446, RFC 3618):** With two RPs sharing an anycast `/32`,
   a source's First-Hop Router (FHR) registers with its nearest RP while a receiver's LHR joins its nearest RP. The
   Multicast Source Discovery Protocol (MSDP) over Transmission Control Protocol (TCP) port `639`
   shares active `(S,G)` pairs in Source-Active (SA) messages (tagged with each RP's unique
   `originator-id` so Peer-RPF passes), letting the receiver's RP join `(S,G)` directly toward the
   source.
5. **Data-plane forwarding:** Once control-plane state (`mroute`) is installed on every router along the
   path, packets must still survive ordinary Internet Protocol (IP) forwarding at each hop: matching
   arriving on the RPF incoming interface and passing every check a router or host applies.

### Reading the diagnostic tables

| Command | What to verify |
|---|---|
| `show ip igmp groups` / `show ip igmp sources` | Group presence, IGMP version (`V`), filter mode (`EXCL` vs `INCL`), and `Fwd` (`Y` vs `N`) |
| `show ip pim bsr` / `show ip pim rp-info` | Elected BSR, learned group prefixes, RP address, and `Source` (`BSR`) |
| `show ip rpf <addr>` / `show ip pim neighbor` | Which interface unicast prefers toward `<addr>`, and whether a PIM neighbor is up there |
| `show ip mroute` / `show ip pim upstream` | `Input` (Incoming Interface (IIF)), `Output` (Outgoing Interface List (OIL)), flags (`S`, `C`, `F`, `T`, `P`, `R`), and upstream state (`J` vs `NotJ`, `Iif Unknown`) |
| `show ip msdp peer` / `show ip msdp sa` | Session `established`, `SaCnt`, and `(S,G)` entries with the remote RP's `originator-id` |

## Before you start

Do the module's earlier labs and reading lessons (`mcast-reading-group-membership`,
`mcast-reading-pim-and-rpf`, `mcast-reading-rp-redundancy`) first: each ticket builds on one of them.
`bgp-troubleshooting` or `inet-troubleshooting` teach the ticket loop used here, if you haven't met it.

## Part 1 — Follow the tree from the viewer

### The idea

A multicast tree is built backwards. The viewer asks its router on the local area network (LAN), which joins towards the RP or the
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

The Internet Group Management Protocol (IGMP) table is the start of the walk, and Reverse Path
Forwarding (RPF) is the step people skip. **Head office: what reaches h1?** and **Branch: what reaches h2?**
in **Tests** count each channel's packets at the viewers, so you can retest in one click.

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
junos:
  cmd: show pim rps
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-pim-rps.html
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
junos:
  cmd: show multicast rpf
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-multicast-rpf.html
```

Run **PIM messages on r5** in **Tests** and see which links carry joins and hellos.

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
field of the Internet Protocol (IP) header:

```bash on:r1
tcpdump -lnvi eth1 -c 3 dst 239.1.1.9
```

```bash on:r3
tcpdump -lnvi eth1 -c 3 dst 239.1.1.9
```

```bash on:r4
tcpdump -lnvi eth2 -c 3 dst 239.1.1.9
```

**Leaving src** in **Tests** shows all four channels as `src` sends them.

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
junos:
  cmd: show igmp group
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/command-summary/show-igmp-group.html
```

Run **Tune h1 in again and watch IGMP** in **Tests** and read each report: who sends it, which type, and what it
contains for `232.1.1.1`.

**Predict:** `r4` has no entry at all for `232.1.1.1`, but `h1` is tuned to it. Is the problem
before or after `r4`, and what in a report would `r4` need to see?

**Task 4.** Get the news channel `(192.168.1.10, 232.1.1.1)` to `h1`, keeping `232.0.0.0/8` source-specific.

**Close the ticket:** one sentence for head office, and one for your team. Then answer: you inherit a
network with some boxes you can't change. What would you do on the routers instead?

## Implementation notes

- All five routers are FRR 10.4. `show ip pim upstream` shows `Iif Unknown` when the RPF lookup
  fails, and `show ip rpf` says why.
- PIM, MSDP and the BSR all work on timers of up to a minute, so after a change on a router allow a
  minute or two before you decide it didn't work. After a change on a host, `viewers restart` on
  `h1` tunes in again at once.
- Traffic stays tiny: four 16 kbit/s streams and short captures.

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

- [RFC 7761 §4](https://www.rfc-editor.org/rfc/rfc7761#section-4): PIM sparse mode, RPF, joins,
  registers
- [RFC 5059 §3](https://www.rfc-editor.org/rfc/rfc5059#section-3): the bootstrap router
- [RFC 3618](https://www.rfc-editor.org/rfc/rfc3618) and [RFC 3446](https://www.rfc-editor.org/rfc/rfc3446):
  MSDP and anycast RP
- [RFC 3376](https://www.rfc-editor.org/rfc/rfc3376): IGMP version 3
- [RFC 4604](https://www.rfc-editor.org/rfc/rfc4604) and [RFC 4607](https://www.rfc-editor.org/rfc/rfc4607):
  source-specific multicast and its range
- [RFC 1112](https://www.rfc-editor.org/rfc/rfc1112): host extensions for IP multicasting
- [FRR: PIM](https://docs.frrouting.org/en/latest/pim.html): the `show ip pim`, `show ip igmp`,
  `show ip msdp` and `show ip rpf` commands
- Junos: [show pim rps](https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-pim-rps.html),
  [show multicast rpf](https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-multicast-rpf.html),
  [show igmp group](https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/reference/command-summary/show-igmp-group.html)

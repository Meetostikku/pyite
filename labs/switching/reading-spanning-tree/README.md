# Loops, spanning tree and RSTP

## Introduction

A single cable between two switches is a single point of failure: if someone unplugs it or a fiber
breaks, half the building goes dark. Adding a second path fixes redundancy, but in Ethernet it
creates a physical **loop**, and Ethernet has no built-in way to survive one. This lesson explains:

- why loops destroy a local area network (LAN);
- how the Spanning Tree Protocol (STP) turns a looped topology into a loop-free tree;
- how the Rapid Spanning Tree Protocol (RSTP) replaces half a minute of timer waits with a handshake;
- how guards keep stray switches from hijacking or breaking the tree.

**Where it came from.** The switching primer, `switching-primer`, tells the module's story, from the
first Ethernet to VLANs. Spanning tree has its own, and the algorithm Part tells the problem Radia
Perlman set out to solve. The dates and editions are these:

**The paper.** In 1985 Radia Perlman, at Digital Equipment Corporation, described how transparent
bridges worked and published the spanning tree algorithm
([Perlman](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf)).

**The standard.** Standardization followed the paper by five years. The Institute of Electrical and Electronics Engineers (IEEE) Standards Board approved the first
edition of 802.1D, MAC Bridges, in May 1990 and it was published in March 1991 ([IEEE 802.1D-1990](https://standards.ieee.org/ieee/802.1D/1028/));
later editions followed in 1998 and 2004 ([IEEE 802.1D-2004](https://standards.ieee.org/ieee/802.1D/3387/)).

**RSTP.** RSTP was written as an amendment, not a new protocol. The IEEE describes 802.1w as a supplement to
IEEE Std 802.1D-1998 that "defines the changes necessary to the operation of a MAC Bridge" to
provide rapid reconfiguration, and it was later "Incorporated into 802.1D-2004" ([IEEE 802.1w
project page](https://www.ieee802.org/1/pages/802.1w.html)).

**MSTP.** The IEEE wrote multiple spanning trees into the standard with 802.1s, a supplement to 802.1Q that
"adds the facility for VLAN bridges to use multiple spanning trees", so that different VLANs can
take "potentially different paths" ([IEEE 802.1s project page](https://www.ieee802.org/1/pages/802.1s.html)).
MSTP was later folded into 802.1Q itself: the 802.1Q clause 13 text covers STP, RSTP and MSTP, and IEEE lists 802.1D-2004 as superseded by 802.1Q-2014 ([IEEE](https://standards.ieee.org/ieee/802.1D/3387/); the Linux bridge documentation says 802.1D was withdrawn in 2022).

**Where it's used today.** The Request for Comments (RFC) that defines Virtual eXtensible LAN
(VXLAN) says that current Layer 2 networks use 802.1D spanning tree to avoid loops, and that some
data center operators see the blocked links as ports they pay for but can't use
([RFC 7348 §3.1](https://www.rfc-editor.org/rfc/rfc7348.html#section-3.1)). The same section notes
that those limits can be avoided by switching at Layer 3, within a rack and between racks, as the
fabrics in `dc-reading-clos-underlay` do.

**Where this lesson fits.** This is the deep dive before the spanning tree labs,
`switching-spanning-tree-root`, `switching-spanning-tree-costs` and `switching-spanning-tree-guards`.
It comes after the Ethernet and VLAN series; the next topic, `switching-reading-lacp-lldp`, bundles
the cables spanning tree would block.

## Before you start

This lesson assumes you know, from the Ethernet forwarding and VLANs lesson:

- **Learning and flooding:** a switch learns source Media Access Control (MAC) addresses, floods broadcasts and unknown
  unicasts, and ages quiet entries out of its table.
- **Broadcasts from ordinary hosts**, such as an Address Resolution Protocol (ARP) request.
- **Virtual LANs (VLANs)**, for the last section only.
- **Hexadecimal**, because bridge IDs are written in it.

## Why a Layer 2 loop melts a LAN

Internet Protocol (IP) packets carry a Time to Live (TTL) counter that routers decrement at every
hop. The field is 8 bits, so a packet stuck in a routing loop dies after at most 255 hops
([RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1)). An Ethernet frame has **no TTL
field**. The 1985 paper that introduced spanning tree describes the result as "infinitely circulating
packets" ([Perlman](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf)).

```play
zoom: next
say: >-
  A packet that a router forwards, an Internet Protocol packet, carries a counter called the Time to Live,
  or TTL. Routers lower it at every hop, so a packet caught in a routing loop dies after at most 255 hops.
  An Ethernet frame has no such field. Nothing in it ever runs out, so a frame caught in a loop between
  switches is copied by every switch for ever.
mark: [IP packet has a TTL, [each router lowers it, dropped after 255 hops at most], Ethernet frame has no TTL, [nothing runs out, copied by every switch for ever]]
```

```mermaid
flowchart LR
  ip["IP packet has a TTL"] -->|"each router lowers it"| drop["dropped after 255 hops at most"]
  eth["Ethernet frame has no TTL"] -->|"nothing runs out"| loop["copied by every switch for ever"]
```

Imagine three switches — `sw1`, `sw2` and `sw3` — wired in a triangle with no loop prevention. One
host sends a single broadcast, such as an Address Resolution Protocol (ARP) request:

1. `sw3` floods the broadcast out of both uplinks, sending one copy clockwise (`sw1`) and one copy
   counter-clockwise (`sw2`).
2. `sw1` floods its copy to `sw2`, and `sw2` floods its copy to `sw1`. Neither switch knows the
   frame already visited the triangle.
3. Both copies return to `sw3` and get flooded again. Every time a switch floods a copy onto two
   links, the traffic multiplies.

Within moments (Cisco says a network without spanning tree "can melt down in a fraction of a
second"), two catastrophic failures happen at once:

- **Broadcast storm:** copies saturate every link. They can overload every switch's central
  processing unit (CPU), leaving too few resources to send spanning tree messages or serve users
  ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10556-16.html)).
- **MAC table flapping (thrashing):** `sw1` sees the host's source Media Access Control (MAC)
  address arrive from `sw3`, then microseconds later from `sw2`, then `sw3` again. The forwarding
  database overwrites the port continuously, breaking unicast delivery too.

Step through the first rounds of that storm on the triangle, with sw1's MAC table flapping beside it.

```play
show: next
say: >-
  Now take three switches, sw1, sw2 and sw3, wired in a triangle with no loop prevention, and a host,
  pc1, on sw3. pc1 sends a single broadcast, an Address Resolution Protocol request, or ARP. sw3 floods it
  out of both uplinks: one copy toward sw1, and one toward sw2. sw1 notes that pc1 sits behind its port
  facing sw3. Then sw1 floods its copy on to sw2, and sw2 floods its copy on to sw1. Neither switch knows
  the frame has already been round the triangle, because nothing in an Ethernet header records that.
  Copy B now reaches sw1 from sw2, still carrying pc1's source MAC address. So sw1 moves pc1's entry to its
  port facing sw2, a moment after learning it facing sw3. That's MAC table flapping, also called
  thrashing: the table keeps overwriting the port, and unicast frames for pc1 now go the wrong way. Both
  copies return to sw3, and it floods them again, back out to pc1 too. Every time a switch floods a copy
  onto two links, the traffic multiplies. With no Time to Live, no copy ever dies, and every new broadcast
  adds more. Within seconds the copies fill every link at line rate: a broadcast storm. They load every
  switch's processor, its CPU, until management access and user traffic die.
card: [0, 1, ~, ~, 2, ~, 3, ~, ~, 4, ~, ~, ~, ~]
mark: [[sw1, sw2, sw3], pc1, sw3, facing sw3, [sw1, sw2], (none), sw1, ~, facing sw2 (flap), sw3, (none), ~, [sw1, sw2, sw3], ~]
```

```show
title: One ARP request becomes a broadcast storm
text: Three switches in a triangle with no spanning tree. pc1 on sw3 sends one ARP request.
simplifies: Only the first rounds are drawn, slowed down. A real storm runs at line rate and multiplies thousands of times a second.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch}
    sw2: {at: [380, 40], kind: switch}
    sw3: {at: [230, 230], kind: switch}
    pc1: {at: [460, 230], kind: host}
  links: [sw1-sw2, sw2-sw3, sw3-sw1, sw3-pc1]
tables:
  "sw1: where is pc1's MAC?":
    columns: [MAC, port]
    rows: []
simulate:
  - caption: pc1 sends one ARP request. sw3 floods it out of both uplinks, one copy toward sw1 and one toward sw2. sw1 learns pc1 behind its port facing sw3.
    send:
      - {from: pc1, to: sw3, label: ARP broadcast, color: "#1c7ed6"}
      - {from: sw3, to: sw1, label: copy A, color: "#1c7ed6", at: 0.7}
      - {from: sw3, to: sw2, label: copy B, color: "#1c7ed6", at: 0.7}
    tables: {"sw1: where is pc1's MAC?": {set: [[pc1, "facing sw3"]]}}
  - caption: sw1 floods copy A on toward sw2, and sw2 floods copy B on toward sw1. Neither knows the frame has already been round the triangle; nothing in an Ethernet header records that.
    send:
      - {from: sw1, to: sw2, label: copy A, color: "#1c7ed6"}
      - {from: sw2, to: sw1, label: copy B, color: "#c92a2a"}
  - caption: Copy B arrives at sw1 from sw2, still with pc1's source MAC. sw1 moves pc1's entry to its port facing sw2, a moment after learning it facing sw3. That's MAC flapping, and unicast for pc1 now goes the wrong way.
    tables: {"sw1: where is pc1's MAC?": {set: [[pc1, "facing sw2 (flap)"]]}}
  - caption: Both copies reach sw3 again and are flooded again, including back out to pc1. With no Time to Live, no copy ever dies, every new broadcast adds more, and within seconds every link is full.
    send:
      - {from: sw2, to: sw3, label: copy A, color: "#c92a2a"}
      - {from: sw1, to: sw3, label: copy B, color: "#c92a2a"}
      - {from: sw3, to: pc1, label: copies, color: "#c92a2a", at: 0.7}
    links: {sw1:sw2: blocked, sw2:sw3: blocked, sw3:sw1: blocked}
```

```quiz
question: "A routing loop eventually clears itself, but a switching loop doesn't. What makes the difference?"
choices:
  - text: "IP packets carry a Time to Live that routers lower at each hop; Ethernet frames have no such field"
    correct: true
    why: "A looping IP packet is dropped after at most 255 hops. A looping Ethernet frame is copied by every switch for ever, because nothing in it ever runs out."
  - text: "Switches are faster than routers, so the frames circle too fast to be dropped"
    why: "Speed makes a storm worse, but it isn't the cause. Even a slow switch would loop the frame for ever, because nothing tells it to stop."
  - text: "Routers learn about the loop from their routing protocol; switches have no protocol at all"
    why: "Routing protocols don't stop packets already in a loop; the TTL does. Switches do have a protocol for loops, spanning tree, which is what the next section is about."
```

```quiz
question: "During the storm, sw1 sees pc1's source MAC arrive on two different ports in turn. What does that do to traffic for pc1?"
choices:
  - text: "Its MAC table entry keeps moving between ports, so unicast frames for pc1 can be sent the wrong way"
    correct: true
    why: "Each copy overwrites the entry with the port it arrived on. Unicast delivery to pc1 breaks along with the broadcast storm."
  - text: "Nothing: unicast frames ignore the MAC table during a storm"
    why: "Unicast frames always use the MAC table. A table that flaps sends them out of whichever port the last copy arrived on."
  - text: "sw1 locks the entry to the first port it learned"
    why: "Plain learning has no lock. Every frame from pc1's MAC updates the entry, which is why the table thrashes."
```

## The spanning tree algorithm

Before spanning tree, the boxes that joined LANs were **transparent bridges**. A bridge listened to
every packet on each of its links, forwarded it onto the others, and learned where stations were so
it wouldn't send traffic onto a link for nothing. The stations needed no change at all. But the
design assumed the topology was a tree, with no loops.

That assumption had two costs. A loop-free network has no backup path when a bridge or a LAN
fails. And bridges made growth so easy that nobody could stop someone adding one and creating a
loop, which, as the first Part showed, fills the network with packets that circle for ever. Radia
Perlman's 1985 paper judged it unacceptable that a network could be brought down just by plugging a
cable into the wrong place.

Her decision: **let the bridges themselves compute a loop-free subset of whatever topology they
are given, a spanning tree, with no configuration beyond each bridge's own unique ID.**

Her goals
included memory per bridge that doesn't grow with the number of LANs or bridges, so a network
can't be misconfigured, and stations that never need to know whether they sit on one LAN or many.
The rest of this section is that algorithm.

```play
show: next
say: >-
  Before spanning tree, the boxes that joined LANs were called transparent bridges. In 1985 Radia Perlman, at
  Digital Equipment Corporation, described how they worked. Here bridge 1 joins LAN 1 and LAN 2. It listens to
  every packet on each link, forwards it onto the other, and learns where stations are. The stations need no
  change at all. But the design assumed a tree, with no loops. Now someone adds bridge 2 between the same two
  LANs, perhaps as a backup. Nothing tells either bridge about the other. pc1 sends one broadcast. Each
  bridge forwards it to the other LAN, and each copy is forwarded back again. With no Time to Live, the copies
  circle for ever, and one cable in the wrong place has brought the whole network down. Perlman judged that
  unacceptable. Her decision: let the bridges themselves compute a loop-free subset of the topology, a
  spanning tree, using nothing but each bridge's own unique ID. Here bridge 1, with the lower ID, becomes the
  root, and bridge 2 blocks its port onto LAN 2. pc1's broadcast now crosses once. And if bridge 1
  fails, bridge 2 unblocks its port, and the LANs stay joined: a backup path without a loop.
card: [{still: 0}, ~, 1, ~, ~, ~, 2, ~, 3, 4, ~, ~, ~, 5, 6, 7]
mark: [(none), ~, [bridge 1, LAN 1, LAN 2], ~, [pc1, pc2], (none), bridge 2, ~, pc1, [circling, bridge 1, bridge 2], [circling, LAN 1, LAN 2], (none), ~, [root, blocked, bridge 1, bridge 2], [pc1, pc2], [forwarding, bridge 2]]
```

```show
title: Transparent bridges in a loop, then a spanning tree
text: Two LANs, two stations (pc1 and pc2) and two bridges. Step through what a second bridge does without spanning tree, and with it.
simplifies: Two LANs and two bridges, slowed down. The bridges' message exchange is shown as one round, and timers are left out.
stage:
  nodes:
    pc1: {at: [80, 40], kind: host}
    lan1: {at: [80, 280], icon: "M2 12h20", label: LAN 1}
    b1: {at: [340, 80], kind: switch, label: bridge 1}
    b2: {at: [340, 480], kind: switch, label: bridge 2}
    lan2: {at: [600, 280], icon: "M2 12h20", label: LAN 2}
    pc2: {at: [600, 520], kind: host}
  links: [pc1-lan1, lan1-b1, lan1-b2, b1-lan2, b2-lan2, lan2-pc2]
start:
  links: {b2:lan1: none, b2:lan2: none}
simulate:
  - caption: bridge 1 joins LAN 1 and LAN 2. It hears pc1's broadcast on LAN 1 and forwards it onto LAN 2 once, learning that pc1 is on LAN 1. Neither station needs any change.
    send: [{path: [pc1, lan1, b1, lan2, pc2], label: broadcast, color: "#1c7ed6"}]
  - caption: Someone adds bridge 2 between the same two LANs, perhaps as a backup. Nothing tells either bridge about the other.
    links: {b2:lan1: up, b2:lan2: up}
  - caption: pc1 sends one broadcast. Each bridge forwards it to the other LAN, and each copy is forwarded back again.
    send:
      - {path: [pc1, lan1, b1, lan2], label: copy 1, color: "#1c7ed6"}
      - {path: [lan1, b2, lan2], label: copy 2, color: "#1c7ed6", at: 1.0}
  - caption: With no Time to Live the copies circle for ever and fill both LANs. One cable in the wrong place has brought the network down.
    send:
      - {path: [lan2, b2, lan1], color: "#c92a2a"}
      - {path: [lan2, b1, lan1], color: "#c92a2a", at: 1.0}
    ports: {b1:lan2: {text: circling, tone: bad}, b2:lan1: {text: circling, tone: bad}}
  - caption: Perlman's algorithm. The bridges exchange messages and agree on a tree using only their IDs. bridge 1, with the lower ID, becomes the root; bridge 2 blocks its port onto LAN 2.
    send:
      - {from: b1, to: lan1, label: config msg, color: "#2b8a3e"}
      - {from: b1, to: lan2, color: "#2b8a3e", at: 1.0}
    ports: {b1:lan2: null, b2:lan1: null, b1:lan1: {text: root, tone: ok}, b2:lan2: {text: blocked, tone: bad}}
    links: {b2:lan2: blocked}
  - caption: pc1's broadcast now crosses to LAN 2 once, through bridge 1, and dies there.
    send: [{path: [pc1, lan1, b1, lan2, pc2], label: broadcast, color: "#1c7ed6"}]
  - caption: bridge 1 fails. bridge 2 unblocks its port and the LANs stay joined, a backup path without a loop. Perlman published the algorithm in 1985; it needs only each bridge's own ID and a little memory.
    links: {b1:lan1: down, b1:lan2: down, b2:lan2: up}
    ports: {b1:lan1: null, b2:lan2: {text: forwarding, tone: ok}}
    send: [{path: [pc1, lan1, b2, lan2, pc2], label: broadcast, color: "#1c7ed6"}]
```

```play
show: sw1, sw2 and sw3 build their tree, then one link gets slower
say: >-
  The fix is the Spanning Tree Protocol, or STP, standardized as 802.1D. It keeps every redundant cable
  plugged in. Instead, it logically blocks just enough ports that the active paths form a loop-free tree.
  If an active cable fails, the switches unblock a spare port to restore connectivity.
card: [{still: 3}, ~, ~, ~]
mark: [(none), ~, blocking, ~]
```

Perlman's design, the Spanning Tree Protocol (standardized in Institute of Electrical and
Electronics Engineers (IEEE) 802.1D), solves the contradiction: keep the redundant cables plugged
in, but logically **block** enough ports so the active paths form a loop-free **tree**. If an
active cable fails, the switches unblock a spare port to restore connectivity.

Switches build the tree by exchanging small control frames called **Bridge Protocol Data Units
(BPDUs)**. They send them every 2 seconds (the **Hello Time**) to the reserved multicast MAC address
`01:80:c2:00:00:00`, the Bridge Group Address. That address is link-local: with spanning tree on,
the Linux bridge does not forward frames sent to it ([net/bridge/br_input.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_input.c)), so
BPDUs are processed locally and each bridge generates its own.

### Inside a Configuration BPDU

```play
zoom: next
say: >-
  Switches build the tree by sending each other small control frames called Bridge Protocol Data Units, or
  BPDUs. They send them every 2 seconds, the Hello Time, to a reserved multicast address that switches never
  flood: each switch processes BPDUs itself and sends its own. Here is a Configuration BPDU. Four fields
  drive every election decision. The first is the Bridge ID, and a BPDU carries two of them: the Root
  Identifier, the switch the sender believes is root, and the Bridge Identifier, the switch sending it. The
  second is the Root Path Cost, the total cost from the sender back to the root. The third is the Port
  Identifier: a 4-bit port priority, default 128, plus a 12-bit port number, and lower wins when two
  parallel links join the same two switches. The fourth is the timers. Hello Time, default 2 seconds, is how
  often the root sends BPDUs. Max Age, default 20 seconds, is how long a switch keeps a stored BPDU before it
  assumes the neighbor is gone. Forward Delay, default 15 seconds, is the time spent in each in-between
  state.
mark: [(none), Hello Time, (none), ~, [Root Identifier, Bridge Identifier], Root Path Cost, Port Identifier, [Hello Time, Max Age, Forward Delay], Hello Time, Max Age, Forward Delay]
```

```figure
type: header
title: Configuration BPDU
note: "Layout from the IEEE 802.1Q clause 14 draft, §14.4."
fields:
  - {name: Protocol Identifier, short: Proto ID, bits: 16, value: "0x0000", about: "Always 0x0000 for IEEE 802.1D Spanning Tree"}
  - {name: Protocol Version Identifier, short: Ver, bits: 8, value: "0x00", about: "0x00 = classic STP (802.1D), 0x02 = RSTP"}
  - {name: BPDU Type, short: Type, bits: 8, value: "0x00", about: "0x00 = Configuration BPDU, 0x02 = RST BPDU, 0x80 = TCN BPDU"}
  - {name: Topology Change Acknowledgment, short: TCA, bits: 1, about: "Acknowledges a Topology Change Notification (unused in RSTP)"}
  - {name: Unused, short: Res, bits: 6, value: 0, about: "Zero in classic STP; carries Agreement, Forwarding, Learning, Port Role (2 bits) and Proposal in RSTP"}
  - {name: Topology Change, short: TC, bits: 1, about: "Signals a topology change so switches shorten MAC aging"}
  - {name: Root Identifier, short: Root ID, bits: 64, highlight: true, about: "8-byte Bridge ID (2-byte priority + 6-byte MAC) of the elected Root Bridge"}
  - {name: Root Path Cost, bits: 32, highlight: true, about: "Cumulative cost from the sending bridge to the Root Bridge"}
  - {name: Bridge Identifier, short: Bridge ID, bits: 64, about: "8-byte Bridge ID of the switch transmitting this BPDU"}
  - {name: Port Identifier, short: Port ID, bits: 16, about: "4-bit port priority + 12-bit port number of the sending port"}
  - {name: Message Age, bits: 16, about: "Time elapsed since the Root Bridge originated this BPDU (in 1/256 s units)"}
  - {name: Max Age, bits: 16, about: "How long a stored BPDU stays valid before expiring (default 20 s)"}
  - {name: Hello Time, bits: 16, about: "Interval between BPDUs sent by the Root Bridge (default 2 s)"}
  - {name: Forward Delay, bits: 16, about: "Time spent in Listening and in Learning before forwarding (default 15 s)"}
```

Four fields drive every election decision:

- **Bridge ID (8 bytes):** a 2-byte **priority** followed by the switch's 6-byte base MAC address.
  **Lower wins.** IEEE 802.1Q (clause 14) splits the 2-byte
  priority in two. The first part is a 4-bit configurable priority, set in steps of **4096** from
  `0` to `61440` (default **32768**, `0x8000`). The second is a 12-bit Extended System ID: 0 for
  single-instance STP, or the Virtual LAN (VLAN) ID in per-VLAN STP.

```play
zoom: next
say: >-
  Look closer at the Bridge ID: a two-byte priority followed by the switch's own six-byte MAC address, and
  lower wins. Those two priority bytes are split in two. The first part is a 4-bit priority that you
  configure, in steps of 4096, from 0 to 61440, and the default is 32768. The second is a 12-bit Extended
  System ID: 0 for a single spanning tree, or the VLAN number in per-VLAN spanning tree.
mark: [[Priority, Extended System ID, MAC address], [Priority, Extended System ID], Priority, Extended System ID]
```

| Part of the Bridge ID | Size | Value |
|---|---|---|
| Priority | 4 bits | set in steps of 4096 from 0 to 61440 (default 32768) |
| Extended System ID | 12 bits | 0 for single-instance STP, or the VLAN ID in per-VLAN STP |
| MAC address | 6 bytes | the switch's base MAC address |

- **Root Path Cost (4 bytes):** the cumulative cost of all links along the path back to the root
  bridge. Faster links have lower costs. Classic 802.1D used 16-bit *short* costs; the 802.1t amendment
  defined 32-bit *long* costs ([Cisco](https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/lan-wan/b-lan-wan/m_lsw-span-tree-prot.html)). With long costs, 10 Gbit/s and 100 Gbit/s links get different values
  (Table 13-4 of the 802.1Q clause 13 draft):

```play
zoom: next
say: >-
  The Root Path Cost adds up the cost of every link on the way back to the root, and faster links cost
  less. In the old short costs, a 1 gigabit link costs 4, and a 100 megabit link costs 19. But the
  short costs end at 10 gigabit, which costs 2. So long costs were added, where 10 gigabit costs 2,000 and
  100 gigabit costs 200.
mark: [Link speed, ["4", "19"], "2 (Linux bridge)", ["2,000", "200"]]
```

| Link speed | Short cost | Long cost |
|---|---|---|
| 10 Mbit/s | 100 | 2,000,000 |
| 100 Mbit/s | 19 | 200,000 |
| 1 Gbit/s | 4 | 20,000 |
| 10 Gbit/s | 2 (Linux bridge) | 2,000 |
| 100 Gbit/s | not listed | 200 |

- **Port ID (2 bytes):** a 4-bit port priority (default 128, set in steps of 16, because the
  priority is only the top 4 bits of the 16-bit field) plus a 12-bit port number (IEEE 802.1Q
  §14.2.7). Lower wins when two parallel links connect the same pair of switches.
- **Timers:**
  - **Hello Time** (default 2 s) sets how often the root originates BPDUs.
  - **Max Age** (default 20 s) is how long a switch keeps a stored BPDU before assuming the
    neighbor is gone.
  - **Forward Delay** (default 15 s) is the time spent in each transitional state.

### Four steps to a loop-free tree

Every switch runs the same distributed algorithm, comparing BPDUs using a strict 4-step tie-break:
**(1) lowest Root Bridge ID → (2) lowest Root Path Cost → (3) lowest Sender Bridge ID → (4) lowest
Sender Port ID.**

```play
zoom: next
think: 4
wait: 1
say: >-
  Every switch runs the same algorithm, and compares BPDUs with a strict four-step tie-break. Lowest Root
  Bridge ID first, then lowest Root Path Cost, then lowest sender Bridge ID, and last, lowest sender Port ID.
  With that, the switches build the tree in four steps. First, they elect one Root Bridge. At boot every
  switch claims to be root, and yields as soon as it hears a BPDU with a lower Root Bridge ID. If every
  switch is left at the default priority, 32768, which one becomes root?
mark: [(none), [lowest Root Bridge ID, lowest Root Path Cost, lowest Sender Bridge ID, lowest Sender Port ID], (none), Elect one Root Bridge, ~, ~]
```

```mermaid
flowchart LR
  t1["lowest Root Bridge ID"] --> t2["lowest Root Path Cost"] --> t3["lowest Sender Bridge ID"] --> t4["lowest Sender Port ID"]
  s1["Elect one Root Bridge"] --> s2["Pick one Root Port per non-root switch"] --> s3["Pick one Designated Port per link"] --> s4["Block every remaining port"]
```

```play
zoom: same
say: >-
  The priorities tie, so the lowest MAC address wins. That says nothing about which switch
  belongs at the core. So always set the core switch's priority to 4096, and the backup core's to 8192. Second,
  each non-root switch picks one Root Port: its port with the lowest total cost to the root. Every port on
  the root bridge is a Designated Port, never a Root Port. Third, on every link, the switch with the lower
  path cost to the root, or the lower Bridge ID if costs tie, becomes the designated bridge for that link.
  Its port is the Designated Port, the only one that sends BPDUs onto the link. Fourth, every remaining port
  blocks. RSTP calls it Alternate. It still listens for BPDUs, but it neither learns MAC addresses nor
  forwards user frames, and that breaks the loop.
mark: [Elect one Root Bridge, ~, ~, Pick one Root Port per non-root switch, ~, Pick one Designated Port per link, ~, Block every remaining port, ~, ~]
```

1. **Elect one Root Bridge.** At boot, every switch claims to be the root. Whenever a switch hears
   a BPDU with a lower Root Bridge ID than its own, it yields and adopts that root. Eventually
   every switch agrees on the single switch with the lowest Bridge ID. Because default priorities
   tie at 32768, leaving defaults lets the switch with the lowest MAC address become root, which
   says nothing about which switch is best placed to be the root. In these labs, set the core
   switch's priority to 4096 and the backup core's to 8192.
2. **Pick one Root Port per non-root switch.** Each non-root switch picks the single port that
   offers the lowest cumulative cost to the root (breaking ties by sender Bridge ID, then sender
   Port ID, then local Port ID). Every port on the root bridge is a designated port, never a root
   port.
3. **Pick one Designated Port per link.** On every link segment, one switch becomes the
   **designated bridge** for that link: the one with the lower path cost to the root (or the lower
   Bridge ID if costs tie). Its port becomes the **Designated Port**. Only the designated port sends BPDUs onto
   the link.
4. **Block every remaining port.** Any port that is neither a Root Port nor a Designated Port is
   placed in **Blocking** (called **Alternate** in RSTP). It still listens for BPDUs, but it
   neither learns MAC addresses nor forwards user frames — breaking the loop.

### Worked example: three switches in a triangle

Suppose `sw1` has priority 4096 (`1000.0200.0000.0b03`), `sw2` has priority 8192
(`2000.0200.0000.0b02`), and `sw3` has default priority 32768 (`8000.0200.0000.0b01`). All three
links are 10 Gbit/s (cost 2 on the Linux bridge):

- **Root:** `sw1` wins (`1000` < `2000` < `8000`). Both of `sw1`'s ports are **Designated**.
- **Root ports:** `sw2` reaches `sw1` directly for cost 2 (via `sw1`–`sw2`) or through `sw3` for
  cost 4; its port to `sw1` is its **Root Port**. Likewise, `sw3`'s port to `sw1` is its **Root
  Port** (cost 2).
- **The `sw2`–`sw3` link:** both switches advertise Root Path Cost 2 onto this link. Costs tie, so
  Sender Bridge ID decides: `sw2` (`2000...`) beats `sw3` (`8000...`). `sw2`'s port is
  **Designated**; `sw3`'s port is **Blocked**.

Now suppose the `sw1`–`sw3` cable is really 100 Mbit/s (cost 19). `sw3` compares direct cost 19
against cost 2 + 2 = 4 via `sw2`. The path through `sw2` wins, so `sw3` moves its **Root Port** to
the `sw2`–`sw3` link and **blocks** its slow port to `sw1`.

Here are both worked examples on one stage. The first steps build the tree; the last ones slow down
the sw1–sw3 cable and show sw3 change its mind.

```play
show: next
say: >-
  Now a worked example. sw1 has priority 4096, sw2 has 8192, and sw3 keeps the default, 32768, and every
  link is 10 gigabit, short cost 2. At boot each switch claims to be root, but sw1's priority, 4096, is lower
  than anything it hears, so sw1 stays root. sw2 and sw3 hear the lower Root Bridge ID and yield. Each one's
  Root Port is its direct link to sw1, at cost 2, rather than cost 4 through the other switch. Both of sw1's
  ports are Designated. On the sw2 to sw3 link, both advertise Root Path Cost 2, a tie. So the sender Bridge
  ID decides: sw2's 8192 beats sw3's 32768, sw2's end is Designated, and sw3's end blocks. Now suppose the
  sw1 to sw3 cable is really 100 megabit, short cost 19. sw3 compares 19 direct with 2 plus 2, which is 4,
  through sw2. The path through sw2 is cheaper. So sw3's Root Port moves to the sw2 link, which now
  forwards. On the slow link sw1 is closer to the root, so sw1's end stays Designated, and sw3 blocks its
  slow port to sw1 instead.
card: [0, ~, 1, 2, ~, ~, 3, ~, 4, ~, ~, 5, ~]
mark: [(none), [priority 4096, priority 8192, priority 32768], sw1, [sw2, sw3], root · fwd, desig · fwd, [sw2, sw3], blocking, sw3, ~, facing sw2, sw3, blocking]
```

```show
title: sw1, sw2 and sw3 build their tree, then one link gets slower
text: Priorities 4096, 8192 and 32768. Every link starts at 10 Gbit/s, short cost 2.
simplifies: The election is drawn as a few rounds of BPDUs; in reality every switch sends them every 2 seconds and the tree settles within a second or two with RSTP.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch, label: priority 4096}
    sw2: {at: [380, 40], kind: switch, label: priority 8192}
    sw3: {at: [230, 230], kind: switch, label: priority 32768}
  links: [{sw1-sw2: cost 2}, {sw2-sw3: cost 2}, {sw3-sw1: cost 2}]
tables:
  "each switch's best BPDU":
    columns: [switch, root, root path cost, root port]
    rows:
      - [sw1, sw1, "0", "-"]
      - [sw2, sw2, "0", "-"]
      - [sw3, sw3, "0", "-"]
simulate:
  - caption: At boot every switch claims to be root and says so in its BPDUs. sw1's Bridge ID, priority 4096, is lower than anything else it hears, so sw1 stays root.
    send:
      - {from: sw1, to: sw2, label: "root 4096…", color: "#1c7ed6"}
      - {from: sw1, to: sw3, label: "root 4096…", color: "#1c7ed6"}
      - {from: sw2, to: sw3, label: "root 8192…", color: "#1c7ed6"}
  - caption: sw2 and sw3 each hear a lower Root Bridge ID and yield. Each picks the port with the lowest cost to sw1 as its Root Port, the direct link at cost 2, rather than cost 4 through the other switch.
    ports:
      sw2:sw1: {text: root · fwd, tone: ok}
      sw3:sw1: {text: root · fwd, tone: ok}
      sw1:sw2: {text: desig · fwd, tone: ok}
      sw1:sw3: {text: desig · fwd, tone: ok}
    tables: {"each switch's best BPDU": {set: [[sw2, sw1, "2", "facing sw1"], [sw3, sw1, "2", "facing sw1"]]}}
  - caption: On the sw2–sw3 link both advertise Root Path Cost 2. The next tie-breaker is the sender Bridge ID, and sw2's 8192 beats sw3's 32768, so sw2's end is Designated. sw3's end is left over and blocks.
    send:
      - {from: sw2, to: sw3, label: "root sw1, cost 2", color: "#1c7ed6"}
    ports:
      sw2:sw3: {text: desig · fwd, tone: ok}
      sw3:sw2: {text: blocking, tone: warn}
    links: {sw2:sw3: blocked}
  - caption: "What if: the sw1–sw3 cable is really 100 Mbit/s, short cost 19. sw3 compares 19 direct with 2 + 2 = 4 through sw2. The path through sw2 is cheaper."
    tables: {"each switch's best BPDU": {set: [[sw3, sw1, "4", "facing sw2"]]}}
  - caption: sw3's Root Port moves to the sw2 link, which now forwards. On the slow link sw1 is closer to the root, so sw1's end stays Designated and sw3's end blocks instead.
    links: {sw2:sw3: up, sw1:sw3: blocked}
    ports:
      sw3:sw2: {text: root · fwd, tone: ok}
      sw3:sw1: {text: blocking, tone: warn}
```

```quiz
question: "All three switches are left at priority 32768. Which one becomes root?"
choices:
  - text: "The one with the lowest MAC address, because the priorities tie"
    correct: true
    why: "The Bridge ID is priority followed by MAC. With equal priorities the MAC decides, and that says nothing about which switch belongs at the core."
  - text: "The fastest switch, because it has the cheapest links"
    why: "Link cost matters for root ports, not for the root election. The root is decided by Bridge ID alone."
  - text: "The switch that boots first"
    why: "Booting first only lets it claim root briefly. As soon as it hears a lower Bridge ID it yields, whatever the order."
```

```quiz
question: "With the slow sw1–sw3 link (cost 19), why does sw3 block its port facing sw1 rather than its port facing sw2?"
choices:
  - text: "Its cheapest way to the root is through sw2 (cost 4), so that port is its Root Port, and on the slow link sw1's end is Designated"
    correct: true
    why: "Each non-root switch keeps its single cheapest path to the root. The slow link's other end belongs to the root itself, which is always Designated, so sw3's end is the one left over."
  - text: "Slow links are always blocked"
    why: "Speed only matters through the cost sum. A slow link that is still the cheapest path to the root would forward."
  - text: "sw2 has a lower Bridge ID than sw1"
    why: "sw1 has the lowest Bridge ID (4096) of all three. sw3's decision here comes from root path cost, not Bridge IDs."
```

## Classic 802.1D states and why failover takes 30–50 seconds

Classic STP does not switch a blocked port straight to forwarding. Perlman's design goals
included minimizing the probability of transient loops, and 802.1D makes every newly unblocked port
wait through two timed states, each lasting the Forward Delay
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html)):

```play
zoom: next
say: >-
  Classic spanning tree can't switch a blocked port straight to forwarding. Another switch may not have
  heard about the topology change yet, and forwarding at once could create a temporary loop. So 802.1D makes
  every newly unblocked port wait through two timed states. A Blocking port drops user frames and learns
  nothing, but it listens to BPDUs. Once it's elected Root or Designated, it moves to Listening. Listening
  lasts one Forward Delay, 15 seconds: the port still drops user frames and learns no MAC addresses, but it
  sends and receives BPDUs while the new tree settles across the network. Learning lasts another 15 seconds:
  it still drops user frames, but now it fills the MAC table from source addresses, so the switch won't flood
  everything the moment it forwards. Only then does it reach Forwarding, learning MAC addresses and
  forwarding user frames normally. And a port that loses its role goes back to Blocking from any of these
  states.
mark: [Blocking, (none), [Listening, Learning], Blocking, [elected Root or Designated, Listening], [Listening, "Forward Delay (15 s)"], Learning, Forwarding, [role lost, Blocking]]
```

```mermaid
stateDiagram-v2
  [*] --> Blocking
  Blocking --> Listening: elected Root or Designated
  Listening --> Learning: Forward Delay (15 s)
  Learning --> Forwarding: Forward Delay (15 s)
  Forwarding --> Blocking: role lost
  Listening --> Blocking: role lost
  Learning --> Blocking: role lost
```

- **Blocking:** drops user frames, does not learn MACs, listens to BPDUs.
- **Listening (15 s):** drops user frames, does not learn MACs, sends and receives BPDUs while the
  new tree settles across the network.
- **Learning (15 s):** still drops user frames, but now populates the MAC table from incoming
  source addresses so the switch won't flood everything the moment it forwards.
- **Forwarding:** learns MACs and forwards user frames normally.

A **direct** link failure (the switch sees carrier drop on its root port) costs **30 seconds**
(Listening + Learning). An **indirect** failure (BPDUs simply stop arriving without carrier drop)
adds **Max Age (20 seconds)** first, totaling **50 seconds** of outage
([Cisco, BackboneFast](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/12014-18.pdf)).

<details class="deeper"><summary>Going deeper: how classic STP announces a topology change</summary>

When a port moves to forwarding or out of it, some MAC table entries in the network are now wrong:
hosts that were reached one way are now reached another. Classic 802.1D fixes this in three steps,
and the slowness of the fix is part of why it was replaced.

1. **Tell the root.** The switch that saw the change sends a **Topology Change Notification (TCN)
   BPDU** (type `0x80`, just 4 bytes) out of its root port. It repeats it every Hello Time until the
   next switch up acknowledges it. That switch sets the **Topology Change Acknowledgment (TCA)** flag
   in a configuration BPDU. Each switch repeats this toward the root, hop by hop.
2. **The root tells everyone.** The root then sets the **Topology Change** flag in every configuration BPDU it
   sends, for Max Age + Forward Delay (20 + 15 = 35 s by default).
3. **Everyone forgets faster.** While the flag is set, every switch uses the Forward Delay (15 s) as
   its MAC aging time instead of 300 s. Stale entries vanish within 15 s and hosts are relearned.

The cost: for half a minute after any change, large parts of the network flood more unknown unicast
than usual. A host port flapping (a PC rebooting) triggers the whole cycle, which is one reason
access ports are made **edge ports** (ports that face a single host; the Part on guards explains
them). Edge ports and PortFast ports do not generate topology changes
([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html)).

</details>

Step through a classic 802.1D recovery on the triangle, with the clock running.

```play
show: next
say: >-
  Here's a recovery on the triangle. sw1 is root, and sw3's port facing sw2 is blocking. The sw1 to sw3
  cable fails. sw3 sees carrier drop on its Root Port at once, so it doesn't need to wait Max Age. Its best
  remaining path to sw1 is through sw2, so the blocked port becomes its new Root Port. But it may not forward
  yet: it listens for 15 seconds, one Forward Delay. Then it learns for 15 seconds more, filling its MAC
  table. A user frame from pc1 is still dropped. After 30 seconds in all, Listening plus Learning, the port
  forwards, and pc1 can reach sw1 again. That's a direct failure, where the switch sees carrier drop. In an
  indirect failure, BPDUs simply stop arriving without the carrier dropping, so sw3 would first wait Max
  Age, 20 seconds more, for 50 seconds of outage in all.
card: [0, ~, 1, ~, ~, ~, 2, 3, 4, ~, ~]
mark: [(none), blocking, sw3, ~, root · listening, listening, [root · learning, learning], sw3, [forwarding, "30 s"], ~, ~]
```

```show
title: Classic STP takes 30 seconds to use the spare link
text: sw1 is root; sw3's port facing sw2 is blocking. The sw1–sw3 cable fails.
simplifies: The timers are shown as steps with the time they take; Hellos are left out.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch, label: root}
    sw2: {at: [380, 40], kind: switch}
    sw3: {at: [230, 230], kind: switch}
    pc1: {at: [460, 230], kind: host}
  links: [sw1-sw2, sw2-sw3, sw3-sw1, sw3-pc1]
start:
  ports:
    sw3:sw1: {text: root · fwd, tone: ok}
    sw3:sw2: {text: blocking, tone: warn}
  links: {sw2:sw3: blocked}
tables:
  "sw3's port facing sw2":
    columns: [time, state, "forwards?", "learns?"]
    rows: [["0 s", blocking, "no", "no"]]
simulate:
  - caption: The sw1–sw3 cable fails. sw3 sees carrier drop on its Root Port at once, so it doesn't need to wait Max Age. Its best remaining path to sw1 is through sw2, so the blocked port becomes its new Root Port.
    links: {sw3:sw1: down}
    ports: {sw3:sw1: {text: down, tone: muted}, sw3:sw2: {text: root · listening, tone: warn}}
    tables: {"sw3's port facing sw2": {set: [["0 s", listening, "no", "no"]]}}
  - caption: Classic STP may not forward yet; another switch might not know about the change, and forwarding now could make a loop. The port listens for 15 seconds (Forward Delay).
    tables: {"sw3's port facing sw2": {set: [["15 s", learning, "no", "yes"]]}}
    ports: {sw3:sw2: {text: root · learning, tone: warn}}
  - caption: For the next 15 seconds it learns MAC addresses but still drops user frames, so it won't flood everything the moment it opens.
    send: [{from: pc1, to: sw3, label: "user frame", color: "#e8590c"}, {from: sw3, to: sw2, label: "user frame", color: "#e8590c", at: 0.7, drop: "still learning"}]
  - caption: After 30 seconds in all, the port forwards and pc1 can reach sw1 again. Had BPDUs simply stopped without the carrier dropping, sw3 would first have waited Max Age, 20 seconds more, for 50 in all.
    links: {sw2:sw3: up}
    ports: {sw3:sw2: {text: root · fwd, tone: ok}}
    tables: {"sw3's port facing sw2": {set: [["30 s", forwarding, "yes", "yes"]]}}
    send: [{path: [pc1, sw3, sw2, sw1], label: "user frame", color: "#2b8a3e"}]
```

```quiz
question: "Why does a classic 802.1D port spend 15 seconds in Learning before Forwarding, instead of going straight to Forwarding?"
choices:
  - text: "So it fills its MAC table first and doesn't flood every frame the moment it opens"
    correct: true
    why: "Learning lets the switch see source addresses without forwarding anything. When it starts forwarding it already knows where many hosts are."
  - text: "So the neighbor has time to send its own MAC address"
    why: "Switches don't exchange MAC addresses; they learn from user frames' source addresses, which Learning lets them do safely."
  - text: "Because the link needs 15 seconds to come up"
    why: "The link is already up; the wait is a deliberate timer, Forward Delay, to keep the tree loop-free while news spreads."
```

```quiz
question: "BPDUs stop arriving on sw3's Root Port, but the cable stays up (a fault in the far switch). How long until classic STP forwards on the alternate path?"
choices:
  - text: "About 50 seconds: 20 s Max Age to notice, then 15 s Listening and 15 s Learning"
    correct: true
    why: "Without a carrier drop, sw3 only gives up on the old BPDU when it ages out after Max Age. Then the usual two Forward Delay periods follow."
  - text: "About 30 seconds, as for a cable failure"
    why: "30 seconds is the direct case, where sw3 sees the carrier drop at once. An indirect failure adds Max Age first."
  - text: "About 6 seconds"
    why: "Three missed Hellos (6 seconds) is RSTP's detection time. Classic STP waits the full 20-second Max Age."
```

## RSTP (802.1w / 802.1D-2004): convergence without timers

```play
show: Classic STP takes 30 seconds to use the spare link
say: >-
  Waiting 30 to 50 seconds drops voice calls and times out Transmission Control Protocol, or TCP, sessions.
  The Rapid Spanning Tree Protocol, RSTP, fixes that. It began as 802.1w, and was later folded into
  802.1D-2004 and then 802.1Q. It keeps exactly the same root election and path-cost math, but replaces
  passive timers with active handshakes.
card: [{still: 4}, ~, ~, ~]
mark: ["30 s", (none), ~, ~]
```

Waiting 30–50 seconds disrupts traffic ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html)).
**RSTP** was originally IEEE 802.1w. It was incorporated into IEEE 802.1D-2004 and later into IEEE 802.1Q
(clause 13).

It
keeps the exact same root election and path-cost math, but replaces passive timers with
active handshakes.

An RSTP switch can still fall back
to classic BPDUs when it meets an older neighbor, as the fold below shows.

### Simplified states and explicit backup roles

RSTP merges Disabled, Blocking and Listening into one state — **Discarding** — leaving just three
states: **Discarding**, **Learning** and **Forwarding**.

```play
zoom: next
say: >-
  RSTP merges three of the classic states, Disabled, Blocking and Listening, into one: Discarding. That
  leaves just three states: Discarding, Learning and Forwarding.
mark: [[Disabled, Blocking, Listening, Discarding], [Discarding, Learning, Forwarding]]
```

| 802.1D state | RSTP state |
|---|---|
| Disabled | Discarding |
| Blocking | Discarding |
| Listening | Discarding |
| Learning | Learning |
| Forwarding | Forwarding |

It also splits "blocked" into two explicit roles:

```play
zoom: next
say: >-
  RSTP also splits blocked into two explicit roles. An Alternate port is a backup path to the root through a
  different switch. If the Root Port fails, the Alternate port becomes the Root Port and goes to Forwarding
  immediately, with zero wait. A Backup port is a backup port on the same shared segment, such as a hub,
  where this switch already has a Designated Port.
mark: [[Alternate port, Backup port], Alternate port, ~, Backup port]
```

| Role | What it is |
|---|---|
| **Alternate port** | A backup path to the root via a *different* switch. If the Root Port fails, an Alternate port transitions to Root Port and **Forwarding immediately**, zero wait. |
| **Backup port** | A backup port connected to the *same* shared segment (such as a hub) where this switch already has a Designated Port. |

### Proposal and Agreement (sync)

When a new point-to-point link (one where exactly two switches meet) comes up, both switches start with the port in **Discarding**. Each
sends a BPDU with the **Proposal** bit set. The switch further from the root recognizes the
superior BPDU (the one that wins the tie-break above) and selects that port as its new Root Port.

Then it **syncs**: it immediately moves
all of its *other* non-edge designated ports into **Discarding**, so no loop can possibly exist. (An
edge port faces a single host, which can't form a loop.)
Only then does it send back an **Agreement** BPDU.

Both ends move to **Forwarding** as soon as the
Agreement arrives, with no timer. (The real time depends on each switch's BPDU processing.) The
sync then ripples outward hop by hop.

```play
zoom: next
say: >-
  Here's the handshake. When a new point-to-point link comes up, both switches start with the port
  Discarding. Each sends a BPDU with the Proposal bit set. The switch further from the root recognizes the
  better BPDU, and selects that port as its new Root Port. Then it syncs: it immediately moves all of its
  other non-edge designated ports to Discarding, so no loop can possibly exist. Only then does it send back
  an Agreement. Both ends move to Forwarding as soon as the Agreement arrives, with no timer. The real time
  depends on how fast each switch processes BPDUs. And the sync then ripples outward, hop by hop.
mark: [[sw2 (closer to root), sw3 (further from root)], "Link comes up, both ends Discarding", "RSTP BPDU (Proposal, cost 2)", Accepts eth2 as Root Port, Syncs other non-edge ports to Discarding, RSTP BPDU (Agreement), Both ends move to Forwarding (no timer wait), ~, (none)]
```

```mermaid
sequenceDiagram
  participant sw2 as sw2 (closer to root)
  participant sw3 as sw3 (further from root)
  Note over sw2,sw3: Link comes up, both ends Discarding
  sw2->>sw3: RSTP BPDU (Proposal, cost 2)
  Note over sw3: Accepts eth2 as Root Port
  Note over sw3: Syncs other non-edge ports to Discarding
  sw3->>sw2: RSTP BPDU (Agreement)
  Note over sw2,sw3: Both ends move to Forwarding (no timer wait)
```

```play
show: next
say: >-
  Here it is on three switches. sw2 and sw3 were cut off from the root, sw1, and were running as their own
  little tree. Someone plugs in the sw1 to sw2 cable. Both ends start Discarding, and each calls its port
  Designated, because neither switch has heard the other's BPDUs yet. Both ends send a BPDU with the Proposal
  flag set. sw1's names a better root than the one sw2 believed in, so sw2 accepts sw1 as root, and makes
  this port its Root Port, still Discarding. Before sw2 may agree, it syncs: its other non-edge Designated
  port, the one facing sw3, goes to Discarding, so the new path can't close a loop further down the tree. Its
  edge port facing pc1 keeps forwarding, because a single host can't make a loop. Now sw2 sends an Agreement
  out of its new Root Port, and both ends of the new link go straight to Forwarding, with no timer to wait
  for. The sync ripples down one hop: sw2 sends sw3 its own Proposal, naming the new root, sw1, at cost 2.
  sw3's Root Port stays the same port, and it has no other non-edge Designated ports to sync. sw3 answers with
  an Agreement, and sw2's port facing sw3 goes straight back to Forwarding. The whole tree now hangs off sw1,
  rebuilt in a few BPDU exchanges.
card: [0, ~, 1, ~, 2, ~, 3, ~, 4, 5, ~, 6, ~]
mark: [(none), [sw2, sw3], sw1, desig · discard, (none), root · discard, desig · discard, edge · fwd, [desig · fwd, root · fwd], sw3, ~, sw3, sw1]
```

```show
title: Proposal, agreement and the sync rippling down the tree
text: sw2 and sw3 were cut off from the root and running as their own little tree. Step through what happens when the sw1–sw2 cable is plugged in.
simplifies: One spanning tree for all VLANs, point-to-point links, and slowed down; the real handshake has no timer to wait for, and how long it takes depends on how fast each switch processes BPDUs. Hello BPDUs every 2 seconds and the Topology Change MAC flush are not shown.
stage:
  nodes:
    sw1: {at: [190, 30], kind: switch, label: priority 4096}
    sw2: {at: [190, 150], kind: switch, label: priority 8192}
    sw3: {at: [190, 270], kind: switch, label: priority 32768}
    pc1: {at: [350, 150], kind: host}
  links: [{sw1-sw2: cost 2}, {sw2-sw3: cost 2}, sw2-pc1]
start:
  links: {sw1:sw2: down}
  ports:
    sw2:sw3: {text: desig · fwd, tone: ok}
    sw3:sw2: {text: root · fwd, tone: ok}
    sw2:pc1: {text: edge · fwd, tone: ok}
tables:
  "Root each switch believes in":
    columns: [switch, root bridge, root path cost]
    rows:
      - [sw1, sw1, 0]
      - [sw2, sw2, 0]
      - [sw3, sw2, 2]
simulate:
  - caption: Someone plugs in the sw1–sw2 cable. A link that has just come up starts Discarding at both ends, and each end calls its port Designated, because neither switch has heard the other's BPDUs yet.
    links: {sw1:sw2: blocked}
    ports:
      sw1:sw2: {text: desig · discard, tone: warn}
      sw2:sw1: {text: desig · discard, tone: warn}
  - caption: Both ends send a BPDU with the Proposal flag set. sw1's names a better root (sw1, priority 4096) than the one sw2 believed in (itself, 8192). sw1 ignores sw2's inferior BPDU; sw2 accepts sw1 as root and makes this port its Root Port, still Discarding.
    send:
      - {from: sw1, to: sw2, label: "Proposal · root sw1", color: "#1c7ed6"}
      - {from: sw2, to: sw1, label: "Proposal · root sw2", color: "#1c7ed6"}
    ports: {sw2:sw1: {text: root · discard, tone: warn}}
    tables: {"Root each switch believes in": {set: [[sw2, sw1, 2]]}}
  - caption: Before sw2 may agree, it syncs. Every other non-edge Designated port goes to Discarding, here the port facing sw3, so the new path through sw1 cannot close a loop further down the tree. The edge port facing pc1 keeps forwarding, because a single host can't make a loop.
    links: {sw2:sw3: blocked}
    ports: {sw2:sw3: {text: desig · discard, tone: warn}}
  - caption: Now sw2 sends an Agreement out its new Root Port. sw1's Designated port moves straight to Forwarding on receiving it, and so does sw2's Root Port, a handshake with no timer to wait for, instead of classic STP's 30 seconds of timers.
    send:
      - {from: sw2, to: sw1, label: Agreement, color: "#2b8a3e"}
    links: {sw1:sw2: up}
    ports:
      sw1:sw2: {text: desig · fwd, tone: ok}
      sw2:sw1: {text: root · fwd, tone: ok}
  - caption: The sync ripples down one hop. sw2's port facing sw3 is Designated and Discarding, so it sends its own Proposal naming the new root, sw1, at cost 2. sw3 updates its root and cost; its Root Port stays the same port, and it has no other non-edge Designated ports to sync.
    send:
      - {from: sw2, to: sw3, label: "Proposal · root sw1, cost 2", color: "#1c7ed6"}
    tables: {"Root each switch believes in": {set: [[sw3, sw1, 4]]}}
  - caption: sw3 answers with an Agreement, and sw2's port facing sw3 goes straight back to Forwarding. The whole tree now hangs off sw1, rebuilt in a few BPDU exchanges. The non-edge ports that moved to Forwarding start a topology change, which flushes stale MAC addresses.
    send:
      - {from: sw3, to: sw2, label: Agreement, color: "#2b8a3e"}
    links: {sw2:sw3: up}
    ports: {sw2:sw3: {text: desig · fwd, tone: ok}}
```

<details class="deeper"><summary>Going deeper: when RSTP falls back to timers</summary>

The proposal/agreement handshake is only safe on links where exactly two switches meet, so RSTP
checks two things about every port before using it.

- **Link type.** A full-duplex port is assumed **point-to-point**; a half-duplex port is assumed
  **shared** (a hub could hide more switches). On a shared port, RSTP falls back to the old wait:
  discarding, then learning for the Forward Delay, then forwarding.
- **The neighbor's version.** If an RSTP port receives an old configuration BPDU (version 0), it
  starts sending old-style BPDUs on that port and uses the 802.1D timers there. It keeps listening
  for a while (the **Migrate Time**, 3 s) before deciding. So the links that face a classic STP
  switch converge at classic STP speed.

**Edge ports** skip both checks: they go to forwarding at once. If an edge port ever receives a
BPDU, it immediately loses its edge status and becomes an ordinary spanning tree port.

**On Linux.** The kernel bridge's built-in spanning tree is classic STP: its BPDU types are
configuration and topology change notification only (br_private_stp.h). The user-space daemon `mstpd`, whose
README says it can replace the in-kernel STP in (R)STP mode, covers RSTP, and MSTP is the least tested part
([mstpd](https://github.com/mstpd/mstpd)).

The spanning tree labs use the kernel's classic STP. That is
why their failover takes 30 seconds, and why the RSTP behavior appears as stepped simulations.

</details>

RSTP also improves failure detection and MAC flushing:

- **3× Hello Time:** every switch sends BPDUs every 2 seconds (not just the root). Missing 3
  consecutive BPDUs (**6 seconds**, instead of 20 s Max Age) declares the neighbor dead.
- **Fast MAC flush:** when a non-edge port moves to Forwarding, the switch floods BPDUs with the
  **Topology Change** flag set. Every switch that receives a Topology Change immediately flushes MAC
  addresses learned on all other non-edge ports. It doesn't wait for classic STP's slow cycle of a
  TCN to the root followed by shortened aging.

The proposal card above showed a new link joining. Here is the other RSTP speed-up: a Root Port
failing over to an Alternate port, with the Topology Change flush.

```play
show: next
think: 4
wait: 1
say: >-
  RSTP also notices failures faster. Every switch sends BPDUs every 2 seconds, not just the root, and missing
  3 in a row, 6 seconds, declares the neighbor dead, instead of waiting 20 seconds of Max Age. Here sw1 is
  root, and sw3's port facing sw2 is Alternate, Discarding. The sw1 to sw3 cable fails, and sw3 loses its
  Root Port. Its Alternate port becomes the Root Port and goes straight to Forwarding, with no Listening or
  Learning wait. Classic STP had to wait 30 seconds here. Why is it safe to forward at once?
card: [0, ~, ~, 1, 2, ~, ~]
mark: [(none), ~, alt · discard, sw3, root · fwd, ~, ~]
```

```show
title: RSTP fails over to the Alternate port at once
text: sw1 is root. sw3's port facing sw2 is Alternate, Discarding. The sw1–sw3 cable fails.
simplifies: Slowed down; the real failover time depends on how fast each switch detects the failure and processes BPDUs. One spanning tree for all VLANs.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch, label: root}
    sw2: {at: [380, 40], kind: switch}
    sw3: {at: [230, 230], kind: switch}
    pc1: {at: [460, 230], kind: host}
  links: [sw1-sw2, sw2-sw3, sw3-sw1, sw3-pc1]
start:
  ports:
    sw3:sw1: {text: root · fwd, tone: ok}
    sw3:sw2: {text: alt · discard, tone: warn}
    sw3:pc1: {text: edge · fwd, tone: ok}
  links: {sw2:sw3: blocked}
tables:
  "sw2: MAC table":
    columns: [MAC, port]
    rows: [[pc1, "facing sw1"]]
simulate:
  - caption: The sw1–sw3 cable fails. sw3 loses its Root Port, and its Alternate port already holds a valid path to the root through sw2.
    links: {sw3:sw1: down}
    ports: {sw3:sw1: {text: down, tone: muted}}
  - caption: The Alternate port becomes the Root Port and goes straight to Forwarding, with no Listening or Learning wait. It's safe because an Alternate port leads toward the root, so it can't close a loop.
    links: {sw2:sw3: up}
    ports: {sw3:sw2: {text: root · fwd, tone: ok}}
  - caption: A non-edge port moved to Forwarding, so sw3 sends BPDUs with the Topology Change flag. sw2 flushes MAC addresses it learned on its other non-edge ports, including pc1's stale entry facing sw1.
    send: [{from: sw3, to: sw2, label: "BPDU · TC", color: "#2b8a3e"}]
    tables: {"sw2: MAC table": {del: [pc1]}}
  - caption: sw2 forwards the Topology Change on to sw1. The next frame from pc1 is relearned on the right port, through sw3, instead of waiting 300 seconds for the old entry to age out.
    send:
      - {from: sw2, to: sw1, label: "BPDU · TC", color: "#2b8a3e"}
      - {path: [pc1, sw3, sw2], label: "src pc1", color: "#e8590c", at: 0.8}
    tables: {"sw2: MAC table": {set: [[pc1, "facing sw3"]]}}
```

```play
show: RSTP fails over to the Alternate port at once
say: >-
  Because an Alternate port already leads toward the root, so it can't close a loop. Next, a non-edge port
  moved to Forwarding, so sw3 sends BPDUs with the Topology Change flag set. Every switch that receives one
  immediately flushes the MAC addresses it learned on all its other non-edge ports. So sw2 drops pc1's old
  entry. sw2 passes the Topology Change on to sw1, and the next frame from pc1 is relearned on the
  right port, through sw3. That's instead of waiting 300 seconds for the old entry to age out, or classic
  STP's slow cycle of a TCN to the root followed by shortened aging.
card: [2, 3, ~, ~, 4, ~]
mark: [root · fwd, sw3, sw2, sw2, sw1, facing sw3]
```

```quiz
question: "Why can an RSTP Alternate port go straight to Forwarding when the Root Port fails, when classic STP had to wait 30 seconds?"
choices:
  - text: "The Alternate port was already known to be a loop-free backup path to the root, so using it can't create a loop"
    correct: true
    why: "RSTP keeps the Alternate role ready in advance. Replacing the Root Port with it keeps exactly one path to the root, so no timers are needed."
  - text: "RSTP uses shorter timers: 1 second instead of 15"
    why: "RSTP keeps Forward Delay for some fallback cases. Its speed comes from roles and handshakes, not from shortening the timers."
  - text: "RSTP doesn't block ports at all"
    why: "RSTP still discards on Alternate and Backup ports; that's how it keeps the tree loop-free."
```

```quiz
question: "In RSTP, which switch must sync (move its other non-edge Designated ports to Discarding) before sending an Agreement?"
choices:
  - text: "The switch that accepts the Proposal as its new Root Port, the one further from the root"
    correct: true
    why: "It's about to open a new path toward the root, so it first makes sure nothing below it can close a loop through that path, then agrees."
  - text: "The root bridge"
    why: "The root never has a Root Port and never sends Agreements for one. It's the switches below it that sync as the tree rebuilds."
  - text: "Every switch in the network at once"
    why: "Sync is hop by hop: each switch syncs its own ports, then sends Proposals one level further down. That's why it ripples outward."
```

## Edge ports and spanning tree guards

Even with RSTP, access ports facing PCs and links facing other teams' switches create operational
and security risks. Four features close those gaps:

```play
zoom: next
say: >-
  Even with RSTP, access ports facing PCs, and links facing other teams' switches, bring operational and
  security risks. Four features close those gaps. An edge port, also called PortFast, goes on access ports
  facing single hosts. A PC can't form a loop, yet classic STP would hold its port for 30 seconds, long
  enough to break the Dynamic Host Configuration Protocol, DHCP. An edge port moves straight to Forwarding on
  link-up, and never generates Topology Change messages, but it reverts to normal STP if a BPDU arrives. BPDU
  guard goes on every edge or access port. If someone plugs a rogue switch or a loop into a desk port, the
  port is disabled, err-disabled, on the first BPDU, and stays down until an admin or a recovery timer
  restores it. Root guard goes on switch-to-switch ports facing downstream or lab switches. If one of them
  sends a superior BPDU, say with priority 0, to hijack the Root Bridge role, the port is blocked as
  root-inconsistent, and it recovers by itself once the superior BPDUs stop. Loop guard goes on Root and
  Alternate fiber uplinks. If a one-way fiber failure stops BPDUs arriving, the blocked port would wrongly
  move to Forwarding after Max Age, or 6 seconds in RSTP, and create a loop. Loop guard keeps it blocked,
  loop-inconsistent, until BPDUs return.
mark: [(none), [Feature, Where to apply, Problem it solves, What happens when triggered], Edge port (PortFast), ~, ~, BPDU guard, ~, Root guard, ~, Loop guard, ~, ~]
```

| Feature | Where to apply | Problem it solves | What happens when triggered |
|---|---|---|---|
| **Edge port (PortFast)** | Access ports facing single hosts | A PC can't form a loop, yet classic STP delays it 30 s and link flaps trigger Topology Change messages | Moves straight to Forwarding on link-up and never generates Topology Change messages; an RSTP edge port loses its edge status if a BPDU arrives |
| **BPDU guard** | Every edge / access port | Someone plugs a rogue switch or loop into a desk port | Immediately disables (**err-disabled**) the port on receiving any BPDU; stays down until an admin (or recovery timer) restores it |
| **Root guard** | Switch-to-switch ports facing downstream or lab switches | A downstream switch sends a superior BPDU (e.g. priority 0) and hijacks the Root Bridge role | Blocks the port (**root-inconsistent**); automatically recovers once superior BPDUs stop |
| **Loop guard** | Non-designated (Root and Alternate) fiber uplinks | A unidirectional fiber failure stops BPDUs from arriving; after Max Age / 6 s, the blocked port wrongly transitions to Forwarding and creates a loop | Keeps the port blocked (**loop-inconsistent**) instead of forwarding when BPDUs vanish; recovers when BPDUs return |

Here are BPDU guard and root guard side by side on one access switch.

```play
show: next
say: >-
  Here are BPDU guard and root guard on one access switch, sw2, under the root, sw1. pc1's desk port is an
  edge port with BPDU guard, and the port facing the lab switch has root guard. Someone plugs a small switch
  in at the desk, and it starts sending BPDUs into the edge port. A desk port should never hear a BPDU, so
  BPDU guard shuts the port at once: err-disabled. The lab switch runs spanning tree legitimately, so its
  ordinary BPDUs are fine. Then someone sets its priority to 0, and its BPDUs claim to be a better root than
  sw1. Root guard ignores the superior BPDU and blocks the port, root-inconsistent, so the root stays sw1.
  Unlike BPDU guard, it recovers by itself once the superior BPDUs stop.
card: [0, ~, 1, ~, 2, ~, 3, ~]
mark: [[sw2, "root · 4096"], ["edge · BPDU guard", "desig · root guard"], desk port, err-disabled, lab switch, ~, root-inconsistent, ~]
```

```show
title: BPDU guard on a desk port, root guard on a lab-switch port
text: sw2 is an access switch under the root, sw1. pc1's port is an edge port with BPDU guard; the port facing lab has root guard.
simplifies: Slowed down. Recovery from err-disabled (by an administrator or a timer) is not shown.
stage:
  nodes:
    sw1: {at: [230, 30], kind: switch, label: root · 4096}
    sw2: {at: [230, 160], kind: switch}
    pc1: {at: [40, 260], kind: host, label: desk port}
    lab: {at: [420, 260], kind: switch, label: lab switch}
  links: [sw1-sw2, sw2-pc1, sw2-lab]
start:
  ports:
    sw2:pc1: {text: "edge · BPDU guard", tone: ok}
    sw2:lab: {text: "desig · root guard", tone: ok}
simulate:
  - caption: Someone plugs a small switch in at the desk, and it starts sending BPDUs into sw2's edge port. A desk port should never hear a BPDU, so BPDU guard shuts the port at once, err-disabled.
    send: [{from: pc1, to: sw2, label: BPDU, color: "#c92a2a", drop: "BPDU guard"}]
    links: {sw2:pc1: down}
    ports: {sw2:pc1: {text: err-disabled, tone: bad}}
  - caption: The lab switch runs spanning tree legitimately, so its ordinary BPDUs are fine. Then someone sets its priority to 0, and its BPDUs claim to be a better root than sw1.
    send:
      - {from: lab, to: sw2, label: "BPDU · root lab", color: "#1c7ed6"}
      - {from: lab, to: sw2, label: "BPDU · priority 0", color: "#c92a2a", at: 1.2, drop: "root guard"}
  - caption: Root guard ignores the superior BPDU and blocks the port, root-inconsistent, so the root stays sw1. Unlike BPDU guard it recovers by itself once the superior BPDUs stop.
    links: {sw2:lab: blocked}
    ports: {sw2:lab: {text: root-inconsistent, tone: bad}}
```

```quiz
question: "Why does the port facing the lab switch get root guard and not BPDU guard?"
choices:
  - text: "The lab switch legitimately sends BPDUs; root guard allows them and only blocks the port if it claims to be root"
    correct: true
    why: "BPDU guard would shut the port on the first ordinary BPDU. Root guard lets the lab switch take part in spanning tree but never take over the root role."
  - text: "BPDU guard only works on ports with a PC"
    why: "BPDU guard works on any port. It's simply the wrong tool where BPDUs are expected, because it would shut the port at once."
  - text: "Root guard also stops loops inside the lab"
    why: "Root guard protects the root role. Loops inside the lab are the lab switch's own spanning tree's job."
```

```quiz
question: "A fiber uplink's receive side fails, so sw3 stops hearing BPDUs on its Alternate port while the link still looks up. What does loop guard do?"
choices:
  - text: "Keeps the port blocked (loop-inconsistent) instead of letting it become Designated and forward"
    correct: true
    why: "Missing BPDUs on a non-designated port might mean a one-way failure, not a vanished neighbor. Forwarding would then create a loop, so loop guard holds the port blocked until BPDUs return."
  - text: "Shuts the port down as err-disabled, like BPDU guard"
    why: "Loop guard doesn't disable the port. It keeps it in a blocked state and recovers by itself when BPDUs arrive again."
  - text: "Moves the port to Forwarding faster, to restore service"
    why: "That's exactly the dangerous behavior loop guard prevents. Without it, the port would forward after the BPDU timed out and close a loop."
```

### Per-VLAN vs Multiple Spanning Tree (a quick map)

Classic 802.1D and 802.1w build **one tree for all VLANs**, which means a blocked link carries no
VLANs at all. Cisco's proprietary **Per-VLAN Spanning Tree (PVST+)** runs a separate
spanning tree per VLAN. Odd VLANs can then use one uplink and even VLANs another, at the cost of CPU
cycles and BPDU bandwidth for every VLAN ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24248-147.html)).

The IEEE standard **MSTP (IEEE 802.1Q §13)** is the middle ground.
It maps hundreds of VLANs onto a small number of spanning tree instances (for example two instances
for two uplinks).

```play
zoom: next
say: >-
  Now, a quick map of spanning trees and VLANs. Classic 802.1D and 802.1w build one tree for all VLANs, so a
  blocked link carries no VLANs at all. Cisco's Per-VLAN Spanning Tree, PVST, and Rapid PVST plus, run a
  separate spanning tree for every VLAN. Odd VLANs can then use one uplink and even VLANs another, at the
  cost of CPU and BPDU chatter for every VLAN. The standard Multiple Spanning Tree Protocol, MSTP, is the
  middle ground. It maps hundreds of VLANs onto a small number of spanning tree instances, for example two
  instances for two uplinks.
mark: [(none), [802.1D and 802.1w, one tree for all VLANs], [PVST / Rapid-PVST+, a separate spanning tree per VLAN], ~, [MSTP, hundreds of VLANs mapped onto a small number of instances], ~]
```

| Protocol | Spanning trees |
|---|---|
| 802.1D and 802.1w | one tree for all VLANs |
| PVST / Rapid-PVST+ | a separate spanning tree per VLAN |
| MSTP | hundreds of VLANs mapped onto a small number of instances |

One tree per group of VLANs is the idea behind MSTP. Different VLANs can then take
different paths.

An MST **region** is a group of switches that agree on three things: a configuration name, a
revision number and the table that maps each VLAN to an instance. A BPDU doesn't carry the whole
table, only a digest of it ([Cisco](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24248-147.html)), so two switches whose tables differ by a single VLAN see different
digests and end up in different regions.

Inside a region, **instance 0** (the Internal Spanning Tree, IST) always runs. Each further instance
(a Multiple Spanning Tree Instance, MSTI) gets its own root and its own port roles. Every VLAN follows
the tree of the instance it is mapped to.

The instances don't send BPDUs of their own. Each switch
sends one BPDU per port, carrying the IST's information plus one short record per instance.

At the
edge of a region only the IST's information goes out. So a switch outside sees the whole region as
one big bridge, and a port there forwards or blocks every VLAN together.

```play
show: next
say: >-
  Here's MSTP on three switches. Instance 1 carries VLAN 10, and instance 2 carries VLAN 20. sw1 is the root
  of instance 1, and of instance 0, the Internal Spanning Tree, which always runs inside a region. sw2 is the
  root of instance 2. An MST region is a group of switches that agree on three things: a configuration name,
  a revision number, and the table that maps each VLAN to an instance. Each switch sends one BPDU per port,
  carrying instance 0's information, the region's name and revision, a digest of the VLAN map, and one short
  record per instance. sw3's name, revision and digest match, so all three switches are one region. In
  instance 1, sw1 is root. sw3's port to sw1 is its Root Port, and its port to sw2 is Alternate, discarding
  for instance 1 only. Instance 2 is a separate tree, with sw2 as root, so there it's the other way round.
  Each VLAN follows the tree of its own instance. VLAN 10 goes up to sw1, VLAN 20 goes up to sw2, and both
  uplinks carry traffic. Now someone adds VLAN 30 to instance 1 on sw3 only. A BPDU carries only a digest of
  the table, so sw3's digest no longer matches, and sw3 is now a region of its own. Both its uplinks become
  region boundaries. At the edge of a region only instance 0's information goes out, so sw3 sees sw1 and
  sw2 as one big bridge. It keeps one path to it, the port to sw1, the root of instance 0, and blocks the
  port to sw2 for every VLAN. VLAN 20 now crowds onto the sw1 uplink.
card: [0, ~, ~, ~, ~, 1, ~, 2, ~, 3, 4, ~, 5, ~, ~, 6, ~, ~]
mark: [(none), ["10", "20"], "root of 1", "root of 2", (none), ~, sw3, sw1, ["1 root", "1 alt"], ["1 root · 2 alt", "1 alt · 2 root"], (none), [pc10, pc20], sw3, boundary, ~, [sw1, sw2], "alt · all", pc20]
```

```show
title: Two MST instances share the uplinks until one map differs
text: sw1 is the root of instance 1 (VLAN 10) and of instance 0; sw2 is the root of instance 2 (VLAN 20). Watch sw3's two uplinks.
video_text: sw1 is root of instances 1 and 0; sw2 is root of instance 2.
simplifies: Slowed down, three switches; the BPDU's per-instance records are shown as one line, and the timers and the proposal/agreement handshake are left out.
stage:
  nodes:
    sw1: {at: [80, 40], kind: switch, label: "root of 1"}
    sw2: {at: [420, 40], kind: switch, label: "root of 2"}
    sw3: {at: [250, 200], kind: switch}
    pc10: {at: [90, 300], kind: host, label: VLAN 10}
    pc20: {at: [410, 300], kind: host, label: VLAN 20}
  links: [sw1-sw2, sw2-sw3, sw3-sw1, sw3-pc10, sw3-pc20]
tables:
  "VLAN map (every switch)":
    columns: [VLAN, instance]
    rows: [["10", "1"], ["20", "2"]]
  "sw3: uplinks":
    columns: [port, instance 1, instance 2]
    rows:
      - [to sw1, "?", "?"]
      - [to sw2, "?", "?"]
simulate:
  - caption: sw1 sends sw3 one BPDU. Besides the instance 0 information it names the region and carries a digest of its VLAN map, plus one record per instance. sw3's name, revision and digest match, so all three switches are one region.
    send:
      - from: sw1
        to: sw3
        label: MSTP BPDU
        color: "#1c7ed6"
        pdu: {proto: MSTP BPDU, Region name: campus, Revision: 1, VLAN map: digest (matches), Records: "MSTI 1, MSTI 2"}
        tag: [Region name, Revision, Records]
      - {from: sw2, to: sw3, label: MSTP BPDU, color: "#1c7ed6", at: 0.4}
  - caption: In instance 1, sw1 has the lowest priority and is the root. sw3's port to sw1 becomes its Root Port; its port to sw2 is Alternate and discards for instance 1, because sw2's port on that link is Designated.
    ports: {sw3:sw1: {text: "1 root", tone: ok}, sw3:sw2: {text: "1 alt", tone: warn}}
    tables: {"sw3: uplinks": {set: [[to sw1, root · fwd, "?"], [to sw2, alt · discard, "?"]]}}
  - caption: Instance 2 is a separate tree. sw2 has the lowest priority there, so sw3's port to sw2 is the Root Port, and the port to sw1 discards, for instance 2 only.
    ports: {sw3:sw1: {text: "1 root · 2 alt", tone: info}, sw3:sw2: {text: "1 alt · 2 root", tone: info}}
    tables: {"sw3: uplinks": {set: [[to sw1, root · fwd, alt · discard], [to sw2, alt · discard, root · fwd]]}}
  - caption: Each VLAN follows its own instance. pc10's frames in VLAN 10 go up to sw1, pc20's frames in VLAN 20 go up to sw2, so both uplinks carry traffic and neither sits idle.
    send:
      - {path: [pc10, sw3, sw1], label: VLAN 10, color: "#e8590c"}
      - {path: [pc20, sw3, sw2], label: VLAN 20, color: "#e8590c", at: 0.3}
  - caption: Someone adds VLAN 30 to instance 1 on sw3 only. Its digest no longer matches sw1's and sw2's, so sw3 is now a region of its own, and both uplinks become region boundaries.
    send: [{from: sw1, to: sw3, label: "BPDU · digest differs", color: "#c92a2a"}]
    tables: {"VLAN map (every switch)": {set: [["30", "1 on sw3 only"]]}}
    ports: {sw3:sw1: {text: boundary, tone: warn}, sw3:sw2: {text: boundary, tone: warn}}
  - caption: Across a boundary only instance 0 runs, and sw1 and sw2 look like one bridge to sw3. sw3 keeps one path to it, the port to sw1, the root of instance 0, and blocks the port to sw2 for every VLAN. VLAN 20 now crowds onto the sw1 uplink.
    links: {sw3:sw2: blocked}
    ports: {sw3:sw1: {text: "root · all", tone: ok}, sw3:sw2: {text: "alt · all", tone: bad}}
    tables: {"sw3: uplinks": {set: [[to sw1, root · fwd, root · fwd], [to sw2, alt · discard, alt · discard]]}}
    send: [{path: [pc20, sw3, sw1], label: VLAN 20, color: "#e8590c", at: 0.4}]
```

```quiz
question: "sw3 has the same region name and revision as its neighbors, but one more VLAN in its VLAN map. What happens?"
choices:
  - text: "Its digest differs, so it forms a region of its own and its uplinks become region boundaries"
    correct: true
    why: "The BPDU carries only a digest of the VLAN map. Any difference in the map changes the digest, and switches that disagree on name, revision or map are in different regions."
  - text: "Nothing: only the region name has to match"
    why: "All three have to match: the name, the revision number and the VLAN-to-instance map."
  - text: "sw3 sends one BPDU per instance to repair the mismatch"
    why: "MSTP never sends a BPDU per instance. Each switch sends one BPDU per port with a record per instance, and none of those records cross a region boundary."
```

## Seen in a running lab

In `switching-spanning-tree-root`, three Linux bridges run classic 802.1D spanning tree in a
triangle, like the worked example. Before any priority is changed, the root is whichever bridge has
the lowest MAC address. `brctl showstp` on each switch shows the election's result: the designated
root, this bridge's own ID, the root path cost and each port's state.

The links are sw1 `eth1` to sw2 `eth1`, sw1 `eth2` to sw3 `eth1`, and sw2 `eth2` to sw3 `eth2`; each
switch's `eth3` (where it has one) goes to a PC. Captured 30 seconds after the start, trimmed to the
election's lines:

```play
zoom: next
say: >-
  In the spanning tree root lab, three Linux bridges run classic 802.1D spanning tree in a triangle, like the
  worked example. Before any priority is changed, the root is whichever bridge has the lowest MAC address.
  The command brctl showstp on each switch shows the election's result, captured 30 seconds after the start.
  Here is sw3. A bridge ID is the priority in hex, here 8000, which is the default 32768, followed by the MAC
  address. All three switches share the default priority, so the MAC decides. sw3's MAC, ending zero B zero
  one, is the lowest, so sw3 names itself as the designated root. It reports root port 0 and path cost 0,
  because it is the root.
mark: [(none), ~, sw3# brctl showstp br0, ~, bridge id, (none), designated root, [root port, path cost]]
```

```text
sw3# brctl showstp br0
br0
 bridge id		8000.020000000b01
 designated root	8000.020000000b01
 root port		   0			path cost		   0
...
eth1 (1)
 port id		8001			state		     forwarding
 designated bridge	8000.020000000b01	...
eth2 (2)
 port id		8002			state		     forwarding
 designated bridge	8000.020000000b01	...
```

```play
zoom: next
say: >-
  Here is sw2. It names the same designated root, and reaches it directly over its eth2: root port 2, root
  path cost 2. On the sw1 to sw2 link both switches offer the same cost 2 to the root, so the lower bridge ID
  wins. sw2, ending zero B zero two, is the designated bridge there.
mark: [(none), [designated root, root port, path cost], (none), 8000.020000000b02]
```

```text
sw2# brctl showstp br0
br0
 bridge id		8000.020000000b02
 designated root	8000.020000000b01
 root port		   2			path cost		   2
...
eth1 (1)
 port id		8001			state		     forwarding
 designated bridge	8000.020000000b02	...
eth2 (2)
 port id		8002			state		     forwarding
 designated bridge	8000.020000000b01	...
```

```play
zoom: next
say: >-
  And here is sw1. It also reaches the root over its eth2, root port 2, root path cost 2. Its eth1 lists sw2
  as its designated bridge, and is blocking. Compare the three outputs with the four tie-break steps: every
  switch reports the same designated root, the root reports a path cost of 0, and exactly one port in the
  triangle is blocking.
mark: [(none), [root port, path cost], [8000.020000000b02, blocking], [designated root, blocking]]
```

```text
sw1# brctl showstp br0
br0
 bridge id		8000.020000000b03
 designated root	8000.020000000b01
 root port		   2			path cost		   2
...
eth1 (1)
 port id		8001			state		       blocking
 designated bridge	8000.020000000b02	...
eth2 (2)
 port id		8002			state		     forwarding
 designated bridge	8000.020000000b01	...
```

A bridge ID is the priority in hex (`8000` = 32768, the default) followed by the MAC address. All
three switches share the default priority, so the MAC decides. sw3's `02:00:00:00:0b:01` is the
lowest, and every switch names `8000.020000000b01` as the designated root. sw3 reports root port 0
and path cost 0 because it is the root.

sw1 and sw2 each reach it directly over their `eth2`: root port 2, root path cost 2. That is one
link, and every port in this lab has a path cost of 2, as the full per-port lines show.

On the
sw1–sw2 link both offer the same cost 2 to the root, so the lower bridge ID wins. sw2 (`...0b02`)
is the designated bridge there. That is why sw1's `eth1` lists sw2 as its designated bridge and is
`blocking`.

Compare the three outputs with the four tie-break steps: every switch reports the same designated
root, the root reports a path cost of 0, and exactly one port in the triangle is blocking.

## Summary

- An Ethernet frame has no hop counter, so a loop copies a broadcast without end and makes MAC tables flap. That stops the LAN within moments.
- Spanning tree keeps spare cables plugged in but blocks enough ports to leave one loop-free tree. If an active link fails, a blocked port takes over.
- Switches exchange BPDUs and compare them in a fixed order: lowest Root Bridge ID, lowest Root Path Cost, lowest Sender Bridge ID, lowest Sender Port ID.
- One switch becomes the root, every other switch has one Root Port, every link has one Designated Port, and every port left over is blocked.
- With equal priorities the lowest MAC address wins the election, so set the priority of the switch you want as root.
- Classic STP waits for timers: about 30 seconds after a direct link failure and about 50 after an indirect one.
- RSTP keeps the same election but replaces the timers with ready backup roles and a Proposal and Agreement handshake. It declares a neighbor dead after 3 missed BPDUs.
- Edge ports skip the wait. BPDU guard, root guard and loop guard each protect the tree from one specific mistake or attack.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Broadcast storm | copies of a broadcast circling a loop until they saturate every link | Why a Layer 2 loop melts a LAN |
| Bridge Protocol Data Unit (BPDU) | the small control frame switches exchange to build the tree | The spanning tree algorithm |
| Bridge ID | a switch's priority followed by its MAC address; lower wins | Inside a Configuration BPDU |
| Root Path Cost | the total cost of the links back to the root bridge | Inside a Configuration BPDU |
| Root Bridge | the switch with the lowest Bridge ID | Four steps to a loop-free tree |
| Root Port | a switch's one port with the lowest cost to the root | Four steps to a loop-free tree |
| Designated Port | the one port on each link that sends BPDUs onto it | Four steps to a loop-free tree |
| Forward Delay | the time spent in Listening and again in Learning, 15 seconds by default | Classic 802.1D states and why failover takes 30–50 seconds |
| Alternate port | a blocked port that is a ready backup path to the root through another switch | Simplified states and explicit backup roles |
| Sync | putting all other non-edge designated ports into Discarding before agreeing to a proposal | Proposal and Agreement (sync) |
| Edge port (PortFast) | a port that faces a single host and forwards at once | Edge ports and spanning tree guards |
| MST region | switches that agree on a name, a revision number and a VLAN-to-instance table | Per-VLAN vs Multiple Spanning Tree (a quick map) |

## Check your understanding

1. Three switches are wired in a triangle with all default priorities (32768). Their base MAC
   addresses are `sw1: ...0b:03`, `sw2: ...0b:02`, `sw3: ...0b:01`. Which switch becomes the Root
   Bridge, and why is that usually undesirable?

   <details class="deeper"><summary>Answer</summary>

   `sw3` wins because the priorities tie at 32768 and `...0b:01` is the lowest MAC address. That is
   undesirable because the lowest MAC says nothing about which switch belongs at the core, so
   traffic may take suboptimal paths.

   </details>

2. On a link between two non-root switches, both switches advertise Root Path Cost 4. How does STP
   decide which end is the Designated Port and which end blocks?

   <details class="deeper"><summary>Answer</summary>

   The tie-breaker after Root Path Cost is the **Sender Bridge ID** (priority + MAC). The switch
   with the lower Bridge ID becomes the Designated Port (forwarding), and the other switch's port
   blocks.

   </details>

3. Why does RSTP require a switch to *sync* (block its other non-edge designated ports) before
   sending an Agreement BPDU?

   <details class="deeper"><summary>Answer</summary>

   Syncing guarantees that immediately unblocking the new Root Port cannot close a loop through any
   downstream switch. Once the downstream ports are safely in Discarding, the Agreement lets the
   upstream link forward at once, and the sync then negotiates downstream hop by hop.

   </details>

4. You have a port connecting to an Engineering lab switch that legitimately runs STP, and a port
   connecting to a receptionist's PC. Which guard belongs on each port, and why?

   <details class="deeper"><summary>Answer</summary>

   Put **Root guard** on the lab switch port. It allows normal BPDUs, so the lab switch can
   participate in STP, but blocks the port if the lab switch ever claims to be the root. Put **Edge
   port + BPDU guard** on the receptionist's PC port. A PC should never send BPDUs, so any BPDU means
   an unauthorized switch was plugged in, and the port should shut immediately.

   </details>

## Where you'll see this

- `switching-spanning-tree-root`: watching a simulated broadcast storm, reading live BPDUs, and
  setting bridge priorities to elect a core root and backup root.
- `switching-spanning-tree-costs`: adjusting port path cost, pulling a cable to measure classic
  30-second STP failover, and stepping through an RSTP proposal/agreement failover simulation.
- `switching-spanning-tree-guards`: testing BPDU guard against a rogue bridge and root guard
  against a priority-0 lab switch.

## Reference

- Radia Perlman, ["An Algorithm for Distributed Computation of a Spanning Tree in an Extended LAN"](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf), ACM SIGCOMM Computer Communication Review 1985 (Digital Equipment Corporation): transparent bridges that listen promiscuously, forward and learn station locations; their loop-free assumption, no backup paths, a network brought down by a cable in the wrong place; the self-configuring algorithm needing only each bridge's ID, memory independent of network size, stations unaware of bridges (Introduction, Goals) (The spanning tree algorithm; Introduction)
- [IEEE 802.1 working group, 802.1Q clause 14 BPDU encoding (aq-seaman-merged-bpdu-encoding-0509), §14.2.7, §14.3](https://www.ieee802.org/1/files/public/docs2009/aq-seaman-merged-bpdu-encoding-0509.pdf): Port Identifier 4 + 12 bits; BPDU types `0x00`, `0x80`, `0x02`; §14.4: which octets hold which field (BPDU fields)
- [IEEE 802.1 working group, 802.1Q clause 13 text (aq-seaman-merged-spanning-tree-protocols-1108), Table 13-5](https://grouper.ieee.org/groups/802/1/files/public/docs2008/aq-seaman-merged-spanning-tree-protocols-1108.pdf): Migrate Time 3 s; shared-media and edge-port behavior; edge ports cause no topology change (Going deeper: RSTP falls back)
- [Linux kernel `net/bridge/br_stp.c` and `br_stp_bpdu.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_stp.c): the 4-byte TCN sent every hello time, topology change held for max age + forward delay (Going deeper: topology change)
- [Cisco, Understand the Multiple Spanning Tree Protocol (802.1s)](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24248-147.html): region = name, revision and VLAN-to-instance map, only a digest of the map in the BPDU; one BPDU per port with one M-record per MSTI; IST is instance 0; only IST BPDUs at a region boundary, where the region looks like one bridge and a boundary port blocks or forwards all VLANs (Per-VLAN vs Multiple Spanning Tree)
- [Linux kernel: Ethernet bridging, user space STP helper](https://docs.kernel.org/networking/bridge.html): the user-space bridge-stp helper that decides between user-mode and kernel STP (Going deeper: RSTP falls back)
- [RFC 7348 §3.1](https://www.rfc-editor.org/rfc/rfc7348.html#section-3.1): current Layer 2 networks use 802.1D STP; operators paying for links they cannot use; avoiding STP with Layer 3 within and between racks (Introduction)
- [IEEE 802.1w project page](https://www.ieee802.org/1/pages/802.1w.html): a supplement to IEEE Std 802.1D-1998 for rapid reconfiguration, incorporated into 802.1D-2004 (Introduction)
- [IEEE 802.1s project page](https://www.ieee802.org/1/pages/802.1s.html): a supplement to 802.1Q adding multiple spanning trees, so VLANs can take different paths (Introduction)
- IEEE SA catalog pages for [802.1D-1990](https://standards.ieee.org/ieee/802.1D/1028/) (approved May 1990, published March 1991, superseded by 802.1D-1998) and [802.1D-2004](https://standards.ieee.org/ieee/802.1D/3387/) (approved February 2004, superseded by 802.1Q-2014): the editions of 802.1D (Introduction)
- [Linux kernel bridge documentation](https://docs.kernel.org/networking/bridge.html): 802.1D-2004 incorporated RSTP, 802.1D functionality moved into 802.1Q by 2014, 802.1D withdrawn in 2022 (Introduction); [net/bridge/br_input.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_input.c): the Bridge Group Address is not forwarded when STP is on; [mstpd](https://github.com/mstpd/mstpd): user-space daemon that can replace the in-kernel STP (Going deeper: RSTP falls back)
- Cisco, [Understand and Tune Spanning Tree Protocol Timers](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/19120-122.html): default timers; Listening and Learning each last the Forward Delay (Classic 802.1D states)
- Cisco, [Understanding Rapid Spanning Tree Protocol](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/24062-146.html): 802.1D states, topology change handling, edge ports, three missed BPDUs, proposal and agreement, "30 seconds of disruption" (Classic 802.1D states; RSTP)
- Cisco, [Understand and Configure Backbone Fast on Catalyst Switches](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/12014-18.pdf): an indirect link failure takes max_age plus twice the forward delay, 50 seconds with default parameters (Classic 802.1D states)
- Cisco, [Spanning Tree Protocol problems and related design considerations](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10556-16.html): a network without STP "can melt down in a fraction of a second"; CPU overload can stop BPDUs (Why a Layer 2 loop melts a LAN)
- Cisco, [Spanning Tree PortFast BPDU Guard Enhancement](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10586-65.html): BPDU guard err-disables the port, recovery timeout off by default and 300 s when enabled; [Root guard](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10588-74.html): root-inconsistent state, automatic recovery; [Loop guard](https://www.cisco.com/c/en/us/support/docs/lan-switching/spanning-tree-protocol/10596-84.html): loop-inconsistent state at max_age, automatic recovery (guards table)
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): the IP TTL is 8 bits and routers decrement it (Why a Layer 2 loop melts a LAN)


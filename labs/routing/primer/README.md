# Routing basics

## Introduction

**What routing is.** In the basics module a host sent anything far to its gateway, and the gateway
"did the rest". This module is the rest. A router takes each packet, looks up where it's going, and
passes it one hop closer. The problem it solves is old and simple: one network can deliver only
inside itself. To reach a host on another network, something in between has to pick a way across,
and then the next thing in between has to pick again.

**Where it came from.** In May 1974, Vinton Cerf, then at Stanford University, and Robert Kahn, at
the Advanced Research Projects Agency, published "A Protocol for Packet Network Intercommunication",
a design for joining separate packet networks through gateways. It made routing the gateway's job,
and the gateway became today's router. The first Part, "One hop at a time", tells how their rule
works, because the rest of the module builds on it. Two decades later, Request for Comments (RFC) 1812, "Requirements
for IP Version 4 Routers" (June 1995), wrote down what every router must do to each packet, and the
module's labs keep pointing back at it.

**Where it's used today.** Every device that speaks the Internet Protocol (IP) keeps a routing
table, even a laptop with only a default route. On Linux the kernel keeps its forwarding table as a
level-compressed trie, `fib_trie` (Linux kernel documentation). Routers that carry the whole
Internet's table hold about 1.09 million IPv4 prefixes (the Classless Inter-Domain Routing (CIDR) Report, December 2026). In large
data centers, designs that route IP all the way down to each rack's switch have become more
attractive as server counts pass tens of thousands (RFC 7938 §4.3). And one router can hold
several tables, one per tenant: the Linux kernel's Virtual Routing and Forwarding (VRF) support names
that "multi-tenancy problem" as its use case.

**Where this lesson fits.** This is the first lesson of the routing module. You'll build the lookup
by hand in `routing-static`, watch it fail over in `routing-bfd`, run it for IPv6 in
`routing-ipv6-nd` and `routing-ipv6-mtu`, and bend it with tunnels and policy in `routing-tunnels`
and `routing-pbr`. This lesson gives you the ideas and the words first, with no commands. Four
reading lessons go deeper before each group of labs, starting with
`routing-reading-forwarding-and-liveness`.

## Before you start

This lesson continues from the basics module. You should already know:

- what an IPv4 address and a prefix are, and how the mask or prefix length marks the network part;
- what a default gateway is, and when a host sends a packet to it;
- how the Address Resolution Protocol (ARP) finds the MAC address behind an IP address;
- what a switch does with an Ethernet frame.

## One hop at a time

The basics module told how gateways began, in a 1974 paper by Vinton Cerf and Robert Kahn on joining
separate packet networks. The same paper also said how a gateway should choose where each packet
goes, and that rule is still the heart of routing. Routing, they wrote, is the gateway's responsibility. So every
packet carries its destination address in a standard format that every gateway
can read ([Cerf and Kahn 1974](https://www.cs.princeton.edu/courses/archive/fall06/cos561/papers/cerf74.pdf)).

```play
zoom: next
say: >-
  The basics module told how gateways began. In 1974, Vinton Cerf, of Stanford University, and Robert Kahn, of
  the Advanced Research Projects Agency, published a design for joining separate packet networks. The same
  paper also said how a gateway should choose where each packet goes, and that rule is still the heart of
  routing. Routing, they wrote, is the gateway's responsibility. So every packet
  carries its destination address in one standard format, that every gateway can read.
mark: [(none), "Cerf and Kahn, 1974", "Cerf and Kahn, 1974", "routing: the gateway's responsibility", "every packet: its destination in one standard format"]
```

```mermaid
flowchart LR
  P["Cerf and Kahn, 1974"] --> R["routing: the gateway's responsibility"]
  R --> F["every packet: its destination in one standard format"]
```

The paper's example has three networks, A, B and C, joined by gateways M and N. A gateway reads
only the network part of the destination address. The paper gave that part 8 bits, room for 256
networks, a size the authors thought sufficient for the foreseeable future.

```play
show: next
say: >-
  The paper's example has three networks, A, B and C, joined by gateways M and N. Host X, on network A, wants
  to reach host Y, on network C, but on its own, network A can only deliver inside network A. With gateways,
  the packet carries its destination address in one standard format. Gateway M reads only the network part,
  sees that network C isn't attached to it, and picks the next gateway, N. Gateway N has network C attached, so it delivers the
  packet to host Y. The paper gave the network part 8 bits, room for 256 networks, which the authors judged
  enough for the foreseeable future.
card: [{still: 0}, 0, 1, ~, 2, 3]
mark: [[gateway M, gateway N, network A, network B, network C], [host X, host Y], (none), [gateway M, "net C: not here, next gateway N"], [gateway N, host Y, "net C: attached, deliver"], "8 bits: 256 networks"]
```

```show
title: Three networks and two gateways, as in 1974
text: Host X on network A sends to host Y on network C, through gateways M and N.
simplifies: The layout of the paper's Figure 2, one host per network. The paper's gateway also reformatted packets for each network, counted traffic for accounting and could fragment; that is left out.
stage:
  nodes:
    x: {at: [40, 60], kind: host, label: host X}
    m: {at: [260, 220], label: gateway M}
    n: {at: [480, 60], label: gateway N}
    y: {at: [700, 220], kind: host, label: host Y}
  links: [{x-m: network A}, {m-n: network B}, {n-y: network C}]
simulate:
  - caption: Without a gateway, network A can deliver only inside network A. Host Y, on network C, is out of reach.
    send: [{from: x, to: m, label: "to host Y", color: "#c92a2a", drop: "no way across"}]
  - caption: With gateways, the packet carries its destination in one standard format. M reads only the network part. Network C is not attached to M, so M picks the next gateway, N.
    send: [{path: [x, m, n], label: "dst: net C, host Y", color: "#e8590c"}]
    ports: {m:n: {text: "net C: not here, next gateway N", tone: warn}}
  - caption: N has network C attached, so it delivers the packet to host Y.
    send: [{from: n, to: y, label: "dst: net C, host Y", color: "#2b8a3e"}]
    ports: {n:y: {text: "net C: attached, deliver", tone: ok}, x:m: {text: "8 bits: 256 networks", tone: muted}}
  - caption: In the end, the gateway became the router, and its rule became the next-hop rule every router follows. The paper gave the network part 8 bits, room for 256 networks.
```

The decision still shapes every router: **a router looks at the destination's network, not the
whole path. If that network is attached, it delivers the packet; if not, it hands it to the next
gateway, and the next one decides again.** That is the next hop, and the rest of this Part is that
rule.

```play
zoom: next
say: >-
  The decision still shapes every router. A router looks at the destination's network, not the whole path. If
  that network is attached, it delivers the packet. If not, it hands the packet to the next gateway, and the
  next one decides again. That is the next hop, and the rest of this Part is that rule.
mark: [(none), "a router reads the destination's network", "attached: deliver", "not attached: hand to the next gateway", ["a router reads the destination's network", "attached: deliver", "not attached: hand to the next gateway"]]
```

```mermaid
flowchart LR
  R["a router reads the destination's network"] --> A["attached: deliver"]
  R --> G["not attached: hand to the next gateway"]
  G -->|"the next one decides again"| R
```

No router knows the whole path. Each one knows only the **next hop**: the neighboring router to
hand a packet to, and the interface that leads there. The next router makes its own decision, and
so on. In the end a router finds the destination on one of its own local area networks (LANs) and
delivers it. It's like
asking for directions in a strange town: each person points you to the next junction, not the
whole way.

At every hop the Internet Protocol (IP) addresses stay the same, from the sender to the destination.
One header field does change on the way: each router lowers the **Time to Live (TTL)** by one, so
a packet caught in a loop dies instead of circling forever. The frame around the packet, though, is rebuilt
for each link. So each router still uses the Address Resolution Protocol (ARP) to find the next
hop's Media Access Control (MAC) address, just as a host does for its gateway.

Watch one packet cross four links. Each router makes its own one-hop decision, and the frame around
the packet is rebuilt on every link.

```play
show: next
say: >-
  No router knows the whole path to a destination. Each one knows only the next hop: the neighboring router
  to hand a packet to, and the interface that leads there. The next router makes its own decision, and so
  on, until one router finds the destination on one of its own local networks, and delivers it. It's like
  asking for directions in a strange town: each person points you to the next junction, not the whole way.
  Here h1, at 10.1.1.10, pings h2, at 10.2.5.9, across four links. h1 sees that 10.2.5.9 is far, so it
  frames the packet to its gateway, r1. r1 looks up 10.2.5.9 in its own table, and the answer is only: next
  hop r2. r1 lowers the Time to Live, or TTL, by one, from 64 to 63, and writes a new frame, from r1 to r2.
  r2 knows nothing of r1's choice. It makes its own lookup, finds next hop r4, and rebuilds the frame again.
  The TTL drops to 62. r4 finds 10.2.5.9 on its own LAN, and delivers it, with a TTL of 61. Look at the IP
  addresses on every link: they never changed, from the sender to the destination. The Ethernet addresses
  changed on every link, because the frame is rebuilt for each one. So each router still uses ARP, the
  Address Resolution Protocol, to find the next hop's MAC address, just as a host does for its gateway. And
  the TTL is why a packet caught in a loop dies, instead of circling forever.
card: [0, ~, ~, ~, ~, 1, 2, ~, 3, ~, ~, 4, ~, ~, ~, ~]
mark: ["(none)", r1, [r2, r3, r4], "(none)", [h1, h2], [h1, r1], [r1, r2], ["64", "63"], r2, [r2, r4], "62",
  [r4, h2], "10.1.1.10 · 10.2.5.9", ["h1 · r1", "r1 · r2", "r2 · r4", "r4 · h2"], [r1, r2, r4],
  ["64", "63", "62", "61"]]
```

```show
title: One packet, one hop at a time
text: h1 pings h2. No router knows the whole path; each knows only its next hop.
simplifies: Four routers and one packet, slowed down. ARP is assumed done; MAC addresses are named after their owners.
stage:
  nodes:
    h1: {at: [40, 60], kind: host, label: 10.1.1.10}
    r1: {at: [40, 300]}
    r2: {at: [260, 180]}
    r3: {at: [260, 420]}
    r4: {at: [480, 300]}
    h2: {at: [480, 60], kind: host, label: 10.2.5.9}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r4-h2]
tables:
  "the packet on each link":
    columns: [link, Ethernet src · dst, IP src · dst, TTL]
    rows: []
simulate:
  - caption: h1 sees 10.2.5.9 is far, so it frames the packet to its gateway, r1.
    send: [{from: h1, to: r1, label: "dst 10.2.5.9", color: "#e8590c"}]
    tables: {"the packet on each link": {set: [["h1 · r1", "h1 · r1", "10.1.1.10 · 10.2.5.9", "64"]]}}
  - caption: r1 looks up 10.2.5.9 in its own table. The answer is only "next hop r2". r1 lowers the TTL and writes a new frame, source r1, destination r2.
    send: [{from: r1, to: r2, label: "dst 10.2.5.9", color: "#e8590c"}]
    tables: {"the packet on each link": {set: [["r1 · r2", "r1 · r2", "10.1.1.10 · 10.2.5.9", "63"]]}}
  - caption: r2 knows nothing of r1's choice. It makes its own lookup, finds next hop r4, and rebuilds the frame again.
    send: [{from: r2, to: r4, label: "dst 10.2.5.9", color: "#e8590c"}]
    tables: {"the packet on each link": {set: [["r2 · r4", "r2 · r4", "10.1.1.10 · 10.2.5.9", "62"]]}}
  - caption: r4 finds 10.2.5.9 on its own LAN, ARPs for h2 if it must, and delivers it. The IP addresses never changed; the Ethernet header changed on every link.
    send: [{from: r4, to: h2, label: "dst 10.2.5.9", color: "#e8590c"}]
    tables: {"the packet on each link": {set: [["r4 · h2", "r4 · h2", "10.1.1.10 · 10.2.5.9", "61"]]}}
```

```quiz
question: "When h1's packet leaves r2, what does r2 know about the rest of the path to h2?"
choices:
  - text: "Only its next hop, r4, and the interface that leads there"
    correct: true
    why: "Each router decides one hop. r4 then makes its own lookup; r2 never needs, or has, the whole path."
  - text: "The full list of routers the packet will cross"
    why: "IP packets carry no route list, and r2's table has one next hop per prefix. The path emerges from many separate decisions."
  - text: "Which way r1 would have sent it"
    why: "Routers don't share their decisions packet by packet. r2 only looks at the destination address and its own table."
```

<details class="deeper"><summary>Going deeper: the five things a router does to every packet</summary>

Forwarding looks simple from outside, but every router runs the same short checklist on each IPv4
packet (RFC 1812 §5.2 and §5.3):

1. **Check the header.** Version must be 4, the header at least 20 bytes, the header checksum
   correct. A bad packet is dropped silently.
2. **Lower the TTL.** The TTL field goes down by 1. If it reaches 0, the router
   drops the packet and sends the source an Internet Control Message Protocol (ICMP) Time
   Exceeded (type 11, code 0). That stops a routing loop from circling a packet forever, and it's
   what `traceroute` uses to find each hop.
3. **Fix the checksum.** The TTL is part of the header, so the header checksum has to change too.
   Routers adjust it arithmetically (RFC 1624) instead of recomputing it over all 20 bytes.
4. **Look up the destination** in the forwarding table: longest match, as the next section shows.
5. **Write a new frame.** Find the next hop's MAC address with ARP, then send the packet with a
   fresh Ethernet header whose source MAC is the router's own egress interface.

If the packet is bigger than the egress link allows and the Don't Fragment (DF) bit is set, step 5
becomes a drop plus an ICMP "Fragmentation Needed" (type 3, code 4) carrying the link's Maximum
Transmission Unit (MTU) (RFC 1191). IPv6 drops two steps: it has no header checksum, and routers never fragment. The reading
lesson `routing-reading-forwarding-and-liveness` walks through each step with a header diagram.

</details>

## The routing table, row by row

Every router keeps a **routing table**: one row per destination prefix, saying where to send
packets for it.

```play
zoom: next
say: >-
  Every router keeps a routing table: one row per destination prefix, saying where to send packets for it.
  Each row names the prefix, the next hop, the interface that leads there, and where the route was learned
  from. The last row, 0.0.0.0/0, is the default route. A packet for 10.2.5.9 matches three rows: the slash
  16, the slash 24, and the default, slash 0, which matches everything. The router picks the longest match,
  the most specific prefix. Here that's the slash 24, so the packet leaves by e1-3.
mark: ["(none)", ["10.1.1.0/24", "(directly connected)", "e1-1", connected], ["0.0.0.0/0", "static (the default route)"],
  ["10.2.0.0/16", "10.0.12.2", "e1-2", static, "10.2.5.0/24", "10.0.13.3", "e1-3", "0.0.0.0/0", "static (the default route)"],
  ["10.2.5.0/24", "10.0.13.3", "e1-3"], ["10.2.5.0/24", "10.0.13.3", "e1-3"]]
```

| Prefix | Next hop | Interface | Learned from |
|---|---|---|---|
| `10.1.1.0/24` | (directly connected) | `e1-1` | connected |
| `10.2.0.0/16` | `10.0.12.2` | `e1-2` | static |
| `10.2.5.0/24` | `10.0.13.3` | `e1-3` | static |
| `0.0.0.0/0` | `10.0.12.2` | `e1-2` | static (the default route) |

A packet for `10.2.5.9` matches three rows: `/16`, `/24` and the default `/0`, which matches
everything. The router picks the **longest match**, the most specific prefix: here the `/24`, so it
leaves by `e1-3`. A postal sorter works the same way: a pigeonhole for one street beats one for the
whole city, and the "everywhere else" tray only catches what nothing else does.

```play
zoom: next
say: >-
  Here is the same decision as a picture. The packet for 10.2.5.9 asks which rows match. Three do: 0.0.0.0/0,
  10.2.0.0/16 and 10.2.5.0/24. The longest wins, so it's sent by e1-3. A postal sorter works the same way: a
  pigeonhole for one street beats one for the whole city, and the everywhere-else tray only catches what
  nothing else does.
mark: ["(none)", ["packet for 10.2.5.9", "which rows match?"], ["0.0.0.0/0", "10.2.0.0/16", "10.2.5.0/24"],
  ["10.2.5.0/24", "longest wins: send by e1-3"], ["10.2.5.0/24", "10.2.0.0/16", "0.0.0.0/0"]]
```

```mermaid
flowchart LR
  P["packet for 10.2.5.9"] --> Q{"which rows match?"}
  Q --> A["0.0.0.0/0"]
  Q --> B["10.2.0.0/16"]
  Q --> C["10.2.5.0/24"]
  C --> W["longest wins: send by e1-3"]
```

Routers keep two copies of this. The **Routing Information Base (RIB)** holds every route the router
knows, from every source. The **Forwarding Information Base (FIB)** holds only the winners, in a
form the hardware can look up millions of times a second. The RIB is the planning office; the FIB
is the signpost at the junction.

Here is r1's table at work on three packets, with the RIB and FIB kept apart.

```play
show: next
say: >-
  Here is r1's table at work on three packets. A packet for 10.2.5.9 matches all three rows, and the slash 24
  is the longest, most specific match, so it leaves toward r3. A packet for 10.2.9.9 matches the slash 16
  and the default, but not the slash 24. The slash 16 is longer, so it goes toward r2. A packet for 8.8.8.8
  matches only 0.0.0.0/0: the default catches whatever nothing else does.
card: [0, 1, 2, ~, 3]
mark: [r1, ["10.2.5.0/24", r3], ["10.2.0.0/16", "0.0.0.0/0"], ["10.2.0.0/16", r2], "0.0.0.0/0"]
```

```show
title: Longest match, RIB and FIB on r1
text: r1 has the three static rows from the table above and a default route.
simplifies: The RIB and FIB are shown as small tables; real ones hold hundreds of thousands of rows.
stage:
  nodes:
    h1: {at: [40, 170], kind: host}
    r1: {at: [220, 170]}
    r2: {at: [400, 40], label: "10.0.12.2"}
    r3: {at: [400, 300], label: "10.0.13.3"}
  links: [h1-r1, r1-r2, r1-r3]
tables:
  "r1: FIB (winners only)":
    columns: [prefix, next hop]
    rows:
      - ["10.2.5.0/24", r3]
      - ["10.2.0.0/16", r2]
      - ["0.0.0.0/0", r2]
simulate:
  - caption: A packet for 10.2.5.9 matches all three rows. The /24 is the longest, most specific match, so it leaves toward r3.
    send: [{path: [h1, r1, r3], label: "dst 10.2.5.9", color: "#e8590c"}]
  - caption: A packet for 10.2.9.9 matches the /16 and the default, not the /24. The /16 is longer, so it goes toward r2.
    send: [{path: [h1, r1, r2], label: "dst 10.2.9.9", color: "#c2255c"}]
  - caption: A packet for 8.8.8.8 matches only 0.0.0.0/0. The default catches whatever nothing else does.
    send: [{path: [h1, r1, r2], label: "dst 8.8.8.8", color: "#2b8a3e"}]
  - caption: Suppose OSPF also offers 10.2.5.0/24 via r2. Both offers sit in the RIB, the planning office, but only the winner, the static via r3, is copied into the FIB that forwards packets.
    tables: {"r1: FIB (winners only)": {set: [["10.2.5.0/24", "r3 (static beat OSPF)"]]}}
```

Routers keep two copies of the table, side by side:

```play
zoom: next
say: >-
  Routers actually keep two copies of this table. The Routing Information Base, or RIB, holds every route
  the router knows, from every source. The Forwarding Information Base, or FIB, holds only the winners, in
  a form the hardware can look up millions of times a second. Suppose OSPF also offers 10.2.5.0/24, via r2.
  Both offers sit in the RIB, but only the winner, the static route via r3, is copied into the FIB that
  forwards packets. The RIB is the planning office, and the FIB is the signpost at the junction.
mark: ["(none)", "every route, from every source", "only the winners", "static via r3, OSPF via r2",
  ["static via r3, OSPF via r2", "static via r3"], [the planning office, the signpost at the junction]]
```

| | RIB | FIB |
|---|---|---|
| holds | every route, from every source | only the winners |
| offers for `10.2.5.0/24` | static via r3, OSPF via r2 | static via r3 |
| like | the planning office | the signpost at the junction |

```quiz
question: "r1 has 10.0.0.0/8, 10.20.0.0/16 and 0.0.0.0/0. Which row does a packet for 10.20.30.40 use?"
choices:
  - text: "10.20.0.0/16, the longest prefix that matches"
    correct: true
    why: "All three rows match, but the router always prefers the most specific one, the one with the most network bits."
  - text: "10.0.0.0/8, because it was added first"
    why: "Order of entry doesn't matter. Prefix length decides between rows that match."
  - text: "0.0.0.0/0, because the default route is always tried first"
    why: "The default only wins when nothing longer matches. It's the last resort, not the first."
```

<details class="deeper"><summary>Going deeper: how a router finds the longest match quickly</summary>

A router can't compare a packet with every row one by one. A full IPv4 Internet table holds about
1.09 million prefixes (the CIDR Report, December 2026). A 100 Gb/s
port full of minimum-size 64-byte frames delivers about 148.8 million packets a second: 100 Gb/s
divided by the 84 bytes each frame occupies on the wire, preamble and gap included. Real traffic has
larger packets, so the actual rate depends on the mix.

So the FIB is stored as a **trie**, a tree that branches on one bit (or a few bits) of the address at a time. The lookup
walks down the tree following the destination's bits and remembers the last prefix it passed. When
the tree runs out, that last prefix is the longest match.

The Linux kernel, which forwards packets on the FRR routers in these labs, uses a
level-compressed trie (`fib_trie`), and `ip route get <address>` asks it which row a given address
would use. Whatever the data structure, the rule is the same one you just applied by hand.

</details>

## Where routes come from

A router learns routes three ways:

- **Connected:** every interface with an address adds its own subnet. No work needed.
- **Static:** someone typed it in. Simple and predictable, but it never notices a failure on its
  own.
- **Dynamic:** routers tell each other what they can reach, with a routing protocol such as Open
  Shortest Path First (OSPF) inside a network or the Border Gateway Protocol (BGP) between networks.
  Later modules each take one apart.

```play
zoom: next
say: >-
  A router learns its routes in three ways. Connected routes come free: every interface with an address adds
  its own subnet, with no work needed. Static routes are typed in by someone. They're simple and
  predictable, but a static route never notices a failure on its own. Dynamic routes come from other
  routers, which tell each other what they can reach with a routing protocol. Open Shortest Path First, or
  OSPF, works inside a network, and the Border Gateway Protocol, or BGP, works between networks. Later
  modules each take one apart.
mark: ["routing table", "connected: each interface's own subnet", "static: someone typed it in", ~,
  "dynamic: a routing protocol, such as OSPF or BGP", ~, ~]
```

```mermaid
flowchart LR
  C["connected: each interface's own subnet"] --> T["routing table"]
  S["static: someone typed it in"] --> T
  D["dynamic: a routing protocol, such as OSPF or BGP"] --> T
```

A static route's next hop doesn't have to be a neighbor. It can be an address far away, which the
router then looks up again in its own table to find the real way out: a **recursive next hop**. If
that second lookup finds nothing, the route can't be used.

Watch a recursive next hop resolve, and then fail to.

```play
show: next
say: >-
  A static route's next hop doesn't have to be a neighbor. Here r1 has a static route for 10.9.0.0/16, via
  10.0.24.4, an address on r4 that isn't r1's neighbor. A packet for 10.9.1.1 matches the static route. r1
  isn't on that address's subnet, so it looks 10.0.24.4 up again, in its own table. This is called a
  recursive next hop. The second lookup finds 10.0.24.0/24, via r2, learned from OSPF. So the static route
  is usable, and its real way out is toward r2. Now OSPF loses 10.0.24.0/24. The second lookup finds
  nothing, so the static route can't be used, even though nobody changed it.
card: [0, ~, 1, ~, ~, 2, ~, 3, ~]
mark: ["(none)", ["10.9.0.0/16", "10.0.24.4", r4], [r1, "10.9.0.0/16"], "resolving…", ~, ["10.0.24.0/24", "r2 (OSPF)"],
  ["10.0.24.4 via r2", r2], "(none)", "no: unresolved"]
```

```show
title: A static route via a far-away next hop
text: r1 has a static route 10.9.0.0/16 via 10.0.24.4, an address on r4 that isn't r1's neighbor.
simplifies: Only r1's lookups are shown.
stage:
  nodes:
    h1: {at: [40, 40], kind: host}
    r1: {at: [40, 260]}
    r2: {at: [260, 140]}
    r3: {at: [260, 380]}
    r4: {at: [480, 260], label: "10.0.24.4"}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r1: routes":
    columns: [prefix, next hop, "usable?"]
    rows:
      - ["10.9.0.0/16", "10.0.24.4", "?"]
      - ["10.0.24.0/24", "r2 (OSPF)", "yes"]
simulate:
  - caption: A packet for 10.9.1.1 matches the static route, whose next hop is 10.0.24.4. r1 isn't on that subnet, so it looks 10.0.24.4 up again in its own table.
    tables: {"r1: routes": {set: [["10.9.0.0/16", "10.0.24.4", "resolving…"]]}}
  - caption: The second lookup finds 10.0.24.0/24 via r2, so the static route is usable and its real way out is toward r2.
    send: [{path: [h1, r1, r2, r4], label: "dst 10.9.1.1", color: "#e8590c"}]
    tables: {"r1: routes": {set: [["10.9.0.0/16", "10.0.24.4 via r2", "yes"]]}}
  - caption: OSPF loses 10.0.24.0/24. Now the second lookup finds nothing, so the static route can't be used, even though nobody changed it.
    tables: {"r1: routes": {set: [["10.9.0.0/16", "10.0.24.4", "no: unresolved"]], del: ["10.0.24.0/24"]}}
```

```quiz
question: "A static route's next hop is 10.0.24.4, which isn't on any of r1's subnets. What must be true for r1 to use the route?"
choices:
  - text: "r1 must have another route that covers 10.0.24.4, so a second lookup can find the real way out"
    correct: true
    why: "That's recursive resolution. If nothing in the table reaches the next hop, the route is unresolved and unused."
  - text: "Nothing: static routes are always used"
    why: "A static route needs a reachable next hop. An unresolvable one is kept in the configuration but not installed."
  - text: "10.0.24.4 must answer pings"
    why: "Plain static routes don't ping their next hop; they only check that the table can reach it."
```

## Which source wins?

Sometimes two sources offer the same prefix: a static route and OSPF, say. Their metrics can't be
compared, like a price in dollars against a distance in miles. So each source has a fixed rank, its
**administrative distance**, also called **route preference**, and the lowest wins. In all three tables below a static route
ranks above OSPF; where BGP ranks depends on the vendor.

```play
zoom: next
think: 4
wait: 1
say: >-
  Sometimes two sources offer the same prefix: a static route and OSPF, say. Their metrics can't be
  compared, like a price in dollars against a distance in miles. So each source has a fixed rank, its
  administrative distance, also called route preference, and the lowest wins. A connected route is 0
  everywhere. A static route is 1 on Cisco and FRR, and 5 on SR Linux. OSPF inside one area is 110 on Cisco
  and FRR, but 10 on SR Linux. So a static route ranks above OSPF everywhere. Where BGP ranks depends on the
  vendor. On Cisco and FRR, BGP from another network is 20, and BGP inside your network is 200. On SR
  Linux, both are 170. The numbers differ by vendor; the idea doesn't. So how could a static route be kept
  as a backup for OSPF?
mark: [[static, "1", "5", OSPF inside one area, "110", "10"], ~, "(none)", [connected, "0"], [static, "1", "5"],
  [OSPF inside one area, "110", "10"], ["1", "5", "110", "10"], [BGP from another network, "20", "170", BGP inside your network, "200"],
  [BGP from another network, "20", BGP inside your network, "200"], [BGP from another network, BGP inside your network, "170"], "(none)",
  [static, "1", "5", OSPF inside one area, "110", "10"]]
```

| Source | Distance (Cisco, FRR) | Preference (SR Linux) |
|---|---|---|
| connected | 0 | 0 |
| static | 1 | 5 |
| OSPF inside one area | 110 | 10 |
| BGP from another network | 20 | 170 |
| BGP inside your network | 200 | 170 |

The numbers differ by vendor; the idea doesn't. Give a static route a *worse* distance than OSPF and
it becomes a **floating static**: it sits unused until OSPF loses the route, then takes over, like
a spare tire. And two routes equally good from one source can both be used, splitting flows across
them: **Equal-Cost Multi-Path (ECMP)**.

Two sources for the same prefix, then a failure, then two equal paths.

```play
show: next
say: >-
  Give the static route a worse distance than OSPF, and it becomes a floating static. Here r1 learns
  10.2.0.0/16 from OSPF via r2, and has a floating static for it via r3, with distance 250. OSPF's 110 beats
  the static's 250, so OSPF's route is installed, and traffic goes through r2. The static sits unused, like
  a spare tire. Now the link from r1 to r2 fails, and OSPF loses the route. The floating static is now the
  only offer, so it's installed, and traffic goes through r3. Then the link comes back, and OSPF now offers
  two equal-cost paths, via r2 and via r3. Two routes equally good from one source can both be used. That's
  Equal-Cost Multi-Path, or ECMP. Both paths go into the FIB, and r1 spreads flows across them. Each flow
  keeps to one path.
card: [0, ~, 1, ~, 2, ~, 3, ~, ~, ~, ~]
mark: [floating static, [OSPF, floating static], ["110", "250", r2], "no: waiting", [r1, r2], [floating static, r3],
  [r2, r3], ~, "r2 and r3 (ECMP)", r1, [r2, r3]]
```

```show
title: Distance picks the source, a floating static waits, ECMP shares
text: r1 learns 10.2.0.0/16 from OSPF via r2, and has a floating static for it via r3 with distance 250.
simplifies: Distances are Cisco and FRR values. OSPF's own convergence is skipped.
stage:
  nodes:
    h1: {at: [40, 40], kind: host}
    r1: {at: [40, 260]}
    r2: {at: [260, 140]}
    r3: {at: [260, 380]}
    r4: {at: [480, 260]}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4]
tables:
  "r1: offers for 10.2.0.0/16":
    columns: [source, distance, next hop, "in FIB?"]
    rows:
      - [OSPF, "110", r2, "yes"]
      - [floating static, "250", r3, "no: waiting"]
simulate:
  - caption: OSPF's 110 beats the static's 250, so OSPF's route is installed and traffic goes through r2. The static sits unused, like a spare tire.
    send: [{path: [h1, r1, r2, r4], label: "dst 10.2.1.1", color: "#e8590c"}]
  - caption: The r1–r2 link fails and OSPF loses the route. The floating static is now the only offer, so it's installed and traffic goes through r3.
    links: {r1:r2: down}
    tables: {"r1: offers for 10.2.0.0/16": {del: [OSPF], set: [[floating static, "250", r3, "yes"]]}}
    send: [{path: [h1, r1, r3, r4], label: "dst 10.2.1.1", color: "#2b8a3e"}]
  - caption: The link comes back and OSPF now offers two equal-cost paths, via r2 and via r3. Both go into the FIB, and r1 spreads flows across them; each flow keeps to one path.
    links: {r1:r2: up}
    tables: {"r1: offers for 10.2.0.0/16": {set: [[OSPF, "110", "r2 and r3 (ECMP)", "yes"], [floating static, "250", r3, "no: waiting"]]}}
    send:
      - {path: [h1, r1, r2, r4], label: flow A, color: "#e8590c"}
      - {path: [h1, r1, r3, r4], label: flow B, color: "#c2255c", at: 0.3}
```

```quiz
question: "A static route with distance 250 and an OSPF route (110) offer the same prefix. When is the static used?"
choices:
  - text: "Only when OSPF no longer offers the route"
    correct: true
    why: "Lower distance wins, so OSPF is installed. The static floats underneath and takes over when OSPF's route disappears."
  - text: "Always, because static routes are preferred over dynamic ones"
    why: "Normally they are (distance 1), but this one was deliberately given 250 to make it a backup."
  - text: "Half the time, sharing the load with OSPF"
    why: "ECMP only shares between equally good routes from one source. Different distances mean one clear winner."
```

<details class="deeper"><summary>Going deeper: distance, metric and how ECMP picks a path</summary>

Two numbers rank a route, and they answer different questions. **Distance** (preference) compares
*sources*: "do I trust OSPF or my own static route more?" **Metric** compares *paths from one
source*: "of OSPF's two paths, which is shorter?" A router uses distance first and the metric only
between routes of the same source, and only ever for the *same* prefix: longest match has already
picked the prefix.

FRR prints both in brackets: `O>* 10.2.0.0/16 [110/20] via 10.0.12.2` means
distance 110, OSPF metric 20. The standard only sketches this: RFC 1812 §5.2.4.4 suggests an "administrative preference" from 0
(best) to 255 (never use) and leaves the values to each vendor, which is why the tables differ.

ECMP needs two routes that tie on both numbers. The router then hashes each packet's addresses (and
optionally ports) to pick one next hop, so a flow sticks to one path and its packets stay in order.
The Linux kernel hashes on source and destination address only, unless
`net.ipv4.fib_multipath_hash_policy` is set to `1` to add ports and protocol; with few flows between
the same two hosts, the spread can be uneven.

</details>

## Noticing failure fast: BFD

A router only moves to a backup when it knows the main path is dead. If a cable is unplugged, the
interface goes down at once. But often the failure is further away, behind a switch or a provider's
box, and the link light stays on. Routing protocols notice through missed hellos, which can take
tens of seconds.

**Bidirectional Forwarding Detection (BFD)** is a tiny protocol that does one job: two neighbors
send each other small packets every few hundred milliseconds. Miss three in a row and the path is
declared down. The detection time is the interval times the multiplier: 300 ms × 3 is under a
second.

Here is a failure the link light doesn't show, caught by BFD.

```play
show: next
say: >-
  A router only moves to a backup when it knows the main path is dead. If a cable is unplugged, the
  interface goes down at once. But often the failure is further away, behind a switch or a provider's box,
  and the link light stays on. Routing protocols notice through missed hellos, which can take tens of
  seconds. Bidirectional Forwarding Detection, or BFD, is a tiny protocol that does one job. Two neighbors
  send each other small packets, every few hundred milliseconds. Miss three in a row, and the path is
  declared down. Here r1 and r2 share a provider switch, and BFD runs every 300 milliseconds, with
  multiplier 3. r1 sends BFD packets saying it's Down. r2 hears them, and answers Init. r1 hears r2 hearing
  it, and goes Up. Both now know the path works both ways. Now the cable from the switch to r2 fails. r1's
  own link to the switch stays up, so its interface gives no warning. r1 keeps sending, but no BFD packets
  come back. After three missed packets, 900 milliseconds, r1 declares the session down, and pulls the
  routes via r2. That's long before a routing protocol's hellos would time out. The detection time is the
  interval times the multiplier: 300 milliseconds times 3, under a second.
card: [0, ~, ~, ~, ~, ~, ~, ~, 1, ~, ~, ~, 2, ~, 3, ~, ~, ~]
mark: ["(none)", ~, sw, "(none)", ~, [r1, r2], ~, [r1, sw, r2], r1, r2, [r1, Up], [r1, r2], [sw, r2], [r1, sw], r1,
  ["3", withdrawn], "(none)", ~]
```

```show
title: BFD notices a failure behind a switch
text: r1 and r2 share a provider switch, sw. BFD runs every 300 ms with multiplier 3.
simplifies: Slowed down; real BFD packets fly every 300 ms. The route's backup is not drawn.
stage:
  nodes:
    r1: {at: [40, 300]}
    sw: {at: [240, 60], kind: switch, label: provider switch}
    r2: {at: [440, 300]}
  links: [r1-sw, sw-r2]
tables:
  "r1: BFD session with r2":
    columns: [state, missed, routes via r2]
    rows: [[Down, "-", none]]
simulate:
  - caption: r1 sends BFD packets saying it's Down. r2 hears them and answers Init; r1 hears r2 hearing it and goes Up. Both now know the path works both ways.
    send:
      - {path: [r1, sw, r2], label: "BFD Down", color: "#1c7ed6", pdu: {proto: BFD Control, State: Down, Interval: 300 ms, Multiplier: "3"}, tag: [State, Interval]}
      - {path: [r2, sw, r1], label: "BFD Init", color: "#1c7ed6", at: 1.2, pdu: {proto: BFD Control, State: Init, Interval: 300 ms, Multiplier: "3"}, tag: [State]}
    tables: {"r1: BFD session with r2": {set: [[Up, "0", installed]]}}
  - caption: The sw–r2 cable fails. r1's own link to sw stays up, so the interface gives no warning.
    links: {sw:r2: down}
  - caption: r1 keeps sending, but no BFD packets come back. After three missed packets, 900 ms, r1 declares the session down and pulls the routes via r2, long before a routing protocol's hellos would time out.
    send: [{path: [r1, sw, r2], label: BFD, color: "#c92a2a", drop: "link down"}]
    tables: {"r1: BFD session with r2": {set: [[Down, "3", withdrawn]]}}
```

```quiz
question: "BFD runs with a 300 ms interval and multiplier 3. The far router dies behind a switch. About how long until r1 notices?"
choices:
  - text: "About 900 ms: three missed packets"
    correct: true
    why: "Detection time is interval times multiplier. With the link light still on, BFD is what notices."
  - text: "At once, because the interface goes down"
    why: "r1's interface faces the switch, which is still up. That's exactly the case BFD exists for."
  - text: "About 40 seconds, when OSPF's dead timer expires"
    why: "That's how long it would take without BFD. BFD brings it under a second."
```

```play
zoom: next
say: >-
  So a BFD session has three states. It starts Down. It moves to Init when it hears the neighbor, and to Up
  when the neighbor hears it too. Miss three packets, and it's back to Down. That handshake is how both
  routers know the path works both ways.
mark: [[Down, Init, Up], Down, [hears the neighbor, Init, neighbor hears us too, Up], [three packets missed, Down],
  [Init, Up]]
```

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: hears the neighbor
  Init --> Up: neighbor hears us too
  Up --> Down: three packets missed
```

<details class="deeper"><summary>Going deeper: what a BFD packet carries</summary>

A BFD Control packet is 24 bytes inside User Datagram Protocol (UDP) to port 3784 (RFC 5881 §4).
It carries the sender's state (Down, Init, Up or AdminDown), a **detection multiplier**, and three
timers in microseconds: how fast the sender wants to send, how fast it can receive, and how fast it
can loop back echo packets. It also carries two 32-bit **discriminators**, session IDs: "my ID" and
"the ID I heard from you". The second one is how the handshake proves both directions work.

The two routers don't have to agree on timers. Each one sends no faster than the other side says it
can receive, and each uses the *other* side's multiplier to time it out. Single-hop BFD is sent with
TTL 255, and without BFD authentication receivers discard anything that arrives lower, so it is much harder for a router or
host further away to forge a packet that tears the session down (RFC 5881 §5). The lesson `routing-reading-forwarding-and-liveness` works through
the fields and the timer arithmetic.

</details>

## IPv6: what changes

IPv6 addresses are 128 bits, written as eight groups of four hexadecimal digits, with one run of zero
groups shortened to `::`. `2001:db8:1::10` is `2001:0db8:0001:0000:0000:0000:0000:0010`. A LAN normally
uses a `/64` (RFC 4291 §2.5.1 requires 64-bit interface identifiers): the first half names the network, the second half the host.

Every IPv6 interface also gives itself a **link-local** address, starting `fe80::`, before anything
else is set. It only works on that one link, and routers use it to talk to their neighbors, so a
routing table's next hops can be `fe80::` addresses.

```play
zoom: next
say: >-
  IPv6 addresses are 128 bits long, written as eight groups of four hexadecimal digits. One run of zero groups
  can be shortened to a double colon, so this short address is the same one. A LAN is normally a slash 64: the
  first half names the network, the second half the host. Every IPv6 interface also gives itself a link-local
  address, starting F E 80, before anything else is set. It only works on that one link, and routers use it to
  talk to their neighbors. So a routing table's next hops can be link-local addresses.
mark: [["an address in full: eight groups of four hexadecimal digits", "2001:0db8:0001:0000:0000:0000:0000:0010"],
  ["the same address, one run of zero groups shortened to ::", "2001:db8:1::10"],
  ["a LAN prefix, normally a /64: the first half names the network", "2001:db8:1::/64"],
  ["a link-local address, on every interface, for one link only", "starts fe80::"], ~, ~]
```

| What | Example |
|---|---|
| an address in full: eight groups of four hexadecimal digits | `2001:0db8:0001:0000:0000:0000:0000:0010` |
| the same address, one run of zero groups shortened to `::` | `2001:db8:1::10` |
| a LAN prefix, normally a `/64`: the first half names the network | `2001:db8:1::/64` |
| a link-local address, on every interface, for one link only | starts `fe80::` |

IPv6 has no ARP and no broadcast. **Neighbor Discovery (ND)** does the job with Internet Control
Message Protocol (ICMP) messages instead, sent to **multicast** addresses that only the right
hosts listen to: a group that only hosts whose addresses end the same way join, not "everybody". It's like asking for "the
person called Sam" over the radio channel only Sams tune into, instead of shouting in the office.

```play
zoom: next
say: >-
  IPv6 has no ARP and no broadcast. Neighbor Discovery does the job instead, with ICMP messages sent to
  multicast addresses that only the right hosts listen to: one group per possible address, not everybody.
  It's like asking for the person called Sam over the radio channel only Sams tune into, instead of
  shouting in the office. Any host can send a Neighbor Solicitation, asking who has an address. The owner
  answers with a Neighbor Advertisement: it's me, at this MAC. A new host sends a Router Solicitation: any
  routers here? And a router answers with a Router Advertisement: I'm a gateway, and here is this LAN's
  prefix.
mark: ["(none)", ~, ~, ["Neighbor Solicitation (NS)", any host], ["Neighbor Advertisement (NA)", the owner],
  [Router Solicitation, a new host], ["Router Advertisement (RA)", a router]]
```

| Message | Who sends it | Says |
|---|---|---|
| Neighbor Solicitation (NS) | any host | "who has `2001:db8:1::1`?" |
| Neighbor Advertisement (NA) | the owner | "it's me, at this MAC" |
| Router Solicitation | a new host | "any routers here?" |
| Router Advertisement (RA) | a router | "I'm a gateway; this LAN is `2001:db8:1::/64`" |

From a Router Advertisement, a host can build its own address, with no server:
**Stateless Address Autoconfiguration (SLAAC)**. Before using any address, it checks nobody else
has it, **Duplicate Address Detection (DAD)**. A network that wants to hand out addresses centrally
still can, with the Dynamic Host Configuration Protocol for IPv6 (DHCPv6), the IPv6 version of the address service from the basics module.

Here is a new IPv6 host joining a LAN: a router found, an address built, and a neighbor found by
multicast.

```play
show: next
say: >-
  Here a new host, h1, joins a LAN where r1 is the router, and h3 is another host. Before
  anything else, h1 gives itself a link-local address. From it, h1 sends a Router Solicitation to the
  all-routers group, asking whether any router is here. r1 answers with a Router Advertisement: I'm a
  gateway, and this LAN is a slash 64. h1 takes r1's link-local address as its default router. With
  Stateless Address Autoconfiguration, h1 builds its own address from the prefix and a host part. Then
  Duplicate Address Detection: it asks for its own new address, nobody answers, so it's free. Now h1 needs
  r1's MAC. Its Neighbor Solicitation goes to the multicast group for addresses ending in double colon 1,
  which only r1 has joined. h3 isn't in that group, and never takes it up. r1 answers with a Neighbor
  Advertisement, giving its MAC. No broadcast was ever sent.
card: [0, ~, 1, 2, ~, 3, ~, 4, ~, ~, 5, ~]
mark: [[h1, r1, h3], [h1, "fe80::a"], [h1, r1], r1, h1, h1, "SLAAC, DAD passed", [h1, r1], r1, h3, r1, "(none)"]
```

```show
title: A new IPv6 host finds a router, builds an address, finds a neighbor
text: h1 joins a LAN where r1 is the router and h3 is another host.
simplifies: One link, slowed down. Addresses are shortened, and Multicast Listener Discovery (MLD, how hosts join multicast groups) is left out.
stage:
  nodes:
    h1: {at: [40, 40], kind: host, label: new host}
    h3: {at: [40, 320], kind: host}
    sw: {at: [240, 180], kind: switch}
    r1: {at: [440, 180], label: "2001:db8:1::1"}
  links: [h1-sw, h3-sw, sw-r1]
tables:
  "h1: addresses":
    columns: [address, how]
    rows: [["fe80::a", "link-local, built at once"]]
simulate:
  - caption: Before anything else, h1 gives itself a link-local address starting fe80::. It sends a Router Solicitation from it to the all-routers group, asking whether any router is here.
    send: [{path: [h1, sw, r1], label: Router Solicitation, color: "#1c7ed6", pdu: {proto: ICMPv6 Router Solicitation, Source IP: "fe80::a", Destination IP: "ff02::2", Type: "133"}}]
  - caption: r1 answers with a Router Advertisement, "I'm a gateway; this LAN is 2001:db8:1::/64". h1 takes r1's link-local address as its default router.
    send: [{path: [r1, sw, h1], label: "RA: 2001:db8:1::/64", color: "#2b8a3e", pdu: {proto: ICMPv6 Router Advertisement, Source IP: "fe80::1", Destination IP: "ff02::1", Type: "134", Prefix: "2001:db8:1::/64", Router life: 1800 s}, tag: [Prefix, Router life]}]
  - caption: With SLAAC, h1 builds its own address from the prefix and a host part, then checks with Duplicate Address Detection. It asks for its own new address; nobody answers, so it's free.
    send: [{path: [h1, sw, r1], label: "DAD: anyone have ::a?", color: "#1c7ed6"}]
    tables: {"h1: addresses": {set: [["2001:db8:1::a", "SLAAC, DAD passed"]]}}
  - caption: h1 needs r1's MAC. Its Neighbor Solicitation goes to the multicast group for addresses ending in ::1, which only r1 has joined; h3 isn't in that group and never takes it up.
    send:
      - {path: [h1, sw, r1], label: "NS: who has ::1?", color: "#1c7ed6", pdu: {proto: ICMPv6 Neighbor Solicitation, Destination IP: "ff02::1:ff00:1", Target: "2001:db8:1::1", Type: "135"}, tag: [Destination IP, Target]}
      - {from: sw, to: h3, label: NS, color: "#1c7ed6", drop: "not in this group"}
  - caption: r1 answers with a Neighbor Advertisement giving its MAC. No broadcast was ever sent.
    send: [{path: [r1, sw, h1], label: "NA: ::1 is at r1's MAC", color: "#2b8a3e", pdu: {proto: ICMPv6 Neighbor Advertisement, Target: "2001:db8:1::1", Target MAC: r1's MAC, Type: "136", Solicited: "yes"}, tag: [Target, Target MAC]}]
```

```quiz
question: "IPv6 has no ARP and no broadcast. How does h1 ask for r1's MAC without bothering every host?"
choices:
  - text: "It sends a Neighbor Solicitation to the multicast group for that address, which only hosts with matching addresses join"
    correct: true
    why: "Each address maps to a solicited-node group. Usually only the owner listens, so the question reaches the right host and almost nobody else."
  - text: "It sends an ARP request over IPv6"
    why: "ARP is IPv4 only. IPv6 does the same job with ICMPv6 Neighbor Discovery messages."
  - text: "It asks the DHCPv6 server"
    why: "DHCPv6 hands out addresses; it doesn't resolve neighbors' MACs. Neighbor Discovery does that."
```

## IPv6 and big packets

In IPv4 a router may cut a packet that's too big for the next link into fragments. IPv6 routers
never do. They drop it and send the sender an ICMP **Packet Too Big**, carrying the link's
Maximum Transmission Unit (MTU). The sender then sends smaller packets. Finding the smallest MTU on
a path this way is **Path MTU Discovery (PMTUD)**.

That only works if the Packet Too Big gets back. A firewall that drops "all ICMP" breaks it:
small packets work, large ones vanish, and a web page half-loads and hangs. Every IPv6 link must
carry at least 1,280 bytes, so that size is always safe.

```play
zoom: next
say: >-
  In IPv4, a router may cut a packet that's too big for the next link into fragments. IPv6 routers never do.
  They drop it, and send the sender an ICMP Packet Too Big message, carrying the link's Maximum Transmission
  Unit, or MTU. Every IPv6 link must carry at least 1,280 bytes, so that size is always safe.
mark: [[a packet too big for the next link, "a router may fragment it"], [a packet too big for the next link, "a router may fragment it",
  "dropped; the sender gets a Packet Too Big with the MTU"], ~, [always safe size, "1,280 bytes"]]
```

| | IPv4 | IPv6 |
|---|---|---|
| a packet too big for the next link | a router may fragment it | dropped; the sender gets a Packet Too Big with the MTU |
| always safe size | - | 1,280 bytes |

Watch Path MTU Discovery work, and then break.

```play
show: next
say: >-
  Here the link from r1 to r2 has an MTU of 1400, and every other link is 1500.
  h1 sends a 1500-byte packet. r1's egress interface toward r2 only carries 1400, and an IPv6 router never
  fragments, so r1 drops it. r1 sends h1 a Packet Too Big, carrying MTU 1400. h1 remembers 1400 for this
  destination, and resends smaller packets, which pass end to end. Finding the smallest MTU on a path this
  way is Path MTU Discovery. That only works if the Packet Too Big gets back. Now a firewall on r1 drops all
  ICMP. The Packet Too Big never leaves r1, so h1 keeps sending 1500-byte packets that vanish. Small
  packets work, large ones vanish, and a web page half-loads and hangs.
card: [0, 1, ~, 2, 3, ~, ~, 4, ~, ~]
mark: [[r1, r2], h1, r1, [r1, h1], [h1, h2], [r1, r2], h1, r1, [r1, h1], "(none)"]
```

```show
title: Packet Too Big, delivered and then blocked
text: The r1–r2 link has MTU 1400; every other link is 1500.
simplifies: One Transmission Control Protocol (TCP) connection, slowed down. Sizes are whole packets.
stage:
  nodes:
    h1: {at: [400, 40], kind: host}
    r1: {at: [400, 280]}
    r2: {at: [140, 280]}
    h2: {at: [140, 40], kind: host}
  links: [h1-r1, {r1-r2: MTU 1400}, r2-h2]
simulate:
  - caption: h1 sends a 1500-byte packet. r1's egress interface toward r2 only carries 1400. An IPv6 router never fragments, so r1 drops it.
    send: [{from: h1, to: r1, label: "1500 bytes", color: "#e8590c"}, {from: r1, to: r2, label: "1500 bytes", color: "#c92a2a", at: 0.7, drop: "too big for 1400"}]
  - caption: r1 sends h1 an ICMPv6 Packet Too Big carrying MTU 1400.
    send: [{from: r1, to: h1, label: "Packet Too Big: 1400", color: "#1c7ed6", pdu: {proto: ICMPv6 Packet Too Big, Type: "2", MTU: "1400", Carries: start of the 1500-byte packet}, tag: [MTU]}]
  - caption: h1 remembers 1400 for this destination and resends smaller packets, which pass end to end.
    send: [{path: [h1, r1, r2, h2], label: "1400 bytes", color: "#2b8a3e"}]
  - caption: "Now a firewall on r1 drops all ICMP. The Packet Too Big never leaves r1, so h1 keeps sending 1500-byte packets that vanish: small requests work, big replies hang."
    send: [{from: h1, to: r1, label: "1500 bytes", color: "#e8590c"}, {from: r1, to: h1, label: "Packet Too Big", color: "#c92a2a", at: 0.7, drop: "ICMP blocked"}]
```

```quiz
question: "An IPv6 router receives a packet bigger than its egress link's MTU. What does it do?"
choices:
  - text: "Drops it and sends the source an ICMPv6 Packet Too Big with the link's MTU"
    correct: true
    why: "IPv6 routers never fragment. The source learns the smaller size and sends packets that fit."
  - text: "Splits it into fragments, as IPv4 routers may"
    why: "Only the sending host may fragment in IPv6. Routers in the path never do."
  - text: "Sends it anyway and lets the next router decide"
    why: "A packet bigger than the link's MTU can't be sent on it at all."
```

## A gateway that doesn't fail: VRRP

Hosts have one gateway address. If that router dies, every host on the LAN is cut off, even with a
second router sitting right next to it. Hosts don't run routing protocols, so they can't find the
other one themselves.

The **Virtual Router Redundancy Protocol (VRRP)** lets two routers share one **virtual** gateway
address, with a virtual MAC to go with it. One router, the **master**, answers for it; the other
listens. The router with the higher **priority** is master. If the master's announcements stop,
the backup takes over the same address within about three or four seconds by default, and the
hosts never notice.

```play
zoom: next
say: >-
  Hosts have one gateway address. If that router dies, every host on the LAN is cut off, even with a second
  router sitting right next to it. Hosts don't run routing protocols, so they can't find the other one
  themselves. The Virtual Router Redundancy Protocol, or VRRP, lets two routers share one virtual gateway
  address, with a virtual MAC to go with it. One router, the master, answers for it, and the other listens.
  The router with the higher priority is master: here r1, with priority 200, over r2, with 100. If the
  master's announcements stop, the backup takes over the same address, within about three or four seconds
  by default, and the hosts never notice.
mark: ["hosts: gateway 10.1.1.1", ~, ~, "virtual 10.1.1.1", ["r1, priority 200: master", "r2, priority 100: backup"],
  "r1, priority 200: master", "r2, priority 100: backup"]
```

```mermaid
flowchart LR
  H["hosts: gateway 10.1.1.1"] --> V["virtual 10.1.1.1"]
  V --> A["r1, priority 200: master"]
  V -.-> B["r2, priority 100: backup"]
```

Step through a master failing and the backup taking over the same address.

```play
show: next
think: 4
wait: 1
say: >-
  Step through a master failing. h1's gateway is 10.1.1.1, a virtual address owned by whichever router is
  master. r1 has the higher priority, so it's master. It sends VRRP advertisements every second, and
  answers for 10.1.1.1 and its virtual MAC. Now r1 fails, and its advertisements stop. r2 keeps listening.
  What must h1 change to keep reaching other networks?
card: [0, ~, 1, ~, 2, ~, ~]
mark: ["(none)", h1, r1, [r1, r2], r1, r2, h1]
```

```show
title: VRRP moves the gateway without the hosts noticing
text: h1's gateway is 10.1.1.1, a virtual address owned by whichever router is master.
simplifies: Slowed down. Advertisements are sent every second; the backup waits about three of them, plus a short skew.
stage:
  nodes:
    h1: {at: [40, 180], kind: host, label: "gw 10.1.1.1"}
    sw: {at: [240, 180], kind: switch}
    r1: {at: [440, 40], label: "priority 200"}
    r2: {at: [440, 320], label: "priority 100"}
  links: [h1-sw, sw-r1, sw-r2]
start:
  ports:
    r1:sw: {text: master, tone: ok}
    r2:sw: {text: backup, tone: info}
simulate:
  - caption: r1 has the higher priority, so it's master. It sends VRRP advertisements every second and answers for 10.1.1.1 and its virtual MAC.
    send:
      - {path: [r1, sw, r2], label: "VRRP advert, prio 200", color: "#1c7ed6", pdu: {proto: VRRP Advertisement, Destination IP: 224.0.0.18, VRID: "1", Priority: "200", Interval: 1 s, Address: 10.1.1.1}, tag: [Priority, Address]}
      - {path: [h1, sw, r1], label: "dst virtual MAC", color: "#e8590c", at: 0.6}
  - caption: r1 fails. Its advertisements stop. r2 keeps listening.
    links: {sw:r1: down}
    ports: {r1:sw: {text: dead, tone: muted}}
  - caption: After about three missed advertisements r2 becomes master. It sends a gratuitous ARP so the switch learns the virtual MAC on its port.
    ports: {r2:sw: {text: master, tone: ok}}
    send: [{path: [r2, sw, h1], label: "gratuitous ARP", color: "#2b8a3e"}]
  - caption: h1 never changed anything. It keeps sending to 10.1.1.1 and the same virtual MAC, which now leads to r2.
    send: [{path: [h1, sw, r2], label: "dst virtual MAC", color: "#e8590c"}]
```

```play
show: VRRP moves the gateway without the hosts noticing
say: >-
  Nothing at all. After about three missed advertisements, r2 becomes master. It sends a gratuitous ARP, so
  the switch learns the virtual MAC on its port. h1 never changed anything. It keeps sending to 10.1.1.1 and
  the same virtual MAC, which now leads to r2. Hosts don't run routing protocols, so the routers move the
  address, not the hosts.
card: [{still: 2}, 3, ~, 4, ~, ~]
mark: ["(none)", r2, [r2, sw], h1, [h1, r2], ~]
```

```quiz
question: "r1, the VRRP master, fails. What must h1 change to keep reaching other networks?"
choices:
  - text: "Nothing: r2 takes over the same virtual IP and MAC, so h1's gateway setting and ARP entry stay valid"
    correct: true
    why: "That's the point of a virtual gateway. Hosts don't run routing protocols, so the routers move the address, not the hosts."
  - text: "Its default gateway, to r2's own address"
    why: "Then every host would need reconfiguring on every failure. VRRP keeps the gateway address fixed."
  - text: "Flush its ARP cache to learn r2's MAC"
    why: "The virtual MAC moves with the address, so h1's ARP entry still points at the right MAC."
```

<details class="deeper"><summary>Going deeper: the numbers behind a VRRP failover</summary>

The master sends an advertisement every second by default, as IP protocol 112 to the multicast
address 224.0.0.18 with TTL 255. The virtual MAC is built from the group number, the Virtual Router
ID (VRID): `00:00:5e:00:01:<VRID>` for IPv4, so VRID 1 is `00:00:5e:00:01:01`.

A backup declares the
master dead after the **Master Down Interval**: three advertisement intervals plus a skew time,
`(256 − priority) / 256` of an interval. The skew makes the highest-priority backup wake first, so
lower-priority backups don't take over before it advertises (RFC 9568 §8.3).

Priority 255 is reserved for the router that really owns the
virtual address on an interface; by default a router with a better priority takes the master role
back when it returns (**preemption**). These rules are in the VRRP version 3 standard (RFC 9568
§6). It calls the master the *Active Router* and this timer the `Active_Down_Interval`; FRR still says master.

</details>

## Bending the rules: VRFs, tunnels and policy

Plain routing has one table and looks only at the destination. Three tools in this module change
that.

A **Virtual Routing and Forwarding (VRF)** instance is a separate routing table inside one router.
Two customers can both use `10.0.0.0/24`, each in its own VRF, and never see each other. It's one
building with separate, locked apartments. Letting routes cross between VRFs, **leaking**, is possible
but has to be done on purpose.

```play
zoom: next
say: >-
  Plain routing has one table, and looks only at the destination. Three tools in this module change that. A
  Virtual Routing and Forwarding instance, or VRF, is a separate routing table inside one router. Two
  customers can both use 10.0.0.0/24, each in its own VRF, and never see each other. It's one building with
  separate, locked apartments. Letting routes cross between VRFs is called leaking. It's possible, but it
  has to be done on purpose.
mark: [one router, "(none)", "one customer's VRF: 10.0.0.0/24", ["one customer's VRF: 10.0.0.0/24",
  "the other customer's VRF: 10.0.0.0/24"], one router, "leaking: only on purpose", ~]
```

```mermaid
flowchart LR
  subgraph R["one router"]
    A["one customer's VRF: 10.0.0.0/24"]
    B["the other customer's VRF: 10.0.0.0/24"]
  end
  A -.-|"leaking: only on purpose"| B
```

A **tunnel** puts a packet inside another IP packet, addressed to the far end of the tunnel. The
routers in between see only the outer header. Generic Routing Encapsulation (GRE) is the classic
one. Every extra header eats into the MTU, so a tunnel brings back the big-packet problem above.

**Policy-Based Routing (PBR)** chooses the next hop by something other than the destination: the
source address, say, so one customer's traffic leaves by its own link. It's powerful and hard to
troubleshoot, because the routing table no longer tells the whole story.

Two cards for this section: a tunnel, then policy-based routing.

```play
show: next
say: >-
  A tunnel puts a packet inside another IP packet, addressed to the far end of the tunnel. Generic Routing
  Encapsulation, or GRE, is the classic one. Here r1 and r3 run a GRE tunnel across r2. h1 sends an
  ordinary packet for 10.3.3.10. r1 routes 10.3.3.0/24 into the tunnel. It wraps the packet in a GRE header
  and a new outer IP header, addressed between the tunnel ends: 24 bytes more. r2 only looks at the outer
  header. It needs a route for 192.0.2.3, not for 10.3.3.0/24, and never sees the inner addresses. r3
  removes the outer header and GRE, and routes the original packet on to h2. Every extra header eats into
  the MTU, so a tunnel brings back the big-packet problem from before.
card: [0, ~, ~, 1, 2, ~, 3, ~, 4, ~]
mark: ["(none)", ~, [r1, r3], [h1, h2], r1, [r1, r3], r2, "192.0.2.1 · 192.0.2.3", [r3, h2], "(none)"]
```

```show
title: A GRE tunnel hides the inner packet from r2
text: r1 and r3 run a GRE tunnel across r2. h1's packet for h2 goes inside it.
simplifies: One packet, slowed down. Header sizes are GRE over IPv4.
stage:
  nodes:
    h1: {at: [40, 40], kind: host, label: 10.1.1.10}
    r1: {at: [40, 280], label: "outer 192.0.2.1"}
    r2: {at: [260, 280], label: transit}
    r3: {at: [480, 280], label: "outer 192.0.2.3"}
    h2: {at: [480, 40], kind: host, label: 10.3.3.10}
  links: [h1-r1, r1-r2, r2-r3, r3-h2]
tables:
  "headers on each link":
    columns: [link, outer IP, inner IP]
    rows: []
simulate:
  - caption: h1 sends an ordinary packet for 10.3.3.10.
    send: [{from: h1, to: r1, label: "10.1.1.10 · 10.3.3.10", color: "#e8590c"}]
    tables: {"headers on each link": {set: [["h1 · r1", "-", "10.1.1.10 · 10.3.3.10"]]}}
  - caption: r1 routes 10.3.3.0/24 into the tunnel. It wraps the packet in a GRE header and a new outer IP header addressed between the tunnel ends, 24 bytes more.
    send: [{from: r1, to: r2, label: "outer · GRE · inner", color: "#1c7ed6", pdu: {proto: GRE over IPv4, Outer src: 192.0.2.1, Outer dst: 192.0.2.3, GRE type: 0x0800 (IPv4), Inner src: 10.1.1.10, Inner dst: 10.3.3.10}, tag: [Outer dst, Inner dst]}]
    tables: {"headers on each link": {set: [["r1 · r2", "192.0.2.1 · 192.0.2.3", "10.1.1.10 · 10.3.3.10"]]}}
  - caption: r2 only looks at the outer header. It needs a route for 192.0.2.3, not for 10.3.3.0/24, and never sees the inner addresses.
    send: [{from: r2, to: r3, label: "outer · GRE · inner", color: "#1c7ed6"}]
    tables: {"headers on each link": {set: [["r2 · r3", "192.0.2.1 · 192.0.2.3", "10.1.1.10 · 10.3.3.10"]]}}
  - caption: r3 removes the outer header and GRE, and routes the original packet on to h2. The extra 24 bytes are why tunnels bring back the big-packet problem.
    send: [{from: r3, to: h2, label: "10.1.1.10 · 10.3.3.10", color: "#e8590c"}]
    tables: {"headers on each link": {set: [["r3 · h2", "-", "10.1.1.10 · 10.3.3.10"]]}}
```

```play
show: next
say: >-
  Policy-Based Routing, or PBR, chooses the next hop by something other than the destination: the source
  address, say. Here r1 has two uplinks. Its routing table sends everything via r2, but a policy sends
  traffic whose source is h3 via r3. h1's packet doesn't match the policy, so r1 falls through to the
  routing table, and uses its default via r2. h3's packet has the same destination, but source 10.1.1.30.
  The policy is checked first, and sends it via r3. Looking at the routing table alone, you'd never guess.
  That's why policy-based routing is powerful, and hard to troubleshoot.
card: [0, ~, ~, 1, 2, ~, ~, ~]
mark: ["(none)", [r2, r3], [routing table, "0.0.0.0/0", policy, source 10.1.1.30], [h1, routing table, r2],
  [h3, source 10.1.1.30], [policy, r3], routing table, "(none)"]
```

```show
title: Policy-based routing picks the exit by source
text: r1 has two uplinks. Its routing table sends everything via r2; a policy sends traffic whose source is h3 via r3.
simplifies: Two flows, slowed down. The policy matches on source address only.
stage:
  nodes:
    h1: {at: [40, 40], kind: host, label: 10.1.1.10}
    h3: {at: [40, 320], kind: host, label: 10.1.1.30}
    r1: {at: [240, 180]}
    r2: {at: [440, 40], label: link A}
    r3: {at: [440, 320], label: link B}
  links: [h1-r1, h3-r1, r1-r2, r1-r3]
tables:
  "r1: what decides":
    columns: [rule, matches, next hop]
    rows:
      - [policy, "source 10.1.1.30", r3]
      - [routing table, "0.0.0.0/0", r2]
simulate:
  - caption: h1's packet doesn't match the policy, so r1 falls through to the routing table and uses its default via r2.
    send: [{path: [h1, r1, r2], label: "src .10", color: "#e8590c"}]
  - caption: h3's packet has the same destination but source 10.1.1.30. The policy is checked first and sends it via r3. Looking at the routing table alone, you'd never guess.
    send: [{path: [h3, r1, r3], label: "src .30", color: "#c2255c"}]
```

```quiz
question: "Two customers both use 10.0.0.0/24 on the same router. What keeps their traffic apart?"
choices:
  - text: "Each customer's interfaces are in their own VRF, a separate routing table, so the same prefix can exist twice"
    correct: true
    why: "A lookup only ever happens in the table of the VRF the packet arrived in. The two 10.0.0.0/24 routes never meet unless routes are leaked on purpose."
  - text: "Longest-prefix match picks the right customer"
    why: "Both prefixes are identical, so longest match can't separate them. Separate tables can."
  - text: "Policy-based routing on every packet"
    why: "PBR changes next hops; it doesn't give customers separate tables. VRFs are the tool for overlapping addresses."
```

```quiz
question: "In the tunnel card, why doesn't r2 need a route for 10.3.3.0/24?"
choices:
  - text: "r2 only sees the outer header, addressed to the tunnel end 192.0.2.3, and routes on that"
    correct: true
    why: "The inner packet is just payload to r2. Only the tunnel ends look inside."
  - text: "r2 learns it from the GRE header"
    why: "GRE carries the inner protocol type, not routes. r2 never reads the inner addresses."
  - text: "Tunnels make routing tables unnecessary"
    why: "r1 still needs a route into the tunnel and r2 still needs one for the outer destination."
```

Finally, **redistribution** copies routes from one source into another, static routes into OSPF
for example. Done in both directions between two protocols, it can loop routes around forever, so
routes are marked with **tags** to say where they came from.

```play
zoom: next
say: >-
  Finally, redistribution copies routes from one source into another: static routes into OSPF, for example.
  Done in both directions between two protocols, it can loop routes around forever. So routes are marked
  with tags, to say where they came from.
mark: [[static routes, redistribution, OSPF], [OSPF, another protocol, "both directions: routes can loop, so they carry tags"], ~]
```

```mermaid
flowchart LR
  S["static routes"] -->|"redistribution"| O["OSPF"]
  O <-->|"both directions: routes can loop, so they carry tags"| P["another protocol"]
```

## Seen in a running lab

In `routing-static`, the SR Linux router r1 has two static routes toward the east office after the
lab's first two tasks: the whole `192.168.2.0/24` through r2 (north), and the single host
`192.168.2.10/32` through r3 (south). That is the longest-match rule from above, on a real router.
r1's route table, trimmed to those two rows and to the left-hand columns:

```text
r1# show network-instance default route-table ipv4-unicast summary
...
|           Prefix           |  ID   | Route Type |     Route Owner      |  Active  |  Origin  | Metric  |    Pref    | Next-hop (Type) |    Next-hop     |...
|                            |       |            |                      |          | Network  |         |            |                 |    Interface    |...
|                            |       |            |                      |          | Instance |         |            |                 |                 |...
+============================+=======+============+======================+==========+==========+=========+============+=================+=================+...
| 192.168.2.0/24             | 0     | static     | static_route_mgr     | True     | default  | 1       | 5          | 10.0.1.0/31 (in | ethernet-1/1.0  |...
|                            |       |            |                      |          |          |         |            | direct/local)   |                 |...
| 192.168.2.10/32            | 0     | static     | static_route_mgr     | True     | default  | 1       | 20         | 10.0.2.0/31 (in | ethernet-1/2.0  |...
|                            |       |            |                      |          |          |         |            | direct/local)   |                 |...
...
```

The same two rows, column by column:

```play
zoom: next
say: >-
  Here is the longest-match rule on a real router: r1's route table in the lab routing-static, trimmed to two
  rows. The SR Linux router r1 has two static routes toward the east office. The whole 192.168.2.0/24 goes
  through r2, to the north. The single host 192.168.2.10/32 goes through r3, to the south. Both rows are
  Active: different prefixes never compete, they simply both sit in the table. Pref is SR Linux's word for
  distance. Its default for static routes is 5, and the lab gave the slash 32 a preference of 20. The
  next-hop column names the connected subnet each next hop is reached through.
mark: ["(none)", static, ["192.168.2.0/24", "10.0.1.0/31 (indirect/local)", "ethernet-1/1.0"],
  ["192.168.2.10/32", "10.0.2.0/31 (indirect/local)", "ethernet-1/2.0"], "True", ["5", "20"], ["5", "20"],
  ["10.0.1.0/31 (indirect/local)", "10.0.2.0/31 (indirect/local)"]]
```

| Prefix | Route Type | Active | Pref | Next-hop | Next-hop Interface |
|---|---|---|---|---|---|
| `192.168.2.0/24` | static | True | 5 | `10.0.1.0/31` (indirect/local) | `ethernet-1/1.0` |
| `192.168.2.10/32` | static | True | 20 | `10.0.2.0/31` (indirect/local) | `ethernet-1/2.0` |

The two traceroutes from h1:

```play
zoom: next
say: >-
  The two traceroutes from h1 then show r1 choosing per packet. To 192.168.2.10, the slash 32 is the longest
  match, so hop 2 is r3, at 10.0.2.1. To 192.168.2.1, r4's own address on the east LAN, only the slash 24
  matches, so hop 2 is r2, at 10.0.1.1. Hop 3 of the first trace is r4, answering from 10.0.3.1, its address
  toward r2, because r4 sends its reply by its own route back to h1, which goes north.
mark: ["(none)", ["192.168.2.10 (", "10.0.2.1"], ["192.168.2.1 (", "10.0.1.1"], "10.0.3.1"]
```

```text
h1# traceroute -n 192.168.2.10
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  2.427 ms  2.397 ms  2.386 ms
 2  10.0.2.1  2.070 ms  2.078 ms  2.078 ms
 3  10.0.3.1  2.087 ms  2.087 ms  2.085 ms
 4  192.168.2.10  2.087 ms  2.086 ms  2.079 ms
h1# traceroute -n 192.168.2.1
traceroute to 192.168.2.1 (192.168.2.1), 30 hops max, 60 byte packets
 1  192.168.1.1  0.560 ms  0.515 ms  0.487 ms
 2  10.0.1.1  0.356 ms  0.362 ms  0.360 ms
 3  192.168.2.1  0.373 ms  0.376 ms  0.375 ms
```

Both rows are `Active`: different prefixes never compete, they simply both sit in the table. `Pref`
is SR Linux's word for distance (5 is its default for static routes; the lab gave the /32 a
preference of 20), and the next-hop column names the connected subnet each next hop is reached
through, wrapped onto a second line by the table's width (`indirect/local`).

The two traceroutes then show r1 choosing per packet. To `192.168.2.10` the /32 is the longest match, so hop 2 is r3 (`10.0.2.1`). To `192.168.2.1`, r4's own
address on the east LAN, only the /24 matches, so hop 2 is r2 (`10.0.1.1`). (Hop 3 of the first
trace is r4 answering from `10.0.3.1`, its address toward r2: r4 sends its reply by its own route
back to h1, which goes north.)

## Summary

- A router doesn't know the whole path. It looks at the destination's network and hands the packet to the next hop, and the next router decides again.
- The IP addresses stay the same along the path. Each router lowers the TTL and builds a new frame for the next link.
- When several rows match a packet, the longest prefix wins. The RIB holds every route, and the FIB holds only the winners.
- Routes come from connected interfaces, static configuration and routing protocols. For the same prefix, the source with the lowest distance wins.
- BFD sends small packets several times a second, so a router can notice a dead path that the link light doesn't show.
- IPv6 replaces ARP with Neighbor Discovery, and its routers never fragment. They drop a packet that is too big and tell the sender the size that fits.
- VRRP lets a second router take over the gateway address, so hosts don't have to change anything.
- VRFs keep several routing tables in one router, tunnels put one packet inside another, and policy-based routing looks at more than the destination.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Next hop | the neighboring router a packet is handed to, and the interface that leads there | One hop at a time |
| Routing table | the list of destination prefixes that says where to send packets for each | The routing table, row by row |
| Longest match | the rule that the most specific matching prefix wins | The routing table, row by row |
| Static route | a route someone typed in, which doesn't notice failures on its own | Where routes come from |
| Administrative distance or route preference | the rank of a route's source; the lowest wins for the same prefix | Which source wins? |
| Equal-Cost Multi-Path (ECMP) | using two equally good routes at once and splitting flows across them | Which source wins? |
| Bidirectional Forwarding Detection (BFD) | a small protocol that checks that a neighbor is still reachable | Noticing failure fast: BFD |
| Neighbor Discovery (ND) | the IPv6 messages that do ARP's job without broadcast | IPv6: what changes |
| Path MTU Discovery (PMTUD) | finding the smallest MTU on a path from Packet Too Big messages | IPv6 and big packets |
| Virtual Router Redundancy Protocol (VRRP) | two routers sharing one virtual gateway address | A gateway that doesn't fail: VRRP |
| Virtual Routing and Forwarding (VRF) | a separate routing table inside one router | Bending the rules: VRFs, tunnels and policy |
| Redistribution | copying routes from one source into another | Bending the rules: VRFs, tunnels and policy |

## Check your understanding

1. A router has `10.0.0.0/8`, `10.20.0.0/16` and `0.0.0.0/0`. Which row does a packet for
   `10.20.30.40` use, and which does one for `11.1.1.1` use?

   <details class="deeper"><summary>Answer</summary>

   `10.20.30.40` matches all three; the `/16` is longest, so it wins. `11.1.1.1` matches only the
   default route.

   </details>

2. A static route and OSPF both offer `192.168.5.0/24`. Which one goes into the FIB, and how would
   you make the static one a backup instead?

   <details class="deeper"><summary>Answer</summary>

   The static route, because its distance is lower. Give it a distance higher than OSPF's, and it
   floats: unused until the OSPF route disappears.

   </details>

3. BFD sends every 200 ms with a multiplier of 3. How long until a dead path is noticed?

   <details class="deeper"><summary>Answer</summary>

   About 600 ms: three missed packets of 200 ms each.

   </details>

4. Over a new tunnel, pings work but large file copies hang. What's the likely cause?

   <details class="deeper"><summary>Answer</summary>

   The tunnel's extra header has made the path MTU smaller, and the "too big" messages that would
   tell the sender aren't getting back, for example because something filters ICMP.

   </details>

## Where you'll see this

Four concept lessons in this module go deeper before each group of labs:

- `routing-reading-forwarding-and-liveness`: the IP forwarding pipeline, RIB vs FIB, longest-prefix match, recursive next hops, ECMP, and BFD in detail.
- `routing-reading-ipv6-nd-and-mtu`: IPv6 scopes, modified EUI-64, Neighbor Discovery, Neighbor Unreachability Detection, SLAAC, DAD, extension headers, and PMTUD.
- `routing-reading-gateway-and-route-choice`: VRRPv3 state machine and timers, vendor administrative distance, and redistribution loops and tags.
- `routing-reading-isolation-tunnels-and-policy`: VRFs and route leaking, GRE and IP-in-IP encapsulation, MTU overhead, and Policy-Based Routing.

And the hands-on labs:

- `routing-static`: next hops, the RIB and FIB, longest match, recursive next hops, floating
  statics and ECMP.
- `routing-bfd`: BFD states, timers and fast failover of a static route.
- `routing-ipv6-nd`: link-local addresses, neighbor discovery, SLAAC, DAD and DHCPv6.
- `routing-ipv6-mtu`: routers that don't fragment, Packet Too Big and PMTUD.
- `routing-vrrp`: a virtual gateway, priority and preemption.
- `routing-route-selection`: administrative distance and route preference.
- `routing-redistribution`: copying routes between sources, loops and tags.
- `routing-vrf-lite`: several routing tables, and leaking between them.
- `routing-tunnels`: GRE, the MTU cost and recursive routing.
- `routing-pbr`: routing on the source and the protocol.
- `routing-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Vinton G. Cerf and Robert E. Kahn, ["A Protocol for Packet Network Intercommunication"](https://www.cs.princeton.edu/courses/archive/fall06/cos561/papers/cerf74.pdf), IEEE Transactions on Communications, May 1974: how networks differed, the GATEWAY between them, Figure 2 (networks A, B, C and gateways M, N), the 8-bit network field and next-gateway choice (Introduction; One hop at a time).
- [Distances: FRR zebra](https://docs.frrouting.org/en/stable-10.4/zebra.html) (connected 0, static 1, EBGP 20, OSPF 110, IBGP 200); [Cisco administrative distance](https://www.cisco.com/c/en/us/support/docs/ip/border-gateway-protocol-bgp/15986-admin-distance.html) (same defaults); [Nokia SR Linux network instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html) (direct 0, static 5, OSPF internal 10, BGP 170) (Which source wins?).
- F. Baker (editor), [RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html), "Requirements for IP Version 4 Routers", June 1995 (Introduction); [§5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2): the router's forwarding walk-through; §5.2.4.3 pruning rules, §5.2.4.4 administrative preference 0–255 (255 = never use), §5.3.1 TTL.
- [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624.html): incremental update of the IPv4 header checksum.
- [RFC 1191 §4](https://www.rfc-editor.org/rfc/rfc1191.html#section-4): Fragmentation Needed carrying the next-hop MTU.
- [CIDR Report](https://www.cidr-report.org/as2.0/): size of the IPv4 routing table (about 1.09 million prefixes on 27 Dec 2026) (Introduction; The routing table, row by row).
- [Linux kernel: LC-trie implementation notes](https://docs.kernel.org/networking/fib_trie.html): the `fib_trie` forwarding table (Introduction; The routing table, row by row).
- P. Lapukhov, A. Premji and J. Mitchell (editor), [RFC 7938 §4.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-4.3), August 2016: fully routed data-center designs, down to the top-of-rack tier, more attractive as server counts exceed tens of thousands (Introduction).
- [Linux kernel: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html), opening section: the multi-tenancy use case (Introduction).
- [Linux kernel: ip-sysctl, `fib_multipath_hash_policy`](https://docs.kernel.org/networking/ip-sysctl.html): ECMP hash fields (0 = Layer 3, 1 = Layer 4).
- [RFC 5880 §4.1](https://www.rfc-editor.org/rfc/rfc5880.html#section-4.1): BFD Control packet fields; [RFC 5881 §4–§5](https://www.rfc-editor.org/rfc/rfc5881.html#section-4): UDP port 3784 and the TTL 255 check.
- [RFC 4291 §2.5.1](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.5.1): 64-bit interface identifiers (IPv6: what changes).
- [RFC 9568 §5–§7](https://www.rfc-editor.org/rfc/rfc9568.html#section-5): VRRPv3 packet, protocol 112, 224.0.0.18, TTL 255, timers (§6.1), virtual MAC (§7.3).

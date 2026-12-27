# MPLS basics

A service provider's core is a few dozen routers that carry traffic for thousands of customers.
Multiprotocol Label Switching (MPLS) is how most of those cores forward: on a short number stuck
in front of each packet, rather than on its Internet Protocol (IP) address. This module builds an MPLS core and then
runs private customer networks across it. This lesson comes first: the ideas and the words, with
no commands.

## The problem: every router looks at everything

In plain IP routing, every router on the path reads the destination address and looks it up in a
full routing table. In a provider's core that has two costs.

First, every core router must know every destination: all of its customers' routes, and often the
whole Internet table, close to a million Border Gateway Protocol (BGP) routes. Second, the
destination address is the only thing a router can act on. Two customers who both use
`192.168.1.0/24` can't share a core that only sees addresses.

What the core really needs to know is much simpler: "which exit of my network is this packet
heading for?" MPLS lets the edge answer that question once and write the answer on the packet.

### Where labels came from

In the mid-1990s the Internet was growing fast, and providers needed more bandwidth in their cores.
A router forwarding a packet had to search its table for the longest prefix that matched the
destination. The first framework draft of the Internet Engineering Task Force (IETF) working group
for MPLS, in May 1997, named that longest-prefix match as the work a label avoids. It also argued
that hardware which swaps short labels is simpler to build than hardware which forwards on IP
headers. Asynchronous Transfer Mode (ATM) switches already worked that way: they forwarded each
cell on a short number in its header.

Several vendors proposed ways to combine the two. Ipsilon Networks published its flow labels in May
1996 (RFC 1953): a labeled flow could be switched at the data link layer instead of being forwarded
at the network layer. In February 1997, engineers at Cisco published **tag switching** (RFC 2105),
which forwarded on an exact match of a short, fixed-length tag. None of these was a standard, and
the IETF's MPLS working group charter of April 1997 said a standard solution was needed.

Even the working group wasn't sure that speed alone justified the change: its 1999 framework draft
called the question of whether simpler forwarding makes faster routers "controversial". The answer
it standardized is about where the work is done. The MPLS architecture, RFC 3031 (January 2001),
puts it in one rule: **the edge assigns each packet to a Forwarding Equivalence Class (FEC), a group
of packets that leave by the same path, once; it writes the FEC on the packet as a label; and no
router after that analyzes the IP header again.** The rest of this lesson is that rule at work.

```show
title: "Search the table at every hop, or once at the edge"
text: Step through one packet crossing a core the 1990s way, then the way RFC 3031 settled on.
simplifies: "Four routers and one packet; the label value 19 is an example. Real routers of the time differed in how they searched their tables, and early label switching also ran on ATM switches."
stage:
  nodes:
    pe1: {at: [40, 120], label: "pe1 (edge)"}
    p1: {at: [240, 120], label: "p1"}
    p2: {at: [440, 120], label: "p2"}
    pe2: {at: [640, 120], label: "pe2 (exit)"}
  links: [pe1-p1, p1-p2, p2-pe2]
simulate:
  - caption: "Plain IP routing. Every router reads the destination address and searches its whole table for the longest matching prefix, at every hop."
    send: [{path: [pe1, p1, p2, pe2], label: "to 192.0.2.10", color: "#e8590c"}]
    ports:
      pe1:p1: {text: "longest-prefix match", tone: warn}
      p1:p2: {text: "longest-prefix match", tone: warn}
      p2:pe2: {text: "longest-prefix match", tone: warn}
  - caption: "The MPLS rule. pe1 does the search once and finds the packet's FEC: it leaves the network at pe2. It writes that on the packet as label 19."
    send: [{from: pe1, to: p1, label: "[19] to 192.0.2.10", color: "#1c7ed6"}]
    ports:
      pe1:p1: {text: "classify once: FEC = pe2", tone: info}
  - caption: "p1 and p2 look up label 19 by exact match, swap it and send the packet on. Neither reads the IP header."
    send: [{path: [p1, p2, pe2], label: "[19]", color: "#1c7ed6"}]
    ports:
      p1:p2: {text: "exact match on the label", tone: ok}
      p2:pe2: {text: "exact match on the label", tone: ok}
  - caption: "In the end that division of work became the standard: RFC 3031, in January 2001, after proposals from Ipsilon in 1996 and Cisco in 1997."
```

## A label: a sticky note on the packet

When a packet enters the core, the first router puts a 4-byte **label** in front of the IP header,
between it and the Ethernet header. Every router after that forwards on the label alone. It never
opens the IP header.

Think of a parcel hub. The first depot reads the full address once and sticks on a route code,
"belt 17". Every sorting belt after that only reads "belt 17"; it doesn't care what street the parcel is
going to.

The label's layout is fixed by Request for Comments (RFC) 3032, the MPLS encoding standard:

```figure
type: header
title: "MPLS label stack entry"
note: "Layout from RFC 3032 §2.1."
fields:
  - {name: "Label", bits: 20, highlight: true, about: "the number routers forward on; 0 to 15 are reserved"}
  - {name: "Traffic Class", bits: 3, short: TC, about: "priority for quality of service (called Experimental before RFC 5462)"}
  - {name: "Bottom of Stack", bits: 1, short: S, highlight: true, about: "1 on the last label, 0 when another label sits below"}
  - {name: "Time to Live", bits: 8, short: TTL, about: "counted down at each hop so loops die out"}
```

| Field | Size | What it's for |
|---|---|---|
| Label | 20 bits | the number routers forward on: 0 to 1,048,575; 0–15 are reserved |
| Traffic Class (TC) | 3 bits | the packet's priority, for quality of service |
| S | 1 bit | bottom of stack: 1 on the last label, so a packet can carry several |
| Time to Live (TTL) | 8 bits | counted down at each hop like the IP one, so loops die out |

A packet can carry more than one label, a **label stack**. Routers only look at the top one. You'll
need that for Virtual Private Networks (VPNs), later in this lesson.

How does a router know a label follows the Ethernet header at all? The Ethernet header's type field
says so: EtherType `0x8847` means "MPLS unicast" (IPv4 is `0x0800`). The label itself has no field
saying what sits under the stack, an IPv4 or IPv6 packet or an Ethernet frame. Only the router that
handed out the bottom label knows, because it chose that label for that purpose.

<details class="deeper"><summary>Going deeper: the reserved labels 0 to 15</summary>

Sixteen label values never name a destination; they are signals (RFC 3032 §2.1, IANA "Special-Purpose
MPLS Label Values"). The ones you'll meet:

| Label | Name | What it means |
|---|---|---|
| 0 | IPv4 explicit null | "pop me and do an IPv4 lookup"; keeps the TC bits on the last hop |
| 1 | Router Alert | "deliver this packet to the router's own software" (RFC 3032 §2.1) |
| 2 | IPv6 explicit null | the same as 0, for IPv6 |
| 3 | implicit null | only ever *advertised*, never seen on the wire: "pop before you send to me" |
| 7 | Entropy Label Indicator | the next label is random entropy for load balancing (RFC 6790) |
| 13 | Generic Associated Channel Label | a Generic Associated Channel message follows (RFC 5586) |
| 15 | Extension | the next label is from an extended reserved range (RFC 7274) |

So when a router lists "label 3" for a destination, it is telling you about penultimate hop popping,
which this lesson reaches below. Labels 16 and up are free for routers to allocate. Each
implementation reserves its own range: FRRouting (FRR) uses dynamic labels from 16 upward by default,
and SR Linux takes them from a configured label block.

</details>

## Push, swap, pop

The routers have names for their roles. A **Label Edge Router (LER)** sits at the edge, where IP
packets enter and leave the core. In provider networks it's called a **Provider Edge (PE)** router.
A **Label Switching Router (LSR)** forwards inside the core, and providers call it a **P** router.

Each router does one of three things to the top label:

- **push**: add a label (the ingress PE, where the packet enters);
- **swap**: replace the label with another one and send it on (each P router);
- **pop**: remove the label (at or near the exit).

Labels are **local**: each router picks its own numbers for the destinations it knows. So the
label changes at every hop, and that's why the P routers swap rather than pass it on unchanged.

```mermaid
flowchart TD
  A["pe1 · push 17<br/>IP packet for 10.255.0.4"] --> B["p1 · swap 17 → 22"]
  B --> C["p2 · swap 22 → 30"]
  C --> D["pe2 · pop 30<br/>IP lookup, deliver"]
```

The path the labels trace from one PE to another is a **Label Switched Path (LSP)**. An LSP runs in
one direction only: the way back is a second LSP, with labels of its own.

<details class="deeper"><summary>Going deeper: what happens to the TTL at push, swap and pop</summary>

The label's TTL does the same job as the IP TTL: each hop lowers it by one, and a packet that reaches
zero is dropped so a forwarding loop can't run forever. At the push, the ingress PE normally copies the
IP TTL (minus one) into the label. Each swap lowers the label TTL. At the pop, the router writes the
label's outgoing TTL into the IP header (RFC 3032 §2.4.2). So the IP TTL drops by the true number of
hops. RFC 3443 calls this the "uniform" model.

A pop that leaves another label underneath works differently on Linux, which runs these labs. RFC 3032
§2.4.2 has the router write its outgoing TTL into the label that is now on top. Linux writes
nothing: the exposed label keeps the TTL it had, and that router's hop isn't counted. Segment
routing repair stacks pop like this all the time; `srmpls-ti-lfa-ti-lfa-basics` shows a capture.

An operator can turn the copy off at the ingress; this is the "pipe" model. The label then starts at
a configured value (255 on Linux), and the IP TTL only drops at the PEs. A customer's `traceroute`
sees the whole core as one hop. The `mpls-ldp-ttl-traceroute` lab switches between the two.

</details>

## Tables: who decided which label?

A router keeps two label tables, and the labs show both.

- The **Label Information Base (LIB)** holds every label binding the router has heard of: its own
  for each destination, and the ones each neighbor has offered.
- The **Label Forwarding Information Base (LFIB)** holds only what it uses: "label 22 in, swap to
  30, send out of eth2 to p2". It's built from the LIB plus the routing table's best next hop.

An example, from the `mpls-ldp` labs (four routers in a line: pe1, p1, p2, pe2). p1 has heard two
labels for pe2's loopback `10.255.0.4/32`: 19 from p2 and 20 from pe1. The routing table says the best
next hop is p2, so only p2's 19 goes into the LFIB. p1 picked 19 as its *own* label for the same
destination, so its LFIB line reads "19 in, swap to 19, out to p2". The two 19s are a coincidence:
each router counts up from 16 by itself. pe1's 20 stays in the LIB, unused. It's ready in case the
Interior Gateway Protocol (IGP), the routing protocol inside the core, ever moves the path through pe1. p1's `show mpls ldp binding` shows both, one marked `In Use`:

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.255.0.4/32        10.255.0.1      19          20                no
ipv4 10.255.0.4/32        10.255.0.3      19          19               yes
```

```show
title: "p1's three tables for pe2's loopback"
text: "A throwaway run of mpls-ldp-lib-lfib: the routing table picks the next hop, the LIB holds every label heard, and the LFIB uses the one that matches."
scene:
  type: table
  from: "throwaway run of mpls-ldp-lib-lfib: show ip route, show mpls ldp binding, show mpls table on p1"
  refs: {"p1 LIB": {matches: "p1 routing table"}, "p1 LFIB": {built from: "p1 LIB"}}
simplifies: "One destination only, 10.255.0.4/32; the real LFIB has six lines."
tables:
  "p1 routing table":
    columns: [prefix, next hop, learned by]
    rows:
      - ["10.255.0.4/32", "10.0.2.1 (p2), eth2", "IS-IS, metric 30"]
  "p1 LIB":
    columns: [label from, their label, in use, matches]
    rows:
      - ["p2 (10.255.0.3)", "19", "yes", "10.255.0.4/32"]
      - ["pe1 (10.255.0.1)", "20", "no", ""]
  "p1 LFIB":
    columns: [in label, out label, next hop, built from]
    rows: []
simulate:
  - caption: "IS-IS decided the path: pe2's loopback is best reached via p2, out of eth2."
    mark: {"p1 routing table": {"10.255.0.4/32": info}}
  - caption: "LDP heard two labels for it: 19 from p2 and 20 from pe1. Only p2's matches the routing table's next hop, so only that one is in use."
    mark: {"p1 LIB": {"p2 (10.255.0.3)": ok, "pe1 (10.255.0.1)": muted}}
  - caption: "The LFIB gets one line: p1's own label 19 in, swap to p2's 19, out to 10.0.2.1. pe1's 20 waits in the LIB in case the path ever moves."
    tables: {"p1 LFIB": {set: [["19", "19", "10.0.2.1", "p2 (10.255.0.3)"]]}}
    mark: {"p1 LFIB": {"19": ok}}
```

The `Nexthop` column names the neighbor by its router ID, its loopback (`10.255.0.1` is pe1,
`10.255.0.3` is p2).
Keeping the unused bindings is called **liberal label retention**, and it's why MPLS can switch paths
as fast as the routing protocol does: the new label is already known.

A destination that gets one label, a set of packets all forwarded the same way, is a **Forwarding
Equivalence Class (FEC)**. In this module a FEC is almost always one PE's loopback address, such as
`10.255.0.4/32`.

## LDP: neighbors agreeing on labels

Somebody has to hand the labels out. The **Label Distribution Protocol (LDP)** does it between
neighbors. Each router finds its neighbors with Hello messages, opens a Transmission Control
Protocol (TCP) session to each one, then announces "for `10.255.0.4/32`, send me label 22".

The steps, with the defaults of FRRouting (FRR), which runs these labs (RFC 5036; FRR `ldpd/ldp.h`):

1. **Discovery.** Every 5 seconds, each router sends an LDP Link Hello in a User Datagram Protocol
   (UDP) packet to port 646 at `224.0.0.2`, the "all routers on this link" multicast address. A
   neighbor not heard for 15 seconds (the hold time) is forgotten.
2. **Session.** The router with the higher **transport address** (normally its loopback) opens a TCP
   connection to port 646 on the other's. Both send Initialization messages, then Keepalives; the
   session is `OPERATIONAL`.
3. **Label mapping.** Each router sends a Label Mapping message for each FEC it knows: a prefix and
   the label it picked. Because it advertises without being asked, this is called **downstream
   unsolicited** distribution.

The labs show each step: the session states in `mpls-ldp-discovery`, the mappings in
`mpls-ldp-lib-lfib`. A capture on p1's link to pe1 confirms the defaults. Each side sends a Hello
every 5 seconds, with IP TTL 1 so it never leaves the link. Each Hello carries `Hold Time: 15s` and an
IPv4 Transport Address type-length-value (TLV) field holding the sender's loopback. p1's TCP
sessions (`ss -tn`) show the rule in step 2. Towards pe1 (`10.255.0.1`), p1 (`10.255.0.2`) has the
higher address, so p1 opened the connection from a random port to pe1's 646. Towards p2
(`10.255.0.3`), p2 has the higher address and opened it to p1's 646.

Every LDP message travels inside a **protocol data unit (PDU)** with a 10-byte header (RFC 5036 §3.1).
pe1's Hello:

```figure
type: header
title: "LDP PDU header of pe1's Hello"
note: "Layout from RFC 5036 §3.1."
fields:
  - {name: Version, bits: 16, value: 1}
  - {name: PDU Length, bits: 16, value: 38, about: "Bytes after this field: the LDP Identifier and one Hello message"}
  - {name: LSR ID, bits: 32, value: 10.255.0.1, highlight: true, about: "The router's ID, its loopback"}
  - {name: Label Space, bits: 16, value: 0, about: "0 = one label space for the whole router (platform-wide)"}
```

`tcpdump` prints the last two fields together as `Label-Space-ID: 10.255.0.1:0`, the form the `show`
commands use too.

```show
title: "Labels for pe2's loopback, handed upstream"
text: Step through downstream unsolicited distribution for 10.255.0.4/32, with the labels from the mpls-ldp lab.
simplifies: Only the mappings for one destination are drawn; every router also advertises its other routes, to every LDP neighbor.
stage:
  nodes:
    pe1: {at: [40, 120], label: "pe1"}
    p1: {at: [240, 120], label: "p1"}
    p2: {at: [440, 120], label: "p2"}
    pe2: {at: [640, 120], label: "pe2 (10.255.0.4)"}
  links: [pe1-p1, p1-p2, p2-pe2]
tables:
  "p1: bindings for 10.255.0.4/32":
    columns: [from, label, in use]
    rows: []
simulate:
  - caption: "pe2 owns 10.255.0.4. It tells p2: send me label 3, implicit null, meaning send me no label at all."
    send: [{from: pe2, to: p2, label: "10.255.0.4 → 3 (imp-null)", color: "#2b8a3e"}]
  - caption: "p2 picks its own label, 19, and advertises it to p1 without being asked: downstream unsolicited."
    send: [{from: p2, to: p1, label: "10.255.0.4 → 19", color: "#2b8a3e"}]
    tables: {"p1: bindings for 10.255.0.4/32": {set: [[p2, "19", "yes (IGP next hop)"]]}}
  - caption: "p1 picks its own label, also 19 by chance, and advertises it to both neighbors. pe1 will push 19."
    send:
      - {from: p1, to: pe1, label: "10.255.0.4 → 19", color: "#2b8a3e"}
      - {from: p1, to: p2, label: "10.255.0.4 → 19", color: "#868e96"}
  - caption: "pe1 advertises its label too, 20, even though it is upstream. p1 keeps it unused: liberal label retention."
    send: [{from: pe1, to: p1, label: "10.255.0.4 → 20", color: "#868e96"}]
    tables: {"p1: bindings for 10.255.0.4/32": {set: [[pe1, "20", "no (kept)"]]}}
```

LDP doesn't choose paths. The IGP, here Intermediate System to
Intermediate System (IS-IS), has already chosen them. LDP only attaches labels to the paths the IGP
picked. That's why an MPLS core always runs an IGP underneath. It's also why LDP and the IGP must agree.
If the IGP sends traffic over a link where LDP isn't up yet, packets arrive with no label to swap
and are dropped.

```mermaid
sequenceDiagram
  participant P1 as p1
  participant P2 as p2
  participant PE2 as pe2
  PE2->>P2: for 10.255.0.4, send me label 3 (pop)
  P2->>P1: for 10.255.0.4, send me label 22
  Note over P1,PE2: labels flow upstream, traffic flows downstream
```

## Penultimate hop popping

Look at the last hop in the diagram above. pe2 asks p2 for label 3, which is a reserved value,
**implicit null**. It means "don't send me a label at all: pop it before it reaches me".

That's **Penultimate Hop Popping (PHP)**: the router before the last one pops the label. The exit
PE then does a single IP lookup instead of a label lookup followed by an IP lookup. Saving one
lookup mattered on older hardware, and it's still the default.

In the `mpls-ldp` lab, one ping from pe1's loopback to pe2's crosses the core like this. Captures
on p2's two links show label 19 arriving from p1 and a plain IP packet leaving towards pe2.

```show
title: "One ping across the core, as captured"
text: Step through pe1's echo request to 10.255.0.4 with the labels and TTLs captured in the mpls-ldp lab.
simplifies: The reply takes its own LSP back, with labels of its own (pe2 pushes 17).
stage:
  nodes:
    pe1: {at: [40, 120], label: "pe1"}
    p1: {at: [240, 120], label: "p1"}
    p2: {at: [440, 120], label: "p2"}
    pe2: {at: [640, 120], label: "pe2 (10.255.0.4)"}
  links: [pe1-p1, p1-p2, p2-pe2]
tables:
  "label operation":
    columns: [router, in, out]
    rows: []
simulate:
  - caption: "pe1's route for 10.255.0.4 says encap mpls 19: push 19 and send to p1. The label TTL starts at 64, the ping's IP TTL."
    send: [{from: pe1, to: p1, label: "[19] TTL 64", color: "#1c7ed6", pdu: {proto: MPLS + IPv4, label: 19, label TTL: 64, destination: 10.255.0.4}, tag: [label]}]
    tables: {"label operation": {set: [[pe1, "IP packet", "push 19"]]}}
  - caption: "p1's LFIB: 19 in, swap to 19, out to p2. It lowers the label TTL to 63 and never reads the IP header."
    send: [{from: p1, to: p2, label: "[19] TTL 63", color: "#1c7ed6", pdu: {proto: MPLS + IPv4, label: 19, label TTL: 63}, tag: [label]}]
    tables: {"label operation": {set: [[p1, "19", "swap 19"]]}}
  - caption: "p2's LFIB: 19 in, implicit-null out. p2 is the penultimate hop, so it pops the label and sends plain IP."
    send: [{from: p2, to: pe2, label: "IPv4, no label", color: "#2b8a3e", pdu: {proto: IPv4, destination: 10.255.0.4}}]
    tables: {"label operation": {set: [[p2, "19", "pop (implicit-null)"], [pe2, "IP packet", "deliver locally"]]}}
```

The cost is that the priority bits in the label go with it. If the exit PE needs them, it can ask
for **explicit null**, label 0 for IPv4 (2 for IPv6): the label stays on, carrying its TC bits, and
the exit pops it itself. The `mpls-ldp-php-explicit-null` lab compares the two.

## Why a label-switched core needs no BGP

Now the payoff. The PEs learn customer and Internet routes with BGP, but the next hop of each of
those routes is the far PE's loopback, say `10.255.0.4`. The ingress PE pushes the label of the LSP
to that loopback, and the P routers swap labels all the way there.

The P routers only need routes and labels for the PE loopbacks: a few dozen entries. They don't run
BGP at all. This is the **BGP-free core**, and it's the main reason providers adopted MPLS.

## L3VPN: many customers, one core

A **Layer 3 Virtual Private Network (L3VPN)** is a private routed network that a provider sells to a
customer, connecting their sites across the shared core. Two customers' networks must stay apart
even when they use the same private addresses, which is common.

The pieces of the picture:

- **Customer Edge (CE)**: the customer's own router at each site. It runs ordinary routing with the
  PE and knows nothing about MPLS.
- **Virtual Routing and Forwarding (VRF)**: a separate routing table inside the PE, one per
  customer. The interface facing customer A belongs to VRF A, so A's routes never land in B's
  table. It's like a building with a separate post room for each company.

```mermaid
flowchart TD
  CEA1["ce-a1 · site A1"] --> V1["pe1 · VRF cust-a"]
  CEB1["ce-b1 · site B1"] --> W1["pe1 · VRF cust-b"]
  V1 --> CORE["shared MPLS core:<br/>p1, p2"]
  W1 --> CORE
  CORE --> V2["pe2 · VRF cust-a"]
  CORE --> W2["pe2 · VRF cust-b"]
```

## Route Distinguisher and Route Target

The PEs carry VPN routes between them with BGP extended for more address types, **Multiprotocol
BGP (MP-BGP)**. That raises two questions.

**How does BGP keep two copies of 192.168.1.0/24 apart?** With a **Route Distinguisher (RD)**, an
8-byte value written in front of the prefix: `10.255.0.1:100:192.168.1.0/24` and
`10.255.0.1:200:192.168.1.0/24` are now different routes. The RD only makes routes unique. It says
nothing about where a route goes.

<details class="deeper"><summary>Going deeper: what a VPN route looks like inside BGP</summary>

MP-BGP (RFC 4760) carries routes of other kinds in two new attributes, MP_REACH_NLRI and
MP_UNREACH_NLRI, each labeled with an Address Family Identifier (AFI) and a Subsequent Address Family Identifier (SAFI).
VPN IPv4 routes ("VPNv4") use AFI 1, SAFI 128 (RFC 4364 §4.3.4). Each VPNv4 route on the wire is:

| Part | Size | Example |
|---|---|---|
| VPN label | 3 bytes (20-bit label, then 3 unused bits and a bottom-of-stack bit) | `80` |
| Route Distinguisher | 8 bytes: 2-byte type, 6-byte value | type 1, `10.255.0.1:100` |
| IPv4 prefix | 0–4 bytes, as many as the prefix length needs | `192.168.1.0/24` |

The RD has three types (RFC 4364 §4.2): type 0 is a 2-byte Autonomous System (AS) number and a 4-byte number
(`65000:100`), type 1 an IPv4 address and a 2-byte number (`10.255.0.1:100`), type 2 a 4-byte AS
number and a 2-byte number. Using the PE's own loopback (type 1) gives every PE a different RD for
the same VRF, which lets a route reflector keep both PEs' copies of a site's route.

The Route Target is an 8-byte **extended community** (RFC 4360): 2 bytes of type (`0x0002` for an AS
number then a 4-byte value), then the value, written `65000:100`.

</details>

**Which VRF should a received route go into?** That's the job of the **Route Target (RT)**, a tag
attached to the route, such as `RT:65000:100`. A VRF **exports** its routes with one or more RTs and
**imports** every route carrying an RT on its import list.

| | Route Distinguisher | Route Target |
|---|---|---|
| Question it answers | "is this the same route?" | "who should get this route?" |
| Where it lives | part of the prefix | a tag on the route (an extended community) |
| Example | `10.255.0.1:100` | `65000:100` |

Because the RT is a list, not a single tag, you can build more than full meshes. A hub VRF imports
every spoke's RT while spokes import only the hub's; a shared-services VRF can be imported by every
customer while the customers still can't reach each other. The `mpls-l3vpn-topologies` series
builds both.

```show
title: "RD and RT on the two PEs of one VPN"
text: "A throwaway run of mpls-l3vpn-rd-rt-labels: VRF cust-a on pe1 and pe2, and what pe1's VPN table holds."
scene:
  type: table
  from: "throwaway run of mpls-l3vpn-rd-rt-labels: running-config and show bgp ipv4 vpn on pe1"
simplifies: "Only the customer LANs are shown; each PE also exports its CE's loopback."
tables:
  "VRF cust-a":
    columns: [PE, RD, RT out, RT in]
    rows:
      - [pe1, "10.255.0.1:100", "65000:100", "65000:100"]
      - [pe2, "10.255.0.3:100", "65000:100", "65000:100"]
  "pe1 VPN table":
    columns: [prefix, RD, RT, VPN label]
    rows:
      - ["192.168.1.0/24", "10.255.0.1:100", "65000:100", "144"]
      - ["192.168.2.0/24", "10.255.0.3:100", "65000:100", "144"]
simulate:
  - caption: "Each PE writes its own loopback into the RD, so the same VRF has a different RD on each PE. That only keeps the routes apart inside BGP."
    mark: {"VRF cust-a": {pe1: {RD: info}, pe2: {RD: info}}}
  - caption: "Both export and import RT 65000:100. pe1 sees pe2's 192.168.2.0/24 with RD 10.255.0.3:100 and RT 65000:100; the RT matches cust-a's import list, so the route goes into cust-a."
    mark: {"pe1 VPN table": {"192.168.2.0/24": {RT: ok}}, "VRF cust-a": {pe1: {RT in: ok}}}
  - caption: "The VPN label, 144 on both here, tells the egress PE which VRF a packet is for. Each PE picks its own; they match only by chance."
    mark: {"pe1 VPN table": {"192.168.2.0/24": {VPN label: info}}}
```

## Two labels on the wire

An L3VPN packet crossing the core carries a stack of two labels:

- the **outer** (transport) label gets it to the right PE, swapped hop by hop, from LDP;
- the **inner** (VPN) label tells that PE which VRF the packet belongs to. The far PE chose it and
  advertised it with the VPN route in MP-BGP. Its S bit is 1: it is the bottom of the stack.

The P routers only ever see the outer label. After PHP removes it on the last hop, the exit PE sees
the VPN label, picks the VRF, pops it and does an IP lookup in that customer's table.

```mermaid
block-beta
  columns 1
  a["Ethernet header"]
  b["outer label 17 · S=0 · to pe2"]
  c["inner label 80 · S=1 · VRF cust-a"]
  d["IP packet 192.168.1.10 → 192.168.2.10"]
```

Each label adds 4 bytes, so a full 1,500-byte customer packet with two labels needs 1,508 bytes on
the core's links. If the core's Maximum Transmission Unit (MTU) is too small, big packets fail while
small pings still work, and nothing in the routing tables looks wrong. The `mpls-ldp-mtu-label-stack`
lab measures it.

## Reference

- [RFC 3031](https://www.rfc-editor.org/rfc/rfc3031): MPLS architecture (LSR, LER, FEC, label retention); §2.1: a packet is assigned to a FEC once, at ingress, and its network layer header is not analyzed again; January 2001)
- [RFC 1953](https://www.rfc-editor.org/rfc/rfc1953): Ipsilon's flow labels, May 1996: a labeled flow can be switched at the data link layer instead of forwarded at the network layer (abstract, §1)
- [RFC 2105](https://www.rfc-editor.org/rfc/rfc2105): Cisco tag switching, February 1997: Internet growth demands more bandwidth in ISPs (§1); forwarding by exact match on a short fixed-length tag (§3)
- [IETF 38 MPLS working group charter, April 1997](https://ietf.org/proceedings/38/97apr-final/xrtftr90.htm): no label-swapping solution was standards-based, so a standard one was necessary
- [draft-ietf-mpls-framework-00, May 1997](https://datatracker.ietf.org/doc/html/draft-ietf-mpls-framework-00.txt): longest-prefix match at Layer 3 nodes, label-swapping hardware arguably simpler to build (§3.1); ATM labels are VPI/VCIs (§2.1)
- [draft-ietf-mpls-framework-05, September 1999](https://datatracker.ietf.org/doc/html/draft-ietf-mpls-framework): whether simpler forwarding gives faster routers is "controversial"
- [RFC 3443](https://www.rfc-editor.org/rfc/rfc3443): TTL processing, uniform and pipe models
- [RFC 5036](https://www.rfc-editor.org/rfc/rfc5036): LDP (discovery, session, label mapping, port 646)
- [RFC 4364 §4.1–4.3.4](https://www.rfc-editor.org/rfc/rfc4364#section-4.2): VPN-IPv4 addresses, Route Distinguisher types, AFI 1 / SAFI 128
- [RFC 4360 §3.1, §4](https://www.rfc-editor.org/rfc/rfc4360#section-4): extended communities, Route Target type 0x0002
- [RFC 4760 §3, §4](https://www.rfc-editor.org/rfc/rfc4760#section-3): MP_REACH_NLRI and MP_UNREACH_NLRI with AFI and SAFI
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277#section-2): the 3-byte label field in labeled NLRI
- [IANA Special-Purpose MPLS Label Values](https://www.iana.org/assignments/mpls-label-values/mpls-label-values.xhtml): labels 0–15 and their RFCs
- [RFC 3032 §2.1, §2.4, §5](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): label stack entry, reserved labels, TTL at push and pop, EtherType 0x8847
- [Linux net/mpls/af_mpls.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): `mpls_forward()` decrements only the top label's TTL and writes nothing on a pop that exposes another label; `mpls_egress()` sets the IP TTL on the last pop
- [RFC 5036 §2.5.2, §3.1](https://www.rfc-editor.org/rfc/rfc5036#section-3.1): the higher transport address plays the active role; the 10-byte PDU header, PDU Length excluding Version and itself
- Live output from the `mpls-ldp` lab at `mpls-ldp-lib-lfib` (FRR 10.4.1, kernel 6.8): `show mpls ldp binding` and `show mpls table` on every router, `ss -tn` on p1, `tcpdump -v udp port 646` on p1's eth1, and a captured ping on p2's eth1 and eth2
- [FRR source ldpd/ldp.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp.h): Hello interval 5 s, link hold time 15 s, session KeepAlive 180 s
- [Nokia SR Linux: Configuring LDP](https://documentation.nokia.com/srlinux/24-7/books/mpls/configuring-ldp.html): LDP uses a configured dynamic label block

## Seen in a running lab

In `mpls-ldp-lib-lfib`, LDP runs on `pe1`, `p1`, `p2` and `pe2`, and every router has a label for
`h2`'s subnet `192.168.2.0/24`. Follow one packet's labels from `pe1` to `pe2`:

```text
pe1# show ip route 192.168.2.0/24
Routing entry for 192.168.2.0/24
  Known via "isis", distance 115, metric 40, best
...
  * 10.0.1.1, via eth1, label 21, weight 1

p1# show mpls table
 Inbound Label  Type  Nexthop   Outbound Label
 -----------------------------------------------
...
 21             LDP   10.0.2.1  19

p2# show mpls table
 Inbound Label  Type  Nexthop   Outbound Label
 -----------------------------------------------
...
 19             LDP   10.0.3.1  implicit-null
```

`pe1` learns the route from the IGP (IS-IS here) and adds `label 21`: that is the push. `p1` reads
only the label: a packet arriving with `21` leaves towards `p2` (`10.0.2.1`) with `19`, the swap.
`p2` is the hop before `pe2`, which asked for implicit null, so `p2` pops the label and `pe2`
receives a plain IP packet. Each router picked its own number: `21` means `192.168.2.0/24` only
on `p1`, and the numbers can differ in your run.

## Check your understanding

1. p1 receives a packet with label 22 and swaps it to 30. Why doesn't it simply keep label 22?

   <details class="deeper"><summary>Answer</summary>

   Labels are local: 22 is the number p1 asked for, and the next router, p2, picked its own number,
   30, for the same destination. Each router only understands the labels it handed out itself.

   </details>

2. A P router has no BGP and no customer routes. How does it forward a packet for a customer's
   `192.168.2.10`?

   <details class="deeper"><summary>Answer</summary>

   It never reads that address. It swaps the outer label of the LSP to the exit PE's loopback. Only
   the PEs know customer routes.

   </details>

3. Two customers both use `192.168.1.0/24`. Which value keeps the two routes apart in BGP, and which
   one decides which VRF each lands in?

   <details class="deeper"><summary>Answer</summary>

   The Route Distinguisher makes them two different routes. The Route Target decides which VRF
   imports each.

   </details>

4. The exit PE asks for implicit null. Which router pops the transport label, and how many labels
   does the exit PE receive on an L3VPN packet?

   <details class="deeper"><summary>Answer</summary>

   The router before it pops the transport label (PHP), so the exit PE receives one label: the VPN
   label it chose itself.

   </details>

## Where you'll see this

- `mpls-ldp-discovery` (and the `mpls-ldp` series): labels, push, swap and pop, the LIB and LFIB, LDP sessions, PHP, explicit null, label filtering, TTL propagation, MTU, and LDP–IGP sync.
- `mpls-l3vpn-bgp-free-core` (and the `mpls-l3vpn` series): VRFs, the RD and RT, MP-BGP VPN routes, the two-label stack, per-nexthop labels, PE–CE OSPF, local VRF leaking, and MPLS TC bits.
- `mpls-l3vpn-topologies-overlapping-prefixes` (and the `mpls-l3vpn-topologies` series): Route Target policy for overlapping prefixes, hub-and-spoke, extranet and shared services.
- `mpls-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.
- `srmpls-segment-routing-prefix-node-sids`: the same labels, handed out without LDP.

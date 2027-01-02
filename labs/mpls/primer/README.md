# MPLS basics

## Introduction

**What MPLS is.** A service provider's core carries traffic for many customers. Multiprotocol Label Switching (MPLS)
is a way for such a core to forward: on a short number stuck
in front of each packet, rather than on its Internet Protocol (IP) address. This module builds an MPLS core and then
runs private customer networks across it. This lesson comes first: the ideas and the words, with
no commands.

**The problem it solves.** In plain IP routing, every router on a path reads the destination address
and searches its whole routing table again, so every router in a provider's core has to know every
destination. And an address is all a router can act on, so two customers who use the same private
addresses can't share that core. MPLS lets the edge of the network decide once where a packet is
going and write the answer on it. The first section below puts numbers on the problem.

**Where it came from.** Bruce Davie, who joined Cisco in 1995, recalls that his team was asked to
find a way to combine the short numbers of Asynchronous Transfer Mode (ATM) switches with the
prefixes of IP routers. Early in 1996 his colleague Yakov Rekhter circulated a two-page memo on what
became tag switching: give each IP prefix a short label, and forward on the label
([Davie, 2024](https://www.theregister.com/2024/12/14/mpls_traceroute_history/)). Girish
Chandranmenon and George Varghese had already published the core idea in 1995, as "threaded
indices". Davie calls them the true inventors of that part.

**Several answers at once.** Several vendors proposed ways to combine IP routing with label swapping. Ipsilon
Networks published its flow labels in May 1996 (RFC 1953): a labeled flow could be switched at the
data link layer instead of being forwarded at the network layer. Toshiba described a router with a
cell switch inside ([RFC 2098](https://www.rfc-editor.org/rfc/rfc2098.html)). And engineers at Cisco
published **tag switching** (RFC 2105), which forwarded on an exact match of a short, fixed-length
tag. Both came out in February 1997.

**One standard.** None of these was a standard. The Internet Engineering Task Force (IETF) started
its MPLS working group in March 1997 ([IETF Datatracker](https://datatracker.ietf.org/wg/mpls/history/)).
Its charter of April 1997 said a standard solution was needed, and listed four hopes: routing that
scales better, more flexible services, more performance, and simpler integration of routers with
cell switches. The group's first framework draft, in May 1997, named the longest-prefix match as
the work a label avoids. It also argued that hardware which swaps short labels is arguably simpler
to build than hardware which forwards on IP headers. RFC 3031, the architecture, followed in January 2001. Its authors were Eric Rosen, Arun
Viswanathan and Ross Callon. The first specification of the Label Distribution Protocol (LDP),
RFC 3036, came out the same month.

**Virtual private networks came next.** The design for carrying customers' private networks across
an MPLS core is Eric Rosen's and Yakov Rekhter's, published from Cisco in March 1999
([RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html)). The lesson on L3VPN architecture,
`mpls-reading-l3vpn-architecture`, tells that story.

**Where it's used today.** The services built on MPLS are current standards. BGP/MPLS IP Virtual
Private Networks (VPNs) carry each customer's routes in the Border Gateway Protocol (BGP) and its
packets on labels ([RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html), 2006), and Ethernet
VPNs (EVPN) are defined as BGP MPLS-based ([RFC 7432](https://www.rfc-editor.org/rfc/rfc7432.html),
2015). Segment Routing, the newer way to hand out labels, runs on the MPLS architecture with no
change to the forwarding plane: a segment is an MPLS label
([RFC 8402](https://www.rfc-editor.org/rfc/rfc8402.html), abstract). The same labels run on open
source: this module's labs use the Linux kernel's MPLS forwarding and FRRouting (FRR).

**Where this lesson fits.** This is the first lesson of the MPLS and L3VPN module. It teaches the
ideas and the words, with no commands. `mpls-reading-mpls-and-ldp` then goes deeper into the label
and LDP, and `mpls-ldp-discovery` is the first hands-on lab. The L3VPN part starts at
`mpls-reading-l3vpn-architecture`, and the `srmpls` module hands out the same labels with Segment Routing.

## Before you start

This is the first lesson of the module, and it needs no MPLS knowledge. It assumes three ideas from
the routing lessons:

- **Routing basics:** a router keeps a routing table, picks the longest prefix that matches a
  destination, and sends the packet to a next hop. A loopback is an address that belongs to the
  router itself rather than to one of its links.
- **IS-IS or OSPF basics:** an interior routing protocol finds the shortest path between the routers
  of one network.
- **BGP basics:** BGP carries routes between networks, and each route names a next hop.

## The problem: every router looks at everything

In plain IP routing, every router on the path reads the destination address and looks it up in a
full routing table. In a provider's core that has two costs.

First, every core router must know every destination: all of its customers' routes, and often the
whole Internet table. That was between 1,040,000 and 1,050,000 IPv4 Border Gateway Protocol (BGP)
routes at the start of 2026 ([APNIC Blog, 2026](https://blog.apnic.net/2026/01/08/bgp-in-2025/)). Second, the
destination address is the only thing a router can act on. Two customers who both use
`192.168.1.0/24` can't share a core that only sees addresses.

What the core really needs to know is much simpler: "which exit of my network is this packet
heading for?" MPLS lets the edge answer that question once and write the answer on the packet.

### Where labels came from

In the mid-1990s the Internet was growing fast, and providers needed more bandwidth in their cores.
A router forwarding a packet had to search its table for the longest prefix that matched the
destination. Asynchronous Transfer Mode (ATM) switches did something simpler: they forwarded each
cell on a short number in its header. MPLS grew out of several proposals to combine the two. (The
Introduction names the proposals and the people.)

Speed alone was not a safe reason to change. The working group's own 1999 framework draft called the question of
whether simpler forwarding makes faster routers "controversial". The answer that became the standard
is about where the work is done. The MPLS architecture, RFC 3031 (January 2001), puts it in one rule: **the edge assigns each packet to a Forwarding Equivalence Class (FEC), a group
of packets that leave by the same path, once; it writes the FEC on the packet as a label; and no
router after that analyzes the IP header again.** The rest of this lesson is that rule at work.

RFC 3031 lists several gains beyond speed
([RFC 3031 §2.1](https://www.rfc-editor.org/rfc/rfc3031.html#section-2.1)):

- **The edge can use anything it knows.** A router that reads only IP headers can act only on what the
  header says. The edge router also knows which port a packet came in on, and can choose the label by that.
  This is what later lets two customers with the same addresses share a core.
- **The rules can grow without touching the core.** However complicated the edge's sorting gets, the
  routers in the middle still only look up a label.
- **A packet can be sent along a chosen path.** The label stands for the path, so the packet doesn't
  have to carry a list of routers.

None of this is free. The core now has a second set of tables beside the routing table, and
something has to fill them in. Every label adds bytes to every packet. And a new kind of fault
appears: the route is fine, but the label path under it is broken. (This paragraph is the lesson's
own reasoning, not RFC 3031's.)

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

As an analogy, think of a parcel hub. The first depot reads the full address once and sticks on a route code,
"belt 17". Every sorting belt after that only reads "belt 17"; it doesn't care what street the parcel is
going to.

A router in the middle has to answer four questions from those 4 bytes. Where does this packet go? How
urgent is it? Is there another label underneath? Has it been going round in circles? Each question gets
one field. The layout is fixed by Request for Comments (RFC) 3032, the MPLS encoding standard:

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

That missing field has a price. RFC 3032 requires that the type of packet can be worked out from the bottom
label, so a router must not use one label for two kinds of payload it can't tell apart. A router in the middle of
the path usually has no need to know. But if it can't deliver a packet and can't tell what kind it is, it must
discard it silently, with no error message to the sender ([RFC 3032 §2.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.2)).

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
implementation reserves its own range: FRRouting (FRR) uses dynamic labels from 16 upward by default
(FRR 10.4 zebra label manager source), and on Nokia SR Linux the Label Distribution Protocol (LDP, covered below) uses a dynamic label block that
the operator configures ([Nokia SR Linux MPLS guide](https://documentation.nokia.com/srlinux/26-3/books/mpls/configuring-mpls.html)).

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
label changes at every hop, and that's why the P routers swap rather than pass it on unchanged. RFC 3031
calls a label "locally significant": the value is arbitrary, and its meaning is agreed only between the router
that sends it and the one that receives it ([RFC 3031 §3.1](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.1)).

An analogy, ours and not the RFC's: cloakroom tickets. Two theaters can both
hand out ticket 19, because each ticket is only ever read by the cloakroom that issued it. So no
central office has to number the whole network. By the same reasoning (also ours), a label
value means nothing until you know which router gave it out, so you follow a path one table at a time.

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
label's outgoing TTL into the IP header (RFC 3032 §2.4.3). So the IP TTL drops by the true number of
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

Suppose three neighbors each offer you a label for the same destination. You will use one of them today. Do
you throw the other two away, or write them down in case the route changes tomorrow? That choice is why
there are two tables: one for everything heard, one for what is in use. (The framing is the lesson's own.)

A router keeps two label tables, and the labs show both.

- The **Label Information Base (LIB)** holds every label binding the router has heard of: its own
  for each destination, and the ones each neighbor has offered.
- The **Label Forwarding Information Base (LFIB)** holds only what it uses: "label 22 in, swap to
  30, send out of eth2 to p2". It's built from the LIB plus the routing table's best next hop.

An example, from the `mpls-ldp` labs (four routers in a line: pe1, p1, p2, pe2). p1 has heard two
labels for pe2's loopback `10.255.0.4/32`: 19 from p2 and 20 from pe1. The routing table says the best
next hop is p2, so only p2's 19 goes into the LFIB. p1 picked 19 as its *own* label for the same
destination, so its LFIB line reads "19 in, swap to 19, out to p2". The two 19s are a coincidence:
each router counts up from 16 by itself.

pe1's 20 stays in the LIB, unused. It's ready in case the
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
Keeping the unused bindings is called **liberal label retention**. When the route moves to another neighbor,
that neighbor's label is already known, so the router can use it at once. The opposite, **conservative
label retention**, drops the spare labels and has to get one again after a change. RFC 3031 states
the trade-off plainly: liberal adapts more quickly to routing changes, while conservative has many fewer
labels to maintain ([RFC 3031 §3.8](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.8)).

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
picked. That's why an LDP core always runs an IGP underneath. It's also why LDP and the IGP must agree.
Say a link comes back after a repair. The IGP starts using it at once, but LDP hasn't exchanged labels over
it yet. The label path now has a hole in it, and services that depend on labels, such as VPNs, fail there.
LDP can't fix this by itself. It isn't a routing protocol and can't send the traffic another
way ([RFC 5443 §1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1)). The fix, LDP–IGP synchronization, makes the IGP avoid such a link until LDP is ready; this module has a
lab on it.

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
PE then does a single IP lookup instead of a label lookup followed by an IP lookup.

RFC 3031 gives two reasons. The first is about meaning: the label's job is to get the packet to the exit.
Once the router before the exit has decided to send it there, the label "no longer has any function".
The second is about building fast routers. Without PHP the exit has to do two lookups on the same packet. If a
designer can count on one lookup per packet, the forwarding code is simpler and its time budget is
known in advance ([RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16)).

Why does pe2 have to ask? Because p2 can't tell that it is next to last. It only sees a neighbor
that hands out labels. The request also protects old equipment: some hardware might not be able to pop a label at all, so
the RFC didn't make popping automatic.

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

The cost is that the priority bits in the label go with it: PHP leaves the egress unable to see the outer label's Differentiated Services (Diff-Serv) information, which is what those bits carry ([RFC 3270 §2.6.1](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.1)). If the exit PE needs them, it can ask
for **explicit null**, label 0 for IPv4 (2 for IPv6): the label stays on, carrying its TC bits, and
the exit pops it itself. The `mpls-ldp-php-explicit-null` lab compares the two.

## Why a label-switched core needs no BGP

Now the payoff. The PEs learn customer and Internet routes with BGP, but the next hop of each of
those routes is the far PE's loopback, say `10.255.0.4`. The ingress PE pushes the label of the LSP
to that loopback, and the P routers swap labels all the way there.

The P routers only need routes and labels for the PE loopbacks, one per PE. They don't run
BGP at all. This is the **BGP-free core**. For VPNs it is essential. If every backbone router had to
hold every customer's routes, the number of customers would be capped by what one router can store. The
VPN standard calls that a severe scalability problem ([RFC 4364 §1.5](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.5)).

The cost is that the core can no longer rescue a packet that loses its label. A P router that receives a bare IP
packet for a customer has no route for it and drops it. So in a BGP-free core, a broken label path is an
outage for the customer, even while every routing protocol on the P router looks healthy. (This is
our reasoning, from RFC 4364 §1.5.)

## L3VPN: many customers, one core

A **Layer 3 Virtual Private Network (L3VPN)** is a private routed network that a provider sells to a
customer, connecting their sites across the shared core. Two customers' networks must stay apart
even when they use the same private addresses, which is common.

The pieces of the picture:

- **Customer Edge (CE)**: the customer's own router at each site. It runs ordinary routing with the
  PE and knows nothing about MPLS.
- **Virtual Routing and Forwarding (VRF)**: a separate routing table inside the PE, one per
  customer. The interface facing customer A belongs to VRF A, so A's routes never land in B's
  table. As an analogy, it's like a building with a separate post room for each company.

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
the same VRF. The lesson's reasoning: a route reflector then sees two different routes instead of two copies of one, so it can keep both PEs' copies of a site's route.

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

Why two values, when one might do? The authors considered it. You could drop the Route Target and make more
copies of each route, with a different RD for each group of receivers. But BGP copes better with one route
carrying several tags than with several routes, so that design would scale less well ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)). The
separation also explains the usual mistake (our reasoning, not the RFC's). A wrong RT on import or export leaves a VRF without routes, or gives it
someone else's, while the route itself still sits in the PE's VPN table looking perfectly normal.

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

One label couldn't do both jobs. If the core switched on a label per customer, every P router would need an
entry for every customer again. With two, the core's tables grow only with the number of PEs. RFC 4364 says
it in one line: the two levels of labels are what "makes it possible to keep the VPN routes out of the P
routers" ([RFC 4364 §15](https://www.rfc-editor.org/rfc/rfc4364.html#section-15)).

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

- [B. Davie, "Traceroute is real – I should know, I was there with MPLS", The Register, December 2024](https://www.theregister.com/2024/12/14/mpls_traceroute_history/): the 1996 Tag Switching design, Rekhter's memo, threaded indices (Introduction)
- [RFC 2098](https://www.rfc-editor.org/rfc/rfc2098.html): Toshiba's Cell Switch Router, February 1997 (Introduction)
- [IETF Datatracker: MPLS working group history](https://datatracker.ietf.org/wg/mpls/history/): proposed in January 1997, started in March 1997 (Introduction)
- [RFC 3036](https://www.rfc-editor.org/rfc/rfc3036.html): LDP Specification, January 2001, the first LDP specification, obsoleted by RFC 5036 (Introduction)
- [RFC 7432](https://www.rfc-editor.org/rfc/rfc7432.html): BGP MPLS-Based Ethernet VPN, February 2015 (Introduction)
- [RFC 8402](https://www.rfc-editor.org/rfc/rfc8402.html): Segment Routing Architecture, July 2018; abstract: SR applies to the MPLS architecture with no change to the forwarding plane, a segment is an MPLS label (Introduction)
- [RFC 3031](https://www.rfc-editor.org/rfc/rfc3031.html): MPLS architecture (LSR, LER, FEC, label retention); §2.1: a packet is assigned to a FEC once, at ingress, and its network layer header is not analyzed again; January 2001
- [RFC 1953](https://www.rfc-editor.org/rfc/rfc1953.html): Ipsilon's flow labels, May 1996: a labeled flow can be switched at the data link layer instead of forwarded at the network layer (abstract, §1)
- [RFC 2105](https://www.rfc-editor.org/rfc/rfc2105.html): Cisco tag switching, February 1997: Internet growth demands more bandwidth in ISPs (§1); forwarding by exact match on a short fixed-length tag (§3)
- [IETF 38 MPLS working group charter, April 1997](https://ietf.org/proceedings/38/97apr-final/xrtftr90.htm): no label-swapping solution was standards-based, so a standard one was necessary; its four goals (Introduction)
- [draft-ietf-mpls-framework-00, May 1997](https://datatracker.ietf.org/doc/html/draft-ietf-mpls-framework-00.txt): longest-prefix match at Layer 3 nodes, label-swapping hardware arguably simpler to build (§3.1); ATM labels are VPI/VCIs (§2.1)
- [draft-ietf-mpls-framework-05, September 1999](https://datatracker.ietf.org/doc/html/draft-ietf-mpls-framework): whether simpler forwarding gives faster routers is "controversial"
- [RFC 3443](https://www.rfc-editor.org/rfc/rfc3443.html): TTL processing, uniform and pipe models
- [RFC 5036](https://www.rfc-editor.org/rfc/rfc5036.html): LDP (discovery, session, label mapping, port 646)
- [RFC 4364 §4.1–4.3.4](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.2): VPN-IPv4 addresses, Route Distinguisher types, AFI 1 / SAFI 128
- [RFC 4364 §1.5, §4.3.1, §15](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.5): why P routers must not hold VPN routes, why the Route Target is separate from the Route Distinguisher, and what two levels of labels buy
- [RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html): BGP/MPLS VPNs, E. Rosen and Y. Rekhter, Cisco, March 1999
- [RFC 3031 §2.1, §3.1, §3.8, §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-2.1): advantages over conventional forwarding; labels as local values; liberal and conservative retention; the reasons for penultimate hop popping; authors E. Rosen, A. Viswanathan and R. Callon
- [RFC 3032 §2.2, §2.4.3](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.2): no protocol field in the label stack, silent discard; copying the TTL between the IP header and the label. RFC 3032 names the 3-bit field Experimental Use; [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462.html) renamed it Traffic Class
- [RFC 3270 §2.6.1](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.1): with PHP the LSP's outer Diff-Serv information is not visible to the egress
- [Nokia SR Linux MPLS guide, Configuring MPLS](https://documentation.nokia.com/srlinux/26-3/books/mpls/configuring-mpls.html): LDP needs a configured dynamic label block
- [FRR 10.4 zebra/label_manager.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/label_manager.c): the default dynamic block starts at the first unreserved label, 16
- [RFC 5443 §1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1): why a link with an IGP but no LDP breaks label-dependent services
- [G. Huston, "BGP in 2025", APNIC Blog, 8 January 2026](https://blog.apnic.net/2026/01/08/bgp-in-2025/): 1,040,000 to 1,050,000 IPv4 routes in the Internet table
- [RFC 4360 §3.1, §4](https://www.rfc-editor.org/rfc/rfc4360.html#section-4): extended communities, Route Target type 0x0002
- [RFC 4760 §3, §4](https://www.rfc-editor.org/rfc/rfc4760.html#section-3): MP_REACH_NLRI and MP_UNREACH_NLRI with AFI and SAFI
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277.html#section-2): the 3-byte label field in labeled NLRI
- [IANA Special-Purpose MPLS Label Values](https://www.iana.org/assignments/mpls-label-values/mpls-label-values.xhtml): labels 0–15 and their RFCs
- [RFC 3032 §2.1, §2.4, §5](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): label stack entry, reserved labels, TTL at push and pop, EtherType 0x8847
- [Linux net/mpls/af_mpls.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): `mpls_forward()` decrements only the top label's TTL and writes nothing on a pop that exposes another label; `mpls_egress()` sets the IP TTL on the last pop
- [RFC 5036 §2.5.2, §3.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.1): the higher transport address plays the active role; the 10-byte PDU header, PDU Length excluding Version and itself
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

## Summary

- MPLS lets the edge of a network decide once where a packet is going, and write the answer on it as
  a short label. The routers in the core forward on the label and never read the IP header.
- A label is a 4-byte entry: a 20-bit label, 3 bits of priority, a bottom-of-stack bit and a Time to
  Live. A packet can carry several, and routers look only at the top one.
- The first router pushes a label, the routers in the middle swap it, and it is popped at or near the
  exit. Labels are local, so the number usually changes at every hop.
- LDP hands out the labels. Each router tells its neighbors which label to use for each destination,
  without being asked, and the interior routing protocol still chooses the path.
- The LIB holds every label a router has heard. The LFIB holds only the ones it uses.
- With penultimate hop popping, the router before the exit removes the label, so the exit router does
  one lookup instead of two.
- The core needs routes and labels only for the PE loopbacks, so it runs no BGP. The price is that a
  broken label path is an outage for customers.
- An L3VPN keeps each customer in its own VRF. The Route Distinguisher makes routes unique, the Route
  Target decides which VRF imports them, and packets carry two labels: one to reach the PE, one to pick the VRF.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Forwarding Equivalence Class (FEC) | A set of packets all forwarded the same way; here almost always one PE's loopback | Tables: who decided which label? |
| Label stack | One or more labels on a packet; only the top one is read | A label: a sticky note on the packet |
| Provider Edge (PE) router | The router at the edge of the core, where IP packets enter and leave; also called a Label Edge Router | Push, swap, pop |
| P router | A router inside the core that forwards on labels; also called a Label Switching Router | Push, swap, pop |
| Label Switched Path (LSP) | The one-way path the labels trace from one PE to another | Push, swap, pop |
| Label Information Base (LIB) | Every label binding the router has heard of, used or not | Tables: who decided which label? |
| Label Forwarding Information Base (LFIB) | Only the labels in use: label in, action, next hop | Tables: who decided which label? |
| Label Distribution Protocol (LDP) | The protocol neighbors use to tell each other which label to send | LDP: neighbors agreeing on labels |
| Implicit null (label 3) | Advertised, never sent: it asks the neighbor to pop the label first | Penultimate hop popping |
| Virtual Routing and Forwarding (VRF) | A separate routing table inside the PE, one per customer | L3VPN: many customers, one core |
| Route Distinguisher (RD) | An 8-byte value in front of a prefix that makes the route unique in BGP | Route Distinguisher and Route Target |
| Route Target (RT) | A tag on a route that decides which VRFs import it | Route Distinguisher and Route Target |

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

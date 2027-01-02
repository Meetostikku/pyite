# SRv6 basics

## Introduction

**What SRv6 is.** The segment routing module wrote a packet's route as a stack of Multiprotocol Label Switching
(MPLS) labels. Segment Routing over IPv6 (SRv6) writes the same kind of route as IPv6 addresses.
The core needs no labels at all, only IPv6. And the address space is big enough to name more than
routers: it can also name what each router should do with the packet.

**The problem it solves.** An MPLS core forwards on labels, and the networks around it forward on Internet Protocol (IP)
addresses. Every router in the core needs MPLS switched on, and its label tables built and kept in
step. The edge routers translate between the two. A network that already runs plain IPv6 everywhere
may prefer not to add a second way of forwarding.

There's an older problem underneath. Sending a packet along a path you choose, not the shortest one,
has often meant keeping state for that path in the routers along it. The first section below steps
through both problems, and SRv6's answer.

**Where it came from.** Segment routing began with Internet-Drafts in 2013, from Cisco and network
operators, as the segment routing module's first lesson, `srmpls-primer`, tells
([the first draft](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt)).
A problem statement and requirements document from 2016, Request for Comments (RFC) 7855, set the goal
for segment routing: put the path in the packet's header, and keep no per-path state in the middle of
the network ([RFC 7855 §1](https://www.rfc-editor.org/rfc/rfc7855.html#section-1)). It asked for two versions from the
start. One would reuse MPLS unchanged, the other would use IPv6 with a new kind of header
([§2](https://www.rfc-editor.org/rfc/rfc7855.html#section-2)).

**The three key documents.** Clarence Filsfils of Cisco edited all three: the architecture (RFC 8402, July 2018), the Segment Routing Header (SRH) (RFC 8754, March 2020) and the instruction set (RFC 8986, February 2021). His co-authors came from network operators as well as vendors: Orange and Google on the architecture, SoftBank and Bell Canada on the SRH.

**The instruction set.** The editors of RFC 8986, Clarence Filsfils and Pablo Camarillo of Cisco, wrote it with authors from
Akamai, Bell Canada, SoftBank and Huawei.

**The routing protocols.** The Intermediate System to Intermediate System (IS-IS) fields were standardized in February 2023 as RFC 9352, edited by
Peter Psenak of Cisco. RFC 9252, which announces service Segment Identifiers (SIDs) in the Border Gateway Protocol (BGP), dates from July 2022. Its authors
came from LinkedIn, Cisco, NTT, Orange, Huawei and Nokia.

**Micro-SIDs.** The idea was published as a draft in July 2019. Its long author list mixed Cisco with
operators and cloud companies such as Alibaba, Bell Canada and Deutsche Telekom
([draft 00](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-00.txt)).
It became a standard in June 2025 as RFC 9800, edited by Weiqiang Cheng of China Mobile and Francois
Clad of Cisco.

**Where it's used today.** SRv6 carries traffic in production networks. RFC 8986 itself reports one
mobile service provider's commercial deployment, across more than 1,000 commercial routers and 1,800
white-box routers (routers built from off-the-shelf hardware). An Internet-Draft from authors at
SoftBank, Cisco, Huawei, Arrcus and Rakuten listed more, last in April 2022. SoftBank had deployed a
nationwide SRv6 network as part of its 5G rollout, and China Telecom's Sichuan branch a multi-city
one. At the end of 2020, Iliad's nationwide mobile network in Italy ran on 1,350 Cisco routers and
9,200 cell-site routers Iliad built itself. By the end of 2021 it served 8.5 million mobile
subscribers.

The software in these labs has it too. Linux has supported IPv6 segment routing since kernel 4.10,
and FRRouting (FRR) configures SRv6 locators in its zebra daemon.

**Where this lesson fits.** This lesson opens the SRv6 module. It gives you the ideas and the words,
with no commands. `srv6-reading-sids-and-srh` goes deeper into the address and the header, and
`srv6-locators-sids-locator` is the first hands-on lab.

## Before you start

- The segment routing module, or at least its primer: a path written as a list of segments, and the
  difference between a segment that names a router and one that names a link.
- IPv6 addressing: how to read a prefix such as a /48, and how a router picks the longest matching
  route.
- A link-state routing protocol: every router floods what it is attached to, and all of them compute
  the same map.
- For the section on virtual private networks, the idea of a separate routing table for each customer
  on the provider's edge routers.

## The problem: two forwarding planes

SRv6's answer starts with the address. IPv6 has room to spare: an address is 128 bits. SRv6 spends some of those bits on instructions, so
the address that tells a router "this packet is for you" can also say "and here's what to do with
it".

**What you get, and what you pay.** The gain is one way of forwarding from end to end, with the choices
made at the edge and nothing extra to keep in step in the core. The price is size. An IPv6 address is
16 bytes and an MPLS label entry is 4, so a long list of instructions makes every packet noticeably
bigger. A later addition to SRv6 shrinks that list, as you'll see at the end of this lesson.

Step through the same packet crossing an MPLS core and an SRv6 core.

```show
title: Two forwarding planes, or one
text: Step through an MPLS core where one router lacks MPLS, then the same core forwarding plain IPv6.
simplifies: One packet each way; label distribution and the routing protocol are not shown.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
simulate:
  - caption: In an MPLS core, r1 translates the customer's IPv6 packet into a labeled one. Every core router needs MPLS on and a label table in step with the routing protocol.
    send: [{path: [h1, r1, r2], label: "label 16004", color: "#e8590c"}]
  - caption: If r2 had no label table entry, or MPLS off on one interface, the labeled packet would have nowhere to go.
    send: [{path: [r2, r4], label: "label 16004", color: "#e8590c", drop: "no MPLS on r2"}]
  - caption: In an SRv6 core the packet stays IPv6 the whole way. r2 only needs an ordinary IPv6 route for the destination address.
    send: [{path: [h1, r1, r2, r4, h2], label: "IPv6 dst fc00:0:4::", color: "#2b8a3e"}]
```

```quiz
question: "Why can a data center running only IPv6 adopt SRv6 without switching on a second forwarding plane?"
choices:
  - text: "SRv6 SIDs are IPv6 addresses, so core routers forward them with their normal IPv6 routes"
    correct: true
    why: "There are no labels to distribute or switch; the instruction rides in the destination address."
  - text: "SRv6 tunnels MPLS inside IPv6"
    why: "SRv6 carries no MPLS at all; the instructions are IPv6 addresses."
  - text: "Because SRv6 needs no routing protocol"
    why: "SRv6 still needs the IGP to advertise locators."
```

### One idea, two ways to carry it

When the segment routing architecture was published as RFC 8402 in July 2018, it described two ways to carry the same idea. On MPLS, segment routing needed no change to the forwarding plane. On IPv6, it needed a new kind of routing header, the Segment Routing Header (SRH), standardized in March 2020 as RFC 8754. The IPv6 way runs segment routing with no MPLS at all.

In 2021, RFC 8986 took the idea further. It treats each segment as an instruction: a function to be called at a specific place in the network. Each segment is named by a Segment Identifier (SID).

That gives the decision this module is built on: **a SID is an IPv6 address whose first bits locate a router and whose remaining bits name what that router should do with the packet.**

```show
title: "An address that says where, and what to do"
text: Step through one SID, fc00:0:4:1::, from the router that sends it to the router that runs it.
simplifies: "The lesson's four routers; function 1 on r4 is an example. The routing protocol that advertises the locators is not shown."
stage:
  nodes:
    h1: {at: [20, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [740, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r4-h2]
simulate:
  - caption: "RFC 8402, 2018: segment routing can ride MPLS labels or IPv6. In an SRv6 core, r1 sends h1's packet on in an outer IPv6 header whose destination is a SID: fc00:0:4:1::."
    send: [{path: [h1, r1, r2], label: "dst fc00:0:4:1::", color: "#1c7ed6"}]
  - caption: "r2 knows nothing about SIDs. It matches fc00:0:4:1:: against its ordinary IPv6 route for fc00:0:4::/48, r4's locator, and forwards."
    send: [{path: [r2, r4], label: "dst fc00:0:4:1::", color: "#1c7ed6"}]
    ports: {r2:r4: {text: "plain IPv6 route", tone: ok}}
  - caption: "r4 sees its own locator in the first 48 bits and reads the rest: function 1. RFC 8986, 2021, calls that an instruction called at a specific place in the network."
    ports: {r4:h2: {text: "run function 1", tone: info}}
  - caption: "In the end one forwarding plane, IPv6, carries both the path and the instruction, and r4 carries out its instruction before delivering the packet."
    send: [{path: [r4, h2], label: "delivered", color: "#2b8a3e"}]
```

## A SID is an IPv6 address

In SRv6 a SID is an IPv6 address, read in three parts:

| Part | Example | What it's for |
|---|---|---|
| Locator | `fc00:0:2::/48` | a routable prefix that belongs to one router, here r2 |
| Function | `:2` | which instruction on that router: here an `End.X` out of one link (explained under "Behaviors" below) |
| Argument | empty in these labs | extra data for the function, not used in this lesson |

So `fc00:0:2:2::` means "on r2, run instruction 2". The prefix gets the packet to r2 like any
other IPv6 route; the rest tells r2 what to do once it's there. It's like a company's street address
plus an office extension: the street gets you to the building, the extension to the right desk.

**Why split it this way?** The architecture document points out what it buys: other routers don't need an
entry for each SID, because a shorter prefix can cover them all
([RFC 8402 §3.1.3](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.3)). r2 can own a hundred instructions, and r1 still holds
one route.

**The catch** is that a function number means nothing on its own. You can't look at the 2 above and tell that
it's a link. So a router has to announce each SID together with a code that says what it does
([RFC 8986 §3.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.2)). When a packet reaches the right router and the wrong thing
happens to it, compare the function number with that router's own list.

```mermaid
block-beta
  columns 3
  a["locator: fc00:0:2"] b["function: 2"] c["argument"]
```

Step through one SID being used: the locator part gets the packet to r2, the function part tells r2 what to do.

```show
title: "fc00:0:2:2:: means \"on r2, run instruction 2\""
text: Step through a packet whose destination is one of r2's SIDs.
simplifies: Function 2 is r2's End.X toward r4 in this example; real function values are allocated by the router.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "fc00:0:2:2::":
    columns: [part, bits, value]
    rows:
      - [locator, "48", "fc00:0:2"]
      - [function, "16", "2 (End.X to r4)"]
      - [argument, rest, empty]
simulate:
  - caption: r1 sends a packet with destination fc00:0:2:2::. It matches r1's route to fc00:0:2::/48, the locator, so it goes toward r2 like any IPv6 packet.
    send: [{path: [h1, r1, r2], label: "dst fc00:0:2:2::", color: "#e8590c"}]
  - caption: r2 owns that locator, so it reads the function. 2 is its End.X instruction for the link facing r4, and it sends the packet out that exact link.
    ports: {r2:r4: {text: "End.X fn 2", tone: info}}
    send: [{path: [r2, r4], label: "out the r4 link", color: "#e8590c"}]
```

```quiz
question: "A packet's destination is fc00:0:2:2::. Which router reads the function part?"
choices:
  - text: "Only r2, which owns the locator fc00:0:2::/48"
    correct: true
    why: "Every other router just matches the /48 route. The function only means something on the router that allocated it."
  - text: "Every router on the path"
    why: "Routers in the middle forward on the locator prefix and never look at the function."
  - text: "r1, the router that sent it"
    why: "r1 chooses the SID, but r2 is the one that runs the instruction."
```

## Locators in the IGP

Each router announces its locator in the Interior Gateway Protocol (IGP), here Intermediate System
to Intermediate System (IS-IS), as an ordinary prefix plus a few extra fields. Every router then
has a route to `fc00:0:2::/48` pointing towards r2.

This is the clever part: a router in the middle doesn't need to understand SRv6 at all. It sees a
packet whose destination is `fc00:0:2:2::`, matches the `/48` route, and forwards it, exactly as
for any IPv6 packet. Only the router that owns the locator reads the function.

It matters because networks aren't upgraded in one night. The 2016 requirements insisted that segment
routing could be introduced router by router, with no single changeover day
([RFC 7855 §1](https://www.rfc-editor.org/rfc/rfc7855.html#section-1)). With SRv6, only the routers named in the path need the new
software. RFC 9352 standardizes the extra IS-IS fields.

The cost shows up when something breaks. The locator route proves that r2 can be reached, and nothing
more. A router in the middle can't tell whether r2 still holds instruction 2, so it keeps delivering
packets either way.

Step through r2 announcing its locator, and a router that knows nothing about SRv6 forwarding the packet anyway.

```show
title: A locator is just a prefix in IS-IS
text: Step through r2's locator flooding, then a packet for one of r2's SIDs crossing r3.
simplifies: The direct r1–r2 link is shown failed so the packet crosses r3; r3 is pictured as a router with no SRv6 support.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "r3's IPv6 routing table":
    columns: [prefix, next hop]
    rows: []
simulate:
  - caption: r2 announces fc00:0:2::/48 in its IS-IS Link State Protocol Data Unit (LSP) as a prefix, plus a few SRv6 fields. It floods to every router.
    send:
      - {from: r2, to: r3, label: "LSP r2: fc00:0:2::/48", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "LSP r2: fc00:0:2::/48", color: "#1c7ed6"}
    tables: {"r3's IPv6 routing table": {set: [["fc00:0:2::/48", r2]]}}
  - caption: "r3 can't read SRv6 fields, but it still installs the route. A packet for fc00:0:2:2:: arrives at r3."
    links: {r1:r2: down}
    send: [{path: [h1, r1, r3], label: "dst fc00:0:2:2::", color: "#e8590c"}]
  - caption: r3 matches the /48 and forwards it toward r2, exactly as for any IPv6 packet. Only r2 will read the function.
    send: [{path: [r3, r2], label: "dst fc00:0:2:2::", color: "#e8590c"}]
```

## Behaviors: what a SID can mean

If every vendor invented its own instructions, a path through two vendors' routers couldn't work. So
RFC 8986 defines a common set of behaviors with short names, and says its aim is interoperable
overlays. The ones in this module:

| Behavior | What the router does |
|---|---|
| `End` | endpoint: "I'm done with this segment, move on to the next" (like a node SID) |
| `End.X` | endpoint with cross-connect: move on, out of one particular link (like an adjacency SID) |
| `End.DT4` | Decapsulation and Specific IPv4 Table Lookup: remove the outer header, look up the inner IPv4 packet in a given table |
| `End.DT6` | Decapsulation and Specific IPv6 Table Lookup: the same, for an inner IPv6 packet |
| `End.DT46` | Decapsulation and Specific IP Table Lookup: one SID for both; the header in front of the inner packet says whether IPv4 or IPv6 follows |
| `End.DX4` | Decapsulation and IPv4 Cross-Connect: remove the outer header, send the IPv4 packet to one fixed neighbor |

The `DT` behaviors (decapsulation and table lookup) are how SRv6 ends a tunnel into a customer's table, the job the Virtual Private
Network (VPN) label did in MPLS. The `End` and `End.X` behaviors build paths.

The names tell you what you're trading. DT ends in a **t**able lookup: one SID serves every subnet in
that table, at the price of a second lookup. DX (decapsulation and cross-connect) ends in a cross-connect: no lookup in a customer table,
but one SID for each neighbor. RFC 8986 compares them with the two kinds of MPLS VPN label, one per
customer table and one per customer router
([RFC 8986 §4.5, §4.7](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.5)).

Step through the most common pair: r1 wraps the customer's packet, r4 unwraps it with End.DT6.

```show
title: H.Encaps at r1, End.DT6 at r4
text: Step through h1's IPv6 packet carried inside an outer IPv6 header and delivered by r4.
simplifies: "One segment, so no Segment Routing Header (SRH). The SID value fc00:0:4:e000:: is an example of r4's End.DT6 SID."
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "Headers on the wire":
    columns: [header, destination]
    rows: []
simulate:
  - caption: h1 sends an ordinary IPv6 packet for h2, 2001:db8:2::10.
    send: [{path: [h1, r1], label: "dst 2001:db8:2::10", color: "#e8590c"}]
    tables: {"Headers on the wire": {set: [[inner IPv6, "2001:db8:2::10"]]}}
  - caption: r1 is the headend. It puts the whole packet inside a new outer IPv6 header whose destination is r4's End.DT6 SID.
    tables: {"Headers on the wire": {set: [[outer IPv6, "fc00:0:4:e000::"]]}}
    send: [{path: [r1, r2, r4], label: "outer dst fc00:0:4:e000::", color: "#2b8a3e"}]
  - caption: r4 owns the locator and runs End.DT6. It removes the outer header and looks the inner packet up in its IPv6 table, which sends it to h2.
    tables: {"Headers on the wire": {del: [outer IPv6]}}
    send: [{path: [r4, h2], label: "dst 2001:db8:2::10", color: "#e8590c"}]
```

```quiz
question: "Which behavior plays the role of an MPLS VPN label, ending the tunnel into a customer's table?"
choices:
  - text: "End.DT4 or End.DT6: decapsulate and look the inner packet up in a given table"
    correct: true
    why: "The DT behaviors pick the table, exactly the VPN label's job in MPLS."
  - text: "End"
    why: "End just moves on to the next segment; it's the SRv6 version of a node SID."
  - text: "End.X"
    why: "End.X moves on out of one particular link; it's the version of an adjacency SID."
```

## The Segment Routing Header

One SID is one instruction. For a list of them, the packet carries an IPv6 extension header, the
**Segment Routing Header (SRH)**, between the IPv6 header and the payload. It holds the list and a
counter, **Segments Left**, that says which segment is active.

As you read the fields, look for three jobs. Some say what comes next and how long the header is, so a
router can step over it. Some say where the packet is in its path. The rest is the list itself.

```figure
type: header
title: Segment Routing Header, first two list entries
note: "Layout from RFC 8754 §2."
fields:
  - {name: Next Header, bits: 8, about: "Type of the header that follows the SRH"}
  - {name: Hdr Ext Len, short: HEL, bits: 8, about: "SRH length in 8-byte units, not counting the first 8 bytes"}
  - {name: Routing Type, bits: 8, value: 4, about: "4 means Segment Routing Header"}
  - {name: Segments Left, short: SL, bits: 8, highlight: true, about: "Index of the active segment; counts down toward 0"}
  - {name: Last Entry, bits: 8, about: "Index of the last list entry, which holds the path's first segment (the list is stored backwards)"}
  - {name: Flags, bits: 8, about: "One flag is defined, the O-flag for monitoring (RFC 9259); the other bits are sent as 0 and ignored on receipt"}
  - {name: Tag, bits: 16, about: "Optional label grouping packets that share a property"}
  - {name: "Segment List [0]", bits: 128, about: "The last segment of the path"}
  - {name: "Segment List [1]", bits: 128, about: "The segment before the last"}
```

The list is stored backwards: entry 0 is the final segment. The active segment is always copied into
the IPv6 destination address, which is how routers in the middle can forward without reading the
SRH at all.

<details class="deeper"><summary>Going deeper: the lesson's example packet, byte by byte</summary>

Take the path the next section follows: r1, then r4's `End` SID, then r3's `End.DT6` SID. Here is
that packet as it leaves r1, with H.Encaps (covered below) wrapped around a customer's IPv6 packet.
Suppose r4's `End` SID is `fc00:0:4:1::` and r3's `End.DT6` SID is a function on `fc00:0:3::/48`.

| Header | Field | Value | Why |
|---|---|---|---|
| outer IPv6 (40 bytes) | Next Header | 43 | an IPv6 Routing header follows |
| | Destination | `fc00:0:4:1::` | the active segment, copied from Segment List [1] |
| SRH (8 + 2 × 16 = 40 bytes) | Next Header | 41 | an IPv6 packet follows (4 would mean IPv4) |
| | Hdr Ext Len | 4 | (40 − 8) / 8: the length in 8-byte units after the first 8 bytes |
| | Routing Type | 4 | Segment Routing Header |
| | Segments Left | 1 | two segments, the first still active |
| | Last Entry | 1 | index of the last list entry |
| | Segment List [0] | r3's `End.DT6` SID | the final segment |
| | Segment List [1] | `fc00:0:4:1::` | the first segment |
| inner IPv6 | | the customer's packet | untouched |

Request for Comments (RFC) 8754 §2 also allows optional Type-Length-Value (TLV) fields after the list, such as padding and a Hash-based Message
Authentication Code (HMAC) TLV that lets a router check that an authorized party wrote the segment
list (§2.1.2). The labs in this module don't use them.

**What r4 actually checks.** RFC 8986 §4.1 writes `End` as pseudocode. When the destination
matches a local `End` SID, r4 works through these steps in order:

1. If Segments Left is already 0, it stops and processes the next header.
2. If the Hop Limit is 1 or less, it drops the packet with an Internet Control Message Protocol
   for IPv6 (ICMPv6) Time Exceeded.
3. If Segments Left is larger than Last Entry + 1, or Last Entry doesn't fit in the header length,
   it drops the packet with an ICMPv6 Parameter Problem.
4. Otherwise it decrements Hop Limit and Segments Left, copies Segment List[Segments Left] into
   the destination and looks it up again.

Every sanity check happens before anything is changed.

</details>

## Segments Left counts down

Take a path from r1 through r4's `End` SID to r3's `End.DT6` SID. The SRH lists r3's SID at
entry 0 and r4's at entry 1; Segments Left starts at 1.

```mermaid
flowchart TD
  A["r1 sends: destination r4's End SID<br/>Segments Left 1"] --> B["r2 routes on the destination,<br/>SRH untouched"]
  B --> C["r4 runs End: Segments Left 0,<br/>destination becomes r3's SID"]
  C --> D["r3 runs End.DT6:<br/>strips the headers, delivers"]
```

Each time a router runs an `End`-type SID, it takes one off Segments Left and copies the next entry
into the destination address. When it reaches 0, the last router can remove the SRH, or the whole
outer header, as its behavior says.

This makes a stuck packet easy to place. Segments Left and the destination address change only at a
router named in the list, and they change together. In a capture, a packet that still shows the old
pair hasn't been processed by its next stop yet.

### Who is allowed to write the list?

Letting the sender choose the path has a bad history. IPv6 once had another header for this, called
Type 0. Attackers could list the same two routers again and again, so that one packet bounced between
them and loaded every link in the middle. In December 2007 it was withdrawn, but the document that did
so left room for a safer replacement ([RFC 5095 §1](https://www.rfc-editor.org/rfc/rfc5095.html#section-1)).

SRv6 answers with a fence. A segment list is trusted only inside one operator's network, called the
**Segment Routing (SR) domain**. The border routers drop any packet from outside that is addressed to a SID
([RFC 8754 §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1)). That's one more reason to take all SIDs from one block:
one filter covers them. If an operator forgets that filter, anyone who can reach a SID can run it. The
module's first reading tells the full story.

Step through the lesson's example, r1 through r4's End SID to r3's End.DT6 SID, with Segments Left and the destination address at every hop.

```show
title: Segments Left counts down
text: Step through a two-segment SRH from r1, via r4, ending at r3.
simplifies: SIDs are written as r4-End and r3-DT6. r3 is shown looking the packet up in its own table rather than delivering to a host.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "SRH and outer destination":
    columns: [field, value]
    rows:
      - ["Segment List [0]", r3-DT6]
      - ["Segment List [1]", r4-End]
simulate:
  - caption: r1 builds the SRH backwards, the last segment at entry 0. Segments Left is 1, so the active segment, entry 1, r4's End SID, is copied into the destination address.
    tables: {"SRH and outer destination": {set: [[Segments Left, "1"], [destination, r4-End]]}}
    send: [{path: [r1, r2], label: "dst r4-End, SL 1", color: "#2b8a3e"}]
  - caption: r2 routes on the destination address alone and never reads the SRH.
    send: [{path: [r2, r4], label: "dst r4-End, SL 1", color: "#2b8a3e"}]
  - caption: r4 runs End. It decrements Segments Left to 0 and copies entry 0, r3's End.DT6 SID, into the destination.
    tables: {"SRH and outer destination": {set: [[Segments Left, "0"], [destination, r3-DT6]]}}
    send: [{path: [r4, r3], label: "dst r3-DT6, SL 0", color: "#2b8a3e"}]
  - caption: r3 runs End.DT6. Segments Left is 0, so it strips the outer header and SRH and looks the inner packet up.
    tables: {"SRH and outer destination": {set: [[destination, "inner packet's own"]]}}
```

```quiz
question: "An SRH holds three segments and Segments Left is 0. What does that tell you?"
choices:
  - text: "The active segment is entry 0, the last segment of the path"
    correct: true
    why: "The list is stored backwards and Segments Left counts down, so 0 means the final instruction is in the destination address."
  - text: "The packet hasn't started its path yet"
    why: "At the start Segments Left equals the index of the first segment, here 2."
  - text: "The packet will be dropped"
    why: "0 is normal at the last segment; the router there finishes the path as its behavior says."
```

```quiz
question: "Why can routers in the middle of an SRv6 path forward without reading the SRH?"
choices:
  - text: "The active segment is always copied into the IPv6 destination address"
    correct: true
    why: "Transit routers forward on the destination address like any IPv6 packet; only the router that owns the active SID reads the SRH."
  - text: "Because the SRH is encrypted"
    why: "The SRH isn't encrypted; transit routers simply don't need it."
  - text: "Because the headend tells each router the path in advance"
    why: "No router stores the path; it's all in the packet."
```

## Getting a packet in: H.Encaps and H.Insert

Something has to put the SRv6 headers on in the first place: the **headend**, often a router at the
edge, and in this module sometimes a Linux host itself. There are two ways. The choice is between
adding fewer bytes and leaving the original packet alone.

- **H.Encaps** wraps the whole original packet, IPv4 or IPv6, in a new outer IPv6 header with its
  own SRH. The original packet travels untouched inside, and the last segment unwraps it. This is
  the one that RFC 8986 standardizes, and the only one that carries IPv4.
- **H.Insert** slips an SRH into the original IPv6 packet, without a new outer header. It's
  smaller, but changes the customer's own packet, and only works for IPv6.

```mermaid
block-beta
  columns 1
  a["outer IPv6 · destination: active SID"]
  b["SRH · segment list, Segments Left"]
  c["original packet (IPv4 or IPv6)"]
```

Wrapping costs 40 bytes more, and buys two things. Error messages from inside the tunnel go to the
headend that added the bytes. It passes one on to the customer's host only when the problem lies with
the customer's own packet ([RFC 2473 §8](https://www.rfc-editor.org/rfc/rfc2473.html#section-8)). And the customer's
packet comes out as it went in, except for its hop count
([RFC 8986 §5.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.1)). Inserting is cheaper, but the packet that
arrives is no longer the packet that was sent. That fits only the node that wrote the packet:
RFC 8200 §4 says no other node along the path inserts extension headers.

With only one segment, H.Encaps can skip the SRH entirely: the destination address alone carries
the SID. VPN traffic that just follows the shortest path travels like that
([RFC 9252 §1](https://www.rfc-editor.org/rfc/rfc9252.html#section-1)).

<details class="deeper"><summary>Going deeper: why H.Insert is not in the SRv6 standard</summary>

H.Encaps is defined in RFC 8986 §5.1. That section also allows leaving the SRH out when the policy
has a single segment and no flags, tag or TLVs are needed. H.Insert is not in RFC 8986. Its name comes
from a [separate draft](https://www.ietf.org/archive/id/draft-filsfils-spring-srv6-net-pgm-insertion-09.txt)
that expired in February 2024. RFC 8200 §4,
the IPv6 specification, says no node along the path inserts or deletes extension headers. Adding an
SRH to someone else's packet in transit does exactly that. The packet can then grow past the path
Maximum Transmission Unit (MTU) that its original source planned for.

Linux implements insertion anyway (`encap seg6 mode inline`, [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html)), and that is how a host does it in this
module. When the host is itself the source of the packet, adding its own SRH is ordinary IPv6, not
insertion in transit.

The tail end has matching options. RFC 8986 §4.16 defines three *flavors* of the `End` behavior:
Penultimate Segment Pop (PSP) removes the SRH at the second-to-last segment, Ultimate Segment Pop
(USP) removes it at the last, and Ultimate Segment Decapsulation (USD) strips the whole outer
header at the last segment.

</details>

Compare the two ways a headend can add SRv6 headers, by what ends up on the wire.

```show
title: H.Encaps versus H.Insert
text: Step through the same IPv6 packet from h1 with each headend behavior, then an IPv4 packet.
simplifies: Two segments in each case; sizes are header bytes added. r1 is the headend.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "Added on the wire":
    columns: [behavior, what changes, bytes added]
    rows: []
simulate:
  - caption: H.Encaps puts the whole original packet inside a new outer IPv6 header with an SRH. The customer's packet travels untouched.
    tables: {"Added on the wire": {set: [[H.Encaps, "new outer IPv6 + SRH", "40 + 8 + 32"]]}}
    send: [{path: [h1, r1, r2, r4], label: "outer IPv6·SRH·inner", color: "#2b8a3e"}]
  - caption: H.Insert slips an SRH into h1's own IPv6 header. It's smaller, but it changes the customer's packet.
    tables: {"Added on the wire": {set: [[H.Insert, "SRH in the original", "8 + 32"]]}}
    send: [{path: [h1, r1, r2, r4], label: "IPv6·SRH (inserted)", color: "#1c7ed6"}]
  - caption: An IPv4 packet has no IPv6 header to insert into, so only H.Encaps can carry it.
    send: [{path: [h1, r1], label: "IPv4 packet", color: "#e8590c", drop: "H.Insert can't"}]
```

```quiz
question: "With only one segment, why can H.Encaps leave out the SRH?"
choices:
  - text: "The single SID fits in the outer destination address, so there's no list to carry"
    correct: true
    why: "The SRH only exists to hold a list. With one segment, the destination address alone is the whole instruction."
  - text: "Because the inner packet carries the SRH instead"
    why: "The inner packet is the customer's and is left untouched."
  - text: "Because one-segment paths are not SRv6"
    why: "They are SRv6: a best-effort VPN packet can travel with only the egress router's service SID, as its destination address (RFC 9252 §1)."
```

## L3VPN over SRv6

In MPLS, a Layer 3 Virtual Private Network (L3VPN) used two labels: one to reach the far Provider
Edge (PE) router, one to pick the customer's Virtual Routing and Forwarding (VRF) table there. SRv6
does both with a single address.

The two labels answer two questions: which router, and which customer. A SID already has a part for
each, the locator and the function. So nothing new had to be invented for the packet, only a way to
announce the SID. RFC 9252 defines that, and it builds on the MPLS VPN standard and doesn't start again.

The far PE allocates a **service SID** from its locator, such as an `End.DT4` SID for customer A's
VRF. It advertises that SID with the customer's routes in Multiprotocol Border Gateway Protocol
(MP-BGP), in place of the VPN label. The ingress PE encapsulates the customer's packet with that SID
as the destination. The core routes it to the PE's locator. The PE runs `End.DT4` and looks the
inner packet up in VRF A.

| | MPLS L3VPN | SRv6 L3VPN |
|---|---|---|
| Reach the far PE | transport label, from Label Distribution Protocol (LDP) or segment routing | locator route, from IS-IS |
| Pick the VRF | VPN label | the function part of the service SID |
| On the wire | two labels | one outer IPv6 header |
| Core needs | MPLS on every router | plain IPv6 |

The SRv6 column has no LDP sessions and no label state in the core. The price is in the "on the wire"
row: 40 bytes of outer header where two labels take 8.

Step through an SRv6 L3VPN packet: one address reaches the far PE and picks the customer's table.

```show
title: One service SID does the work of two labels
text: "A throwaway run of srv6-l3vpn-end-dt4-dt6 with the solutions in: pe2 advertises customer A's IPv4 route with a service SID, and pe1 uses it. Values are from show bgp, show segment-routing srv6 sid and ip route on that run."
scene:
  type: ladder
  parties: [{h1: "h1 (192.168.1.10)"}, {pe1: "pe1"}, {p1: "p1 (IPv6 only)"}, {pe2: "pe2 fc00:0:3::/48"}]
  from: "throwaway run of srv6-l3vpn-end-dt4-dt6 solved: show bgp ipv4 vpn, srv6 sid, ip route vrf"
simplifies: "The UPDATE is drawn from what pe1 stored, not from a packet capture; it really crosses p1 inside a TCP session. ce1, ce2 and h2 are left out."
simulate:
  - caption: "pe2 asks Zebra for an End.DT4 SID for VRF cust-a and in that run got fc00:0:3:1:: from its own locator. It advertises 192.168.2.0/24 in MP-BGP with that SID, not with a VPN label."
    send:
      - {from: pe2, to: pe1, label: "UPDATE 192.168.2.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), NLRI: "10.255.0.3:100:192.168.2.0/24", RT: "65000:100", Remote SID: "fc00:0:3::", label field: "16 (function 1)"}, tag: [Remote SID, label field]}
  - caption: "The SID is sent in two halves: the locator part in the Prefix-SID attribute, the function in the label field (16 here carries function 1). pe1 puts them together and installs encap seg6 ... segs [ fc00:0:3:1:: ] in VRF cust-a."
  - caption: "h1's IPv4 ping arrives at pe1 in VRF cust-a. pe1 wraps it in an outer IPv6 header whose destination is the service SID."
    send:
      - {from: h1, to: pe1, label: "IPv4 to 192.168.2.10", color: "#2b8a3e"}
      - {from: pe1, to: p1, label: "outer dst fc00:0:3:1::", at: 0.4, color: "#2b8a3e"}
  - caption: "p1 has no BGP and no MPLS. It matches fc00:0:3::/48, a plain IPv6 route learned from IS-IS, and forwards."
    send:
      - {from: p1, to: pe2, label: "outer dst fc00:0:3:1::", color: "#2b8a3e"}
  - caption: "On pe2, fc00:0:3:1:: is a local route with action End.DT4 vrftable 100. pe2 removes the outer header and looks the IPv4 packet up in cust-a's table 100. One address did the job of the transport label and the VPN label."
```

```quiz
question: "In an SRv6 L3VPN, what does the core need to forward customer traffic?"
choices:
  - text: "Only an IPv6 route to the far PE's locator"
    correct: true
    why: "The service SID sits inside that locator, so a plain IPv6 lookup reaches the PE; no labels, no LDP."
  - text: "The customer's routes in every core router"
    why: "Customer routes stay in the PEs' VRFs; the core never sees them."
  - text: "A VPN label table on every core router"
    why: "There are no labels at all in an SRv6 L3VPN."
```

## The cost: 128 bits per SID

Every segment in an SRH is 16 bytes, plus an 8-byte SRH header and the 40-byte outer IPv6 header.
A five-segment path adds 128 bytes to every packet. MPLS would have needed 20 bytes, at four bytes per
label entry ([RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1)).

The extra bytes cost two things. They eat into the Maximum Transmission Unit (MTU), the largest packet
a link carries. And they push the inner headers deeper into the packet, where a forwarding chip may not
be able to read them. RFC 8986 makes the same point about the chip's lookup engine
([RFC 8986 §4.16.1.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.16.1.3)).

```figure
type: stack
title: H.Encaps with a five-segment SRH, around a 1500-byte IPv4 packet
layers:
  - {name: Outer IPv6, bytes: 40, about: "Source is the ingress node, destination the active SID"}
  - {name: SRH fixed part, bytes: 8, about: "Next Header, Hdr Ext Len, Routing Type 4, Segments Left, Last Entry, Flags, Tag"}
  - {name: Segment List, bytes: 80, highlight: true, note: "5 SIDs × 16 bytes", about: "One 128-bit SID per segment"}
  - {name: Customer IPv4 packet, bytes: 1500, group: payload}
```

Worked through: the customer's 1500-byte packet leaves the ingress node as 40 + 8 + 80 + 1500 =
**1628 bytes**. Every core link on the path must carry at least that, or the packet is dropped.
IPv6 routers never fragment packets in transit; only the source may, as RFC 8200 §5 says. So a core that carries full-size customer packets this way needs links with an MTU above
1500, for example a jumbo MTU of 9000 bytes. The same path in MPLS is 1500 + 20 = 1520 bytes.

The SRH standard gives the same advice: make the MTU inside the SR domain larger than at its edges
([RFC 8754 §5.3](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.3)). When someone forgets, the fault is easy to misread. Small
packets such as pings and logins get through, and big ones, such as file transfers, stall.

Compression closes much of the gap. The next section packs several instructions into one 128-bit
address. With one address no SRH is needed at all, just the 40-byte outer header.

```quiz
question: "An SRv6 path with five segments uses H.Encaps. How many bytes does it add to each packet?"
choices:
  - text: "128: a 40-byte outer IPv6 header, an 8-byte SRH header and five 16-byte SIDs"
    correct: true
    why: "40 + 8 + 80 = 128. The same path in MPLS would be five 4-byte labels, 20 bytes."
  - text: "80: five SIDs of 16 bytes"
    why: "That forgets the outer IPv6 header (40) and the fixed SRH header (8)."
  - text: "20, the same as MPLS"
    why: "Each SRv6 SID is a 128-bit address, four times the size of a whole MPLS label entry."
```

## Micro-SIDs: many instructions in one address

Look at the five SIDs above and you'll see the same leading bits repeated five times, since they all
come from one block. The fix is to write the block once and pack several short SIDs after it, in one
IPv6 address. In the layout these labs use, a **micro-SID** (uSID) is 16 bits.
FRRouting names this layout usid-f3216, for a 32-bit block and 16-bit uSIDs
([FRR zebra documentation](https://docs.frrouting.org/en/stable-10.4/zebra.html)), and this module writes it **F3216**. The first 32 bits of the
address are a shared block, `fc00:0::/32`, and the remaining 96 bits hold up to six uSIDs.

```mermaid
block-beta
  columns 5
  a["block fc00:0"] b["0002 (r2)"] c["0003 (r3)"] d["0005 (r5)"] e["fe06 (decap)"]
```

So `fc00:0:2:3:5:fe06::` means "go to r2, then r3, then r5, then decapsulate". The router whose
uSID comes first after the block **shifts** the rest left by 16 bits. It forwards on the new
address, `fc00:0:3:5:fe06::`, and the next router does the same, giving `fc00:0:5:fe06::`. That's
**shift-and-forward**, standardized as **NEXT Compressed SID (NEXT-C-SID)**. A whole path fits in
the destination address, with no SRH at all.

It became a standard in 2025 as RFC 9800. Long lists for strictly planned paths are the reason it gives
([§1](https://www.rfc-editor.org/rfc/rfc9800.html#section-1)).

Short SIDs have a cost too. Sixteen bits give far fewer numbers to hand out than a full address does.
And because the address changes at every stop, the original list can't be read back from a capture taken
near the end of the path.

Step through shift-and-forward on this diamond, with a whole path packed into one destination address.

```show
title: Shift-and-forward with F3216 micro-SIDs
text: "Step through fc00:0:2:3:4:fe04:: from r1, each router consuming its own micro-SID."
simplifies: The block is fc00:0::/32 and each router's uSID is its number; fe04 stands for r4's decapsulation uSID. No SRH is needed.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [190, 140], label: "fc00:0:1::/48"}
    r2: {at: [380, 40], label: "fc00:0:2::/48"}
    r3: {at: [380, 240], label: "fc00:0:3::/48"}
    r4: {at: [570, 140], label: "fc00:0:4::/48"}
    h2: {at: [730, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r3, r2-r4, r3-r4, r2-r3, r4-h2]
tables:
  "Outer destination address":
    columns: [hop, address]
    rows: []
simulate:
  - caption: r1 writes the whole path into one address after the 32-bit block. The first uSID, 0002, makes it r2's.
    tables: {"Outer destination address": {set: [[r1 sends, "fc00:0:2:3:4:fe04::"]]}}
    send: [{path: [h1, r1, r2], label: "fc00:0:2:3:4:fe04::", color: "#2b8a3e"}]
  - caption: r2 sees its uSID first after the block. It shifts the rest left by 16 bits and forwards on the new address, now r3's.
    tables: {"Outer destination address": {set: [[r2 sends, "fc00:0:3:4:fe04::"]]}}
    send: [{path: [r2, r3], label: "fc00:0:3:4:fe04::", color: "#2b8a3e"}]
  - caption: r3 shifts again. The address now starts with r4's uSID.
    tables: {"Outer destination address": {set: [[r3 sends, "fc00:0:4:fe04::"]]}}
    send: [{path: [r3, r4], label: "fc00:0:4:fe04::", color: "#2b8a3e"}]
  - caption: r4 consumes its uSID, finds its decapsulation uSID fe04 next, removes the outer header and delivers the inner packet.
    tables: {"Outer destination address": {set: [[r4, "decapsulates"]]}}
    send: [{path: [r4, h2], label: "inner packet", color: "#e8590c"}]
```

```quiz
question: "r3 receives fc00:0:3:4:fe04::. What destination does it forward with?"
choices:
  - text: "fc00:0:4:fe04::, after shifting out its own uSID"
    correct: true
    why: "Shift-and-forward: r3 removes its 16-bit uSID and moves the rest left, so r4's uSID comes first."
  - text: "fc00:0:3:4:fe04::, unchanged"
    why: "A router that owns the first uSID must consume it, or the packet would keep coming back to r3."
  - text: "fc00:0:fe04::, skipping straight to the decapsulation"
    why: "Only one uSID is consumed per router; r4 still needs its own."
```

## Seen in a running lab

In `srv6-locators-sids-isis-sids`, every router owns a `/48` locator and IS-IS has handed out its
SIDs. `r3`'s list:

```text
r3# show segment-routing srv6 sid
 SID           Behavior    Context             Daemon/Instance    Locator    AllocationType
 ------------------------  ------------------  -----------------  ---------  ----------------
 fc00:0:3::    End         -                   isis(0)            MAIN       dynamic
 fc00:0:3:1::  End.X       Interface 'eth3'    isis(0)            MAIN       dynamic
 fc00:0:3:2::  End.X       Interface 'eth2'    isis(0)            MAIN       dynamic
 fc00:0:3:3::  End.X       Interface 'eth1'    isis(0)            MAIN       dynamic
```

Each SID is an IPv6 address inside `r3`'s locator `fc00:0:3::/48`. `End` (function `0`) means
"this router", and each `End.X` means "out of this interface". On `r1`, the kernel table shows both
halves of the idea: `r1`'s own SIDs as instructions, and the other routers' locators as plain routes
learned from IS-IS:

```text
r1$ ip -6 route show | grep fc00
fc00:0:1:: nhid 12  encap seg6local action End dev lo proto isis metric 20 pref medium
fc00:0:1:1:: nhid 24  encap seg6local action End.X nh6 fe80::a8c1:abff:fec6:64ec dev eth1 proto isis metric 20 pref medium
fc00:0:1:2:: nhid 26  encap seg6local action End.X nh6 fe80::a8c1:abff:fe7d:f418 dev eth2 proto isis metric 20 pref medium
fc00:0:2::/48 nhid 29 via fe80::a8c1:abff:fec6:64ec dev eth1 proto isis metric 20 pref medium
fc00:0:3::/48 nhid 30 via fe80::a8c1:abff:fe7d:f418 dev eth2 proto isis metric 20 pref medium
fc00:0:4::/48 nhid 29 via fe80::a8c1:abff:fec6:64ec dev eth1 proto isis metric 20 pref medium
```

The `seg6local` routes are what `r1` does when a packet arrives addressed to one of its SIDs. The
`/48` routes are ordinary IPv6 forwarding: a router between `r1` and `r3` needs nothing more than
the `fc00:0:3::/48` route to carry a packet whose destination is one of `r3`'s SIDs. No labels and
no second forwarding plane, just IPv6.

## Summary

- SRv6 writes a packet's path as IPv6 addresses, so the core forwards plain IPv6 and needs no labels.
- A SID is an IPv6 address: its first bits, the locator, get the packet to a router, and the function
  tells that router what to do.
- Each router announces its locator as an ordinary prefix, so a router in the middle can carry SRv6
  packets without understanding SRv6.
- The behavior says what a SID does: End and End.X build paths, and the DT behaviors end a tunnel in a
  customer's table.
- The Segment Routing Header holds the list, stored backwards. Segments Left names the active entry,
  which is always copied into the destination address.
- H.Encaps wraps the whole packet, IPv4 or IPv6, and leaves it untouched. H.Insert adds fewer bytes, but
  it changes the packet and works only for IPv6.
- In an SRv6 L3VPN one service SID does the work of two labels: its locator reaches the far edge router,
  and its function picks the customer's table.
- Every full SID costs 16 bytes. Micro-SIDs put a path of up to six short instructions into one address,
  and each router shifts out its own.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Segment Identifier (SID) | an IPv6 address that names a router and an instruction on it | A SID is an IPv6 address |
| Locator | the routable prefix that belongs to one router and covers all its SIDs | A SID is an IPv6 address |
| Function | the part of a SID that says which instruction the router runs | A SID is an IPv6 address |
| Behavior | what a SID does, from the common set in RFC 8986 | Behaviors: what a SID can mean |
| End.X | move on to the next segment, out of one particular link | Behaviors: what a SID can mean |
| End.DT4, End.DT6, End.DT46 | remove the outer header and look the inner packet up in a given table | Behaviors: what a SID can mean |
| Segment Routing Header (SRH) | the IPv6 extension header that carries the list of segments | The Segment Routing Header |
| Segments Left | the counter that says which list entry is active; 0 is the last segment | Segments Left counts down |
| Segment Routing (SR) domain | the one operator's network inside which a segment list is trusted | Who is allowed to write the list? |
| Headend | the node that puts the SRv6 headers on | Getting a packet in: H.Encaps and H.Insert |
| Service SID | the SID a far edge router allocates for a customer's table and advertises in BGP | L3VPN over SRv6 |
| Micro-SID (uSID) | a 16-bit SID; up to six share one address behind a common block | Micro-SIDs: many instructions in one address |

## Check your understanding

1. A packet's destination is `fc00:0:4:1::`. A router that has never heard of SRv6 receives it.
   What does it do?

   <details class="deeper"><summary>Answer</summary>

   It forwards it like any IPv6 packet, by its route to `fc00:0:4::/48`, which points towards r4.
   Only r4 reads the function part.

   </details>

2. An SRH lists three segments and Segments Left is 2. Which entry is in the destination address,
   and is it the first or the last segment of the path?

   <details class="deeper"><summary>Answer</summary>

   Entry 2, the first segment of the path: the list is stored backwards, so entry 0 is the last.

   </details>

3. Why does carrying an IPv4 customer packet across the core need H.Encaps rather than H.Insert?

   <details class="deeper"><summary>Answer</summary>

   H.Insert adds an SRH to an existing IPv6 header, and an IPv4 packet has none. H.Encaps puts the
   whole IPv4 packet inside a new IPv6 header.

   </details>

4. In an SRv6 L3VPN, what replaces the MPLS VPN label, and who chooses it?

   <details class="deeper"><summary>Answer</summary>

   The service SID, such as an `End.DT4` SID, chosen by the far PE from its own locator and
   advertised in MP-BGP with the customer's routes.

   </details>

5. r2 receives `fc00:0:2:3:5:fe06::`. What destination does it forward the packet with?

   <details class="deeper"><summary>Answer</summary>

   `fc00:0:3:5:fe06::`: r2 consumes its own uSID and shifts the rest left.

   </details>

## Where you'll see this

- `srv6-reading-sids-and-srh`: deep dive on 128-bit SID layout, IS-IS SRv6 advertisements, SRH wire fields, and headend behaviors.
- `srv6-locators-sids-locator`: locator, function and argument.
- `srv6-locators-sids-isis-sids`: locators, `End` and `End.X` SIDs in IS-IS.
- `srv6-locators-sids-srh-forwarding`: the SRH and Segments Left counting down.
- `srv6-host-steering-h-insert`: H.Insert from a host.
- `srv6-host-steering-h-encaps-dt6`: H.Encaps and `End.DT6`.
- `srv6-host-steering-h-encaps-dx4`: IPv4 across an IPv6 core with `End.DX4`.
- `srv6-reading-vpn-and-services`: deep dive on SRv6 L3VPN, BGP Prefix-SID, Transposition, and `End.DT4`/`DT6`/`DT46`/`DX4`.
- `srv6-l3vpn-mpbgp-locator`, `srv6-l3vpn-end-dt4-dt6`, `srv6-l3vpn-end-dt46`: service SIDs in MP-BGP.
- `srv6-reading-usid-compression`: deep dive on F3216 uSID containers, shift-and-forward, node and local ID blocks, and multi-carrier chaining.
- `srv6-usid-f3216-locator`, `srv6-usid-udt6-decap`, `srv6-usid-shift-and-forward`: micro-SIDs.
- `srv6-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [draft-previdi-filsfils-isis-segment-routing-00](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt): March 2013, one of the first segment routing drafts, authors from Cisco and network operators (Introduction)
- [draft-matsushima-spring-srv6-deployment-status-15](https://www.ietf.org/archive/id/draft-matsushima-spring-srv6-deployment-status-15.txt): April 2022 (expired), authors from SoftBank, Cisco, Huawei, Arrcus and Rakuten: SoftBank's nationwide network for 5G and China Telecom Sichuan's multi-city network (§2.1, §2.2); Iliad Italy's 1,350 NCS 5500 routers, 9,200 in-house Nodeboxes and 8.5 million mobile subscribers (§2.3) (Introduction)
- [Linux 4.10 changes, Kernel Newbies](https://kernelnewbies.org/Linux_4.10): IPv6 segment routing support added (Introduction)
- [RFC 8200 §5](https://www.rfc-editor.org/rfc/rfc8200.html#section-5): IPv6 packets are fragmented only by the source
- [RFC 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1): Segment Routing Architecture, July 2018: SR applies to MPLS with no change to the forwarding plane, and to IPv6 with a new routing header, the SRH
- [RFC 8986 §1, §3.1, §3.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.2): SRv6 Network Programming, February 2021, editors Filsfils and Camarillo (Cisco) with authors from Akamai, Bell Canada, SoftBank and Huawei: each instruction a function called at a specific location (§1); locator in the most significant bits, function an opaque local behavior (§3.1); one mobile service provider's commercial deployment across more than 1000 commercial routers and 1800 whitebox routers (§3.2)
- [RFC 8754 §2, §2.1.2](https://www.rfc-editor.org/rfc/rfc8754.html#section-2): March 2020; SRH format, 8-byte fixed part and 128-bit Segment List entries, fields (Last Entry, Flags), the list stored backwards, the HMAC TLV
- [RFC 8986 §4.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.1): the `End` pseudocode and its checks
- [RFC 8986 §4.16, §5.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.1): PSP, USP and USD flavors; `H.Encaps` and omitting the SRH for a single segment
- [RFC 8200 §4](https://www.rfc-editor.org/rfc/rfc8200.html#section-4): extension headers are not inserted or deleted along the delivery path
- [RFC 7855 §1, §2](https://www.rfc-editor.org/rfc/rfc7855.html#section-1): segment routing problem statement and requirements, May 2016: path state in the packet, step-by-step deployment, MPLS and IPv6 versions
- [RFC 8402 §3.1.3](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.3): a shorter prefix covers a node's SIDs; front matter for the authors
- [RFC 2473 §8](https://www.rfc-editor.org/rfc/rfc2473.html#section-8): errors inside an IPv6 tunnel go to the tunnel entry point, which relays them when the original packet caused the problem
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): an MPLS label stack entry is 4 octets
- [RFC 8986 §4.16.1.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.16.1.3): the PSP use case, with fewer bytes for the egress router and the upper-layer header within reach of the lookup engine
- [FRR zebra documentation, SRv6 locator format](https://docs.frrouting.org/en/stable-10.4/zebra.html): the format name usid-f3216
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): encap seg6 mode inline
- [RFC 8986 §3.2, §4.5, §4.7, §4.8](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.5): behavior codes advertised with each SID; End.DX4 and End.DT4 compared with MPLS VPN labels; End.DT46
- [RFC 8754 §5.1, §5.3](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1): filtering at the SR domain border; MTU inside the domain; front matter for the authors
- [RFC 5095 §1](https://www.rfc-editor.org/rfc/rfc5095.html#section-1): deprecation of the Type 0 Routing Header, December 2007
- [RFC 9252 §1](https://www.rfc-editor.org/rfc/rfc9252.html#section-1): BGP overlay services over SRv6, July 2022: service SIDs, and best-effort traffic with only the service SID as destination
- [RFC 9352](https://www.rfc-editor.org/rfc/rfc9352.html#section-1): IS-IS extensions for SRv6, February 2023
- [RFC 9800 §1](https://www.rfc-editor.org/rfc/rfc9800.html#section-1): Compressed SRv6 Segment List Encoding, June 2025
- [draft-filsfils-spring-net-pgm-extension-srv6-usid-00](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-00.txt): the first micro-SID draft, July 2019
- [draft-filsfils-spring-srv6-net-pgm-insertion-09](https://www.ietf.org/archive/id/draft-filsfils-spring-srv6-net-pgm-insertion-09.txt): the expired draft that defines H.Insert

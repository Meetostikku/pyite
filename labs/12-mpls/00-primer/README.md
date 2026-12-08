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
title: "MPLS label stack entry (RFC 3032 §2.1)"
fields:
  - {name: "Label", bits: 20, highlight: true, about: "the number routers forward on; 0 to 15 are reserved"}
  - {name: "Traffic Class", bits: 3, short: TC, about: "priority for quality of service (called Experimental before RFC 5462)"}
  - {name: "Bottom of Stack", bits: 1, short: S, highlight: true, about: "1 on the last label, 0 when another label sits below"}
  - {name: "Time to Live", bits: 8, short: TTL, about: "counted down at each hop so loops die out"}
```

| Field | Size | What it's for |
|---|---|---|
| Label | 20 bits | the number routers forward on: 0 to 1,048,575; 0–15 are reserved |
| TC | 3 bits | Traffic Class (TC): the packet's priority, for quality of service |
| S | 1 bit | bottom of stack: 1 on the last label, so a packet can carry several |
| TTL | 8 bits | Time to Live (TTL), counted down at each hop like the IP one, so loops die out |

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
which this lesson reaches below. Labels 16 and up are free for routers to allocate; each
implementation reserves its own range (FRR uses dynamic labels from 16 upward by default, SR Linux
takes them from a configured label block).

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
label's outgoing TTL into the IP header (RFC 3032 §2.4.2), so the IP TTL drops by the true number of hops (RFC 3443 "uniform"
model).

An operator can turn the copy off at the ingress (the "pipe" model): the label starts at a configured
value (255 on Linux), the IP TTL only drops at the PEs, and a customer's `traceroute` sees the whole core as one hop. The
`mpls-ldp-ttl-traceroute` lab switches between the two.

</details>

## Tables: who decided which label?

A router keeps two label tables, and the labs show both.

- The **Label Information Base (LIB)** holds every label binding the router has heard of: its own
  for each destination, and the ones each neighbour has offered.
- The **Label Forwarding Information Base (LFIB)** holds only what it uses: "label 22 in, swap to
  30, send out of eth2 to p2". It's built from the LIB plus the routing table's best next hop.

An example. p1 has heard two labels for `10.255.0.4/32`: 30 from p2 and 41 from pe1. The routing table
says the best next hop for `10.255.0.4` is p2, so only p2's 30 goes into the LFIB: "22 in, swap to 30,
out to p2". pe1's 41 stays in the LIB, unused, ready in case the routing protocol ever moves the path through pe1.
Keeping the unused bindings is called **liberal label retention**, and it's why MPLS can switch paths
as fast as the routing protocol does: the new label is already known.

A destination that gets one label, a set of packets all forwarded the same way, is a **Forwarding
Equivalence Class (FEC)**. In this module a FEC is almost always one PE's loopback address, such as
`10.255.0.4/32`.

## LDP: neighbours agreeing on labels

Somebody has to hand the labels out. The **Label Distribution Protocol (LDP)** does it between
neighbours. Each router finds its neighbours with Hello messages, opens a Transmission Control
Protocol (TCP) session to each one, then announces "for `10.255.0.4/32`, send me label 22".

The steps, with FRR's defaults (RFC 5036; FRR `ldpd/ldp.h`):

1. **Discovery.** Every 5 seconds, each router sends an LDP Link Hello in a User Datagram Protocol
   (UDP) packet to port 646 at `224.0.0.2`, the "all routers on this link" multicast address. A
   neighbour not heard for 15 seconds (the hold time) is forgotten.
2. **Session.** The router with the higher **transport address** (normally its loopback) opens a TCP
   connection to port 646 on the other's. Both send Initialization messages, then Keepalives; the
   session is `OPERATIONAL`.
3. **Label mapping.** Each router sends a Label Mapping message for each FEC it knows: a prefix and
   the label it picked. Because it advertises without being asked, this is called **downstream
   unsolicited** distribution.

The labs show each step: the session states in `mpls-ldp-discovery`, the mappings in
`mpls-ldp-lib-lfib`.

LDP doesn't choose paths. The Interior Gateway Protocol (IGP), here Intermediate System to
Intermediate System (IS-IS), has already chosen them. LDP only attaches labels to the paths the IGP
picked. That's why an MPLS core always runs an IGP underneath, and why LDP and the IGP must agree:
if the IGP sends traffic over a link where LDP isn't up yet, packets arrive with no label to swap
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
MP_UNREACH_NLRI, each labelled with an Address Family Identifier (AFI) and a Subsequent Address Family Identifier (SAFI).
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

- [RFC 3031](https://www.rfc-editor.org/rfc/rfc3031): MPLS architecture (LSR, LER, FEC, label retention)
- [RFC 3443](https://www.rfc-editor.org/rfc/rfc3443): TTL processing, uniform and pipe models
- [RFC 5036](https://www.rfc-editor.org/rfc/rfc5036): LDP (discovery, session, label mapping, port 646)
- [RFC 4364 §4.1–4.3.4](https://www.rfc-editor.org/rfc/rfc4364#section-4.2): VPN-IPv4 addresses, Route Distinguisher types, AFI 1 / SAFI 128
- [RFC 4360 §3.1, §4](https://www.rfc-editor.org/rfc/rfc4360#section-4): extended communities, Route Target type 0x0002
- [RFC 4760 §3, §4](https://www.rfc-editor.org/rfc/rfc4760#section-3): MP_REACH_NLRI and MP_UNREACH_NLRI with AFI and SAFI
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277#section-2): the 3-byte label field in labelled NLRI
- [IANA Special-Purpose MPLS Label Values](https://www.iana.org/assignments/mpls-label-values/mpls-label-values.xhtml): labels 0–15 and their RFCs
- [RFC 3032 §2.1, §2.4, §5](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): label stack entry, reserved labels, TTL at push and pop, EtherType 0x8847
- [FRR source ldpd/ldp.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp.h): Hello interval 5 s, link hold time 15 s, session KeepAlive 180 s
- [Nokia SR Linux: Configuring LDP](https://documentation.nokia.com/srlinux/24-7/books/mpls/configuring-ldp.html): LDP uses a configured dynamic label block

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
- `mpls-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
- `srmpls-segment-routing-prefix-node-sids`: the same labels, handed out without LDP.
